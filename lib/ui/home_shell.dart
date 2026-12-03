import 'package:flutter/material.dart';

import '../app_services.dart';
import '../services/android_host.dart';
import '../services/local_api_server.dart';
import 'api_screen.dart';
import 'dashboard_screen.dart';
import 'jobs_screen.dart';
import 'menu_screen.dart';
import 'printer_form_screen.dart';
import 'printers_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  var _index = 0;

  /// One navigator per tab, so pages opened from a tab stay inside the
  /// content area and the sidebar / bottom bar is always visible.
  final _navigators = List.generate(5, (_) => GlobalKey<NavigatorState>());
  LocalApiServer? _api;
  AndroidHost? _host;
  final _shownPairings = <String>{};
  bool _openingForm = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _api ??= AppScope.of(context).apiServer..addListener(_onApiChanged);
    if (_host == null) {
      _host = AppScope.of(context).host..addListener(_onHostChanged);
      // The request can arrive before the UI exists (cold start from the
      // system print dialog), so check what is already waiting.
      _onHostChanged();
    }
  }

  @override
  void dispose() {
    _api?.removeListener(_onApiChanged);
    _host?.removeListener(_onHostChanged);
    super.dispose();
  }

  /// Android sent us somewhere — today only "Add printer" from the system
  /// print dialog, which has no way to create a printer itself.
  void _onHostChanged() {
    if (_host!.takeOpenScreen() != 'add_printer' || _openingForm) return;
    _openingForm = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        _openingForm = false;
        return;
      }
      setState(() => _index = 1);
      await _navigators[1].currentState!.push(MaterialPageRoute<void>(builder: (_) => const PrinterFormScreen()));
      _openingForm = false;
    });
  }

  /// A software asked to pair: let the user approve it.
  void _onApiChanged() {
    for (final p in _api!.pendingPairings) {
      if (_shownPairings.add(p.id)) _showPairingDialog(p);
    }
  }

  Future<void> _showPairingDialog(PairingRequest p) async {
    final approve = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.link),
        title: const Text('Connect software?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(p.clientName, style: Theme.of(ctx).textTheme.titleLarge, textAlign: TextAlign.center),
            Text(p.clientId, style: Theme.of(ctx).textTheme.bodySmall),
            const SizedBox(height: 16),
            const Text('Check that the software shows the same code:'),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              decoration: BoxDecoration(
                color: Theme.of(ctx).colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                p.code,
                style: Theme.of(ctx).textTheme.displaySmall?.copyWith(
                  letterSpacing: 6,
                  fontWeight: FontWeight.bold,
                  color: Theme.of(ctx).colorScheme.onPrimaryContainer,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Reject')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Allow')),
        ],
      ),
    );
    if (approve == true) {
      await _api!.approvePairing(p.id);
      if (mounted) setState(() => _index = 3);
    } else {
      _api!.rejectPairing(p.id);
    }
  }

  static const _destinations = [
    (Icons.space_dashboard_outlined, Icons.space_dashboard, 'Dashboard'),
    (Icons.print_outlined, Icons.print, 'Printers'),
    (Icons.receipt_long_outlined, Icons.receipt_long, 'Jobs'),
    (Icons.hub_outlined, Icons.hub, 'Connect'),
    (Icons.grid_view_outlined, Icons.grid_view_rounded, 'Menu'),
  ];

  /// Navigation destinations have no cursor setting; a region inside their
  /// ink well (sized like the selection pill) shows the hand.
  static Widget _pointer(Widget child) => MouseRegion(
    cursor: SystemMouseCursors.click,
    child: child is Icon ? SizedBox(width: 56, height: 32, child: child) : child,
  );

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      DashboardScreen(onOpenTab: (i) => setState(() => _index = i)),
      const PrintersScreen(),
      const JobsScreen(),
      const ApiScreen(),
      const MenuScreen(),
    ];
    final tabCanPop = _navigators[_index].currentState?.canPop() ?? false;
    // Back pops the current tab's pages before leaving the app.
    final body = NotificationListener<NavigationNotification>(
      onNotification: (_) {
        // A tab pushed or popped a page: refresh whether back stays in the app.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() {});
        });
        return true;
      },
      child: PopScope(
        canPop: !tabCanPop,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _navigators[_index].currentState?.maybePop();
        },
        child: IndexedStack(
          index: _index,
          children: [
            for (final (i, page) in pages.indexed)
              HeroControllerScope.none(
                child: Navigator(
                  key: _navigators[i],
                  onGenerateRoute: (settings) => MaterialPageRoute<void>(settings: settings, builder: (_) => page),
                ),
              ),
          ],
        ),
      ),
    );
    void select(int i) {
      // Tapping the open tab again goes back to its first page.
      if (i == _index) _navigators[i].currentState?.popUntil((r) => r.isFirst);
      setState(() => _index = i);
    }

    if (MediaQuery.sizeOf(context).width >= 840) {
      final scheme = Theme.of(context).colorScheme;
      return Scaffold(
        body: Row(
          children: [
            _Sidebar(selectedIndex: _index, onSelect: select, destinations: _destinations),
            VerticalDivider(width: 1, color: scheme.outlineVariant.withValues(alpha: 0.5)),
            Expanded(child: body),
          ],
        ),
      );
    }

    return Scaffold(
      body: body,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: select,
        destinations: [
          for (final (icon, selected, label) in _destinations)
            NavigationDestination(icon: _pointer(Icon(icon)), selectedIcon: _pointer(Icon(selected)), label: label),
        ],
      ),
    );
  }
}

/// Desktop sidebar: brand at the top, then full-width icon + label rows.
class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.selectedIndex, required this.onSelect, required this.destinations});

  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final List<(IconData, IconData, String)> destinations;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      width: 300,
      color: scheme.surfaceContainerLow,
      child: SafeArea(
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              child: Row(
                children: [
                  Image.asset('assets/logo.png', height: 40, filterQuality: FilterQuality.medium),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Universal Printer',
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          'Direct printing engine',
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            for (final (i, (icon, selectedIcon, label)) in destinations.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                child: _SidebarItem(
                  key: ValueKey('nav-$label'),
                  icon: i == selectedIndex ? selectedIcon : icon,
                  label: label,
                  selected: i == selectedIndex,
                  onTap: () => onSelect(i),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({super.key, required this.icon, required this.label, required this.selected, required this.onTap});

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fg = selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant;
    return Material(
      color: selected ? scheme.primaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        mouseCursor: SystemMouseCursors.click,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Icon(icon, color: fg, size: 22),
              const SizedBox(width: 14),
              Text(
                label,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: selected ? scheme.onPrimaryContainer : scheme.onSurface,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
