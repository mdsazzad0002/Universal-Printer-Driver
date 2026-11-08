import 'dart:convert';
import 'dart:io';

import '../data/models/paper_size.dart';
import 'os_printer_setup.dart';

/// One choice of an [OsPrinterSetting] (a paper size, an orientation…).
class OsPrinterOption {
  const OsPrinterOption({required this.id, required this.name, this.widthUm = 0, this.heightUm = 0});

  /// Windows: "namespace|keyword" of the Print Schema option. CUPS: the
  /// PPD choice (e.g. "A4").
  final String id;
  final String name;

  /// Paper sizes only, in micrometres (0 = unknown).
  final int widthUm;
  final int heightUm;

  String get label {
    if (widthUm <= 0 || heightUm <= 0) return name;
    String mm(int um) => (um / 1000).toStringAsFixed(um % 1000 == 0 ? 0 : 1);
    final size = '${mm(widthUm)} × ${mm(heightUm)} mm';
    return name.contains(mm(widthUm)) ? name : '$name ($size)';
  }
}

/// A default setting of an OS printer, as its driver offers it: paper size,
/// orientation, colour, quality, tray…
class OsPrinterSetting {
  const OsPrinterSetting({required this.id, required this.name, required this.options, this.current});

  /// Windows: "namespace|keyword" of the Print Schema feature. CUPS: the
  /// PPD option keyword (e.g. "PageSize").
  final String id;
  final String name;
  final String? current;
  final List<OsPrinterOption> options;

  bool get isPaperSize => id.endsWith('|PageMediaSize') || id == 'PageSize';
}

/// Reads and writes the default settings of a printer in the operating
/// system — what every program's print dialog starts with. Windows: the
/// printer's default (and the user's) print ticket; CUPS: the queue's PPD
/// defaults.
abstract final class OsPrinterConfig {
  static bool get isSupported => OsPrinterSetup.canManageInstalled;

  static Future<List<OsPrinterSetting>> read(String printer) async {
    if (Platform.isWindows) {
      final r = await OsPrinterSetup.powershell('$_lib ${_readScript(printer)}');
      if (r.exitCode != 0) {
        throw OsPrinterException(OsPrinterSetup.clean('${r.stderr}${r.stdout}', 'Could not read the printer settings'));
      }
      return parseWindows('${r.stdout}');
    }
    try {
      final r = await Process.run('lpoptions', ['-p', printer, '-l'], environment: const {'LC_ALL': 'C'});
      if (r.exitCode != 0) {
        throw OsPrinterException(OsPrinterSetup.clean('${r.stderr}', 'Could not read the printer settings'));
      }
      return parseLpoptions('${r.stdout}');
    } on ProcessException {
      throw const OsPrinterException('CUPS is not installed');
    }
  }

  /// Makes [changes] (setting id → option id) the printer's defaults, for
  /// every program and user. Asks for administrator rights.
  static Future<SetupResult> apply(String printer, Map<String, String> changes) async {
    if (changes.isEmpty) return (ok: true, message: 'Nothing changed');
    try {
      final ProcessResult r;
      if (Platform.isWindows) {
        final pairs = changes.entries.map((e) => "@('${OsPrinterSetup.psQuote(e.key)}','${OsPrinterSetup.psQuote(e.value)}')");
        r = await OsPrinterSetup.powershellElevated(
          "$_lib \$c = UpOpen '${OsPrinterSetup.psQuote(printer)}' \$true; UpApply \$c @(${pairs.map((p) => ',$p').join('; ')})",
        );
      } else {
        r = await OsPrinterSetup.lpadmin(['-p', printer, for (final e in changes.entries) ...['-o', '${e.key}=${e.value}']]);
      }
      if (r.exitCode != 0) {
        return (ok: false, message: OsPrinterSetup.clean('${r.stderr}${r.stdout}', 'Could not save the settings (${r.exitCode})'));
      }
      return (ok: true, message: 'Saved to "$printer" in ${ClientOs.current.label}');
    } on ProcessException {
      return (ok: false, message: Platform.isWindows ? 'PowerShell is not available' : 'CUPS is not installed');
    }
  }

  /// PowerShell that makes the paper size closest to [widthUm] × [heightUm]
  /// (0: any length) the default of the Windows printer [printer]. Prints
  /// "SET:" plus the size when done, "WARN:" when it cannot.
  static String windowsPaperScript(String printer, int widthUm, int heightUm, {String label = 'this'}) =>
      "$_lib try { \$c = UpOpen '${OsPrinterSetup.psQuote(printer)}' \$true; "
      "\$o = UpClosestPaper \$c $widthUm $heightUm; "
      "if (\$o) { [void](UpApply \$c @(,@(\$o[0], \$o[1]))); \"SET:\$(\$o[1].Split('|')[-1])\" } "
      "else { 'WARN:The driver of \"${OsPrinterSetup.psQuote(printer)}\" has no ${OsPrinterSetup.psQuote(label)} paper size' } } "
      "catch { if (\"\$_\" -match 'denied') { throw }; \"WARN:Paper size not set: \$_\" }";

  /// PowerShell adding [sizes] as Windows forms (sizes Windows already has,
  /// like A4 or Letter, are skipped). Needs administrator rights.
  static String addFormsScript(Iterable<PaperSize> sizes) {
    final b = StringBuffer(_formLib);
    for (final s in sizes) {
      if (s.windowsForm != null) continue;
      final name = OsPrinterSetup.psQuote(s.formName);
      b.write(
        "\$e = [UpForms]::Add('$name', ${s.formWidthUm}, ${s.formHeightUm}); "
        "if (\$e -eq 5) { throw 'Access is denied' }; "
        "if (\$e -ne 0 -and \$e -ne 80 -and \$e -ne 183) { \"WARN:Could not add paper size $name (error \$e)\" }; ",
      );
    }
    return b.toString();
  }

  /// Makes [main] the default paper of OS printer [printer], so every
  /// program — and printing without this app — uses it. [extra] sizes are
  /// added too, so the print dialog offers them. Windows: sizes it does not
  /// know are added as forms ("UP 50x30mm"), which every printer whose
  /// driver lists forms can then use.
  static Future<SetupResult> setPaper(String printer, PaperSize main, {List<PaperSize> extra = const []}) async {
    if (!isSupported) return (ok: false, message: 'Not supported on ${ClientOs.current.label}');
    if (!Platform.isWindows) {
      final w = main.widthMm.round();
      final h = (main.heightMm ?? 297).round();
      await setCupsPaper(printer, pwgName: 'custom_${w}x${h}mm_${w}x${h}mm', widthMm: w, heightMm: h);
      return (ok: true, message: 'Paper ${main.label} set on "$printer"');
    }
    final script =
        '${addFormsScript({main, ...extra})}'
        '${windowsPaperScript(printer, main.formWidthUm, main.isRoll ? 0 : main.formHeightUm, label: main.label)}';
    try {
      final r = await OsPrinterSetup.powershellElevated(script);
      final out = '${r.stdout}';
      if (r.exitCode != 0) {
        return (ok: false, message: OsPrinterSetup.clean('${r.stderr}$out', 'Could not set the paper size'));
      }
      final warnings = OsPrinterSetup.warningLines(out);
      final set = RegExp(r'^SET:(.*)$', multiLine: true).firstMatch(out)?.group(1)?.trim();
      if (set == null) {
        return (ok: false, message: ['Paper size not set on "$printer"', ...warnings].join('\n'));
      }
      return (ok: true, message: ['Windows paper for "$printer": $set', ...warnings].join('\n'));
    } on ProcessException {
      return (ok: false, message: 'PowerShell is not available');
    }
  }

  // --- Windows forms (paper sizes every printer can use) -------------------------

  static bool get canManageForms => Platform.isWindows;

  /// Paper sizes known to Windows: built-in ones (A4, Letter…), ones added
  /// by programs (like this app's "UP 50x30mm") and ones from drivers.
  static Future<List<OsForm>> listForms() async {
    if (!Platform.isWindows) return const [];
    try {
      final r = await OsPrinterSetup.powershell('$_formLib [UpForms]::List()');
      if (r.exitCode != 0) {
        throw OsPrinterException(OsPrinterSetup.clean('${r.stderr}', 'Could not read the paper sizes'));
      }
      return parseForms('${r.stdout}');
    } on ProcessException {
      throw const OsPrinterException('PowerShell is not available');
    }
  }

  /// Lines of "flags|name|width µm|height µm".
  static List<OsForm> parseForms(String output) {
    final out = <OsForm>[];
    for (final line in output.split('\n')) {
      final parts = line.trim().split('|');
      if (parts.length != 4) continue;
      final flags = int.tryParse(parts[0]);
      final w = int.tryParse(parts[2]);
      final h = int.tryParse(parts[3]);
      if (flags == null || w == null || h == null) continue;
      out.add(OsForm(name: parts[1], widthUm: w, heightUm: h, kind: OsFormKind.values[flags.clamp(0, 2)]));
    }
    return out;
  }

  static Future<SetupResult> addForms(List<PaperSize> sizes) async {
    final todo = sizes.where((s) => s.windowsForm == null).toList();
    if (todo.isEmpty) return (ok: true, message: 'Windows already has ${sizes.map((s) => s.preset ?? s.key).join(', ')}');
    try {
      final r = await OsPrinterSetup.powershellElevated(addFormsScript(todo));
      final out = '${r.stdout}';
      if (r.exitCode != 0) return (ok: false, message: OsPrinterSetup.clean('${r.stderr}$out', 'Could not add the paper size'));
      final warnings = OsPrinterSetup.warningLines(out);
      return (
        ok: warnings.isEmpty,
        message: warnings.isEmpty ? 'Added ${todo.map((s) => s.formName).join(', ')} to Windows' : warnings.join('\n'),
      );
    } on ProcessException {
      return (ok: false, message: 'PowerShell is not available');
    }
  }

  /// Removes a form that was added (built-in forms cannot be removed).
  static Future<SetupResult> deleteForm(String name) async {
    try {
      final r = await OsPrinterSetup.powershellElevated(
        "$_formLib \$e = [UpForms]::Delete('${OsPrinterSetup.psQuote(name)}'); "
        "if (\$e -eq 5) { throw 'Access is denied' }; if (\$e -ne 0) { throw \"Error \$e\" }",
      );
      if (r.exitCode != 0) {
        return (ok: false, message: OsPrinterSetup.clean('${r.stderr}${r.stdout}', 'Could not remove "$name"'));
      }
      return (ok: true, message: 'Paper size "$name" removed from Windows');
    } on ProcessException {
      return (ok: false, message: 'PowerShell is not available');
    }
  }

  /// AddForm / DeleteForm / EnumForms on the local print server
  /// (FORM_INFO_1, sizes in µm). Add and Delete return the Win32 error, 0
  /// on success.
  static const _formLib =
      r"""if (-not ('UpForms' -as [type])) { Add-Type -TypeDefinition 'using System; using System.Text; using System.Runtime.InteropServices; """
      r"""public static class UpForms { """
      r"""[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] public struct FormInfo1 { public uint Flags; public string Name; public int Cx; public int Cy; public int Left; public int Top; public int Right; public int Bottom; } """
      r"""[StructLayout(LayoutKind.Sequential)] public struct Defaults { public IntPtr Datatype; public IntPtr DevMode; public int Access; } """
      r"""[DllImport("winspool.drv", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool OpenPrinter(string name, out IntPtr h, ref Defaults d); """
      r"""[DllImport("winspool.drv", SetLastError = true)] static extern bool ClosePrinter(IntPtr h); """
      r"""[DllImport("winspool.drv", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool AddForm(IntPtr h, int level, ref FormInfo1 f); """
      r"""[DllImport("winspool.drv", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool DeleteForm(IntPtr h, string name); """
      r"""[DllImport("winspool.drv", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool EnumForms(IntPtr h, int level, IntPtr buf, int cb, out int needed, out int count); """
      r"""static int Open(int access, out IntPtr p) { var d = new Defaults(); d.Access = access; return OpenPrinter(null, out p, ref d) ? 0 : Marshal.GetLastWin32Error(); } """
      r"""public static int Add(string name, int w, int h) { IntPtr p; int e = Open(1, out p); if (e != 0) return e; """
      r"""try { var f = new FormInfo1(); f.Name = name; f.Cx = w; f.Cy = h; f.Right = w; f.Bottom = h; return AddForm(p, 1, ref f) ? 0 : Marshal.GetLastWin32Error(); } """
      r"""finally { ClosePrinter(p); } } """
      r"""public static int Delete(string name) { IntPtr p; int e = Open(1, out p); if (e != 0) return e; """
      r"""try { return DeleteForm(p, name) ? 0 : Marshal.GetLastWin32Error(); } finally { ClosePrinter(p); } } """
      r"""public static string List() { IntPtr p; if (Open(2, out p) != 0) return ""; var sb = new StringBuilder(); """
      r"""try { int needed, count; EnumForms(p, 1, IntPtr.Zero, 0, out needed, out count); if (needed == 0) return ""; """
      r"""IntPtr buf = Marshal.AllocHGlobal(needed); try { if (!EnumForms(p, 1, buf, needed, out needed, out count)) return ""; """
      r"""int size = Marshal.SizeOf(typeof(FormInfo1)); for (int i = 0; i < count; i++) { """
      r"""var f = (FormInfo1)Marshal.PtrToStructure(new IntPtr(buf.ToInt64() + i * size), typeof(FormInfo1)); """
      r"""sb.Append(f.Flags).Append("|").Append(f.Name).Append("|").Append(f.Cx).Append("|").Append(f.Cy).Append("\n"); } } """
      r"""finally { Marshal.FreeHGlobal(buf); } } finally { ClosePrinter(p); } return sb.ToString(); } }' }; """;

  /// CUPS: makes the roll / label size the queue's default.
  static Future<void> setCupsPaper(String queue, {required String pwgName, required int widthMm, int? heightMm}) async {
    final args = ['-p', queue, '-o', 'media-default=$pwgName'];
    try {
      final settings = await read(queue);
      final sizes = settings.where((s) => s.id == 'PageSize').firstOrNull;
      final want = '${widthMm}x${heightMm ?? 297}mm';
      final match = sizes?.options.where((o) => o.id.toLowerCase().contains(want)).firstOrNull;
      if (match != null) args.addAll(['-o', 'PageSize=${match.id}']);
    } on OsPrinterException {
      // media-default alone still sets the size of jobs that name none
    }
    try {
      await OsPrinterSetup.lpadmin(args);
    } on ProcessException {
      // CUPS missing: addToLinux already said so
    }
  }

  /// Parses the JSON of [_readScript].
  static List<OsPrinterSetting> parseWindows(String json) {
    final text = json.trim();
    if (text.isEmpty) return const [];
    final decoded = jsonDecode(text);
    final rows = decoded is List ? decoded : [decoded];
    return [
      for (final row in rows.whereType<Map>())
        if (row['Id'] is String)
          OsPrinterSetting(
            id: row['Id'] as String,
            name: _pretty(row['Name'] as String? ?? '', row['Id'] as String),
            current: row['Current'] as String?,
            options: [
              for (final o in (row['Options'] is List ? row['Options'] as List : [row['Options']]).whereType<Map>())
                if (o['Id'] is String)
                  OsPrinterOption(
                    id: o['Id'] as String,
                    name: _pretty(o['Name'] as String? ?? '', o['Id'] as String),
                    widthUm: (o['W'] as num?)?.toInt() ?? 0,
                    heightUm: (o['H'] as num?)?.toInt() ?? 0,
                  ),
            ],
          ),
    ]..sort((a, b) => _rank(a).compareTo(_rank(b)));
  }

  /// Most used first.
  static int _rank(OsPrinterSetting s) {
    const order = ['PageMediaSize', 'PageSize', 'PageOrientation', 'PageOutputColor', 'ColorModel', 'PageResolution', 'Resolution'];
    final key = s.id.split('|').last;
    final i = order.indexOf(key);
    return i < 0 ? order.length : i;
  }

  /// "PageMediaSize" → "Page media size" when the driver gives no name.
  static String _pretty(String name, String id) {
    if (name.trim().isNotEmpty) return name.trim();
    final key = id.split('|').last.split(':').last;
    final words = key.replaceAllMapped(RegExp(r'(?<=[a-z0-9])(?=[A-Z])'), (_) => ' ').replaceAll('_', ' ').trim();
    if (words.isEmpty) return key;
    return words[0].toUpperCase() + words.substring(1).toLowerCase();
  }

  /// Parses `lpoptions -p NAME -l`: "PageSize/Media Size: Letter *A4 …"
  /// (* marks the default).
  static List<OsPrinterSetting> parseLpoptions(String output) {
    final out = <OsPrinterSetting>[];
    for (final line in output.split('\n')) {
      final m = RegExp(r'^([^/:\s]+)(?:/([^:]*))?:\s*(.*)$').firstMatch(line.trim());
      if (m == null) continue;
      String? current;
      final options = <OsPrinterOption>[];
      for (final raw in m.group(3)!.split(RegExp(r'\s+')).where((s) => s.isNotEmpty)) {
        final id = raw.startsWith('*') ? raw.substring(1) : raw;
        if (raw.startsWith('*')) current = id;
        // "Custom.WIDTHxHEIGHT" needs a size typed in: not a choice.
        if (id.startsWith('Custom.')) continue;
        final size = RegExp(r'(\d+(?:\.\d+)?)x(\d+(?:\.\d+)?)mm').firstMatch(id);
        options.add(
          OsPrinterOption(
            id: id,
            name: id,
            widthUm: size == null ? 0 : (double.parse(size.group(1)!) * 1000).round(),
            heightUm: size == null ? 0 : (double.parse(size.group(2)!) * 1000).round(),
          ),
        );
      }
      if (options.length < 2 && current == null) continue;
      final key = m.group(1)!;
      out.add(OsPrinterSetting(id: key, name: _pretty(m.group(2) ?? '', key), current: current, options: options));
    }
    return out..sort((a, b) => _rank(a).compareTo(_rank(b)));
  }

  static String _readScript(String printer) =>
      "\$c = UpOpen '${OsPrinterSetup.psQuote(printer)}' \$false; "
      r"""$t = New-Object System.Xml.XmlDocument; $t.Load($c.Q.UserPrintTicket.GetXmlStream()); $tn = UpNs $t; """
      r"""$out = foreach ($f in $c.Caps.DocumentElement.SelectNodes('psf:Feature', $c.Ns)) { """
      r"""$fid = UpQ $f $f.GetAttribute('name'); """
      r"""$opts = @(foreach ($o in $f.SelectNodes('psf:Option', $c.Ns)) { """
      r"""if ($o.SelectSingleNode('.//psf:ParameterRef', $c.Ns) -or -not $o.GetAttribute('name')) { continue }; """
      r"""$w = UpVal $o 'MediaSizeWidth' $c.Ns; $h = UpVal $o 'MediaSizeHeight' $c.Ns; """
      r"""[pscustomobject]@{ Id = (UpQ $o $o.GetAttribute('name')); Name = (UpName $o $c.Ns); """
      r"""W = $(if ($w) { [int]$w } else { 0 }); H = $(if ($h) { [int]$h } else { 0 }) } }); """
      r"""if ($opts.Count -lt 2) { continue }; """
      r"""[pscustomobject]@{ Id = $fid; Name = (UpName $f $c.Ns); Current = (UpCurrent $t $tn $fid); Options = $opts } }; """
      r"""ConvertTo-Json -InputObject @($out) -Compress -Depth 4""";

  /// PowerShell helpers on System.Printing (Print Schema tickets).
  /// Option and feature ids are "namespace|keyword", so prefixes that
  /// differ between documents do not matter.
  static const _lib =
      r"""Add-Type -AssemblyName System.Printing, ReachFramework; """
      r"""$UpPsf = 'http://schemas.microsoft.com/windows/2003/08/printing/printschemaframework'; """
      r"""$UpPsk = 'http://schemas.microsoft.com/windows/2003/08/printing/printschemakeywords'; """
      r"""function UpQ($node, $qn) { $p = "$qn".Split(':'); if ($p.Length -lt 2) { return "$qn" }; return $node.GetNamespaceOfPrefix($p[0]) + '|' + $p[1] }; """
      r"""function UpNs($doc) { $m = New-Object System.Xml.XmlNamespaceManager $doc.NameTable; $m.AddNamespace('psf', $UpPsf); return ,$m }; """
      r"""function UpVal($node, $prop, $ns) { $v = $node.SelectSingleNode("psf:ScoredProperty[substring-after(@name, ':') = '$prop']/psf:Value", $ns); if ($v) { $v.InnerText } }; """
      r"""function UpName($node, $ns) { $v = $node.SelectSingleNode("psf:Property[substring-after(@name, ':') = 'DisplayName']/psf:Value", $ns); if ($v) { $v.InnerText } else { '' } }; """
      r"""function UpOpen($name, $admin) { """
      r"""$s = New-Object System.Printing.LocalPrintServer; """
      r"""$acc = if ($admin) { [System.Printing.PrintSystemDesiredAccess]::AdministratePrinter } else { [System.Printing.PrintSystemDesiredAccess]::UsePrinter }; """
      r"""$q = New-Object System.Printing.PrintQueue($s, $name, $acc); """
      r"""$caps = New-Object System.Xml.XmlDocument; $caps.Load($q.GetPrintCapabilitiesAsXml()); """
      r"""return @{ Q = $q; Caps = $caps; Ns = (UpNs $caps) } }; """
      r"""function UpFeature($c, $fid) { foreach ($f in $c.Caps.DocumentElement.SelectNodes("psf:Feature", $c.Ns)) { if ((UpQ $f $f.GetAttribute("name")) -eq $fid) { return $f } } }; """
      r"""function UpCurrent($doc, $ns, $fid) { foreach ($f in $doc.DocumentElement.SelectNodes('psf:Feature', $ns)) { if ((UpQ $f $f.GetAttribute('name')) -eq $fid) { $o = $f.SelectSingleNode('psf:Option', $ns); if ($o) { return (UpQ $o $o.GetAttribute('name')) } } } }; """
      // The paper size nearest to w × h µm (h 0: any length), within 2 mm
      // of the width; returns @(featureId, optionId).
      r"""function UpClosestPaper($c, $w, $h) { """
      r"""$fid = "$UpPsk|PageMediaSize"; $f = UpFeature $c $fid; if (-not $f) { return }; $best = $null; $score = [double]::MaxValue; """
      r"""foreach ($o in $f.SelectNodes('psf:Option', $c.Ns)) { if ($o.SelectSingleNode('.//psf:ParameterRef', $c.Ns)) { continue }; """
      r"""$ow = UpVal $o 'MediaSizeWidth' $c.Ns; $oh = UpVal $o 'MediaSizeHeight' $c.Ns; if (-not $ow) { continue }; """
      r"""$d = [math]::Abs([int]$ow - $w); if ($d -gt 2000) { continue }; """
      r"""$s = $d * 10 + $(if ($h -gt 0 -and $oh) { [math]::Abs([int]$oh - $h) } else { 0 }); """
      r"""if ($s -lt $score) { $score = $s; $best = UpQ $o $o.GetAttribute('name') } }; """
      r"""if ($best) { return @($fid, $best) } }; """
      // Writes the options as one delta ticket, checks the driver kept
      // them, and makes them the printer's and this user's default.
      r"""function UpApply($c, $pairs) { """
      r"""$d = New-Object System.Xml.XmlDocument; $root = $d.CreateElement("psf", "PrintTicket", $UpPsf); """
      r"""foreach ($a in $c.Caps.DocumentElement.Attributes) { if ($a.Prefix -eq "xmlns" -or $a.Name -eq "version") { [void]$root.Attributes.Append($d.ImportNode($a, $true)) } }; """
      r"""[void]$d.AppendChild($root); """
      r"""foreach ($p in $pairs) { $f = UpFeature $c $p[0]; if (-not $f) { throw "The printer has no setting $($p[0])" }; """
      r"""$opt = $null; foreach ($o in $f.SelectNodes('psf:Option', $c.Ns)) { if ((UpQ $o $o.GetAttribute('name')) -eq $p[1]) { $opt = $o; break } }; """
      r"""if (-not $opt) { throw "The printer does not support $($p[1])" }; """
      r"""$nf = $d.CreateElement("psf", "Feature", $UpPsf); $nf.SetAttribute("name", $f.GetAttribute("name")); [void]$root.AppendChild($nf); """
      r"""$no = $d.ImportNode($opt, $true); """
      r"""foreach ($x in @($no.SelectNodes('psf:Property', $c.Ns))) { [void]$no.RemoveChild($x) }; """
      r"""foreach ($x in @($no.Attributes)) { if ($x.Name -ne "name") { [void]$no.Attributes.Remove($x) } }; """
      r"""[void]$nf.AppendChild($no) }; """
      r"""$ms = New-Object System.IO.MemoryStream; $d.Save($ms); $ms.Position = 0; """
      r"""$delta = New-Object System.Printing.PrintTicket($ms); """
      r"""$merged = $c.Q.MergeAndValidatePrintTicket($c.Q.DefaultPrintTicket, $delta).ValidatedPrintTicket; """
      r"""$chk = New-Object System.Xml.XmlDocument; $chk.Load($merged.GetXmlStream()); $cn = UpNs $chk; """
      r"""foreach ($p in $pairs) { $got = UpCurrent $chk $cn $p[0]; if ($got -ne $p[1]) { throw "The driver did not accept $($p[1].Split("|")[-1]) (it keeps $("$got".Split("|")[-1]))" } }; """
      r"""$c.Q.DefaultPrintTicket = $merged; $c.Q.UserPrintTicket = $merged; $c.Q.Commit(); "OK" }; """;
}

enum OsFormKind {
  /// Added by a program or by hand: can be removed.
  user,

  /// Part of Windows (A4, Letter…).
  builtin,

  /// Comes with a printer driver.
  printer,
}

/// A paper size known to Windows (a "form"), usable by every printer whose
/// driver lists forms.
class OsForm {
  const OsForm({required this.name, required this.widthUm, required this.heightUm, required this.kind});

  final String name;
  final int widthUm;
  final int heightUm;
  final OsFormKind kind;

  bool get canDelete => kind == OsFormKind.user;

  /// Added by this app.
  bool get isOurs => name.startsWith('UP ');

  String get size {
    String mm(int um) => (um / 1000).toStringAsFixed(um % 1000 == 0 ? 0 : 1);
    return '${mm(widthUm)} × ${mm(heightUm)} mm';
  }
}
