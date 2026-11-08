import 'dart:io';

import 'package:flutter/material.dart';

import '../app_services.dart';
import '../core/connection/windows_printing.dart';
import '../data/models/paper_size.dart';
import '../data/models/printer.dart';
import '../services/os_driver_setup.dart';
import '../services/os_printer_config.dart';
import '../services/os_printer_setup.dart';
import '../services/os_printer_sync.dart';
import 'paper_picker.dart';
import 'printer_form_screen.dart';
import 'theme.dart';
import 'widgets.dart';

/// Every printer of the operating system (Windows printers, CUPS queues),
/// whoever added it: rename, change driver / paper / defaults, remove, or
/// add it to the app. A printer added to the app keeps its OS name and
/// driver, so other programs — and printing without the app — keep working.
class OsPrintersView extends StatefulWidget {
  const OsPrintersView({super.key});

  @override
  State<OsPrintersView> createState() => _OsPrintersViewState();
}

class _OsPrintersViewState extends State<OsPrintersView> {
  late Future<List<InstalledPrinter>> _installed = OsPrinterSetup.listInstalled();
  late Future<List<PrinterDevice>> _devices = OsPrinterSetup.listUnassignedDevices();
  late Future<List<OsForm>> _forms = OsPrinterConfig.listForms();
  bool _busy = false;

  String get _os => ClientOs.current.label;

  void _reload() => setState(() {
    _installed = OsPrinterSetup.listInstalled();
    _devices = OsPrinterSetup.listUnassignedDevices();
    _forms = OsPrinterConfig.listForms();
  });

  /// Runs [action] with the buttons disabled, shows its message, reloads.
  Future<SetupResult?> _run(Future<SetupResult> Function() action) async {
    setState(() => _busy = true);
    final SetupResult r;
    try {
      r = await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return r;
    _reload();
    showMessage(context, r.message, error: !r.ok);
    return r;
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).printers;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => RefreshIndicator(
        onRefresh: () async {
          _reload();
          await _installed.catchError((Object _) => <InstalledPrinter>[]);
        },
        child: PageListView(
          children: [
            _devicesGroup(context),
            _installedGroup(context, store.printers),
            if (OsPrinterConfig.canManageForms) _formsGroup(context),
          ],
        ),
      ),
    );
  }

  // --- Plugged in, no OS printer ---------------------------------------------

  Widget _devicesGroup(BuildContext context) => FutureBuilder<List<PrinterDevice>>(
    future: _devices,
    builder: (context, snap) {
      final devices = snap.data ?? const [];
      if (devices.isEmpty) return const SizedBox.shrink();
      return SettingsGroup(
        title: 'Connected, not set up in $_os',
        children: [
          for (final d in devices)
            ListTile(
              leading: const IconBadge(Icons.usb_rounded, size: 38, color: warningColor),
              title: Text(d.name),
              subtitle: Text('${d.port} · no $_os printer yet, so programs cannot print to it'),
              trailing: FilledButton.tonal(
                onPressed: _busy ? null : () => _setUpDevice(context, d),
                child: const Text('Set up'),
              ),
            ),
        ],
      );
    },
  );

  Future<void> _setUpDevice(BuildContext context, PrinterDevice d) async {
    final drivers = await _driverNames();
    if (!context.mounted) return;
    final picked = await showDialog<({String name, String driver})>(
      context: context,
      builder: (_) => _NameDriverDialog(
        title: 'Set up ${d.name}',
        message:
            'Adds a $_os printer on ${d.port}. "${OsPrinterSetup.genericDriver}" works for receipt and label printers '
            'printed from this app; choose the maker\'s driver if you installed one, so other programs print well too.',
        name: d.name,
        drivers: drivers,
        driver: OsPrinterSetup.genericDriver,
      ),
    );
    if (picked == null) return;
    final r = await _run(() => OsPrinterSetup.createWindowsPrinter(name: picked.name, port: d.port, driver: picked.driver));
    if (r?.ok != true || !context.mounted) return;
    _addToApp(context, InstalledPrinter(name: picked.name, device: d.port, driver: picked.driver));
  }

  /// Installed drivers to choose from, with the generic one first.
  Future<List<String>> _driverNames() async {
    try {
      final all = await OsDriverSetup.list();
      return {
        OsPrinterSetup.genericDriver,
        for (final d in all)
          if (!d.name.contains('Print To PDF') && !d.name.contains('XPS') && !d.name.contains('Fax')) d.name,
      }.toList();
    } on Exception {
      return const [OsPrinterSetup.genericDriver];
    }
  }

  // --- Installed ---------------------------------------------------------------

  Widget _installedGroup(BuildContext context, List<Printer> appPrinters) => FutureBuilder<List<InstalledPrinter>>(
    future: _installed,
    builder: (context, snap) {
      final theme = Theme.of(context);
      final List<Widget> rows;
      if (snap.connectionState != ConnectionState.done) {
        rows = [
          const ListTile(
            leading: SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2)),
            title: Text('Reading printers…'),
          ),
        ];
      } else if (snap.hasError) {
        rows = [
          ListTile(
            leading: Icon(Icons.error_outline, color: theme.colorScheme.error),
            title: Text('${snap.error}'),
          ),
        ];
      } else if (snap.data!.isEmpty) {
        rows = [ListTile(leading: const IconBadge(Icons.print_disabled_outlined, size: 38), title: Text('No printers in $_os'))];
      } else {
        rows = [for (final p in snap.data!) _tile(context, p, _linked(p, appPrinters))];
      }
      return SettingsGroup(
        title: 'Printers in $_os',
        trailing: IconButton(
          tooltip: 'Refresh',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.refresh_rounded, size: 20),
          onPressed: _busy ? null : _reload,
        ),
        children: rows,
      );
    },
  );

  /// App printers that print through [p], or that [p] prints into (its
  /// port goes to the app, see [OsPrinterSetup.routeThroughApp]).
  static List<Printer> _linked(InstalledPrinter p, List<Printer> appPrinters) => [
    for (final a in appPrinters)
      if (OsPrinterSync.isOsPrinter(a) && (a.address == p.name || _isRoutedTo(p, a))) a,
  ];

  /// [p]'s pages go to this app ("UP_USB001"), which prints them for [a].
  static bool _isRoutedTo(InstalledPrinter p, Printer a) =>
      _routedUsb(p) != null && (a.address == p.name || a.address.toUpperCase() == _routedUsb(p));

  /// "USB001" when [p]'s port is "UP_USB001".
  static String? _routedUsb(InstalledPrinter p) =>
      RegExp(r'^UP_(USBd{3})$', caseSensitive: false).firstMatch(p.device ?? '')?.group(1)?.toUpperCase();

  /// Not a real printer: PDF / XPS writers, fax, "send to" printers.
  static bool _isVirtual(InstalledPrinter p) {
    final port = (p.device ?? '').toUpperCase();
    return port.startsWith('PORTPROMPT') || port.startsWith('NUL') || port.startsWith('SHRFAX') || port == 'FILE:';
  }

  Widget _tile(BuildContext context, InstalledPrinter p, List<Printer> linked) {
    final theme = Theme.of(context);
    final routedTo = linked.where((a) => _isRoutedTo(p, a)).firstOrNull;
    final routeError = routedTo == null ? null : AppScope.of(context).systemPrinter.routeErrors[routedTo.id];
    final tags = [
      if (p.isDefault) 'Default',
      if (linked.isNotEmpty) 'In app${linked.length == 1 && linked.first.name != p.name ? ' as "${linked.first.name}"' : ''}',
      if (p.isUniversalPrint) 'Universal Print',
      ?p.status,
    ];
    final details = [
      if (tags.isNotEmpty) tags.join(' · '),
      [p.driver, p.device].whereType<String>().where((s) => s.isNotEmpty).join(' · '),
      if (routedTo != null) 'Prints from every program (Chrome, Word, PDF…) through this app on ${routedTo.address}',
      ?routeError,
      // Text Only passes plain text: label printers ignore it, pictures are lost.
      if (p.driver == OsPrinterSetup.genericDriver)
        linked.isNotEmpty
            ? 'Text-only driver: Chrome / Word pages do not print. Tap "Fix print dialog".'
            : 'Text only: Chrome / Word printing needs the maker\'s driver, or add it to the app',
    ].where((s) => s.isNotEmpty).toList();
    final canAdd = !p.isUniversalPrint && !_isVirtual(p) && linked.isEmpty;
    // A label / receipt printer on the text-only driver and a USB port, used by the app.
    final canFix = Platform.isWindows &&
        p.driver == OsPrinterSetup.genericDriver &&
        linked.isNotEmpty &&
        WindowsPrinting.usbPortPattern.hasMatch(p.device ?? '');
    return ListTile(
      leading: IconBadge(
        linked.isNotEmpty ? Icons.print_rounded : Icons.print_outlined,
        size: 38,
        color: !p.enabled ? theme.colorScheme.outline : (linked.isNotEmpty ? successColor : null),
      ),
      title: Text(p.name),
      subtitle: details.isEmpty ? null : Text(details.join('\n')),
      isThreeLine: details.length > 1,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (canAdd)
            TextButton.icon(
              onPressed: _busy ? null : () => _addToApp(context, p),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add to app'),
            ),
          if (canFix)
            FilledButton.tonalIcon(
              onPressed: _busy ? null : () => _fixDialog(context, p, linked.first),
              icon: const Icon(Icons.build_circle_outlined, size: 18),
              label: const Text('Fix print dialog'),
            ),
          PopupMenuButton<String>(
            enabled: !_busy,
            onSelected: (a) => routedTo != null && a == 'undo'
                ? _undoRoute(context, p, routedTo)
                : _onAction(context, p, linked, a),
            itemBuilder: (_) => [
              if (linked.isNotEmpty) _item('open', Icons.edit_outlined, 'Edit in app'),
              if (routedTo != null) _item('undo', Icons.undo_rounded, 'Print directly again (text only)'),
              if (!_isVirtual(p) && OsPrinterConfig.isSupported && routedTo == null) _item('paper', Icons.straighten_rounded, 'Paper size…'),
              if (OsPrinterConfig.isSupported) _item('defaults', Icons.tune_rounded, 'Printer defaults…'),
              if (OsPrinterSetup.canRename) _item('rename', Icons.drive_file_rename_outline, 'Rename…'),
              if (Platform.isWindows && !p.isUniversalPrint && routedTo == null)
                _item('driver', Icons.memory_rounded, 'Change driver…'),
              if (!p.isDefault) _item('default', Icons.star_outline, 'Set as default'),
              _item('remove', Icons.delete_outline, 'Remove from $_os'),
            ],
          ),
        ],
      ),
    );
  }

  /// The text-only driver drops pictures and sends text a label printer
  /// ignores. [p] keeps its name; its driver becomes the PWG Raster Class
  /// Driver and its port sends every page to this app, which prints it on
  /// the USB port directly.
  Future<void> _fixDialog(BuildContext context, InstalledPrinter p, Printer app) async {
    final services = AppScope.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.build_circle_outlined),
        title: Text('Print to "${p.name}" from every program'),
        content: SizedBox(
          width: 460,
          child: Text(
            '"${p.driver}" only sends plain text, which a label printer ignores — so Chrome, Word or PDF printing '
            'does nothing.\n\n'
            '• "${p.name}" keeps its name. Its driver becomes "${OsPrinterSetup.pwgDriver}" (built into $_os) '
            'and every page goes to this app, which prints it on ${p.device}.\n'
            '• Print on A4 (the default) or Letter: every page is cropped to what is printed and fitted onto the '
            'label size set in the app.\n\n'
            'Jobs wait in the Windows queue while this app is closed and print when it runs again.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Set up')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    // The app printer keeps its address: the app sees the new port and
    // writes to the USB device itself.
    final r = await _run(() => OsPrinterSetup.routeThroughApp(p.name));
    if (r?.ok == true) await services.systemPrinter.refreshRoutes();
  }

  Future<void> _undoRoute(BuildContext context, InstalledPrinter p, Printer app) async {
    final sys = AppScope.of(context).systemPrinter;
    final usb = _routedUsb(p);
    if (usb == null) return;
    final r = await _run(() => OsPrinterSetup.unrouteFromApp(name: p.name, usbPort: usb));
    if (r?.ok == true) await sys.refreshRoutes();
  }

  static PopupMenuItem<String> _item(String value, IconData icon, String label) => PopupMenuItem(
    value: value,
    child: Row(children: [Icon(icon, size: 20), const SizedBox(width: 12), Text(label)]),
  );

  Future<void> _onAction(BuildContext context, InstalledPrinter p, List<Printer> linked, String action) async {
    switch (action) {
      case 'open':
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PrinterFormScreen(printer: linked.first)));
      case 'paper':
        await _paper(context, p, linked);
      case 'defaults':
        await showDialog<void>(context: context, builder: (_) => _OsDefaultsDialog(printer: p.name));
      case 'rename':
        await _rename(context, p, linked);
      case 'driver':
        await _changeDriver(context, p);
      case 'default':
        await _run(() => OsPrinterSetup.setDefault(p.name));
      case 'remove':
        await _remove(context, p, linked);
    }
  }

  /// Opens the add form filled from [p]: same name, printing through it.
  void _addToApp(BuildContext context, InstalledPrinter p) {
    final text = '${p.name} ${p.driver ?? ''}'.toLowerCase();
    final zpl = text.contains('zebra') || text.contains('zpl') || text.contains('zdesigner');
    final label = zpl || RegExp(r'label|tspl|tsc|9x00|xp-3|xp-4|gprinter|barcode').hasMatch(text);
    final draft = Printer(
      id: '',
      name: p.name,
      connectionType: Platform.isWindows ? ConnectionType.usb : ConnectionType.network,
      // Linux / macOS: the CUPS queue over IPP (PDF documents).
      address: Platform.isWindows ? p.name : 'ipp://localhost:631/printers/${p.name}',
      port: Platform.isWindows ? null : 631,
      protocol: !Platform.isWindows
          ? PrinterProtocol.ipp
          : zpl
          ? PrinterProtocol.zpl
          : label
          ? PrinterProtocol.tspl
          : PrinterProtocol.escpos,
      paperWidth: !Platform.isWindows ? 210 : (label ? 50 : (text.contains('58') ? 58 : 80)),
      labelHeight: label ? 30 : null,
      createdAt: DateTime.now(),
    );
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PrinterFormScreen(draft: draft)));
  }

  /// Makes a size the OS printer's default paper (added to Windows first
  /// when it does not have it). A printer used in the app takes its paper
  /// sizes from the app's printer form instead.
  Future<void> _paper(BuildContext context, InstalledPrinter p, List<Printer> linked) async {
    final a = linked.firstOrNull;
    if (a != null) {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PrinterFormScreen(printer: a)));
      showMessage(context, 'Set the paper sizes here: they are saved to ${ClientOs.current.label} too');
      return;
    }
    final size = await pickPaperSize(context, title: 'Default paper of "${p.name}"');
    if (size == null) return;
    await _run(() => OsPrinterConfig.setPaper(p.name, size));
  }

  // --- Paper sizes known to Windows ----------------------------------------------

  Widget _formsGroup(BuildContext context) => FutureBuilder<List<OsForm>>(
    future: _forms,
    builder: (context, snap) {
      final theme = Theme.of(context);
      final forms = snap.data ?? const <OsForm>[];
      final added = forms.where((f) => f.canDelete).toList();
      final builtin = forms.where((f) => f.kind == OsFormKind.builtin).length;
      return SettingsGroup(
        title: 'Paper sizes in $_os',
        trailing: TextButton.icon(
          onPressed: _busy ? null : () => _addForm(context, forms),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Add'),
        ),
        children: [
          ListTile(
            leading: const IconBadge(Icons.straighten_rounded, size: 38),
            title: const Text('Shared by every printer'),
            subtitle: Text(
              snap.connectionState != ConnectionState.done
                  ? 'Reading…'
                  : snap.hasError
                  ? '${snap.error}'
                  : '$builtin built in (A4, A5, Letter, Legal…). Sizes added here appear in the print dialog of '
                        'printers whose driver accepts custom sizes.',
            ),
          ),
          for (final f in added)
            ListTile(
              leading: Icon(f.isOurs ? Icons.label_outline : Icons.description_outlined, color: theme.colorScheme.primary),
              title: Text(f.name),
              subtitle: Text(f.size),
              trailing: IconButton(
                tooltip: 'Remove from $_os',
                icon: Icon(Icons.delete_outline_rounded, color: theme.colorScheme.error),
                onPressed: _busy ? null : () => _deleteForm(context, f),
              ),
            ),
        ],
      );
    },
  );

  Future<void> _addForm(BuildContext context, List<OsForm> forms) async {
    final size = await pickPaperSize(
      context,
      title: 'Add a paper size to $_os',
      exclude: [
        for (final s in [...PaperSize.sheets, ...PaperSize.labels, ...PaperSize.rolls])
          if (forms.any((f) => f.name == s.formName)) s,
      ],
    );
    if (size == null) return;
    await _run(() => OsPrinterConfig.addForms([size]));
  }

  Future<void> _deleteForm(BuildContext context, OsForm f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove "${f.name}"?'),
        content: Text(
          'The paper size ${f.size} is removed from $_os. Printers that use it as their default go back to '
          'another size. You can add it again any time.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok == true) await _run(() => OsPrinterConfig.deleteForm(f.name));
  }

  Future<void> _rename(BuildContext context, InstalledPrinter p, List<Printer> linked) async {
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final c = TextEditingController(text: p.name);
        return AlertDialog(
          title: Text('Rename "${p.name}"'),
          content: TextField(
            controller: c,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Printer name', border: OutlineInputBorder()),
            onSubmitted: (v) => Navigator.pop(ctx, v),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Rename')),
          ],
        );
      },
    );
    if (name == null || name.trim().isEmpty || name.trim() == p.name || !context.mounted) return;
    final store = AppScope.of(context).printers;
    final r = await _run(() => OsPrinterSetup.rename(p, name));
    if (r?.ok != true) return;
    // App printers reach it by name.
    for (final a in linked) {
      await store.save(a.copyWith(address: name.trim(), name: a.name == p.name ? name.trim() : null));
    }
  }

  Future<void> _changeDriver(BuildContext context, InstalledPrinter p) async {
    final drivers = await _driverNames();
    if (!context.mounted) return;
    final picked = await showDialog<({String name, String driver})>(
      context: context,
      builder: (_) => _NameDriverDialog(
        title: 'Driver of "${p.name}"',
        message: 'Programs print through this driver. The printer keeps its name and port.',
        drivers: {...drivers, ?p.driver}.toList(),
        driver: p.driver ?? OsPrinterSetup.genericDriver,
      ),
    );
    if (picked == null || picked.driver == p.driver) return;
    await _run(() => OsPrinterSetup.changeDriver(p, picked.driver));
  }

  Future<void> _remove(BuildContext context, InstalledPrinter p, List<Printer> linked) async {
    final deviceIds = await OsPrinterSetup.windowsDeviceIds(p);
    if (!context.mounted) return;
    final choice = await showDialog<({bool device, bool driver})>(
      context: context,
      builder: (_) => _RemoveDialog(printer: p, linked: linked, hasDevice: deviceIds.isNotEmpty),
    );
    if (choice == null) return;
    await _run(
      () => OsPrinterSetup.removeInstalled(
        p,
        deviceIds: choice.device ? deviceIds : const [],
        removeDriver: choice.driver,
      ),
    );
  }
}

/// Name (optional) and driver of a Windows printer.
class _NameDriverDialog extends StatefulWidget {
  const _NameDriverDialog({required this.title, required this.message, required this.drivers, required this.driver, this.name});

  final String title;
  final String message;
  final List<String> drivers;
  final String driver;

  /// Null: no name field.
  final String? name;

  @override
  State<_NameDriverDialog> createState() => _NameDriverDialogState();
}

class _NameDriverDialogState extends State<_NameDriverDialog> {
  late final _name = TextEditingController(text: widget.name);
  late String _driver = widget.drivers.contains(widget.driver) ? widget.driver : widget.drivers.first;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.message, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 16),
          if (widget.name != null) ...[
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Printer name', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 16),
          ],
          DropdownButtonFormField<String>(
            initialValue: _driver,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Driver', border: OutlineInputBorder()),
            items: [
              for (final d in widget.drivers) DropdownMenuItem(value: d, child: Text(d, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => setState(() => _driver = v ?? _driver),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(
        onPressed: () {
          final name = _name.text.trim();
          if (widget.name != null && name.isEmpty) return;
          Navigator.pop(context, (name: name, driver: _driver));
        },
        child: const Text('Save'),
      ),
    ],
  );
}

/// The OS printer's default settings, as its driver offers them.
class _OsDefaultsDialog extends StatefulWidget {
  const _OsDefaultsDialog({required this.printer});

  final String printer;

  @override
  State<_OsDefaultsDialog> createState() => _OsDefaultsDialogState();
}

class _OsDefaultsDialogState extends State<_OsDefaultsDialog> {
  late final Future<List<OsPrinterSetting>> _settings = OsPrinterConfig.read(widget.printer);
  final _changes = <String, String>{};
  bool _saving = false;

  Future<void> _save() async {
    setState(() => _saving = true);
    final r = await OsPrinterConfig.apply(widget.printer, Map.of(_changes));
    if (!mounted) return;
    setState(() => _saving = false);
    showMessage(context, r.message, error: !r.ok);
    if (r.ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Defaults of "${widget.printer}"'),
    content: SizedBox(
      width: 460,
      child: FutureBuilder<List<OsPrinterSetting>>(
        future: _settings,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const SizedBox(height: 80, child: Center(child: CircularProgressIndicator()));
          }
          if (snap.hasError) return Text('${snap.error}');
          final settings = snap.data!;
          if (settings.isEmpty) return const Text('The driver offers no settings to change.');
          return SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final s in settings)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: DropdownButtonFormField<String>(
                      initialValue: _changes[s.id] ?? (s.options.any((o) => o.id == s.current) ? s.current : null),
                      isExpanded: true,
                      decoration: InputDecoration(labelText: s.name, border: const OutlineInputBorder()),
                      items: [
                        for (final o in s.options)
                          DropdownMenuItem(value: o.id, child: Text(o.label, overflow: TextOverflow.ellipsis)),
                      ],
                      onChanged: (v) => setState(() {
                        if (v == null || v == s.current) {
                          _changes.remove(s.id);
                        } else {
                          _changes[s.id] = v;
                        }
                      }),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      FilledButton(onPressed: _saving || _changes.isEmpty ? null : _save, child: const Text('Save to system')),
    ],
  );
}

class _RemoveDialog extends StatefulWidget {
  const _RemoveDialog({required this.printer, required this.linked, required this.hasDevice});

  final InstalledPrinter printer;
  final List<Printer> linked;
  final bool hasDevice;

  @override
  State<_RemoveDialog> createState() => _RemoveDialogState();
}

class _RemoveDialogState extends State<_RemoveDialog> {
  bool _device = false;
  bool _driver = false;

  @override
  Widget build(BuildContext context) {
    final os = ClientOs.current.label;
    final p = widget.printer;
    return AlertDialog(
      title: Text('Remove "${p.name}"?'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('The printer is removed from $os for every program and user. Pending jobs are cancelled.'),
            if (widget.linked.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'Used in this app by ${widget.linked.map((a) => '"${a.name}"').join(', ')}: it cannot print until you '
                'set the printer up again or edit it.',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (Platform.isWindows) ...[
              const SizedBox(height: 8),
              if (widget.hasDevice)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _device,
                  onChanged: (v) => setState(() => _device = v ?? false),
                  title: const Text('Also remove the device'),
                  subtitle: const Text('Windows forgets the USB printer until it is plugged in again'),
                ),
              if (p.driver != null && p.driver!.isNotEmpty)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _driver,
                  onChanged: (v) => setState(() => _driver = v ?? false),
                  title: const Text('Also remove its driver'),
                  subtitle: Text('${p.driver} — only when no other printer uses it'),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
          onPressed: () => Navigator.pop(context, (device: _device, driver: _driver)),
          child: const Text('Remove'),
        ),
      ],
    );
  }
}
