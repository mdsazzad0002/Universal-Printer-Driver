import 'package:flutter/material.dart';

import '../app_services.dart';
import '../services/local_api_server.dart';
import 'widgets.dart';

/// App details: what it is, its version, who makes it, and open-source licenses.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    Uri web(String v) => Uri.parse(v.contains('://') ? v : 'https://$v');

    return Scaffold(
      appBar: AppBar(title: const Text('About')),
      body: ListenableBuilder(
        listenable: s.support,
        builder: (context, _) {
          final info = s.support.info;
          return PageListView(
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 28),
                  child: Column(children: [
                    Image.asset('assets/logo.png', height: 72, filterQuality: FilterQuality.medium),
                    const SizedBox(height: 12),
                    Text('Universal Printer', style: theme.textTheme.headlineSmall),
                    const SizedBox(height: 4),
                    Text('Direct printing engine', style: muted),
                    const SizedBox(height: 12),
                    Chip(label: Text('Version ${LocalApiServer.version}')),
                  ]),
                ),
              ),
              const SizedBox(height: 20),
              SettingsGroup(
                title: 'What it does',
                children: [
                  const ListTile(
                    leading: IconBadge(Icons.print_rounded, size: 38),
                    title: Text('Direct printing'),
                    subtitle: Text('Receipts, labels and documents straight to Bluetooth, USB and network printers'),
                  ),
                  const ListTile(
                    leading: IconBadge(Icons.hub_outlined, size: 38),
                    title: Text('Print API'),
                    subtitle: Text('POS and other software print through a local API on this device'),
                  ),
                  const ListTile(
                    leading: IconBadge(Icons.devices_outlined, size: 38),
                    title: Text('System printer'),
                    subtitle: Text('Any program can print here with the built-in printer driver'),
                  ),
                ],
              ),
              if (info != null && (info.name != null || info.about != null || info.website != null))
                SettingsGroup(
                  title: 'Developer',
                  children: [
                    if (info.name != null || info.about != null)
                      ListTile(
                        leading: const IconBadge(Icons.business_outlined, size: 38),
                        title: Text(info.name ?? 'About us'),
                        subtitle: info.about == null ? null : Text(info.about!),
                      ),
                    if (info.website != null)
                      ListTile(
                        leading: const IconBadge(Icons.language_rounded, size: 38),
                        title: const Text('Website'),
                        subtitle: Text(info.website!),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => openLink(context, web(info.website!)),
                      ),
                  ],
                ),
              SettingsGroup(
                title: 'Legal',
                children: [
                  ListTile(
                    leading: const IconBadge(Icons.description_outlined, size: 38),
                    title: const Text('Open-source licenses'),
                    subtitle: const Text('Libraries this app is built with'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => showLicensePage(
                      context: context,
                      applicationName: 'Universal Printer',
                      applicationVersion: LocalApiServer.version,
                      applicationIcon: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Image.asset('assets/logo.png', height: 48),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
