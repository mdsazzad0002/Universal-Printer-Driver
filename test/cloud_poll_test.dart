import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:universal_print/core/connection/printer_connection.dart';
import 'package:universal_print/core/escpos/esc_pos_builder.dart';
import 'package:universal_print/core/escpos/mono_bitmap.dart';
import 'package:universal_print/core/escpos/rasterizer.dart';
import 'package:universal_print/data/database.dart';
import 'package:universal_print/data/models/printer.dart';
import 'package:universal_print/services/client_store.dart';
import 'package:universal_print/services/cloud_poll_service.dart';
import 'package:universal_print/services/print_service.dart';
import 'package:universal_print/services/printer_store.dart';

class _Rasterizer implements Rasterizer {
  MonoBitmap get _bmp => MonoBitmap(8, 1, Uint8List(1));
  @override
  Future<MonoBitmap> renderText(String text, {required int width, double fontSize = 24, bool bold = false, PosAlign align = PosAlign.left}) async => _bmp;
  @override
  Future<MonoBitmap> renderRow(String left, String right, {required int width, double fontSize = 24, bool bold = false}) async => _bmp;
  @override
  Future<MonoBitmap> decodeImage(Uint8List encoded, {required int maxWidth}) async => _bmp;
}

class _Connection implements PrinterConnection {
  _Connection(this.printer, this.sent);
  final Printer printer;
  final List<String> sent;
  @override
  Future<void> send(Uint8List bytes) async => sent.add(printer.id);
}

void main() {
  late Database db;
  late PrinterStore printers;
  late ClientStore clients;
  late PrintService service;
  late CloudPollService cloud;
  late PollSource source;
  late SettingsRepository settings;
  late PollTransport transport;
  final sent = <String>[];
  final requests = <Map<String, dynamic>>[];
  final headers = <Map<String, String>>[];
  var replies = <PollResponse>[];

  Printer printer(String id, String name, {bool isDefault = false}) => Printer(
    id: id, name: name, connectionType: ConnectionType.network, address: '10.0.0.1',
    port: 9100, paperWidth: 80, isDefault: isDefault, createdAt: DateTime(2026),
  );

  PollResponse jobs(List<Map<String, Object?>> list) => (status: 200, body: jsonEncode({'jobs': list}));

  Map<String, Object?> receipt(String id, Map<String, Object?> target) => {
    'id': id,
    ...target,
    'document_type': 'text',
    'content': 'Order $id',
  };

  List<Map<String, dynamic>> results(int request) =>
      (requests[request]['results'] as List).cast<Map<String, dynamic>>();

  setUp(() async {
    sqfliteFfiInit();
    db = await openAppDatabase(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    printers = PrinterStore(PrinterRepository(db));
    clients = ClientStore(ClientRepository(db), RouteRepository(db), printers);
    await printers.save(printer('PRN-1', 'Cashier', isDefault: true));
    await printers.save(printer('PRN-2', 'Kitchen'));
    service = PrintService(
      jobs: JobRepository(db), printers: printers, clients: clients,
      rasterizer: _Rasterizer(), connectionFor: (p) => _Connection(p, sent),
    );
    await service.init();
    sent.clear();
    requests.clear();
    headers.clear();
    replies = [];
    settings = SettingsRepository(db);
    transport = (url, h, body) async {
      requests.add({...jsonDecode(body) as Map<String, dynamic>, '_url': url.toString()});
      headers.add(h);
      return replies.isEmpty ? (status: 200, body: '{"jobs":[]}') : replies.removeAt(0);
    };
    cloud = CloudPollService(
      settings: settings, printService: service, printers: printers, clients: clients, transport: transport,
    );
    await cloud.init();
    // Added but off, so only pollNow() polls (no timers in tests).
    source = await cloud.add(name: 'Shop', url: 'https://shop.example/print-jobs', token: 'secret', enabled: false);
  });

  tearDown(() async {
    cloud.dispose();
    await service.idle;
    await db.close();
  });

  test('sends device, printers and token', () async {
    await source.pollNow();
    expect(requests.single['action'], 'poll');
    expect(requests.single['device']['id'], cloud.deviceId);
    expect((requests.single['printers'] as List).map((p) => p['name']), containsAll(['Cashier', 'Kitchen']));
    expect(headers.single['Authorization'], 'Bearer secret');
  });

  test('prints on the printer the server names, by id or name', () async {
    replies = [jobs([receipt('1', {'printer_name': 'kitchen'}), receipt('2', {'printer_id': 'PRN-1'})])];
    await source.pollNow();
    await service.idle;
    expect(sent, ['PRN-2', 'PRN-1']);

    await source.pollNow();
    final r = results(1);
    expect(r.where((e) => e['status'] == 'queued').map((e) => e['id']), ['1', '2']);
    expect(r.where((e) => e['status'] == 'completed').map((e) => e['id']), ['1', '2']);
    expect(r.firstWhere((e) => e['id'] == '1')['printer_name'], 'Kitchen');
  });

  test('a list of names prints on the first one found', () async {
    replies = [jobs([receipt('1', {'printer_name': ['Bar', 'Kitchen']})])];
    await source.pollNow();
    await service.idle;
    expect(sent, ['PRN-2']);
  });

  test('skips jobs for printers this device does not have', () async {
    replies = [jobs([receipt('1', {'printer_name': 'Bar'})])];
    await source.pollNow();
    await service.idle;
    expect(sent, isEmpty);
    await source.pollNow();
    expect(results(1).single, containsPair('status', 'skipped'));
    expect(source.skipped, 1);
  });

  test('falls back to the default printer when turned on', () async {
    await source.configure(fallbackToDefault: true);
    replies = [jobs([receipt('1', {'printer_name': 'Bar'})])];
    await source.pollNow();
    await service.idle;
    expect(sent, ['PRN-1']);
  });

  test('routes print once assigned in the app', () async {
    replies = [jobs([receipt('1', {'route': 'kitchen'})])];
    await source.pollNow();
    await service.idle;
    expect(sent, isEmpty, reason: 'route has no printer yet');
    final route = clients.route(source.clientId, 'kitchen')!;
    await clients.updateRoute(route.copyWith(printerId: 'PRN-2'));

    replies = [jobs([receipt('2', {'route': 'kitchen'})])];
    await source.pollNow();
    await service.idle;
    expect(sent, ['PRN-2']);
  });

  test('a job sent again is not printed twice', () async {
    replies = [
      jobs([receipt('7', {'printer_name': 'Kitchen'})]),
      jobs([receipt('7', {'printer_name': 'Kitchen'})]),
    ];
    await source.pollNow();
    await service.idle;
    await source.pollNow();
    await service.idle;
    expect(sent, ['PRN-2']);
  });

  test('jobs for another device are left alone', () async {
    replies = [jobs([receipt('1', {'printer_name': 'Kitchen', 'device_id': 'DEV-other'})])];
    await source.pollNow();
    await service.idle;
    expect(sent, isEmpty);
  });

  test('invalid jobs are rejected with the reason', () async {
    replies = [jobs([{'id': '1', 'printer_name': 'Kitchen', 'document_type': 'elements', 'copies': 99, 'elements': []}])];
    await source.pollNow();
    await source.pollNow();
    final r = results(1).single;
    expect(r['status'], 'rejected');
    expect(r['error'], contains('copies'));
  });

  test('results are kept until the server accepts them', () async {
    replies = [
      jobs([receipt('1', {'printer_name': 'Bar'})]),
      (status: 500, body: 'oops'),
    ];
    await source.pollNow();
    await source.pollNow();
    expect(source.lastError, contains('500'));
    await source.pollNow();
    expect(results(1), hasLength(1));
    expect(results(2), hasLength(1), reason: 'resent after the failure');
    await source.pollNow();
    expect(results(3), isEmpty);
  });

  test('a refused token is reported', () async {
    replies = [(status: 401, body: '')];
    await source.pollNow();
    expect(source.lastError, contains('token'));
  });

  test('several servers poll independently; same job ids do not clash', () async {
    final other = await cloud.add(name: 'Branch', url: 'https://branch.example/jobs', enabled: false);
    replies = [jobs([receipt('1', {'printer_name': 'Kitchen'})])];
    await source.pollNow();
    await service.idle;
    replies = [jobs([receipt('1', {'printer_name': 'Cashier'})])];
    await other.pollNow();
    await service.idle;
    expect(sent, ['PRN-2', 'PRN-1']);
    expect(requests.map((r) => r['_url']), ['https://shop.example/print-jobs', 'https://branch.example/jobs']);
    expect(headers.last.containsKey('Authorization'), isFalse, reason: 'each server has its own token');
    expect(requests.last['source']['id'], other.id);
  });

  test('servers are saved, and removing one forgets its routes', () async {
    final other = await cloud.add(name: 'Branch', url: 'https://branch.example/jobs', intervalSeconds: 30, enabled: false);
    replies = [jobs([receipt('1', {'route': 'bar'})])];
    await other.pollNow();
    expect(clients.routesFor(other.clientId), hasLength(1));

    final again = CloudPollService(
      settings: settings, printService: service, printers: printers, clients: clients, transport: transport,
    );
    await again.init();
    expect(again.sources.map((s) => (s.name, s.intervalSeconds)), [('Shop', 10), ('Branch', 30)]);
    expect(again.deviceId, cloud.deviceId);

    await again.remove(again.byId(other.id)!);
    again.dispose();
    expect(clients.routesFor(other.clientId), isEmpty);
  });

  test('the single-server setup becomes the first server', () async {
    final dir = await Directory.systemTemp.createTemp('cloud_poll_test');
    final fresh = await openAppDatabase(factory: databaseFactoryFfi, path: '${dir.path}/old.db');
    final old = SettingsRepository(fresh);
    await old.set('cloud_url', 'https://old.example/jobs');
    await old.set('cloud_token', 't');
    await old.set('cloud_interval', '20');
    await old.set('cloud_enabled', 'false');
    final migrated = CloudPollService(
      settings: old, printService: service, printers: printers, clients: clients, transport: transport,
    );
    await migrated.init();
    final src = migrated.sources.single;
    expect((src.id, src.url, src.token, src.intervalSeconds), ('cloud', 'https://old.example/jobs', 't', 20));
    expect(src.referencePrefix, 'cloud:', reason: 'jobs printed before are still recognised');
    migrated.dispose();
    await fresh.close();
    await dir.delete(recursive: true);
  });
}
