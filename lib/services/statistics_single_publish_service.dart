import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'statistics_single_http_sender.dart';
import 'statistics_single_publish_coordinator.dart';

/// Independent statistics publication, without Dashboard coupling.
class StatisticsSinglePublishService {
  StatisticsSinglePublishService({
    StatisticsSinglePublishCoordinator? coordinator,
    this._interval = const Duration(seconds: 12),
  }) : _coordinator = coordinator ?? StatisticsSinglePublishCoordinator();

  static const _storage = FlutterSecureStorage();
  static const _tokenKey = 'b74_statistics_publish_token_v1';

  static final _endpoint = Uri.parse(
    'https://b74-statistics-library.disruptivesolutionsnl.workers.dev'
    '/api/v1/singles/publish',
  );

  final StatisticsSinglePublishCoordinator _coordinator;
  final Duration _interval;

  Timer? _timer;
  bool _started = false;
  bool _running = false;

  Future<bool> hasToken() async {
    final token = await _storage.read(key: _tokenKey);
    return token != null && token.trim().length >= 32;
  }

  Future<void> configure(String activationCode) async {
    final token = activationCode.trim();

    if (token.length < 32) {
      throw StateError('Ongeldige Statistics Library-activatiecode');
    }

    await _storage.write(key: _tokenKey, value: token);
  }

  Future<void> clearToken() async {
    if (_running) {
      throw StateError('Publicatie is bezig');
    }

    await _storage.delete(key: _tokenKey);
  }

  void start() {
    if (_started) return;

    _started = true;
    _timer = Timer.periodic(_interval, (_) => unawaited(_reconcile()));
    unawaited(_reconcile());
  }

  Future<void> _reconcile() async {
    if (!_started || _running) return;

    _running = true;

    try {
      await _coordinator.reconcileOnce();

      if (!_started) return;

      final token = await _storage.read(key: _tokenKey);

      if (!_started || token == null || token.trim().length < 32) {
        return;
      }

      final sender = StatisticsSingleHttpSender(
        endpoint: _endpoint,
        token: token.trim(),
      );

      await sender.flush();
    } catch (_) {
      // Retry on the next interval; never interfere with scoring.
    } finally {
      _running = false;
    }
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _started = false;
  }
}

final statisticsSinglePublishService = StatisticsSinglePublishService();
