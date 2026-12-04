import 'package:dartscore_app/models/game.dart';
import 'package:dartscore_app/providers/game_provider.dart';

import 'dart:convert';
import 'package:dartscore_app/database/db_helper.dart';
import 'package:dartscore_app/services/b74_doubles_session.dart';
import 'package:dartscore_app/services/b74_match_rules_contract.dart';
import 'package:dartscore_app/services/b74_team_match_contract.dart';

import '../support/test_db.dart';

import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dartscore_app/services/b74_live_tv.dart';
import 'package:dartscore_app/services/b74_online_live.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _LoopbackHttpOverrides extends HttpOverrides {}

class _LocalTvReceiver {
  late Directory directory;
  HttpServer? server;
  late String fingerprint;

  final sockets = <WebSocket>[];
  final messages = <String>[];
  final connected = Completer<void>();

  Future<void> start() async {
    directory = await Directory.systemTemp.createTemp('b74-live-test-');

    final certificate = '${directory.path}/certificate.pem';
    final privateKey = '${directory.path}/private-key.pem';
    final der = '${directory.path}/certificate.der';

    final config = '${directory.path}/openssl.cnf';

    await File(config).writeAsString('''
[req]
distinguished_name = dn
prompt = no

[dn]
CN = 127.0.0.1
''');

    final generated = await Process.run('openssl', [
      'req',
      '-config',
      config,
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-keyout',
      privateKey,
      '-out',
      certificate,
      '-days',
      '1',
      '-subj',
      '/CN=127.0.0.1',
      '-addext',
      'subjectAltName=IP:127.0.0.1',
    ]);

    if (generated.exitCode != 0) {
      throw StateError('Test certificate: ${generated.stderr}');
    }

    final converted = await Process.run('openssl', [
      'x509',
      '-in',
      certificate,
      '-outform',
      'DER',
      '-out',
      der,
    ]);

    if (converted.exitCode != 0) {
      throw StateError('DER conversion: ${converted.stderr}');
    }

    fingerprint = sha256.convert(await File(der).readAsBytes()).toString();

    final context = SecurityContext()
      ..useCertificateChain(certificate)
      ..usePrivateKey(privateKey);

    server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      context,
    );

    server!.listen((request) async {
      if (request.uri.path != '/pair' ||
          request.uri.queryParameters['token'] != 'local-test-token') {
        request.response.statusCode = HttpStatus.forbidden;
        await request.response.close();
        return;
      }

      final socket = await WebSocketTransformer.upgrade(request);
      sockets.add(socket);

      socket.listen((message) {
        if (message is String) messages.add(message);
      });

      if (!connected.isCompleted) connected.complete();
    });
  }

  String qr({String? overrideFingerprint}) => Uri(
    scheme: 'b74-live',
    host: 'pair',
    queryParameters: {
      'v': '1',
      'host': '127.0.0.1',
      'port': '${server!.port}',
      'token': 'local-test-token',
      'sha256': overrideFingerprint ?? fingerprint,
    },
  ).toString();

  Future<void> stop() async {
    for (final socket in sockets) {
      await socket.close();
    }
    await server?.close(force: true);
    await directory.delete(recursive: true);
  }
}

Map<String, dynamic> _group(
  String kind, {
  required int startingScore,
  String checkIn = 'straight',
  String checkOut = 'double',
}) => {
  'startingScore': startingScore,
  'bestOf': kind == 'beer' ? 1 : 3,
  'checkIn': checkIn,
  'checkOut': checkOut,
  'startPolicy': 'fixedHome',
  'bullDecidingLeg': false,
  'winPoints': 1,
};

Map<String, dynamic> _side(String side, int count, int base) => {
  'teamId': side,
  'teamName': side,
  'players': List.generate(
    count,
    (i) => {
      'playerId': '$side-$i',
      'name': '$side speler $i',
      'bondNumber': '${base + i}',
      'position': i + 1,
    },
  ),
};

Map<String, dynamic> _packet(
  String gameId, {
  required bool beer,
  required int score,
  String checkIn = 'straight',
  String checkOut = 'double',
}) {
  return {
    'type': B74TeamMatchContract.type,
    'version': B74TeamMatchContract.version,
    'matchId': 'match-$gameId',
    'gameId': gameId,
    'revision': 1,
    'kind': beer ? 'beer1001' : 'doubles701',
    'slot': 1,
    'startingScore': score,
    'bestOf': beer ? 1 : 3,
    'checkIn': checkIn,
    'startPolicy': 'home',
    'home': _side('home', beer ? 4 : 2, 100),
    'away': _side('away', beer ? 4 : 2, 200),
    'matchRules': B74MatchRulesContract.create(
      matchId: 'match-$gameId',
      matchType: 'regular',
      snapshot: {
        'version': 1,
        'singles': _group('singles', startingScore: 501),
        'doubles': _group(
          'doubles',
          startingScore: beer ? 701 : score,
          checkIn: beer ? 'straight' : checkIn,
          checkOut: beer ? 'double' : checkOut,
        ),
        'beer': _group(
          'beer',
          startingScore: beer ? score : 1001,
          checkIn: beer ? checkIn : 'straight',
          checkOut: beer ? checkOut : 'double',
        ),
      },
    ),
  };
}

Future<B74DoublesSession> _seed(
  String gameId, {
  required bool beer,
  required int score,
  String checkIn = 'straight',
  String checkOut = 'double',
}) async {
  final raw = B74TeamMatchContract.encode(
    _packet(
      gameId,
      beer: beer,
      score: score,
      checkIn: checkIn,
      checkOut: checkOut,
    ),
  );
  await DbHelper.instance.receiveCompetitionTeamMatch(raw);
  final session = await B74DoublesSession.load(gameId);
  await session.confirmStarter(0);
  return B74DoublesSession.load(gameId);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('B74 Live TV regression', () {
    late _LocalTvReceiver receiver;

    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({});
      expect(B74OnlineLive.instance.enabled, isFalse);

      await B74LiveTv.instance.disconnect();

      receiver = _LocalTvReceiver();
      await receiver.start();
    });

    tearDown(() async {
      await B74LiveTv.instance.disconnect();
      await receiver.stop();
    });

    test('WSS accepts the correct certificate fingerprint', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        await B74LiveTv.instance.connect(receiver.qr());

        await receiver.connected.future.timeout(const Duration(seconds: 5));

        expect(B74LiveTv.instance.connected, isTrue);
        expect(receiver.sockets, hasLength(1));
      }, _LoopbackHttpOverrides());
    });

    test('WSS rejects an incorrect certificate fingerprint', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final wrongFingerprint = List.filled(64, '0').join();

        await expectLater(
          B74LiveTv.instance.connect(
            receiver.qr(overrideFingerprint: wrongFingerprint),
          ),
          throwsA(anything),
        );

        expect(B74LiveTv.instance.connected, isFalse);
        expect(receiver.sockets, isEmpty);
      }, _LoopbackHttpOverrides());
    });
  });

  group('Team snapshot regression', () {
    useInMemoryDatabase();

    late _LocalTvReceiver receiver;

    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({});
      expect(B74OnlineLive.instance.enabled, isFalse);
      await B74LiveTv.instance.disconnect();

      receiver = _LocalTvReceiver();
      await receiver.start();

      await HttpOverrides.runWithHttpOverrides(() async {
        await B74LiveTv.instance.connect(receiver.qr());
      }, _LoopbackHttpOverrides());
    });

    tearDown(() async {
      await B74LiveTv.instance.disconnect();
      await receiver.stop();
    });

    Future<Map<String, dynamic>> publish(B74DoublesSession session) async {
      final count = receiver.messages.length;

      B74LiveTv.instance.attachDoubles(
        session,
        homeTeam: 'Home',
        awayTeam: 'Away',
        homePlayers: List.generate(session.playersPerTeam, (i) => 'Home $i'),
        awayPlayers: List.generate(session.playersPerTeam, (i) => 'Away $i'),
      );

      final deadline = DateTime.now().add(const Duration(seconds: 5));

      while (receiver.messages.length <= count) {
        if (DateTime.now().isAfter(deadline)) {
          throw StateError('Expected TV snapshot not received');
        }

        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      final envelope =
          jsonDecode(receiver.messages.last) as Map<String, dynamic>;

      expect(envelope['protocol'], 'b74.live.score');
      expect(envelope['version'], 1);
      expect(envelope['type'], 'score.snapshot');

      return envelope['payload'] as Map<String, dynamic>;
    }

    Map<String, dynamic> stats(Map<String, dynamic> payload, int team) {
      final sides = payload['sides'] as List;
      return (sides[team] as Map)['stats'] as Map<String, dynamic>;
    }

    void expectStats(
      Map<String, dynamic> payload,
      int team, {
      required double? average,
      required double? firstNine,
      required List<int> lastThree,
    }) {
      final actual = stats(payload, team);

      expect(
        actual['threeDartAverage'],
        average == null ? isNull : closeTo(average, 0.000001),
      );

      expect(
        actual['firstNineAverage'],
        firstNine == null ? isNull : closeTo(firstNine, 0.000001),
      );

      expect(actual['lastThreeVisits'], lastThree);
    }

    Future<B74DoublesSession> visit(
      B74DoublesSession session,
      int score, {
      bool checkout = false,
      int? checkoutDart,
    }) async {
      await session.completeVisit(
        score: score,
        validCheckout: checkout,
        checkoutDart: checkoutDart,
      );

      return B74DoublesSession.load(session.gameId);
    }

    test(
      '701 current-leg stats reset and restore across leg boundary',
      () async {
        var session = await _seed('live-701-leg', beer: false, score: 701);

        var payload = await publish(session);

        expectStats(payload, 0, average: null, firstNine: null, lastThree: []);

        for (final score in [180, 60, 180, 60, 180, 60]) {
          session = await visit(session, score);
          payload = await publish(session);
        }

        expectStats(
          payload,
          0,
          average: 180,
          firstNine: 180,
          lastThree: [180, 180, 180],
        );

        expectStats(
          payload,
          1,
          average: 60,
          firstNine: 60,
          lastThree: [60, 60, 60],
        );

        session = await visit(session, 121);
        payload = await publish(session);

        expectStats(
          payload,
          0,
          average: 165.25,
          firstNine: 180,
          lastThree: [121, 180, 180],
        );

        session = await visit(session, 60);
        await publish(session);

        session = await visit(session, 40, checkout: true, checkoutDart: 1);

        expect(session.engine.leg, 2);

        payload = await publish(session);

        for (final team in [0, 1]) {
          expectStats(
            payload,
            team,
            average: null,
            firstNine: null,
            lastThree: [],
          );
        }

        expect(stats(payload, 0)['oneEighties'], 3);
        expect(stats(payload, 0)['highestVisit'], 180);
        expect(stats(payload, 0)['dartsThrown'], 13);

        await session.undoLastVisit();
        session = await B74DoublesSession.load(session.gameId);

        expect(session.engine.leg, 1);

        payload = await publish(session);

        expectStats(
          payload,
          0,
          average: 165.25,
          firstNine: 180,
          lastThree: [121, 180, 180],
        );

        session = await visit(session, 40, checkout: true, checkoutDart: 1);

        await publish(session);

        await session.confirmStarter(1);
        session = await B74DoublesSession.load(session.gameId);

        await publish(session);

        session = await visit(session, 45);
        payload = await publish(session);

        expectStats(payload, 1, average: 45, firstNine: 45, lastThree: [45]);

        session = await visit(session, 81);
        payload = await publish(session);

        expectStats(payload, 0, average: 81, firstNine: 81, lastThree: [81]);

        expect(stats(payload, 0)['oneEighties'], 3);

        await session.undoLastVisit();
        session = await B74DoublesSession.load(session.gameId);
        payload = await publish(session);

        expectStats(payload, 0, average: null, firstNine: null, lastThree: []);
      },
    );

    test('701 correction updates current-leg snapshot', () async {
      var session = await _seed('live-701-correction', beer: false, score: 701);

      await publish(session);

      session = await visit(session, 60);
      await publish(session);

      session = await visit(session, 45);
      await publish(session);

      session = await visit(session, 90);
      var payload = await publish(session);

      expectStats(payload, 0, average: 75, firstNine: 75, lastThree: [90, 60]);

      final target = session.correctableVisits.first.sequence;

      await session.correctVisit(target, score: 120);
      session = await B74DoublesSession.load(session.gameId);

      payload = await publish(session);

      expectStats(payload, 0, average: 90, firstNine: 90, lastThree: [120, 60]);

      expect(payload['celebration'], isNull);
    });

    test('701 existing 180 trigger remains functional', () async {
      var session = await _seed('live-701-180', beer: false, score: 701);

      await publish(session);

      session = await visit(session, 180);
      var payload = await publish(session);

      expect(payload['celebration'], {'type': '180', 'trigger': true});

      session = await visit(session, 60);
      payload = await publish(session);

      expect(payload['celebration'], isNull);
    });

    test('1001 team statistics, 180 and undo', () async {
      var session = await _seed('live-1001-undo', beer: true, score: 1001);

      var payload = await publish(session);

      expect((payload['game'] as Map)['mode'], 'BEERGAME_1001');

      session = await visit(session, 180);
      payload = await publish(session);

      expect(payload['celebration'], {'type': '180', 'trigger': true});

      session = await visit(session, 45);
      await publish(session);

      session = await visit(session, 60);
      payload = await publish(session);

      expectStats(
        payload,
        0,
        average: 120,
        firstNine: 120,
        lastThree: [60, 180],
      );

      await session.undoLastVisit();
      session = await B74DoublesSession.load(session.gameId);

      payload = await publish(session);

      expectStats(payload, 0, average: 180, firstNine: 180, lastThree: [180]);

      expect(payload['celebration'], isNull);
    });

    for (final beer in [false, true]) {
      final score = beer ? 1001 : 701;

      test('$score manual clear, reconnect and resume', () async {
        var session = await _seed(
          'live-$score-clear',
          beer: beer,
          score: score,
        );

        await publish(session);

        session = await visit(session, 180);
        final before = await publish(session);

        expect(before['displayState'], 'LIVE');
        expect(before['celebration'], isNotNull);

        final eventsBefore = List<String>.of(session.events);
        final sidesBefore = jsonEncode(before['sides']);

        Future<Map<String, dynamic>> waitForWaiting(int previousCount) async {
          final deadline = DateTime.now().add(const Duration(seconds: 5));

          while (receiver.messages.length <= previousCount) {
            if (DateTime.now().isAfter(deadline)) {
              throw StateError('Waiting snapshot not received');
            }
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }

          final envelope =
              jsonDecode(receiver.messages.last) as Map<String, dynamic>;

          expect(envelope['protocol'], 'b74.live.score');
          expect(envelope['version'], 1);
          expect(envelope['type'], 'score.snapshot');

          final payload = envelope['payload'] as Map<String, dynamic>;

          expect(payload['displayState'], 'WAITING');
          expect(payload['activeSideId'], isNull);
          expect(payload['activePlayerName'], isEmpty);
          expect(payload['celebration'], isNull);
          expect((payload['game'] as Map)['bestOf'], isNull);

          for (final side in payload['sides'] as List) {
            expect(side['remaining'], 0);
            expect(side['legsWon'], 0);
            expect(side['displayName'], isEmpty);
            expect(side['playerNames'], isEmpty);

            final stats = side['stats'] as Map;
            expect(stats['firstNineAverage'], isNull);
            expect(stats['threeDartAverage'], isNull);
            expect(stats['lastThreeVisits'], isEmpty);
            expect(stats['dartsThrown'], 0);
            expect(stats['oneEighties'], 0);
          }

          return payload;
        }

        final count = receiver.messages.length;

        B74LiveTv.instance.clearPresentations();

        await waitForWaiting(count);

        expect(B74LiveTv.instance.connected, isTrue);
        expect(receiver.sockets, hasLength(1));

        final refreshCount = receiver.messages.length;

        B74LiveTv.instance.refreshClearedPresentations();

        await waitForWaiting(refreshCount);

        await B74LiveTv.instance.disconnect();

        receiver.messages.clear();

        await HttpOverrides.runWithHttpOverrides(() async {
          await B74LiveTv.instance.connect(receiver.qr());
        }, _LoopbackHttpOverrides());

        await waitForWaiting(0);

        final restored = await B74DoublesSession.load(session.gameId);

        expect(restored.events, eventsBefore);

        final resumed = await publish(restored);

        expect(resumed['displayState'], 'LIVE');
        expect(jsonEncode(resumed['sides']), sidesBefore);
        expect(resumed['celebration'], isNull);
        expect(B74LiveTv.instance.connected, isTrue);
      });
    }

    test('1001 completed match retains final-leg statistics', () async {
      var session = await _seed('live-1001-final', beer: true, score: 1001);

      await publish(session);

      for (final score in [
        180,
        60,
        180,
        60,
        180,
        60,
        180,
        60,
        180,
        60,
        61,
        60,
      ]) {
        session = await visit(session, score);
        await publish(session);
      }

      session = await visit(session, 40, checkout: true, checkoutDart: 1);

      final payload = await publish(session);

      expect(payload['displayState'], 'MATCH_COMPLETE');
      expect(session.engine.winner, 0);

      expectStats(
        payload,
        0,
        average: 3003 / 19,
        firstNine: 180,
        lastThree: [40, 61, 180],
      );

      expect(stats(payload, 0)['oneEighties'], 5);
      expect(stats(payload, 0)['dartsThrown'], 19);
    });
  });

  group('Singles snapshot regression', () {
    useInMemoryDatabase();

    late _LocalTvReceiver receiver;
    late GameProvider provider;

    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({});
      expect(B74OnlineLive.instance.enabled, isFalse);
      await B74LiveTv.instance.disconnect();

      receiver = _LocalTvReceiver();
      await receiver.start();

      await HttpOverrides.runWithHttpOverrides(() async {
        await B74LiveTv.instance.connect(receiver.qr());
      }, _LoopbackHttpOverrides());

      provider = GameProvider();
    });

    tearDown(() async {
      await B74LiveTv.instance.disconnect();
      provider.dispose();
      await receiver.stop();
    });

    Map<String, dynamic> payload() {
      final envelope =
          jsonDecode(receiver.messages.last) as Map<String, dynamic>;

      expect(envelope['protocol'], 'b74.live.score');
      expect(envelope['version'], 1);
      expect(envelope['type'], 'score.snapshot');

      return envelope['payload'] as Map<String, dynamic>;
    }

    Future<void> waitForSnapshot(
      bool Function(Map<String, dynamic>) predicate,
    ) async {
      final deadline = DateTime.now().add(const Duration(seconds: 5));

      while (true) {
        if (receiver.messages.isNotEmpty && predicate(payload())) {
          return;
        }

        if (DateTime.now().isAfter(deadline)) {
          throw StateError(
            'Expected singles snapshot not received: '
            '${receiver.messages}',
          );
        }

        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    Map<String, dynamic> side(Map<String, dynamic> p, int index) =>
        (p['sides'] as List)[index] as Map<String, dynamic>;

    Map<String, dynamic> stats(Map<String, dynamic> p, int index) =>
        side(p, index)['stats'] as Map<String, dynamic>;

    void expectStats(
      int index, {
      required double? average,
      required double? firstNine,
      required List<int> lastThree,
    }) {
      final actual = stats(payload(), index);

      expect(
        actual['threeDartAverage'],
        average == null ? isNull : closeTo(average, 0.000001),
      );

      expect(
        actual['firstNineAverage'],
        firstNine == null ? isNull : closeTo(firstNine, 0.000001),
      );

      expect(actual['lastThreeVisits'], lastThree);
    }

    Future<void> darts(List<(int, int)> hits) async {
      for (final hit in hits) {
        await provider.tapField(hit.$1, hit.$2);
      }
    }

    test('501 statistics follow the current leg and undo', () async {
      final players = await insertPlayers(['Home', 'Away']);

      await provider.startGame(
        Game(
          startScore: 501,
          legs: 2,
          sets: 1,
          checkoutMode: CheckoutMode.doubleOut,
          createdAt: DateTime.now(),
          startingOrder: StartingOrder.fixed,
        ),
        players,
      );

      B74LiveTv.instance.attachGame(provider);

      await waitForSnapshot((p) => side(p, 0)['remaining'] == 501);

      expectStats(0, average: null, firstNine: null, lastThree: []);

      // Home: 180. Away: 60.
      await darts([(20, 3), (20, 3), (20, 3)]);

      await waitForSnapshot(
        (p) => stats(p, 0)['lastThreeVisits'].toString() == '[180]',
      );

      expectStats(0, average: 180, firstNine: 180, lastThree: [180]);

      await darts([(20, 1), (20, 1), (20, 1)]);

      await waitForSnapshot(
        (p) => stats(p, 1)['lastThreeVisits'].toString() == '[60]',
      );

      // Home: another 180, leaving 141.
      await darts([(20, 3), (20, 3), (20, 3)]);

      await waitForSnapshot(
        (p) => stats(p, 0)['lastThreeVisits'].toString() == '[180, 180]',
      );

      await darts([(20, 1), (20, 1), (20, 1)]);

      // Home: T20, T19, D12 = 141.
      await darts([(20, 3), (19, 3), (12, 2)]);

      expect(provider.currentLeg, 2);

      await waitForSnapshot(
        (p) =>
            side(p, 0)['legsWon'] == 1 &&
            stats(p, 0)['threeDartAverage'] == null,
      );

      for (final index in [0, 1]) {
        expectStats(index, average: null, firstNine: null, lastThree: []);
      }

      expect(stats(payload(), 0)['oneEighties'], 2);
      expect(stats(payload(), 0)['dartsThrown'], 9);

      await provider.undoLastDart();

      expect(provider.currentLeg, 1);

      await waitForSnapshot(
        (p) => stats(p, 0)['lastThreeVisits'].toString() == '[180, 180]',
      );

      expectStats(0, average: 180, firstNine: 180, lastThree: [180, 180]);

      // Second-leg verification.
      await provider.redoLastDart();

      expect(provider.currentLeg, 2);

      await waitForSnapshot(
        (p) =>
            stats(p, 0)['threeDartAverage'] == null &&
            stats(p, 1)['threeDartAverage'] == null,
      );

      final first = provider.currentPlayerIndex;
      final second = first == 0 ? 1 : 0;

      await darts([(20, 1), (20, 1), (20, 1)]);

      await waitForSnapshot(
        (p) => stats(p, first)['lastThreeVisits'].toString() == '[60]',
      );

      expectStats(first, average: 60, firstNine: 60, lastThree: [60]);

      await darts([(20, 3), (20, 3), (20, 3)]);

      await waitForSnapshot(
        (p) => stats(p, second)['lastThreeVisits'].toString() == '[180]',
      );

      expectStats(second, average: 180, firstNine: 180, lastThree: [180]);

      expect(payload()['celebration'], {'type': '180', 'trigger': true});

      // Re-establish the secure connection using the same game.
      await B74LiveTv.instance.disconnect();

      receiver.messages.clear();

      await HttpOverrides.runWithHttpOverrides(() async {
        await B74LiveTv.instance.connect(receiver.qr(), provider);
      }, _LoopbackHttpOverrides());

      await waitForSnapshot(
        (p) =>
            stats(p, first)['lastThreeVisits'].toString() == '[60]' &&
            stats(p, second)['lastThreeVisits'].toString() == '[180]',
      );

      expectStats(first, average: 60, firstNine: 60, lastThree: [60]);

      expectStats(second, average: 180, firstNine: 180, lastThree: [180]);

      expect(payload()['celebration'], isNull);

      // Continue the second leg after reconnect.
      await darts([(20, 3), (20, 3), (20, 3)]);

      await waitForSnapshot(
        (p) => stats(p, first)['lastThreeVisits'].toString() == '[180, 60]',
      );

      expectStats(first, average: 120, firstNine: 120, lastThree: [180, 60]);

      // Second player: 180 + 180 = 360.
      await darts([(20, 3), (20, 3), (20, 3)]);

      await waitForSnapshot(
        (p) => stats(p, second)['lastThreeVisits'].toString() == '[180, 180]',
      );

      // First player: 60 + 180 + 180 = 420.
      await darts([(20, 3), (20, 3), (20, 3)]);

      await waitForSnapshot(
        (p) =>
            stats(p, first)['lastThreeVisits'].toString() == '[180, 180, 60]',
      );

      expectStats(
        first,
        average: 140,
        firstNine: 140,
        lastThree: [180, 180, 60],
      );

      // Second player: 141 remaining, score 60.
      await darts([(20, 1), (20, 1), (20, 1)]);

      await waitForSnapshot(
        (p) =>
            stats(p, second)['lastThreeVisits'].toString() == '[60, 180, 180]',
      );

      // First player: 81 remaining. T20 + T20 causes bust.
      await darts([(20, 3), (20, 3)]);

      await waitForSnapshot(
        (p) => stats(p, first)['lastThreeVisits'].toString() == '[0, 180, 180]',
      );

      expectStats(
        first,
        average: 420 * 3 / 11,
        firstNine: 140,
        lastThree: [0, 180, 180],
      );
    });

    test('501 manual clear, reconnect and resume', () async {
      await provider.startGame(
        Game(
          startScore: 501,
          legs: 2,
          sets: 1,
          checkoutMode: CheckoutMode.doubleOut,
          createdAt: DateTime.now(),
          startingOrder: StartingOrder.fixed,
        ),
        await insertPlayers(['Home', 'Away']),
      );

      B74LiveTv.instance.attachGame(provider);

      await waitForSnapshot((p) => side(p, 0)['remaining'] == 501);

      await darts([(20, 3), (20, 3), (20, 3)]);

      await waitForSnapshot(
        (p) => (p['celebration'] as Map?)?['trigger'] == true,
      );

      await darts([(20, 1), (20, 1), (20, 1)]);

      await waitForSnapshot((p) => side(p, 1)['remaining'] == 441);

      final before = payload();
      final sidesBefore = jsonEncode(before['sides']);
      final gameIdBefore = provider.game!.id;
      final legBefore = provider.currentLeg;
      final throwsBefore = provider.allThrows().map((t) => t.id).toList();

      expect(side(before, 0)['remaining'], 321);
      expect(side(before, 1)['remaining'], 441);
      expect(before['displayState'], 'LIVE');

      void expectCleared() {
        final p = payload();

        expect(p['displayState'], 'WAITING');
        expect(p['activeSideId'], isNull);
        expect(p['activePlayerName'], isEmpty);
        expect(p['celebration'], isNull);
        expect((p['game'] as Map)['bestOf'], isNull);
        expect(p['sides'], hasLength(2));

        for (final index in [0, 1]) {
          final s = side(p, index);

          expect(s['remaining'], 0);
          expect(s['legsWon'], 0);
          expect(s['displayName'], isEmpty);
          expect(s['playerNames'], isEmpty);

          expectStats(index, average: null, firstNine: null, lastThree: []);

          expect(stats(p, index)['dartsThrown'], 0);
          expect(stats(p, index)['oneEighties'], 0);
        }
      }

      B74LiveTv.instance.clearPresentations();

      await waitForSnapshot((p) => p['displayState'] == 'WAITING');

      expectCleared();

      expect(B74LiveTv.instance.connected, isTrue);
      expect(receiver.sockets, hasLength(1));

      expect(provider.game!.id, gameIdBefore);
      expect(provider.currentLeg, legBefore);
      expect(provider.allThrows().map((t) => t.id).toList(), throwsBefore);

      await B74LiveTv.instance.disconnect();

      receiver.messages.clear();

      await HttpOverrides.runWithHttpOverrides(() async {
        await B74LiveTv.instance.connect(receiver.qr());
      }, _LoopbackHttpOverrides());

      await waitForSnapshot((p) => p['displayState'] == 'WAITING');

      expectCleared();

      B74LiveTv.instance.attachGame(provider);

      await waitForSnapshot((p) => p['displayState'] == 'LIVE');

      expect(jsonEncode(payload()['sides']), sidesBefore);
      expect(payload()['celebration'], isNull);

      expect(provider.game!.id, gameIdBefore);
      expect(provider.currentLeg, legBefore);
      expect(provider.allThrows().map((t) => t.id).toList(), throwsBefore);

      // Verify that scoring and new celebrations work after resuming.
      await darts([(20, 3), (20, 3), (20, 3)]);

      await waitForSnapshot(
        (p) =>
            side(p, 0)['remaining'] == 141 &&
            (p['celebration'] as Map?)?['trigger'] == true,
      );

      expect(stats(payload(), 0)['oneEighties'], 2);
      expectStats(0, average: 180, firstNine: 180, lastThree: [180, 180]);

      expect(B74LiveTv.instance.connected, isTrue);
    });

    test('501 celebration survives identical UI publication', () async {
      await provider.startGame(
        Game(
          startScore: 501,
          legs: 2,
          sets: 1,
          checkoutMode: CheckoutMode.doubleOut,
          createdAt: DateTime.now(),
          startingOrder: StartingOrder.fixed,
        ),
        await insertPlayers(['Home', 'Away']),
      );

      B74LiveTv.instance.attachGame(provider);

      await waitForSnapshot((p) => side(p, 0)['remaining'] == 501);

      await darts([(20, 3), (20, 3), (20, 3)]);

      await waitForSnapshot(
        (p) => (p['celebration'] as Map?)?['trigger'] == true,
      );

      expect(payload()['celebration'], {'type': '180', 'trigger': true});

      final count = receiver.messages.length;

      // Simulate repeated GameScreen post-frame attachment.
      for (var i = 0; i < 3; i++) {
        B74LiveTv.instance.attachGame(provider);
      }

      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(receiver.messages.length, count);

      expect(payload()['celebration'], {'type': '180', 'trigger': true});

      // The next registered visit must update the scoreboard normally.
      await darts([(20, 1), (20, 1), (20, 1)]);

      await waitForSnapshot(
        (p) => stats(p, 1)['lastThreeVisits'].toString() == '[60]',
      );

      expect(payload()['celebration'], isNull);

      // A genuinely new 180 must trigger again.
      await darts([(20, 3), (20, 3), (20, 3)]);

      await waitForSnapshot(
        (p) =>
            (p['celebration'] as Map?)?['trigger'] == true &&
            stats(p, 0)['oneEighties'] == 2,
      );

      expectStats(0, average: 180, firstNine: 180, lastThree: [180, 180]);
    });
  });
}
