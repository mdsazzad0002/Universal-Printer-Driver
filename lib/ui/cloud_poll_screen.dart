import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_services.dart';
import '../services/cloud_poll_service.dart';
import 'client_routes_screen.dart';
import 'theme.dart';
import 'widgets.dart';

/// Website polling: the servers this app asks for print jobs.
class CloudPollScreen extends StatelessWidget {
  const CloudPollScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Website polling')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const CloudSourceScreen()),
        ),
        icon: const Icon(Icons.add),
        label: const Text('Add server'),
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([s.cloud, s.printers]),
        builder: (context, _) {
          final c = s.cloud;
          final theme = Theme.of(context);
          return PageListView(
            bottom: 96,
            children: [
              if (c.sources.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(bottom: 20),
                  child: EmptyState(
                    icon: Icons.cloud_sync_outlined,
                    title: 'No servers yet',
                    message: 'Add your website or server. The app asks it for print jobs every few seconds '
                        'and prints them on the printer the server names. Add as many servers as you need.',
                  ),
                )
              else
                SettingsGroup(
                  title: 'Servers',
                  children: [for (final src in c.sources) _sourceTile(context, src)],
                ),
              SettingsGroup(
                title: 'This device',
                children: [
                  ListTile(
                    leading: const IconBadge(Icons.badge_outlined, size: 38),
                    title: const Text('Device name'),
                    subtitle: Text('${c.deviceName} · sent to every server'),
                    trailing: const Icon(Icons.edit_outlined, size: 18),
                    onTap: () => _renameDevice(context, c),
                  ),
                  ListTile(
                    leading: const IconBadge(Icons.fingerprint_rounded, size: 38),
                    title: const Text('Device ID'),
                    subtitle: SelectableText(c.deviceId, style: const TextStyle(fontFamily: 'monospace')),
                    trailing: IconButton(
                      tooltip: 'Copy',
                      icon: const Icon(Icons.copy),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: c.deviceId));
                        showMessage(context, 'Device ID copied');
                      },
                    ),
                  ),
                  ListTile(
                    leading: const IconBadge(Icons.copy_all_outlined, size: 38),
                    title: const Text('Copy printers for the server'),
                    subtitle: Text('${s.printers.printers.length} printer(s) with id and name, as JSON'),
                    onTap: () {
                      final text = const JsonEncoder.withIndent('  ').convert({
                        'device_id': c.deviceId,
                        'device_name': c.deviceName,
                        'printers': [for (final p in s.printers.printers) p.toApiJson()],
                      });
                      Clipboard.setData(ClipboardData(text: text));
                      showMessage(context, 'Printer list copied');
                    },
                  ),
                ],
              ),
              Text(
                'Each server picks the printer per job by "printer_id", "printer_name" or "route". '
                'Jobs for printers this device does not have are skipped and reported back.',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _sourceTile(BuildContext context, PollSource src) {
    final scheme = Theme.of(context).colorScheme;
    final (color, status) = !src.enabled
        ? (scheme.outline, 'Off')
        : src.lastError != null
        ? (scheme.error, 'Error')
        : (successColor, 'On');
    return ListTile(
      leading: IconBadge(src.enabled ? Icons.cloud_sync_outlined : Icons.cloud_off_outlined, size: 38, color: color),
      title: Text(src.name),
      subtitle: Text(
        [
          Uri.tryParse(src.url)?.host ?? src.url,
          'every ${src.intervalSeconds} s',
          if (src.enabled && src.lastError != null) src.lastError!,
          if (src.printed > 0 || src.skipped > 0) 'printed ${src.printed} · skipped ${src.skipped}',
        ].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        StatusPill(label: status, color: color),
        const SizedBox(width: 4),
        Switch(value: src.enabled, onChanged: (v) => src.configure(enabled: v)),
      ]),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => CloudSourceScreen(sourceId: src.id)),
      ),
    );
  }

  Future<void> _renameDevice(BuildContext context, CloudPollService c) async {
    final controller = TextEditingController(text: c.deviceName);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Device name'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Branch 1 counter'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Save')),
        ],
      ),
    );
    controller.dispose();
    if (name != null) await c.setDeviceName(name);
  }
}

/// Adds a server ([sourceId] null) or edits one.
class CloudSourceScreen extends StatefulWidget {
  const CloudSourceScreen({super.key, this.sourceId});

  final String? sourceId;

  @override
  State<CloudSourceScreen> createState() => _CloudSourceScreenState();
}

class _CloudSourceScreenState extends State<CloudSourceScreen> {
  final _name = TextEditingController();
  final _url = TextEditingController();
  final _token = TextEditingController();
  final _interval = TextEditingController(text: '10');
  bool _showToken = false;
  bool _loaded = false;
  bool _saving = false;
  String? _urlError;
  String? _id;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    _id = widget.sourceId;
    final src = _source;
    if (src != null) {
      _name.text = src.name;
      _url.text = src.url;
      _token.text = src.token;
      _interval.text = '${src.intervalSeconds}';
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _token.dispose();
    _interval.dispose();
    super.dispose();
  }

  PollSource? get _source => _id == null ? null : AppScope.of(context).cloud.byId(_id!);

  bool _dirty(PollSource src) =>
      _url.text.trim() != src.url ||
      _token.text.trim() != src.token ||
      _name.text.trim() != src.name ||
      _interval.text.trim() != '${src.intervalSeconds}';

  /// Adds or updates the source; false when the form has an error.
  Future<bool> _save({bool quiet = false}) async {
    final cloud = AppScope.of(context).cloud;
    final error = CloudPollService.validateUrl(_url.text);
    setState(() => _urlError = error);
    if (error != null) return false;
    final interval = int.tryParse(_interval.text.trim()) ?? 10;
    setState(() => _saving = true);
    try {
      final src = _source;
      if (src == null) {
        final added = await cloud.add(name: _name.text, url: _url.text, token: _token.text, intervalSeconds: interval);
        _id = added.id;
      } else {
        await src.configure(name: _name.text, url: _url.text, token: _token.text, intervalSeconds: interval);
      }
    } on FormatException catch (e) {
      if (mounted) showMessage(context, e.message);
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    final saved = _source!;
    _name.text = saved.name;
    _interval.text = '${saved.intervalSeconds}';
    if (!quiet && mounted) showMessage(context, 'Saved');
    return true;
  }

  Future<void> _pollNow() async {
    final current = _source;
    if ((current == null || _dirty(current)) && !await _save(quiet: true)) return;
    final src = _source!;
    await src.pollNow();
    if (mounted) showMessage(context, src.lastError ?? 'Connected to the server');
  }

  Future<void> _delete(PollSource src) async {
    final cloud = AppScope.of(context).cloud;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${src.name}?'),
        content: const Text('The app stops polling this server. Its routes and unsent results are removed.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true) return;
    await cloud.remove(src);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([s.cloud, s.printers, s.clients]),
      builder: (context, _) {
        final src = _source;
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final insecure = _url.text.trim().startsWith('http://') && _token.text.trim().isNotEmpty;
        return Scaffold(
          appBar: AppBar(
            title: Text(src?.name ?? 'Add server'),
            actions: [
              if (src != null)
                IconButton(tooltip: 'Remove server', icon: const Icon(Icons.delete_outline), onPressed: () => _delete(src)),
            ],
          ),
          body: PageListView(
            children: [
              if (src != null) ...[_statusCard(context, src), const SizedBox(height: 20)],
              SettingsGroup(
                title: 'Server',
                children: [
                  if (src != null)
                    SwitchListTile(
                      secondary: const IconBadge(Icons.cloud_sync_outlined, size: 38),
                      title: const Text('Poll this server for print jobs'),
                      subtitle: Text('Every ${src.intervalSeconds} s, also in the background'),
                      value: src.enabled,
                      onChanged: (v) => src.configure(enabled: v),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      TextField(
                        controller: _name,
                        decoration: const InputDecoration(labelText: 'Name', hintText: 'My online shop'),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _url,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: 'Server URL',
                          hintText: 'https://example.com/api/print-jobs',
                          errorText: _urlError,
                          helperText: 'The app POSTs to this URL and prints the jobs in the answer',
                        ),
                        onChanged: (_) => setState(() => _urlError = null),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _token,
                        obscureText: !_showToken,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: 'Token (optional)',
                          helperText: 'Sent as "Authorization: Bearer <token>"',
                          suffixIcon: IconButton(
                            tooltip: _showToken ? 'Hide' : 'Show',
                            icon: Icon(_showToken ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                            onPressed: () => setState(() => _showToken = !_showToken),
                          ),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                      if (insecure)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            'The token is sent unencrypted over http://. Use https:// on the internet.',
                            style: theme.textTheme.bodySmall?.copyWith(color: warningColor),
                          ),
                        ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _interval,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: const InputDecoration(
                          labelText: 'Poll every (seconds)',
                          helperText: '${CloudPollService.minInterval}–${CloudPollService.maxInterval}',
                        ),
                      ),
                      const SizedBox(height: 16),
                      Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.end, children: [
                        OutlinedButton.icon(
                          onPressed: src?.polling == true || _saving ? null : _pollNow,
                          icon: src?.polling == true
                              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.sync_rounded),
                          label: const Text('Poll now'),
                        ),
                        FilledButton.icon(
                          onPressed: _saving ? null : () => _save(),
                          icon: Icon(src == null ? Icons.add : Icons.save_outlined),
                          label: Text(src == null ? 'Add & start' : 'Save'),
                        ),
                      ]),
                    ]),
                  ),
                ],
              ),
              if (src != null) ...[
                _printerGroup(context, src),
                _activityGroup(context, src, scheme),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _printerGroup(BuildContext context, PollSource src) {
    final s = AppScope.of(context);
    final routes = s.clients.routesFor(src.clientId);
    final unassigned = routes.where((r) => r.printerId == null).length;
    return SettingsGroup(
      title: 'Which printer prints',
      children: [
        const ListTile(
          leading: IconBadge(Icons.alt_route_rounded, size: 38),
          title: Text('The server picks the printer for each job'),
          subtitle: Text(
            'By "printer_id", "printer_name" or "route". A job whose printer is not on this '
            'device is skipped and reported back, so other devices can print it.',
          ),
        ),
        ListTile(
          leading: const IconBadge(Icons.route_outlined, size: 38),
          title: const Text('Routes & printers'),
          subtitle: Text(routes.isEmpty
              ? 'Routes this server uses appear here to assign a printer'
              : '${routes.length} route(s)${unassigned > 0 ? ', $unassigned without a printer' : ''}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => ClientRoutesScreen(clientId: src.clientId)),
          ),
        ),
        SwitchListTile(
          secondary: const IconBadge(Icons.print_outlined, size: 38),
          title: const Text('Use the default printer when none matches'),
          subtitle: Text(src.fallbackToDefault
              ? 'Unmatched jobs print on ${s.printers.defaultPrinter?.name ?? 'the default printer'}'
              : 'Off: unmatched jobs are skipped (best with several devices)'),
          value: src.fallbackToDefault,
          onChanged: (v) => src.configure(fallbackToDefault: v),
        ),
      ],
    );
  }

  Widget _activityGroup(BuildContext context, PollSource src, ColorScheme scheme) => SettingsGroup(
    title: 'Activity',
    trailing: src.log.isEmpty ? null : TextButton(onPressed: src.clearLog, child: const Text('Clear')),
    children: [
      if (src.log.isEmpty)
        const ListTile(
          leading: IconBadge(Icons.history_rounded, size: 38),
          title: Text('Nothing yet'),
          subtitle: Text('Jobs received from this server and errors show up here'),
        ),
      for (final e in src.log.take(30))
        ListTile(
          dense: true,
          leading: Icon(
            e.isError ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
            color: e.isError ? scheme.error : successColor,
            size: 20,
          ),
          title: Text(e.message),
          subtitle: Text(formatTime(e.time)),
        ),
    ],
  );

  Widget _statusCard(BuildContext context, PollSource src) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (icon, color, title) = !src.enabled
        ? (Icons.cloud_off_rounded, scheme.outline, 'Polling is off')
        : src.lastError != null
        ? (Icons.cloud_off_rounded, scheme.error, 'Cannot reach the server')
        : (Icons.cloud_done_rounded, successColor, 'Polling the server');
    final lines = [
      if (src.lastError != null) src.lastError!,
      if (src.lastSuccessAt != null) 'Last success ${formatTime(src.lastSuccessAt!)}',
      if (src.enabled && src.nextPollAt != null && !src.polling) 'Next poll ${formatTime(src.nextPollAt!)}',
      'Received ${src.received} · printed ${src.printed} · skipped ${src.skipped}'
          '${src.pendingResults > 0 ? ' · ${src.pendingResults} result(s) to report' : ''}',
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          IconBadge(icon, size: 48, color: color),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: theme.textTheme.titleMedium),
              const SizedBox(height: 2),
              for (final l in lines)
                Text(l, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ]),
          ),
          if (src.polling) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
      ),
    );
  }
}
