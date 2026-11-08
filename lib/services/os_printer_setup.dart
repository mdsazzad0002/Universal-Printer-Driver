import 'dart:convert';
import 'dart:io';

import '../core/connection/windows_printing.dart';

/// Operating systems the system printer can be added to.
enum ClientOs {
  android('Android'),
  windows('Windows'),
  linux('Linux'),
  macos('macOS');

  const ClientOs(this.label);

  final String label;

  static ClientOs get current {
    if (Platform.isWindows) return windows;
    if (Platform.isLinux) return linux;
    if (Platform.isMacOS) return macos;
    return android;
  }
}

typedef SetupResult = ({bool ok, String message});

/// Adds the Universal Print IPP queue to the operating system's own printer
/// list, using only the built-in driverless drivers.
abstract final class OsPrinterSetup {
  /// CUPS queue names: letters, digits, `_` and `-`.
  static String queueName(String printerName) {
    final clean = printerName.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_').replaceAll(RegExp(r'_+'), '_');
    final trimmed = clean.replaceAll(RegExp(r'^_|_$'), '');
    return 'UniversalPrint${trimmed.isEmpty ? '' : '_$trimmed'}';
  }

  /// Windows printer display name.
  static String windowsName(String printerName) => 'Universal Print - $printerName';

  static String linuxCommand(String queue, String ippUri) =>
      "lpadmin -p $queue -E -v '$ippUri' -m everywhere -D 'Universal Print'";

  static String linuxDefaultCommand(String queue) => 'lpoptions -d $queue';

  static String macCommand(String queue, String ippUri) => "lpadmin -p $queue -E -v '$ippUri' -m everywhere -D 'Universal Print'";

  static String windowsCommand(String name, String httpUrl) =>
      "Add-Printer -Name '${psQuote(name)}' -IppURL '${psQuote(httpUrl)}'";

  static String windowsDefaultCommand(String name) =>
      "(New-Object -ComObject WScript.Network).SetDefaultPrinter('${psQuote(name)}')";

  static String psQuote(String s) => s.replaceAll("'", "''");

  /// Creates a CUPS `everywhere` queue (no PPD or vendor driver). Asks for
  /// the admin password through pkexec when the user may not run lpadmin.
  static Future<SetupResult> addToLinux(String queue, String ippUri, {bool makeDefault = false}) async {
    final args = ['-p', queue, '-E', '-v', ippUri, '-m', 'everywhere', '-D', 'Universal Print'];
    try {
      final r = await lpadmin(args);
      if (r.exitCode != 0) {
        return (ok: false, message: clean('${r.stderr}${r.stdout}', 'lpadmin failed (${r.exitCode})'));
      }
      if (makeDefault) {
        final d = await Process.run('lpoptions', ['-d', queue]);
        if (d.exitCode != 0) {
          return (ok: true, message: 'Printer "$queue" added, but could not make it the default: ${clean('${d.stderr}', '')}');
        }
      }
      return (ok: true, message: 'Printer "$queue" added to Linux${makeDefault ? ' as the default printer' : ''}');
    } on ProcessException {
      return (ok: false, message: 'CUPS is not installed (sudo apt install cups)');
    }
  }

  /// Adds an IPP printer with the Microsoft IPP Class Driver (built into
  /// Windows 10 / 11). Retries elevated (UAC prompt) when access is denied.
  static Future<SetupResult> addToWindows(String name, String httpUrl, {bool makeDefault = false}) async {
    final add =
        "if (-not (Get-Printer -Name '${psQuote(name)}' -ErrorAction SilentlyContinue)) { ${windowsCommand(name, httpUrl)} }";
    try {
      final r = await powershellElevated(add);
      if (r.exitCode != 0) {
        return (ok: false, message: clean('${r.stderr}${r.stdout}', 'Add-Printer failed (${r.exitCode})'));
      }
      if (makeDefault) {
        final d = await powershell(windowsDefaultCommand(name));
        if (d.exitCode != 0) {
          return (ok: true, message: 'Printer added, but could not make it the default: ${clean('${d.stderr}', '')}');
        }
      }
      return (ok: true, message: '"$name" added to Windows${makeDefault ? ' as the default printer' : ''}');
    } on ProcessException {
      return (ok: false, message: 'PowerShell is not available');
    }
  }

  // ---------------------------------------------------------------------------
  // Printers already installed in the operating system.

  /// Can this OS list and remove its printers from the app? Android has no
  /// API for that: its print services own their printers.
  static bool get canManageInstalled => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  /// Every printer the operating system knows (CUPS queues or Windows
  /// printers), the default first.
  static Future<List<InstalledPrinter>> listInstalled() async {
    final list = Platform.isWindows ? await _listWindows() : await _listCups();
    list.sort((a, b) {
      if (a.isDefault != b.isDefault) return a.isDefault ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return list;
  }

  /// Removes [printer] from the operating system. Asks for the admin
  /// password (pkexec / UAC / macOS prompt) when needed.
  ///
  /// Windows, hardware level: [deviceIds] are its Plug and Play devices
  /// (Device Manager entries), removed with its port so Windows does not
  /// re-create the printer; [removeDriver] also deletes its driver from the
  /// driver store when no other printer uses it.
  static Future<SetupResult> removeInstalled(
    InstalledPrinter printer, {
    List<String> deviceIds = const [],
    bool removeDriver = false,
  }) async {
    try {
      final ProcessResult r;
      if (Platform.isWindows) {
        r = await powershellElevated(
          windowsRemoveScript(printer, deviceIds: deviceIds, removeDriver: removeDriver),
        );
      } else {
        r = await lpadmin(['-x', printer.name]);
      }
      final out = '${r.stdout}';
      if (r.exitCode != 0) {
        return (ok: false, message: clean('${r.stderr}$out', 'Could not remove "${printer.name}" (${r.exitCode})'));
      }
      final warnings = warningLines(out);
      final done = [
        '"${printer.name}" removed from ${ClientOs.current.label}',
        if (deviceIds.isNotEmpty) 'device removed',
        if (removeDriver && !warnings.any((w) => w.contains('driver'))) 'driver removed',
      ].join(', ');
      return (ok: true, message: [done, ...warnings].join('\n'));
    } on ProcessException {
      return (ok: false, message: Platform.isWindows ? 'PowerShell is not available' : 'CUPS is not installed');
    }
  }

  /// One script, so the user sees one UAC prompt. Steps after the printer
  /// itself only warn ("WARN:" lines), except "access denied", which makes
  /// [powershellElevated] run it all again as administrator (every step
  /// can run twice).
  static String windowsRemoveScript(InstalledPrinter p, {List<String> deviceIds = const [], bool removeDriver = false}) {
    final b = StringBuffer()
      ..write("\$ErrorActionPreference = 'Stop'; ")
      ..write("\$n = '${psQuote(p.name)}'; ")
      ..write("\$pr = Get-Printer -Name \$n -ErrorAction SilentlyContinue; ")
      ..write("\$port = if (\$pr) { \$pr.PortName } else { '${psQuote(p.device ?? '')}' }; ")
      ..write("\$drv = if (\$pr) { \$pr.DriverName } else { '${psQuote(p.driver ?? '')}' }; ")
      ..write(r'if ($pr) { Remove-Printer -Name $n }; ');
    if (deviceIds.isNotEmpty) {
      b
        ..write("foreach (\$id in @(${deviceIds.map((d) => "'${psQuote(d)}'").join(',')})) { ")
        ..write(r'$o = (pnputil /remove-device "$id" 2>&1 | Out-String); ')
        ..write(r"if ($o -match 'denied') { throw 'Access is denied' }; ")
        ..write(r'''if ($LASTEXITCODE -ne 0 -and $o -notmatch 'not found|no devices') { "WARN:Device ${id}: $($o.Trim())" } }; ''')
        // Network (TCP/IP, WSD) ports stay behind otherwise; USB ports are
        // owned by the device and cannot be removed.
        ..write(r'if ($port -and -not (Get-Printer | Where-Object PortName -eq $port)) { ')
        ..write(r'try { Remove-PrinterPort -Name $port -ErrorAction Stop } catch { } }; ');
    }
    if (removeDriver) {
      b
        ..write(r'if ($drv) { $others = @(Get-Printer | Where-Object DriverName -eq $drv); ')
        ..write(r'''if ($others.Count) { "WARN:The driver is still used by $(($others | ForEach-Object Name) -join ', ')" } ''')
        ..write(r'else { $tries = 0; while ($true) { try { ')
        ..write(r'Get-PrinterDriver -Name $drv -ErrorAction SilentlyContinue | Remove-PrinterDriver -RemoveFromDriverStore -ErrorAction Stop; break ')
        ..write(r'''} catch { $m = "$($_.Exception.Message)"; if ($m -match 'denied') { throw }; ''')
        // The spooler keeps a just-removed printer's driver loaded.
        ..write(r'''if ($tries -eq 0 -and $m -match 'in use|0x80070bcb|busy') { $tries = 1; Restart-Service Spooler -Force; Start-Sleep -Seconds 2 } ''')
        ..write(r'''else { "WARN:Could not remove the driver: $m"; break } } } } }; ''');
    }
    return b.toString();
  }

  /// Renames an OS printer (Windows only: CUPS queues cannot be renamed).
  static bool get canRename => Platform.isWindows;

  static Future<SetupResult> rename(InstalledPrinter printer, String newName) async {
    final name = newName.trim();
    if (name.isEmpty || name == printer.name) return (ok: true, message: 'Nothing changed');
    try {
      final r = await powershellElevated(
        "Rename-Printer -Name '${psQuote(printer.name)}' -NewName '${psQuote(name)}' -ErrorAction Stop",
      );
      if (r.exitCode != 0) {
        return (ok: false, message: clean('${r.stderr}${r.stdout}', 'Could not rename "${printer.name}"'));
      }
      return (ok: true, message: 'Renamed to "$name"');
    } on ProcessException {
      return (ok: false, message: 'PowerShell is not available');
    }
  }

  /// Makes [name] the default printer of this user.
  static Future<SetupResult> setDefault(String name) async {
    try {
      final r = Platform.isWindows
          ? await powershell(windowsDefaultCommand(name))
          : await Process.run('lpoptions', ['-d', name]);
      if (r.exitCode != 0) return (ok: false, message: clean('${r.stderr}${r.stdout}', 'Could not make "$name" the default'));
      return (ok: true, message: '"$name" is now the default printer');
    } on ProcessException {
      return (ok: false, message: Platform.isWindows ? 'PowerShell is not available' : 'CUPS is not installed');
    }
  }

  /// Windows driver every Windows has (in ntprint.inf): sends the app's
  /// ESC/POS / TSPL bytes to the printer untouched.
  static const genericDriver = 'Generic / Text Only';

  /// Installs [driver] when it ships with Windows but is not installed yet.
  static String _ensureDriverScript(String driver) =>
      "if (-not (Get-PrinterDriver -Name '${psQuote(driver)}' -ErrorAction SilentlyContinue)) { "
      "Add-PrinterDriver -Name '${psQuote(driver)}' -ErrorAction Stop }; ";

  /// Built into Windows 10 / 11 (prnms012.inf).
  static const ippClassDriver = 'Microsoft IPP Class Driver';

  /// Built into Windows 10 / 11 (prnms007.inf): renders every page as PWG
  /// raster, which this app turns into the printer's own commands.
  static const pwgDriver = 'Microsoft PWG Raster Class Driver';

  /// Windows: makes printer [name] work from every program's print dialog
  /// when its driver cannot (a TSPL label printer on "Generic / Text
  /// Only"). It keeps its name; its driver becomes the PWG Raster Class
  /// Driver and its port ("UP_USB001") sends the pages to this app, which
  /// prints them straight to the USB device. App printers using [name]
  /// keep working unchanged. One UAC prompt. Old ports of earlier set-ups
  /// that no printer uses are removed.
  static Future<SetupResult> routeThroughApp(String name) async {
    final n = psQuote(name);
    final script =
        "\$ErrorActionPreference = 'Stop'; "
        "\$p = Get-Printer -Name '$n'; "
        "\$usb = \$p.PortName.ToUpper(); "
        // Set up before: run again (fixes the paper, keeps the port).
        "if (\$usb -match '^UP_(USB\\d{3})\$') { \$usb = \$Matches[1] }; "
        "if (\$usb -notmatch '^USB\\d{3}\$') { throw \"\$(\$p.Name) is on port \$(\$p.PortName), not a USB port\" }; "
        "\$port = 'UP_' + \$usb; "
        "if (-not (Get-PrinterDriver -Name '$pwgDriver' -ErrorAction SilentlyContinue)) { Add-PrinterDriver -Name '$pwgDriver' }; "
        "if (-not (Get-PrinterPort -Name \$port -ErrorAction SilentlyContinue)) { "
        "Add-PrinterPort -Name \$port -PrinterHostAddress '127.0.0.1' -PortNumber (19100 + [int]\$usb.Substring(3)) }; "
        "Set-Printer -Name '$n' -DriverName '$pwgDriver' -PortName \$port; "
        // With no device to ask, the driver puts 19 mm margins on every
        // page: on a label-sized page that clips the label. On A4 nothing is
        // clipped, and the app crops each page to its content and fits it
        // onto the label.
        "try { Add-Type -AssemblyName System.Printing; "
        "\$q = New-Object System.Printing.PrintQueue((New-Object System.Printing.LocalPrintServer), '$n', "
        "[System.Printing.PrintSystemDesiredAccess]::AdministratePrinter); "
        "\$t = \$q.DefaultPrintTicket; \$t.PageMediaSize = New-Object System.Printing.PageMediaSize([System.Printing.PageMediaSizeName]::ISOA4); "
        "\$q.DefaultPrintTicket = \$t; \$q.UserPrintTicket = \$t; \$q.Commit() } "
        "catch { if (\"\$_\" -match 'denied') { throw }; \"WARN:Default paper not set to A4: \$_\" }; "
        "\$used = @(Get-Printer | ForEach-Object PortName); "
        "Get-PrinterPort | Where-Object { \$_.Name -like 'UP_*' -and \$used -notcontains \$_.Name } | "
        "ForEach-Object { try { Remove-PrinterPort -Name \$_.Name -ErrorAction Stop } catch { } }; "
        "\"USBPORT:\$usb\"";
    try {
      final r = await powershellElevated(script);
      final out = '${r.stdout}';
      if (r.exitCode != 0) return (ok: false, message: clean('${r.stderr}$out', 'Could not set up "$name"'));
      final usb = RegExp(r'USBPORT:(USB\d+)').firstMatch(out)?.group(1) ?? 'USB';
      return (ok: true, message: '"$name" now prints from every program (Chrome, Word, PDF…) through this app on $usb');
    } on ProcessException {
      return (ok: false, message: 'PowerShell is not available');
    }
  }

  /// Undoes [routeThroughApp]: [name] goes back to [usbPort] and the
  /// "Generic / Text Only" driver.
  static Future<SetupResult> unrouteFromApp({required String name, required String usbPort}) async {
    final script =
        "\$ErrorActionPreference = 'Stop'; "
        "${_ensureDriverScript(genericDriver)}"
        "Set-Printer -Name '${psQuote(name)}' -DriverName '$genericDriver' -PortName '${psQuote(usbPort)}'; "
        "Remove-PrinterPort -Name '${psQuote(WindowsPrinting.routePortName(usbPort))}' -ErrorAction SilentlyContinue";
    try {
      final r = await powershellElevated(script);
      if (r.exitCode != 0) return (ok: false, message: clean('${r.stderr}${r.stdout}', 'Could not undo'));
      return (ok: true, message: '"$name" prints directly again (text only from other programs)');
    } on ProcessException {
      return (ok: false, message: 'PowerShell is not available');
    }
  }

  /// Windows: switches [printer] to another installed driver.
  static Future<SetupResult> changeDriver(InstalledPrinter printer, String driver) async {
    try {
      final r = await powershellElevated(
        "${_ensureDriverScript(driver)}Set-Printer -Name '${psQuote(printer.name)}' -DriverName '${psQuote(driver)}' -ErrorAction Stop",
      );
      if (r.exitCode != 0) {
        return (ok: false, message: clean('${r.stderr}${r.stdout}', 'Could not change the driver'));
      }
      return (ok: true, message: '"${printer.name}" now uses "$driver"');
    } on ProcessException {
      return (ok: false, message: 'PowerShell is not available');
    }
  }

  /// Windows: USB printers that are plugged in but have no Windows printer
  /// (no driver, or their printer was removed).
  static Future<List<PrinterDevice>> listUnassignedDevices() async {
    if (!Platform.isWindows) return const [];
    const script =
        r'$used = @(Get-Printer | ForEach-Object PortName); '
        r"$d = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'USBPRINT\*' } | ForEach-Object { "
        r"$port = ($_.InstanceId -split '&')[-1]; "
        r'if ($used -notcontains $port) { [pscustomobject]@{ Name = $_.FriendlyName; Port = $port; Id = $_.InstanceId } } }); '
        r'ConvertTo-Json -InputObject $d -Compress';
    try {
      final r = await powershell(script);
      if (r.exitCode != 0) return const [];
      return parseDevices('${r.stdout}');
    } on ProcessException {
      return const [];
    }
  }

  static List<PrinterDevice> parseDevices(String json) {
    final text = json.trim();
    if (text.isEmpty) return const [];
    final decoded = jsonDecode(text);
    return [
      for (final row in (decoded is List ? decoded : [decoded]).whereType<Map>())
        if (row['Port'] is String && row['Id'] is String)
          PrinterDevice(
            name: (row['Name'] as String?)?.trim().isNotEmpty == true ? (row['Name'] as String).trim() : row['Port'] as String,
            port: row['Port'] as String,
            instanceId: row['Id'] as String,
          ),
    ];
  }

  /// Windows: creates printer [name] on [port] (e.g. "USB001") with
  /// [driver], installing the driver first when Windows ships it.
  static Future<SetupResult> createWindowsPrinter({required String name, required String port, required String driver}) async {
    try {
      final r = await powershellElevated(
        "${_ensureDriverScript(driver)}"
        "if (-not (Get-Printer -Name '${psQuote(name)}' -ErrorAction SilentlyContinue)) { "
        "Add-Printer -Name '${psQuote(name)}' -DriverName '${psQuote(driver)}' -PortName '${psQuote(port)}' -ErrorAction Stop }",
      );
      if (r.exitCode != 0) {
        return (ok: false, message: clean('${r.stderr}${r.stdout}', 'Could not add "$name"'));
      }
      return (ok: true, message: '"$name" added to Windows ($driver on $port)');
    } on ProcessException {
      return (ok: false, message: 'PowerShell is not available');
    }
  }

  /// Windows: Plug and Play devices behind [printer] (its USB print device
  /// and its print queue device), for a hardware-level remove.
  static Future<List<String>> windowsDeviceIds(InstalledPrinter printer) async {
    if (!Platform.isWindows) return const [];
    final script =
        "\$n = '${psQuote(printer.name)}'; \$p = Get-Printer -Name \$n -ErrorAction SilentlyContinue; "
        "\$port = if (\$p) { \$p.PortName } else { '${psQuote(printer.device ?? '')}' }; "
        r"@(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { "
        r"($port -match '^USB\d+$' -and $_.InstanceId -like ('USBPRINT\*&' + $port)) -or "
        r"($_.InstanceId -like 'SWD\PRINTENUM\*' -and $_.FriendlyName -eq $n) } | ForEach-Object InstanceId)";
    try {
      final r = await powershell(script);
      if (r.exitCode != 0) return const [];
      return [
        for (final l in '${r.stdout}'.split('\n'))
          if (l.trim().isNotEmpty) l.trim(),
      ];
    } on ProcessException {
      return const [];
    }
  }

  /// "WARN:" lines of a script's output, without the prefix.
  static List<String> warningLines(String output) => [
    for (final l in output.split('\n'))
      if (l.trim().startsWith('WARN:')) l.trim().substring(5).trim(),
  ];

  static const _cEnv = {'LC_ALL': 'C', 'LANG': 'C'};

  static Future<List<InstalledPrinter>> _listCups() async {
    try {
      final results = await Future.wait([
        Process.run('lpstat', ['-v'], environment: _cEnv),
        Process.run('lpstat', ['-d'], environment: _cEnv),
        Process.run('lpstat', ['-p'], environment: _cEnv),
      ]);
      // lpstat exits non-zero when there are no printers at all.
      final list = parseCups(devices: '${results[0].stdout}', defaultDest: '${results[1].stdout}', status: '${results[2].stdout}');
      // Driver of each queue ("printer-make-and-model").
      return await Future.wait([
        for (final p in list)
          Process.run('lpoptions', ['-p', p.name], environment: _cEnv).then(
            (r) => p.withDriver(RegExp(r"printer-make-and-model='([^']*)'").firstMatch('${r.stdout}')?.group(1)),
            onError: (Object _) => p,
          ),
      ]);
    } on ProcessException {
      throw const OsPrinterException('CUPS is not installed (sudo apt install cups)');
    }
  }

  /// Parses the output of `lpstat -v`, `lpstat -d` and `lpstat -p` (C locale).
  static List<InstalledPrinter> parseCups({required String devices, required String defaultDest, required String status}) {
    final def = RegExp(r'system default destination:\s*(\S+)').firstMatch(defaultDest)?.group(1);
    final states = <String, ({bool enabled, String text})>{};
    String? last;
    for (final line in status.split('\n')) {
      final m = RegExp(r'^printer (\S+) (.*)$').firstMatch(line);
      if (m != null) {
        last = m.group(1)!;
        final rest = m.group(2)!;
        final text = rest.startsWith('is idle')
            ? 'Idle'
            : rest.startsWith('now printing')
            ? 'Printing'
            : rest.startsWith('disabled')
            ? 'Disabled'
            : rest.split('.').first;
        states[last] = (enabled: !rest.startsWith('disabled'), text: text);
      } else if (last != null && line.startsWith(RegExp(r'\s')) && line.trim().isNotEmpty) {
        // Indented reason, e.g. "Unplugged or turned off".
        final s = states[last]!;
        states[last] = (enabled: s.enabled, text: '${s.text} · ${line.trim()}');
      }
    }
    return [
      for (final m in RegExp(r'^device for (\S+?):\s*(.*)$', multiLine: true).allMatches(devices))
        InstalledPrinter(
          name: m.group(1)!,
          device: m.group(2)!.trim(),
          isDefault: m.group(1) == def,
          enabled: states[m.group(1)]?.enabled ?? true,
          status: states[m.group(1)]?.text,
        ),
    ];
  }

  static Future<List<InstalledPrinter>> _listWindows() async {
    const script =
        r'[Console]::OutputEncoding = [Text.Encoding]::UTF8; '
        r'$p = @(Get-CimInstance Win32_Printer | Select-Object Name,DriverName,PortName,Default,WorkOffline,PrinterStatus); '
        r'ConvertTo-Json -InputObject $p -Compress';
    final ProcessResult r;
    try {
      r = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-Command',
        script,
      ], stdoutEncoding: utf8);
    } on ProcessException {
      throw const OsPrinterException('PowerShell is not available');
    }
    if (r.exitCode != 0) {
      throw OsPrinterException(clean('${r.stderr}', 'Could not read the printer list (${r.exitCode})'));
    }
    return parseWindows('${r.stdout}');
  }

  /// Parses `Win32_Printer` rows as JSON (an array, or one object).
  static List<InstalledPrinter> parseWindows(String json) {
    final text = json.trim();
    if (text.isEmpty) return const [];
    final decoded = jsonDecode(text);
    final rows = decoded is List ? decoded : [decoded];
    return [
      for (final row in rows.whereType<Map>())
        if (row['Name'] is String)
          InstalledPrinter(
            name: row['Name'] as String,
            device: row['PortName'] as String?,
            driver: row['DriverName'] as String?,
            isDefault: row['Default'] == true,
            enabled: row['WorkOffline'] != true,
            status: row['WorkOffline'] == true ? 'Offline' : _winStatus(row['PrinterStatus']),
          ),
    ];
  }

  static String? _winStatus(Object? code) => switch (code) {
    3 => 'Idle',
    4 => 'Printing',
    5 => 'Warming up',
    6 => 'Stopped',
    7 => 'Offline',
    _ => null,
  };

  /// `lpadmin`, retried with the admin password prompt when not allowed.
  static Future<ProcessResult> lpadmin(List<String> args) async {
    final r = await Process.run('lpadmin', args);
    if (r.exitCode == 0 || !_denied('${r.stderr}${r.stdout}')) return r;
    return asAdmin(['lpadmin', ...args]);
  }

  /// Runs [argv] as administrator: pkexec on Linux, the password dialog on
  /// macOS.
  static Future<ProcessResult> asAdmin(List<String> argv) {
    if (Platform.isMacOS) {
      final cmd = argv.map((a) => "'${a.replaceAll("'", r"'\''")}'").join(' ');
      final script = 'do shell script "${cmd.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}" with administrator privileges';
      return Process.run('osascript', ['-e', script]);
    }
    return Process.run('pkexec', argv, environment: const {'LC_ALL': 'C'});
  }

  /// Runs [command]; on "access denied" runs it again elevated (UAC prompt).
  static Future<ProcessResult> powershellElevated(String command) async {
    final r = await powershell(command);
    if (r.exitCode == 0 || !_denied('${r.stderr}${r.stdout}')) return r;
    return powershellAdmin(command);
  }

  /// Runs [command] as administrator: directly when the app already is,
  /// else after the UAC prompt. Unlike a plain `Start-Process -Verb RunAs`,
  /// its output comes back (through a temp file), so errors can be shown.
  static Future<ProcessResult> powershellAdmin(String command) async {
    final log = '${Directory.systemTemp.path}\\universal_print_${pid}_${DateTime.now().microsecondsSinceEpoch}.log';
    final q = psQuote(log);
    final inner =
        "\$ErrorActionPreference = 'Stop'; \$code = 0; "
        "try { & { $command } *>&1 | ForEach-Object { \"\$_\" } | Out-File -FilePath '$q' -Encoding utf8 } "
        "catch { \"\$_\" | Out-File -FilePath '$q' -Append -Encoding utf8; \$code = 1 }; exit \$code";
    // The command goes in base64 so no quoting can break it.
    final encoded = base64.encode(_utf16le(inner));
    final r = await Process.run('powershell', [
      '-NoProfile',
      '-NonInteractive',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      "[Console]::OutputEncoding = [Text.Encoding]::UTF8; "
          "\$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent())"
          ".IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator); "
          "\$a = @{ FilePath = 'powershell'; Wait = \$true; PassThru = \$true; WindowStyle = 'Hidden'; "
          "ArgumentList = @('-NoProfile','-ExecutionPolicy','Bypass','-EncodedCommand','$encoded') }; "
          "if (-not \$admin) { \$a.Verb = 'RunAs' }; "
          "\$p = Start-Process @a; "
          "if (Test-Path -LiteralPath '$q') { Get-Content -LiteralPath '$q' -Raw -Encoding utf8; Remove-Item -LiteralPath '$q' -Force }; "
          "exit \$p.ExitCode",
    ], stdoutEncoding: utf8);
    if (r.exitCode == 0) return r;
    // A failed script prints its error; a refused UAC prompt only on stderr.
    final out = '${r.stdout}'.trim().isNotEmpty ? '${r.stdout}' : '${r.stderr}';
    final cancelled = out.toLowerCase().contains('canceled by the user') || out.toLowerCase().contains('cancelled by the user');
    return ProcessResult(r.pid, r.exitCode, '', cancelled ? 'Administrator permission was not given' : out);
  }

  static Future<ProcessResult> powershell(String command) => Process.run('powershell', [
    '-NoProfile',
    '-NonInteractive',
    '-ExecutionPolicy',
    'Bypass',
    '-Command',
    '[Console]::OutputEncoding = [Text.Encoding]::UTF8; $command',
  ], stdoutEncoding: utf8, stderrEncoding: utf8);

  static List<int> _utf16le(String s) => [
    for (final c in s.codeUnits) ...[c & 0xFF, c >> 8],
  ];

  static bool _denied(String output) {
    final o = output.toLowerCase();
    return o.contains('forbidden') ||
        o.contains('not authorized') ||
        o.contains('access is denied') ||
        o.contains('access denied') ||
        o.contains('permission denied') ||
        o.contains('unauthorized');
  }

  static String clean(String output, String fallback) {
    final lines = output.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    return lines.isEmpty ? fallback : lines.take(3).join(' ');
  }
}

class OsPrinterException implements Exception {
  const OsPrinterException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A printer installed in the operating system (a CUPS queue or a Windows
/// printer), whoever added it.
class InstalledPrinter {
  const InstalledPrinter({
    required this.name,
    this.device,
    this.driver,
    this.status,
    this.isDefault = false,
    this.enabled = true,
  });

  final String name;

  /// Device URI (CUPS) or port name (Windows).
  final String? device;
  final String? driver;
  final String? status;
  final bool isDefault;
  final bool enabled;

  InstalledPrinter withDriver(String? driver) => driver == null || driver.isEmpty
      ? this
      : InstalledPrinter(name: name, device: device, driver: driver, status: status, isDefault: isDefault, enabled: enabled);

  /// Added by this app ("Add to Linux / Windows").
  bool get isUniversalPrint =>
      name.startsWith('UniversalPrint') ||
      name.startsWith('Universal Print') ||
      (device?.contains(SystemPrinterPaths.basePath) ?? false);
}

/// A printer plugged into the computer that the OS has no printer for yet.
class PrinterDevice {
  const PrinterDevice({required this.name, required this.port, required this.instanceId});

  /// What the printer reports, e.g. "LABEL-9X00".
  final String name;

  /// Windows port, e.g. "USB001".
  final String port;
  final String instanceId;
}

/// Kept here so this file does not import the IPP server.
abstract final class SystemPrinterPaths {
  static const basePath = '/ipp/print';
}
