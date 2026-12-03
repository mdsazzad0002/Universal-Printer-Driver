import 'package:flutter/material.dart';

import '../app_services.dart';
import '../data/models/printer.dart';
import '../services/os_printer_setup.dart';
import 'os_printers_screen.dart';
import 'print_preview.dart';
import 'printer_form_screen.dart';
import 'theme.dart';
import 'widgets.dart';

class PrintersScreen extends StatelessWidget {
  const PrintersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final fab = FloatingActionButton.extended(
      onPressed: () => _openForm(context),
      icon: const Icon(Icons.add),
      label: const Text('Add printer'),
    );
    // Android has no API for its printers: no system tab there.
    if (!OsPrinterSetup.canManageInstalled) {
      return Scaffold(appBar: AppBar(title: const Text('Printers')), floatingActionButton: fab, body: _appList(context));
    }
    return DefaultTabController(
      length: 2,
      child: Builder(
        builder: (context) {
          final tabs = DefaultTabController.of(context);
          return Scaffold(
            appBar: AppBar(
              title: const Text('Printers'),
              bottom: TabBar(
                tabs: [
                  const Tab(icon: Icon(Icons.print_outlined), text: 'In this app'),
                  Tab(icon: const Icon(Icons.computer_rounded), text: 'System printers (${ClientOs.current.label})'),
                ],
              ),
            ),
            floatingActionButton: ListenableBuilder(
              listenable: tabs,
              builder: (_, _) => tabs.index == 0 ? fab : const SizedBox.shrink(),
            ),
            body: TabBarView(children: [_appList(context), const OsPrintersView()]),
          );
        },
      ),
    );
  }

  Widget _appList(BuildContext context) => _AppPrintersView(
    onOpen: (p) => _openForm(context, p),
    onAdd: () => _openForm(context),
    onAction: (p, action) => _onAction(context, p, action),
  );

  void _openForm(BuildContext context, [Printer? printer]) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PrinterFormScreen(printer: printer)));
  }

  Future<void> _onAction(BuildContext context, Printer p, String action) async {
    final store = AppScope.of(context).printers;
    switch (action) {
      case 'test':
        await runTestPrint(context, p);
      case 'preview':
        Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => PrintPreviewScreen(
            payload: AppScope.of(context).printService.testPayload(p),
            payloadFor: AppScope.of(context).printService.testPayload,
            printer: p,
            printLabel: 'Test print',
            onPrint: (ctx, printer) => runTestPrint(ctx, printer ?? p),
          ),
        ));
      case 'drawer':
        await runOpenCashDrawer(context, p);
      case 'default':
        await store.setDefault(p.id);
      case 'edit':
        _openForm(context, p);
      case 'delete':
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('Delete ${p.name}?'),
            icon: const Icon(Icons.delete_outline),
            content: const Text('Apps using this printer ID will get an error until you point them to another printer.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
            ],
          ),
        );
        if (ok == true) await store.delete(p.id);
    }
  }
}

/// The app's printers as a full-width, responsive grid with search and
/// connection filters.
class _AppPrintersView extends StatefulWidget {
  const _AppPrintersView({required this.onOpen, required this.onAdd, required this.onAction});

  final ValueChanged<Printer> onOpen;
  final VoidCallback onAdd;
  final void Function(Printer printer, String action) onAction;

  @override
  State<_AppPrintersView> createState() => _AppPrintersViewState();
}

class _AppPrintersViewState extends State<_AppPrintersView> {
  ConnectionType? _filter;
  String _query = '';

  static const _gap = 16.0;
  static const _minCardWidth = 340.0;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).printers;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final all = store.printers;
        if (all.isEmpty) {
          return EmptyState(
            icon: Icons.print_outlined,
            title: 'No printers yet',
            message: 'Connect a Bluetooth, Wi-Fi/LAN or USB printer to start printing.',
            action: FilledButton.icon(onPressed: widget.onAdd, icon: const Icon(Icons.add), label: const Text('Add printer')),
          );
        }
        final defaultId = store.defaultPrinter?.id;
        final q = _query.trim().toLowerCase();
        final shown = [
          for (final p in all)
            if ((_filter == null || p.connectionType == _filter) &&
                (q.isEmpty || p.name.toLowerCase().contains(q) || p.target.toLowerCase().contains(q)))
              p,
        ];
        return LayoutBuilder(builder: (context, constraints) {
          final side = constraints.maxWidth >= 720 ? 24.0 : 16.0;
          final inner = constraints.maxWidth - side * 2;
          final columns = ((inner + _gap) / (_minCardWidth + _gap)).floor().clamp(1, 6);
          final cardWidth = (inner - _gap * (columns - 1)) / columns;
          return ListView(
            padding: EdgeInsets.fromLTRB(side, 12, side, 96),
            children: [
              _toolbar(context, all, wide: constraints.maxWidth >= 720),
              const SizedBox(height: 16),
              if (shown.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 48),
                  child: Center(
                    child: Text('No printer matches', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  ),
                )
              else
                Wrap(
                  spacing: _gap,
                  runSpacing: _gap,
                  children: [
                    for (final p in shown)
                      SizedBox(
                        width: cardWidth,
                        child: _PrinterCard(
                          printer: p,
                          isDefault: p.id == defaultId,
                          onOpen: () => widget.onOpen(p),
                          onAction: (action) => widget.onAction(p, action),
                        ),
                      ),
                  ],
                ),
            ],
          );
        });
      },
    );
  }

  Widget _toolbar(BuildContext context, List<Printer> all, {required bool wide}) {
    int count(ConnectionType t) => all.where((p) => p.connectionType == t).length;
    final chips = Wrap(spacing: 8, runSpacing: 8, children: [
      _filterChip('All', all.length, null),
      for (final t in ConnectionType.values)
        if (count(t) > 0) _filterChip(t.label, count(t), t),
    ]);
    final search = SizedBox(
      width: wide ? 300 : double.infinity,
      child: TextField(
        onChanged: (v) => setState(() => _query = v),
        decoration: const InputDecoration(
          isDense: true,
          prefixIcon: Icon(Icons.search_rounded),
          hintText: 'Search printers',
        ),
      ),
    );
    if (!wide) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [search, const SizedBox(height: 12), chips]);
    return Row(children: [Expanded(child: chips), const SizedBox(width: 16), search]);
  }

  Widget _filterChip(String label, int n, ConnectionType? type) => ChoiceChip(
    label: Text('$label  $n'),
    avatar: type == null ? null : Icon(connectionIcon(type), size: 16),
    showCheckmark: false,
    selected: _filter == type,
    onSelected: (_) => setState(() => _filter = type),
  );
}

class _PrinterCard extends StatelessWidget {
  const _PrinterCard({required this.printer, required this.isDefault, required this.onOpen, required this.onAction});

  final Printer printer;
  final bool isDefault;
  final VoidCallback onOpen;
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final p = printer;
    final hasDrawer = !p.isLabel && !p.isDocument;
    final (kind, kindIcon, kindColor) = p.isDocument
        ? ('A4 / Document', Icons.description_outlined, scheme.tertiary)
        : p.isLabel
        ? ('Label', Icons.label_outline_rounded, warningColor)
        : ('Receipt', Icons.receipt_long_outlined, scheme.primary);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: isDefault ? kindColor.withValues(alpha: 0.55) : scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: InkWell(
        mouseCursor: clickCursor,
        onTap: onOpen,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // Header: tinted band with the printer kind.
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 4, 14),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [kindColor.withValues(alpha: 0.14), kindColor.withValues(alpha: 0.03)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: Row(children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(color: kindColor, borderRadius: BorderRadius.circular(14)),
                child: Icon(kindIcon, color: Colors.white, size: 26),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Flexible(
                      child: Text(
                        p.name,
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (isDefault) ...[
                      const SizedBox(width: 6),
                      const Tooltip(message: 'Default printer', child: Icon(Icons.star_rounded, size: 20, color: warningColor)),
                    ],
                  ]),
                  const SizedBox(height: 2),
                  Text(kind, style: theme.textTheme.labelMedium?.copyWith(color: kindColor, fontWeight: FontWeight.w600)),
                ]),
              ),
              PopupMenuButton<String>(
                tooltip: 'More',
                onSelected: onAction,
                itemBuilder: (_) => [
                  if (!p.isDocument) _item('preview', Icons.preview_outlined, 'Preview test print'),
                  if (!isDefault) _item('default', Icons.star_outline, 'Set as default'),
                  _item('edit', Icons.edit_outlined, 'Edit'),
                  _item('delete', Icons.delete_outline, 'Delete'),
                ],
              ),
            ]),
          ),
          // Body: where it is and what it prints on.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(connectionIcon(p.connectionType), size: 16, color: scheme.onSurfaceVariant),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    p.target,
                    style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace', color: scheme.onSurfaceVariant),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ]),
              const SizedBox(height: 12),
              Wrap(spacing: 6, runSpacing: 6, children: [
                _Tag(p.connectionType.label, connectionIcon(p.connectionType)),
                _Tag(p.protocol.label, Icons.code_rounded),
                _Tag(p.paperLabel, Icons.straighten_rounded),
              ]),
            ]),
          ),
          // Actions.
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => onAction('test'),
                  icon: const Icon(Icons.print_rounded, size: 18),
                  label: const Text('Test print'),
                ),
              ),
              if (hasDrawer) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: () => onAction('drawer'),
                    icon: const Icon(Icons.point_of_sale_rounded, size: 18),
                    label: const Text('Cash drawer'),
                  ),
                ),
              ],
            ]),
          ),
        ]),
      ),
    );
  }

  static PopupMenuItem<String> _item(String value, IconData icon, String label) => PopupMenuItem(
    value: value,
    child: Row(children: [Icon(icon, size: 20), const SizedBox(width: 12), Text(label)]),
  );
}

class _Tag extends StatelessWidget {
  const _Tag(this.label, this.icon);

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(color: scheme.surfaceContainerHighest.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(8)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 13, color: scheme.onSurfaceVariant),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: scheme.onSurfaceVariant)),
      ]),
    );
  }
}
