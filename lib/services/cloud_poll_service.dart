import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../data/database.dart';
import '../data/models/print_job.dart';
import '../data/models/printer.dart';
import 'client_store.dart';
import 'local_api_server.dart';
import 'print_service.dart';
import 'printer_store.dart';

/// Answer of one HTTP call to a polling server.
typedef PollResponse = ({int status, String body});

/// Sends [body] (JSON) to [url]; replaceable in tests.
typedef PollTransport = Future<PollResponse> Function(Uri url, Map<String, String> headers, String body);

/// A line in a source's polling log shown in the app.
class PollLogEntry {
  PollLogEntry(this.message, {this.isError = false}) : time = DateTime.now();

  final DateTime time;
  final String message;
  final bool isError;
}

/// Which printer a server job prints on, or why it is not printed here.
class PrinterMatch {
  const PrinterMatch.printer(Printer this.printer, this.via) : reason = null;
  const PrinterMatch.none(String this.reason)
      : printer = null,
        via = null;

  final Printer? printer;

  /// How it matched: `printer_id`, `printer_name`, `route` or `default`.
  final String? via;
  final String? reason;

  bool get matched => printer != null;
}

/// Website / server polling: the app asks one or more servers ("sources")
/// for print jobs, each on its own interval, and prints the jobs whose
/// printer it has.
///
/// Every source has its own URL, token, interval, routes, log and result
/// queue. One endpoint per source, one POST per cycle:
///
/// ```json
/// → {"action":"poll","source":{...},"device":{...},"printers":[...],"routes":[...],"results":[...]}
/// ← {"jobs":[{"id":"1001","printer_name":"Kitchen","document_type":"receipt",...}],
///    "next_poll_seconds":10}
/// ```
///
/// A job is the same object `POST /api/print` takes plus the server's `id`.
/// The server picks the printer per job with `printer_id`, `printer_name`
/// (one or a list, first found wins) or `route` (assigned to a printer in
/// the app). A job whose printer is not on this device is reported back as
/// `skipped`, so many devices can poll one server and each prints its own
/// jobs. Every job is printed once: it is submitted with the reference
/// `<source id>:<job id>`, so a job a server sends again is not printed
/// twice, while two servers may use the same job ids.
///
/// Results go back in the next poll of that source: `queued` when
/// accepted, then `completed` / `failed` / `cancelled`; `skipped` or
/// `rejected` (with an `error`) when it is not printed. Results are kept
/// until the server answers 2xx, so none are lost when it is down.
class CloudPollService extends ChangeNotifier {
  CloudPollService({
    required this._settings,
    required this._printService,
    required this._printers,
    required this._clients,
    PollTransport? transport,
  }) : _transport = transport ?? _httpTransport;

  final SettingsRepository _settings;
  final PrintService _printService;
  final PrinterStore _printers;
  final ClientStore _clients;
  final PollTransport _transport;

  /// Id of the source made from the settings of the single-server version,
  /// so its routes and printed-job references carry over.
  static const legacyId = 'cloud';
  static const minInterval = 3;
  static const maxInterval = 3600;
  static const maxJobsPerPoll = 50;
  static const maxSources = 20;

  String deviceId = '';
  String deviceName = '';

  final List<PollSource> _sources = [];
  List<PollSource> get sources => List.unmodifiable(_sources);

  int get activeCount => _sources.where((s) => s.isActive).length;
  bool get hasErrors => _sources.any((s) => s.isActive && s.lastError != null);

  PollSource? byId(String id) {
    for (final s in _sources) {
      if (s.id == id) return s;
    }
    return null;
  }

  Future<void> init() async {
    deviceId = await _settings.get('cloud_device_id') ?? '';
    if (deviceId.isEmpty) {
      deviceId = newId('DEV');
      await _settings.set('cloud_device_id', deviceId);
    }
    deviceName = await _settings.get('cloud_device_name') ?? _hostName();

    final saved = await _settings.get('cloud_sources');
    if (saved != null) {
      try {
        for (final j in jsonDecode(saved) as List) {
          if (j is Map) _sources.add(PollSource._fromJson(this, Map<String, dynamic>.from(j)));
        }
      } catch (_) {
        // A broken list must not stop the app.
      }
    } else {
      await _migrateSingleServer();
    }
    for (final s in _sources) {
      await s._restoreQueue();
      s._schedule(const Duration(seconds: 1));
    }
    notifyListeners();
  }

  /// Settings of the single-server version become the first source.
  Future<void> _migrateSingleServer() async {
    final url = await _settings.get('cloud_url') ?? '';
    if (url.isEmpty) return;
    _sources.add(PollSource._(
      this,
      id: legacyId,
      name: Uri.tryParse(url)?.host ?? 'Server',
      url: url,
      token: await _settings.get('cloud_token') ?? '',
      intervalSeconds: int.tryParse(await _settings.get('cloud_interval') ?? '') ?? 10,
      enabled: await _settings.get('cloud_enabled') == 'true',
      fallbackToDefault: await _settings.get('cloud_fallback_default') == 'true',
    ));
    await _saveSources();
  }

  /// Adds a server to poll. Throws [FormatException] for a bad URL.
  Future<PollSource> add({
    required String name,
    required String url,
    String token = '',
    int intervalSeconds = 10,
    bool enabled = true,
    bool fallbackToDefault = false,
  }) async {
    final error = validateUrl(url);
    if (error != null) throw FormatException(error);
    if (_sources.length >= maxSources) throw const FormatException('At most $maxSources servers');
    final source = PollSource._(
      this,
      id: _newSourceId(),
      name: name.trim().isEmpty ? (Uri.parse(url.trim()).host) : name.trim(),
      url: url.trim(),
      token: token.trim(),
      intervalSeconds: intervalSeconds,
      enabled: enabled,
      fallbackToDefault: fallbackToDefault,
    );
    _sources.add(source);
    await _saveSources();
    source._add(enabled ? 'Added, polling every ${source.intervalSeconds} s' : 'Added');
    source._schedule(const Duration(milliseconds: 300));
    notifyListeners();
    return source;
  }

  /// Stops polling [source] and forgets it with its routes and queue.
  Future<void> remove(PollSource source) async {
    source._stop();
    _sources.remove(source);
    await _saveSources();
    await _settings.set(source._queueKey, '');
    for (final r in _clients.routesFor(source.clientId)) {
      await _clients.deleteRoute(r);
    }
    notifyListeners();
  }

  Future<void> setDeviceName(String name) async {
    deviceName = name.trim().isEmpty ? _hostName() : name.trim();
    await _settings.set('cloud_device_name', deviceName);
    notifyListeners();
  }

  String _newSourceId() {
    String id;
    do {
      id = 'cloud-${newToken().substring(0, 6)}';
    } while (byId(id) != null);
    return id;
  }

  Future<void> _saveSources() =>
      _settings.set('cloud_sources', jsonEncode([for (final s in _sources) s._toJson()]));

  void _changed() => notifyListeners();

  static String? validateUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https')) || uri.host.isEmpty) {
      return 'Enter a full URL starting with https:// or http://';
    }
    return null;
  }

  static int clampInterval(int v) => v.clamp(minInterval, maxInterval);

  static String _hostName() {
    try {
      return Platform.localHostname;
    } catch (_) {
      return 'Universal Print';
    }
  }

  static Future<PollResponse> _httpTransport(Uri url, Map<String, String> headers, String body) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.postUrl(url);
      headers.forEach(request.headers.set);
      request.add(utf8.encode(body));
      final response = await request.close().timeout(const Duration(seconds: 30));
      final text = await response.transform(utf8.decoder).join().timeout(const Duration(seconds: 30));
      return (status: response.statusCode, body: text);
    } finally {
      client.close(force: true);
    }
  }

  @override
  void dispose() {
    for (final s in _sources) {
      s._stop();
    }
    super.dispose();
  }
}

/// One server the app polls for print jobs.
class PollSource {
  PollSource._(
    this._owner, {
    required this.id,
    required this.name,
    required this.url,
    this.token = '',
    int intervalSeconds = 10,
    this.enabled = false,
    this.fallbackToDefault = false,
  }) : intervalSeconds = CloudPollService.clampInterval(intervalSeconds);

  factory PollSource._fromJson(CloudPollService owner, Map<String, dynamic> j) => PollSource._(
    owner,
    id: j['id'] as String,
    name: j['name'] as String? ?? 'Server',
    url: j['url'] as String? ?? '',
    token: j['token'] as String? ?? '',
    intervalSeconds: (j['interval'] as num?)?.toInt() ?? 10,
    enabled: j['enabled'] == true,
    fallbackToDefault: j['fallback_default'] == true,
  );

  final CloudPollService _owner;

  /// Stable id; also the client id its routes are kept under.
  final String id;
  String name;
  String url;
  String token;
  int intervalSeconds;
  bool enabled;

  /// Jobs whose printer is not on this device print on the default printer
  /// instead of being skipped.
  bool fallbackToDefault;

  // State.
  DateTime? lastPollAt;
  DateTime? lastSuccessAt;
  String? lastError;
  int received = 0;
  int printed = 0;
  int skipped = 0;
  bool polling = false;
  DateTime? nextPollAt;

  static const _maxBackoff = Duration(minutes: 5);

  /// Poll again this soon after jobs arrived, to fetch the rest and report
  /// their results quickly.
  static const _followUp = Duration(seconds: 2);
  static const _maxLog = 60;

  final List<PollLogEntry> _log = [];
  List<PollLogEntry> get log => List.unmodifiable(_log);

  /// Server job id → local job id, for jobs whose final result is not sent yet.
  final Map<String, String> _tracking = {};

  /// Results waiting to be delivered with the next poll.
  final List<Map<String, Object?>> _outbox = [];

  Timer? _timer;
  int _failures = 0;
  Duration? _serverInterval;
  Future<void>? _running;
  bool _removed = false;

  String get clientId => id;
  String get referencePrefix => '$id:';
  String get _queueKey => id == CloudPollService.legacyId ? 'cloud_queue' : 'cloud_queue_$id';
  bool get isConfigured => CloudPollService.validateUrl(url) == null;
  bool get isActive => enabled && isConfigured && !_removed;
  int get pendingResults => _outbox.length + _tracking.length;

  Map<String, Object?> _toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'token': token,
    'interval': intervalSeconds,
    'enabled': enabled,
    'fallback_default': fallbackToDefault,
  };

  /// Saves settings and restarts polling with them. Throws
  /// [FormatException] for a bad URL.
  Future<void> configure({
    String? name,
    String? url,
    String? token,
    int? intervalSeconds,
    bool? enabled,
    bool? fallbackToDefault,
  }) async {
    if (url != null) {
      final error = CloudPollService.validateUrl(url);
      if (error != null) throw FormatException(error);
      this.url = url.trim();
    }
    if (name != null && name.trim().isNotEmpty) this.name = name.trim();
    if (token != null) this.token = token.trim();
    if (intervalSeconds != null) this.intervalSeconds = CloudPollService.clampInterval(intervalSeconds);
    if (fallbackToDefault != null) this.fallbackToDefault = fallbackToDefault;
    if (enabled != null && enabled != this.enabled) {
      this.enabled = enabled;
      _add(enabled ? 'Polling turned on' : 'Polling turned off');
    }
    await _owner._saveSources();
    _failures = 0;
    _serverInterval = null;
    lastError = null;
    _schedule(const Duration(milliseconds: 300));
    _owner._changed();
  }

  /// Polls right away (the "Poll now" button), even when turned off.
  Future<void> pollNow() => _poll(manual: true);

  void clearLog() {
    _log.clear();
    _owner._changed();
  }

  void _stop() {
    _removed = true;
    _timer?.cancel();
    _timer = null;
    nextPollAt = null;
  }

  void _schedule(Duration delay) {
    _timer?.cancel();
    _timer = null;
    nextPollAt = null;
    if (!isActive) return;
    nextPollAt = DateTime.now().add(delay);
    _timer = Timer(delay, () => _poll());
  }

  Future<void> _poll({bool manual = false}) {
    // One poll at a time; "Poll now" during a poll waits for it.
    return _running ??= _cycle(manual).whenComplete(() => _running = null);
  }

  Future<void> _cycle(bool manual) async {
    if (!isConfigured) {
      lastError = 'Set the server URL first';
      _owner._changed();
      return;
    }
    _timer?.cancel();
    polling = true;
    lastPollAt = DateTime.now();
    _owner._changed();

    var gotJobs = false;
    try {
      await _collectFinished();
      final sending = List<Map<String, Object?>>.of(_outbox);
      final response = await _owner._transport(Uri.parse(url), _headers(), jsonEncode(_request(sending)));
      if (response.status == 401 || response.status == 403) {
        throw const _PollError('Server refused the token (HTTP 401/403)');
      }
      if (response.status < 200 || response.status >= 300) {
        throw _PollError('Server answered HTTP ${response.status}');
      }
      // Delivered: the server has these results now.
      _outbox.removeRange(0, sending.length.clamp(0, _outbox.length));
      final jobs = _parse(response.body);
      gotJobs = jobs.isNotEmpty;
      if (gotJobs) _add('Received ${jobs.length} job(s)');
      for (final job in jobs.take(CloudPollService.maxJobsPerPoll)) {
        await _handle(job);
      }
      await _saveQueue();
      _failures = 0;
      lastError = null;
      lastSuccessAt = DateTime.now();
      if (manual && !gotJobs) _add('Connected, no jobs waiting');
    } catch (e) {
      _failures++;
      lastError = e is _PollError ? e.message : 'Could not reach the server: ${_short(e)}';
      // Log the first failure of a run, not every retry.
      if (_failures == 1 || manual) _add(lastError!, isError: true);
    } finally {
      polling = false;
      _schedule(_nextDelay(gotJobs));
      _owner._changed();
    }
  }

  Duration _nextDelay(bool gotJobs) {
    final base = _serverInterval ?? Duration(seconds: intervalSeconds);
    if (_failures > 0) {
      final backoff = base * (1 << (_failures - 1).clamp(0, 6));
      return backoff > _maxBackoff ? (base > _maxBackoff ? base : _maxBackoff) : backoff;
    }
    if (gotJobs || _tracking.isNotEmpty || _outbox.isNotEmpty) return base < _followUp ? base : _followUp;
    return base;
  }

  Map<String, String> _headers() => {
    'Content-Type': 'application/json; charset=utf-8',
    'Accept': 'application/json',
    'User-Agent': 'UniversalPrint/${LocalApiServer.version}',
    'X-Device-Id': _owner.deviceId,
    if (token.isNotEmpty) 'Authorization': 'Bearer $token',
  };

  Map<String, Object?> _request(List<Map<String, Object?>> results) => {
    'action': 'poll',
    'source': {'id': id, 'name': name},
    'device': {
      'id': _owner.deviceId,
      'name': _owner.deviceName,
      'platform': kIsWeb ? 'web' : Platform.operatingSystem,
      'app_version': LocalApiServer.version,
    },
    'printers': [
      for (final p in _owner._printers.printers) p.toApiJson(),
    ],
    'routes': [
      for (final r in _owner._clients.routesFor(clientId)) _owner._clients.routeJson(r),
    ],
    'results': results,
  };

  List<Map<String, dynamic>> _parse(String body) {
    if (body.trim().isEmpty) return const [];
    final Object? data;
    try {
      data = jsonDecode(body);
    } on FormatException {
      throw const _PollError('Server answer is not JSON');
    }
    final Object? jobs;
    if (data is List) {
      jobs = data;
    } else if (data is Map) {
      final next = data['next_poll_seconds'];
      _serverInterval = next is num ? Duration(seconds: CloudPollService.clampInterval(next.round())) : null;
      jobs = data['jobs'] ?? (data['data'] is Map ? (data['data'] as Map)['jobs'] : data['data']);
    } else {
      throw const _PollError('Server answer must be a JSON object with "jobs"');
    }
    if (jobs == null) return const [];
    if (jobs is! List) throw const _PollError('"jobs" must be an array');
    return [
      for (final j in jobs)
        if (j is Map) Map<String, dynamic>.from(j),
    ];
  }

  Future<void> _handle(Map<String, dynamic> job) async {
    received++;
    final id = _str(job['id'] ?? job['job_id']);
    if (id == null) {
      _add('A job without "id" was ignored', isError: true);
      return;
    }
    // Sent to another device on purpose.
    final target = _str(job['device_id']);
    if (target != null && target != _owner.deviceId) {
      skipped++;
      _result(id, 'skipped', error: 'Job is for device $target');
      return;
    }

    final PrinterMatch match;
    try {
      match = await matchPrinter(job);
    } on FormatException catch (e) {
      _result(id, 'rejected', error: e.message);
      _add('Job $id rejected: ${e.message}', isError: true);
      return;
    }
    if (!match.matched) {
      skipped++;
      _result(id, 'skipped', error: match.reason);
      _add('Job $id skipped: ${match.reason}');
      return;
    }

    final printer = match.printer!;
    final payload = Map<String, dynamic>.of(job)
      ..remove('id')
      ..remove('job_id')
      ..remove('device_id')
      ..remove('printer_name')
      ..remove('printer')
      ..['reference'] = '$referencePrefix$id';
    // A route keeps its own copies / paper width, so it resolves itself.
    if (match.via == 'route') {
      payload.remove('printer_id');
    } else {
      payload['printer_id'] = printer.id;
    }
    try {
      final result = await _owner._printService.submit(payload, source: 'cloud', clientId: clientId);
      final local = result.job;
      if (!result.duplicate) _add('Job $id → ${printer.name} (${match.via})');
      if (local.status.isActive) {
        _tracking[id] = local.id;
        _result(id, 'queued', job: local);
      } else {
        _result(id, _finalStatus(local.status), job: local, error: local.error);
      }
    } on PrintRequestException catch (e) {
      _result(id, 'rejected', error: e.message);
      _add('Job $id rejected: ${e.message}', isError: true);
    }
  }

  /// Picks the printer for a server job; see [CloudPollService].
  Future<PrinterMatch> matchPrinter(Map<String, dynamic> job) async {
    final printers = _owner._printers;
    final ids = _list(job['printer_id']);
    final names = _list(job['printer_name'] ?? job['printer']);
    final routeKey = _str(job['route']);

    for (final id in ids) {
      final p = printers.byId(id);
      if (p != null) return PrinterMatch.printer(p, 'printer_id');
    }
    for (final name in names) {
      final wanted = name.toLowerCase();
      for (final p in printers.printers) {
        if (p.name.trim().toLowerCase() == wanted) return PrinterMatch.printer(p, 'printer_name');
      }
    }
    if (routeKey != null) {
      // Registers the route so it can be assigned in the app.
      final route = await _owner._clients.ensureRoute(clientId, routeKey);
      final p = route.printerId == null ? null : printers.byId(route.printerId!);
      if (p != null) return PrinterMatch.printer(p, 'route');
    }

    final asked = ids.isNotEmpty || names.isNotEmpty || routeKey != null;
    final fallback = printers.defaultPrinter;
    if (!asked || fallbackToDefault) {
      if (fallback != null) return PrinterMatch.printer(fallback, 'default');
      return const PrinterMatch.none('No default printer is set on this device');
    }
    final wanted = [
      ...ids.map((i) => 'id "$i"'),
      ...names.map((n) => '"$n"'),
      if (routeKey != null) 'route "$routeKey" (not assigned to a printer)',
    ];
    return PrinterMatch.none('No matching printer on this device: ${wanted.join(', ')}');
  }

  /// Moves jobs that finished printing into the outbox.
  Future<void> _collectFinished() async {
    for (final entry in _tracking.entries.toList()) {
      final job = await _owner._printService.find(entry.value);
      if (job == null) {
        _tracking.remove(entry.key);
        _result(entry.key, 'failed', error: 'Job was removed from the app');
        continue;
      }
      if (job.status.isActive) continue;
      _tracking.remove(entry.key);
      if (job.status == JobStatus.completed) printed++;
      _result(entry.key, _finalStatus(job.status), job: job, error: job.error);
      if (job.status == JobStatus.failed) _add('Job ${entry.key} failed: ${job.error}', isError: true);
    }
    await _saveQueue();
  }

  static String _finalStatus(JobStatus s) => switch (s) {
    JobStatus.completed => 'completed',
    JobStatus.cancelled => 'cancelled',
    _ => 'failed',
  };

  void _result(String id, String status, {PrintJob? job, String? error}) {
    _outbox.removeWhere((r) => r['id'] == id && r['status'] == status);
    _outbox.add({
      'id': id,
      'status': status,
      'job_id': ?job?.id,
      'printer_id': ?job?.printerId,
      'printer_name': ?job?.printerName,
      'error': ?error,
      'at': DateTime.now().toIso8601String(),
    });
    // Never grow without bound when the server is down for long.
    if (_outbox.length > 500) _outbox.removeRange(0, _outbox.length - 500);
  }

  Future<void> _saveQueue() async {
    if (_removed) return;
    await _owner._settings.set(_queueKey, jsonEncode({'tracking': _tracking, 'outbox': _outbox}));
  }

  Future<void> _restoreQueue() async {
    final saved = await _owner._settings.get(_queueKey);
    if (saved == null || saved.isEmpty) return;
    try {
      final data = jsonDecode(saved) as Map<String, dynamic>;
      _tracking.addAll(Map<String, String>.from(data['tracking'] as Map? ?? const {}));
      for (final r in data['outbox'] as List? ?? const []) {
        if (r is Map) _outbox.add(Map<String, Object?>.from(r));
      }
    } catch (_) {
      // A broken queue must not stop polling.
    }
  }

  void _add(String message, {bool isError = false}) {
    _log.insert(0, PollLogEntry(message, isError: isError));
    if (_log.length > _maxLog) _log.removeLast();
  }

  static String? _str(Object? v) {
    final s = v?.toString().trim();
    return s == null || s.isEmpty ? null : s;
  }

  static List<String> _list(Object? v) => switch (v) {
    null => const [],
    List l => [for (final e in l) ?_str(e)],
    _ => [?_str(v)],
  };

  static String _short(Object e) {
    final s = e is SocketException ? e.message : e.toString();
    return s.length > 120 ? '${s.substring(0, 120)}…' : s;
  }
}

class _PollError implements Exception {
  const _PollError(this.message);

  final String message;

  @override
  String toString() => message;
}
