import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'push.dart';

const cameraIds = ['cam1', 'cam2'];
const cameraNames = {'cam1': 'الكاميرا الأولى', 'cam2': 'الكاميرا الثانية'};

/// Same Tapo accounts the web page uses.
const cameraAccounts = {
  'cam1': {'username': 'camera1', 'password': '12345678'},
  'cam2': {'username': 'camera2', 'password': '12345678'},
};
const defaultIps = {'cam1': '192.168.137.125', 'cam2': '192.168.137.126'};

class Detection {
  Detection(this.raw);
  final Map<String, dynamic> raw;

  String get camera => raw['camera'] as String? ?? '';
  String get cameraName => raw['cameraName'] as String? ?? camera;
  String get label => raw['label'] as String? ?? 'جرذ';
  double get confidence => (raw['confidence'] as num?)?.toDouble() ?? 0;
  String get snapshot => raw['snapshot'] as String? ?? '';
  bool get repelled => raw['repelled'] == true;
  DateTime? get time => DateTime.tryParse(raw['time'] as String? ?? '');
}

/// Reconnecting server-sent-events subscription.
class _Feed {
  _Feed(this.open, this.onData, this.onError);
  final Stream<Map<String, dynamic>> Function() open;
  final void Function(Map<String, dynamic>) onData;
  final void Function(Object) onError;
  StreamSubscription<Map<String, dynamic>>? _sub;
  Timer? _retry;
  int _delay = 2;
  bool _running = false;

  void start() {
    if (_running) return;
    _running = true;
    _connect();
  }

  void stop() {
    _running = false;
    _retry?.cancel();
    _sub?.cancel();
    _sub = null;
  }

  void _connect() {
    if (!_running) return;
    _sub = open().listen(
      (data) {
        _delay = 2;
        onData(data);
      },
      onError: (Object error) {
        onError(error);
        _again();
      },
      onDone: _again,
      cancelOnError: true,
    );
  }

  void _again() {
    _sub = null;
    if (!_running) return;
    _retry?.cancel();
    _retry = Timer(Duration(seconds: _delay), _connect);
    _delay = min(_delay * 2, 30);
  }
}

class AppState extends ChangeNotifier with WidgetsBindingObserver {
  SharedPreferences? _prefs;
  Api? api;
  bool loaded = false;

  bool online = false;
  String? error;
  Map<String, dynamic> status = {};
  final List<Detection> events = [];
  final Map<String, DateTime> alarms = {};
  Detection? latestAlert;

  bool resumed = true;
  bool dataSaver = true;
  final Map<String, String> ips = Map.of(defaultIps);
  PushState push = PushState(false, 'جارٍ تفعيل الإشعارات...');

  _Feed? _statusFeed;
  _Feed? _eventsFeed;
  Timer? _confidenceTimer;

  int get fps => dataSaver ? 4 : 12;

  Future<void> load() async {
    WidgetsBinding.instance.addObserver(this);
    final prefs = await SharedPreferences.getInstance();
    _prefs = prefs;
    dataSaver = prefs.getBool('dataSaver') ?? true;
    for (final id in cameraIds) {
      ips[id] = prefs.getString('ip_$id') ?? defaultIps[id]!;
    }
    final saved = prefs.getString('server');
    final base = saved == null ? null : Api.parseBase(saved);
    if (base != null) _use(Api(base));
    loaded = true;
    notifyListeners();
    setupPush().then((value) {
      push = value;
      notifyListeners();
    });
  }

  /// Checks the link, then remembers it.
  Future<void> connect(String input) async {
    final base = Api.parseBase(input);
    if (base == null) throw ApiException('اكتب رابط ngrok صحيحاً');
    final candidate = Api(base);
    final payload = await candidate.getJson('/api/status');
    if (payload['cameras'] is! Map) {
      throw ApiException('الرابط لا يشير إلى سيرفر كاشف الجرذان.');
    }
    await _prefs?.setString('server', base.toString());
    _use(candidate);
    status = payload;
    notifyListeners();
  }

  Future<void> forgetServer() async {
    _stopFeeds();
    api?.close();
    api = null;
    online = false;
    status = {};
    events.clear();
    await _prefs?.remove('server');
    notifyListeners();
  }

  void _use(Api next) {
    _stopFeeds();
    api?.close();
    api = next;
    events.clear();
    _statusFeed = _Feed(
      () => next.events('/api/status/stream', idle: const Duration(seconds: 12)),
      (data) {
        status = data;
        online = true;
        error = null;
        notifyListeners();
      },
      _failed,
    );
    _eventsFeed = _Feed(
      () => next.events('/api/events', idle: const Duration(seconds: 45)),
      (data) => _addEvent(Detection(data), alert: true),
      _failed,
    );
    if (resumed) _startFeeds();
  }

  void _failed(Object err) {
    online = false;
    error = err is ApiException ? err.message : 'انقطع الاتصال بالسيرفر';
    notifyListeners();
  }

  void _startFeeds() {
    _statusFeed?.start();
    _eventsFeed?.start();
    _loadHistory();
  }

  void _stopFeeds() {
    _statusFeed?.stop();
    _eventsFeed?.stop();
  }

  Future<void> _loadHistory() async {
    final current = api;
    if (current == null) return;
    try {
      final list = await current.getList('/api/events/recent');
      if (current != api) return;
      for (final item in list) {
        _addEvent(Detection(item as Map<String, dynamic>), alert: false);
      }
    } catch (_) {}
  }

  void _addEvent(Detection event, {required bool alert}) {
    if (events.any((e) => e.snapshot == event.snapshot)) return;
    events.add(event);
    events.sort((a, b) => (b.time ?? DateTime(0)).compareTo(a.time ?? DateTime(0)));
    if (alert) {
      alarms[event.camera] = DateTime.now();
      latestAlert = event;
      HapticFeedback.heavyImpact();
      SystemSound.play(SystemSoundType.alert);
      Timer(const Duration(seconds: 6), notifyListeners);
    }
    notifyListeners();
  }

  bool alarming(String id) {
    final at = alarms[id];
    return at != null && DateTime.now().difference(at).inSeconds < 5;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final now = state == AppLifecycleState.resumed;
    if (now == resumed) return;
    resumed = now;
    if (resumed) {
      _startFeeds();
    } else {
      _stopFeeds();
    }
    notifyListeners();
  }

  Map<String, dynamic> camera(String id) =>
      ((status['cameras'] as Map?)?[id] as Map<String, dynamic>?) ?? {};

  Map<String, dynamic> repeller(String id) =>
      ((status['repellers'] as Map?)?[id] as Map<String, dynamic>?) ?? {};

  bool get modelReady => (status['model'] as Map?)?['ready'] == true;
  double get confidence => ((status['model'] as Map?)?['confidence'] as num?)?.toDouble() ?? 0.24;
  bool get autoRepel => status['autoRepel'] != false;
  Map<String, dynamic> get serverPush => (status['push'] as Map<String, dynamic>?) ?? {};

  Future<void> startCamera(String id, String ip) async {
    final clean = ip.trim();
    ips[id] = clean;
    await _prefs?.setString('ip_$id', clean);
    await api!.postJson('/api/cameras/$id/start', {
      'ip': clean,
      'port': 554,
      'username': cameraAccounts[id]!['username'],
      'password': cameraAccounts[id]!['password'],
      'stream': 'stream2',
    });
    _patchCamera(id, 'connecting');
  }

  Future<void> stopCamera(String id) async {
    await api!.postJson('/api/cameras/$id/stop');
    _patchCamera(id, 'idle');
  }

  void _patchCamera(String id, String value) {
    final cams = Map<String, dynamic>.of((status['cameras'] as Map<String, dynamic>?) ?? {});
    cams[id] = {...camera(id), 'status': value};
    status = {...status, 'cameras': cams};
    notifyListeners();
  }

  Future<void> repel(String id, {int seconds = 10}) async {
    final result = await api!.postJson('/api/repellers/$id/start', {'seconds': seconds});
    _patchRepeller(id, result);
  }

  Future<void> stopRepel(String id) async {
    final result = await api!.postJson('/api/repellers/$id/stop');
    _patchRepeller(id, result);
  }

  void _patchRepeller(String id, Map<String, dynamic> value) {
    final all = Map<String, dynamic>.of((status['repellers'] as Map<String, dynamic>?) ?? {});
    all[id] = value;
    status = {...status, 'repellers': all};
    notifyListeners();
  }

  void setConfidence(double value) {
    final model = Map<String, dynamic>.of((status['model'] as Map<String, dynamic>?) ?? {});
    model['confidence'] = value;
    status = {...status, 'model': model};
    notifyListeners();
    _confidenceTimer?.cancel();
    _confidenceTimer = Timer(const Duration(milliseconds: 400), () {
      api?.postJson('/api/settings', {'confidence': value}).catchError((_) => <String, dynamic>{});
    });
  }

  Future<void> setAutoRepel(bool value) async {
    status = {...status, 'autoRepel': value};
    notifyListeners();
    await api!.postJson('/api/settings', {'autoRepel': value});
  }

  Future<void> setDataSaver(bool value) async {
    dataSaver = value;
    await _prefs?.setBool('dataSaver', value);
    notifyListeners();
  }
}
