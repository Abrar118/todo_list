import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'home_sync_client.dart';

/// Sends a copy of the app's data to a receiver on the user's own computer.
/// Off until an address and code are entered.
class HomeSync extends ChangeNotifier {
  HomeSync(
    this._preferences,
    this._app,
    this._payload, {
    this.post = postToHome,
    this.delay = const Duration(seconds: 3),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static const _addressKey = 'home_sync_address';
  static const _codeKey = 'home_sync_code';
  static const _sentKey = 'home_sync_last_sent';

  final SharedPreferences _preferences;
  final String _app;
  final Future<String> Function() _payload;
  final Future<void> Function(Uri url, String code, String body) post;
  final Duration delay;
  final DateTime Function() _now;

  Timer? _timer;
  Future<void>? _sending;
  bool _again = false;
  String? _error;

  String get address => _preferences.getString(_addressKey) ?? '';
  String get code => _preferences.getString(_codeKey) ?? '';
  DateTime? get lastSent =>
      DateTime.tryParse(_preferences.getString(_sentKey) ?? '');
  String? get error => _error;
  bool get isOn => code.isNotEmpty && homeSyncUrl(address, _app) != null;

  String get status {
    if (!isOn) return 'Off';
    if (_error != null) return 'Not sent: $_error';
    final sent = lastSent;
    if (sent == null) return 'On, nothing sent yet';
    return 'Last sent ${DateFormat('d MMM, HH:mm').format(sent)}';
  }

  /// False when the address or code cannot be used.
  Future<bool> turnOn(String address, String code) async {
    if (code.trim().isEmpty || homeSyncUrl(address, _app) == null) {
      return false;
    }
    await _preferences.setString(_addressKey, address.trim());
    await _preferences.setString(_codeKey, code.trim());
    await _preferences.remove(_sentKey);
    _error = null;
    notifyListeners();
    return true;
  }

  Future<void> turnOff() async {
    _timer?.cancel();
    await _preferences.remove(_addressKey);
    await _preferences.remove(_codeKey);
    await _preferences.remove(_sentKey);
    _error = null;
    notifyListeners();
  }

  /// Sends shortly after the last of a burst of changes.
  void markChanged() {
    if (!isOn) return;
    _timer?.cancel();
    _timer = Timer(delay, send);
  }

  /// Sends now. A call made during a send runs one more afterwards.
  Future<void> send() {
    _timer?.cancel();
    final running = _sending;
    if (running != null) {
      _again = true;
      return running;
    }
    return _sending = _sendAll().whenComplete(() => _sending = null);
  }

  Future<void> _sendAll() async {
    do {
      _again = false;
      final url = homeSyncUrl(address, _app);
      if (url == null || code.isEmpty) return;
      try {
        await post(url, code, await _payload());
        _error = null;
        await _preferences.setString(_sentKey, _now().toIso8601String());
      } on HomeSyncError catch (error) {
        _error = error.message;
      } catch (_) {
        _error = 'your data could not be read.';
      }
      notifyListeners();
    } while (_again);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

/// Sends when the app comes back and when it is left.
AppLifecycleListener followLifecycle(HomeSync sync) => AppLifecycleListener(
  onResume: sync.markChanged,
  onHide: () => unawaited(sync.send()),
);
