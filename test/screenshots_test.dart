// Renders the real app screens with demo data and saves them as PNG files for
// the README and the docs site. Skipped in normal test runs:
//
//   UP_SCREENSHOTS=1 flutter test test/screenshots_test.dart
//
// Output: docs/assets/screenshots/*.png
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:universal_print/app_services.dart';
import 'package:universal_print/data/database.dart';
import 'package:universal_print/data/models/print_job.dart';
import 'package:universal_print/data/models/printer.dart';
import 'package:universal_print/main.dart';
import 'package:universal_print/services/android_host.dart';
import 'package:universal_print/services/client_store.dart';
import 'package:universal_print/services/cloud_poll_service.dart';
import 'package:universal_print/services/desktop_background.dart';
import 'package:universal_print/services/local_api_server.dart';
import 'package:universal_print/services/os_printer_sync.dart';
import 'package:universal_print/services/print_service.dart';
import 'package:universal_print/services/printer_store.dart';
import 'package:universal_print/services/support_store.dart';
import 'package:universal_print/services/system_printer.dart';
import 'package:universal_print/services/theme_store.dart';

const _outDir = 'docs/assets/screenshots';

Future<void> _loadFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.parent.path;
  final fonts = '$root/bin/cache/artifacts/material_fonts';
  Future<void> family(String name, List<String> files) async {
    final loader = FontLoader(name);
    for (final f in files) {
      final file = File(f.startsWith('/') ? f : '$fonts/$f');
      if (file.existsSync()) loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
    }
    await loader.load();
  }

  await family('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']);
  await family('MaterialIcons', ['MaterialIcons-Regular.otf']);
  // Addresses, ports and tokens use 'monospace'; any installed mono font works.
  final mono = [
    '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
    '/usr/share/fonts/truetype/noto/NotoSansMono-Regular.ttf',
    '/System/Library/Fonts/Menlo.ttc',
    'C:/Windows/Fonts/consola.ttf',
  ].where((f) => File(f).existsSync()).take(1).toList();
  await family('monospace', mono);
  await family('DejaVu Sans Mono', mono);
  await family('DejaVu Sans', ['/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf']);
}

Future<AppServices> _demoServices() async {
  sqfliteFfiInit();
  final db = await openAppDatabase(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
  final settings = SettingsRepository(db);
  final printers = PrinterStore(PrinterRepository(db));
  final clients = ClientStore(ClientRepository(db), RouteRepository(db), printers);
  printers.onDeleted = clients.onPrinterDeleted;

  final now = DateTime.now();
  final demo = [
    Printer(id: 'counter', name: 'Counter receipt', connectionType: ConnectionType.bluetooth, address: '66:22:B3:10:4F:A1',
        paperWidth: 80, cashDrawer: CashDrawerMode.cash, isDefault: true, createdAt: now),
    Printer(id: 'kitchen', name: 'Kitchen', connectionType: ConnectionType.network, address: '192.168.1.50', port: 9100,
        paperWidth: 58, createdAt: now),
    Printer(id: 'labels', name: 'Barcode labels', connectionType: ConnectionType.usb, address: '0x1fc9:0x2016',
        paperWidth: 50, protocol: PrinterProtocol.tspl, labelHeight: 30, createdAt: now),
    Printer(id: 'office', name: 'Office A4', connectionType: ConnectionType.network, address: '192.168.1.20', port: 631,
        paperWidth: 210, protocol: PrinterProtocol.ipp, createdAt: now),
  ];
  for (final p in demo) {
    await printers.save(p);
  }
  await printers.load();

  final pos = await clients.register('restaurant-pos', 'Restaurant POS');
  await clients.sync(pos.id, const [
    RouteInput(key: 'invoice', name: 'Customer invoice', printerId: 'counter'),
    RouteInput(key: 'kitchen', name: 'Kitchen order', printerId: 'kitchen'),
    RouteInput(key: 'label', name: 'Barcode label', printerId: 'labels'),
  ]);
  await clients.register('web-shop', 'Web shop');
  await clients.load();

  final jobs = JobRepository(db);
  final samples = [
    ('INV-1042', 'counter', 'Counter receipt', 'invoice', JobStatus.completed, null, 2),
    ('INV-1042-KOT', 'kitchen', 'Kitchen', 'kitchen', JobStatus.completed, null, 2),
    ('LBL-8901234567890', 'labels', 'Barcode labels', 'label', JobStatus.completed, null, 9),
    ('INV-1041', 'counter', 'Counter receipt', 'invoice', JobStatus.completed, null, 14),
    ('INV-1040-KOT', 'kitchen', 'Kitchen', 'kitchen', JobStatus.failed, 'Cannot reach 192.168.1.50:9100', 21),
    ('INV-1040', 'counter', 'Counter receipt', 'invoice', JobStatus.completed, null, 22),
    ('REPORT-11', 'office', 'Office A4', 'report', JobStatus.completed, null, 47),
  ];
  for (final (i, (ref, printerId, printerName, route, status, error, minutesAgo)) in samples.indexed) {
    final at = now.subtract(Duration(minutes: minutesAgo));
    await jobs.save(PrintJob(
      id: 'JOB-demo-$i', printerId: printerId, printerName: printerName, source: 'api',
      documentType: route == 'report' ? 'pdf' : 'receipt', payload: const {}, reference: ref,
      clientId: 'restaurant-pos', route: route, status: status, error: error,
      attempts: 1, createdAt: at, updatedAt: at,
    ));
  }
  final printService = PrintService(jobs: jobs, printers: printers, clients: clients);
  await printService.init();

  await settings.set('api_port', '8765');
  final api = LocalApiServer(settings: settings, printService: printService, printers: printers, clients: clients);
  await api.init();

  final systemPrinter = SystemPrinter(settings: settings, printService: printService, printers: printers);
  return AppServices.forTesting(
    printers: printers,
    clients: clients,
    printService: printService,
    apiServer: api,
    host: AndroidHost(printService: printService, api: api, printers: printers, system: systemPrinter),
    theme: ThemeStore(settings),
    support: SupportStore(settings),
    systemPrinter: systemPrinter,
    osPrinters: OsPrinterSync(settings: settings, printers: printers, system: systemPrinter),
    desktop: DesktopBackground(settings: settings),
    cloud: CloudPollService(settings: settings, printService: printService, printers: printers, clients: clients),
  );
}

void main() {
  final enabled = Platform.environment['UP_SCREENSHOTS'] == '1';

  testWidgets('app screenshots', (tester) async {
    final key = GlobalKey();
    // Taps come from a "mouse", which would draw focus outlines on buttons.
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTouch;
    late AppServices services;
    await tester.runAsync(() async {
      await _loadFonts();
      services = await _demoServices();
      Directory(_outDir).createSync(recursive: true);
    });

    Future<void> shoot(String name) async {
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      await tester.runAsync(() async {
        final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1.5);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$_outDir/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    Future<void> show(Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(RepaintBoundary(key: key, child: UniversalPrintApp(services: services)));
      // Let the logo asset decode before the first shot.
      await tester.runAsync(() async {
        await precacheImage(const AssetImage('assets/logo.png'), key.currentContext!);
      });
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
    }

    // Desktop: every tab.
    await show(const Size(1440, 900));
    await shoot('desktop-dashboard');
    for (final (label, file) in [('Printers', 'printers'), ('Jobs', 'jobs'), ('Connect', 'connect'), ('Menu', 'menu')]) {
      await tester.tap(find.byKey(ValueKey('nav-$label')));
      await shoot('desktop-$file');
    }

    // Desktop, dark theme.
    await tester.tap(find.byKey(const ValueKey('nav-Dashboard')));
    await tester.runAsync(() => services.theme.setMode(ThemeMode.dark));
    await shoot('desktop-dashboard-dark');
    await tester.tap(find.byKey(const ValueKey('nav-Printers')));
    await shoot('desktop-printers-dark');
    await tester.runAsync(() => services.theme.setMode(ThemeMode.light));

    // Phone: bottom navigation.
    await show(const Size(412, 892));
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Dashboard')));
    await shoot('mobile-dashboard');
    for (final (label, file) in [('Printers', 'printers'), ('Jobs', 'jobs')]) {
      await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(label)));
      await shoot('mobile-$file');
    }

    await tester.runAsync(() => services.apiServer.stop());
    tester.view.reset();
  }, skip: !enabled);
}
