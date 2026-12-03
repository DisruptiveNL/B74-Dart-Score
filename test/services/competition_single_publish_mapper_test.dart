import 'package:dartscore_app/models/dart_throw.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dartscore_app/services/competition_single_publish_mapper.dart';

void main() {
  Map<String, dynamic> stats() => {
    'visits': 12,
    'darts': 36,
    'scored': 501,
    'average3Dart': 41.75,
    'highestVisit': 140,
    'hundreds': 2,
    'oneForties': 1,
    'oneEighties': 0,
  };

  Map<String, dynamic> result() => {
    'type': 'b74.competition.single-result.v1',
    'version': 1,
    'resultId': 'match-1:single:2',
    'matchId': 'match-1',
    'slot': 2,
    'homePlayerId': 'home-1',
    'awayPlayerId': 'away-1',
    'homeLegs': 3,
    'awayLegs': 1,
    'winnerPlayerId': 'home-1',
    'statistics': {'home': stats(), 'away': stats()},
  };

  Map<String, dynamic>? map({
    String? division = 'Eredivisie',
    bool verified = true,
    String? homeBond = 'B001',
    String? awayBond = 'B002',
    String? matchType = 'regular',
    Map<String, dynamic>? source,
    List<DartThrow>? homeThrows,
    List<DartThrow>? awayThrows,
    List<DartThrow>? orderedThrows,
  }) => CompetitionSinglePublishMapper.map(
    completedResult: source ?? result(),
    division: division,
    matchType: matchType,
    homeBondNumber: homeBond,
    awayBondNumber: awayBond,
    officialMatchVerified: verified,
    homeThrows: homeThrows,
    awayThrows: awayThrows,
    orderedThrows: orderedThrows,
  );

  test('maps real completed single with stable event identity', () {
    final payload = map()!;
    expect(payload['eventType'], 'SINGLE_PUBLISH');
    expect(payload['eventId'], 'match-1:single:2:revision:1');
    expect(payload['officialMatch'], true);
    expect(payload['game']['result']['status'], 'completed');
    expect(payload['game']['players'][0]['bondNumber'], 'B001');
    expect(payload['game']['players'][0]['statistics']['oneForties'], 1);
    expect(
      payload['game']['players'][0]['statistics'].containsKey(
        'firstNineAverage',
      ),
      false,
    );
    expect(map(), payload);
  });

  test('requires separately verified official provenance', () {
    expect(map(verified: false), isNull);
  });

  for (final division in <String?>[
    null,
    '',
    ' TEST ',
    'Testklasse',
    'test - oefenwedstrijd',
  ]) {
    test(
      'excludes division $division',
      () => expect(map(division: division), isNull),
    );
  }

  test('excludes dummy and regulatory result', () {
    final regulatory = result()..['statistics'] = {'home': null, 'away': null};
    expect(map(source: regulatory), isNull);
    expect(map(homeBond: 'DUMMY'), isNull);
  });

  test('rejects unknown match type and missing bonds', () {
    expect(map(matchType: null), isNull);
    expect(map(homeBond: null), isNull);
    expect(map(awayBond: 'B001'), isNull);
  });

  test('rejects malformed real statistics instead of inventing values', () {
    final malformed = result();
    (malformed['statistics']['home'] as Map<String, dynamic>).remove('visits');
    expect(() => map(source: malformed), throwsFormatException);
  });

  List<DartThrow> visits(List<int> scores, int playerId) {
    return List.generate(scores.length, (index) {
      return DartThrow(
        gameId: 1,
        playerId: playerId,
        score: scores[index],
        dartsUsed: 3,
        leg: 1,
        set: 1,
        remainingBefore: 501,
        thrownAt: DateTime.utc(2026, 1, 1, 0, index),
      );
    });
  }

  final homeVisits = visits([
    140,
    100,
    100,
    60,
    41,
    10,
    10,
    10,
    10,
    10,
    5,
    5,
  ], 1);

  final awayVisits = visits([60, 60, 60, 140, 100, 100, 21, 0, 0, 0, 0, 0], 2);

  final correctedAwayVisits = visits([
    60,
    60,
    60,
    140,
    100,
    41,
    40,
    0,
    0,
    0,
    0,
    0,
  ], 2);

  test('MAP-ENR-01: enriches both players independently', () {
    final payload = map(
      homeThrows: homeVisits,
      awayThrows: correctedAwayVisits,
    )!;

    final home = payload['game']['players'][0]['statistics'];
    final away = payload['game']['players'][1]['statistics'];

    expect(home['first9Scored'], 340);
    expect(home['first9Darts'], 9);
    expect(home['firstNineAverage'], closeTo(340 / 3, 0.000001));
    expect(home['sixties'], 1);
    expect(home['checkoutSuccesses'], 0);
    expect(home['checkoutDarts'], isNull);

    expect(away['first9Scored'], 180);
    expect(away['first9Darts'], 9);
    expect(away['firstNineAverage'], 60);
    expect(away['sixties'], 3);
    expect(away['checkoutSuccesses'], 0);
    expect(away['checkoutDarts'], isNull);

    expect(home.containsKey('checkoutDarts'), isTrue);
    expect(away.containsKey('checkoutDarts'), isTrue);
  });

  test('MAP-ENR-02: preserves original publication fields', () {
    final original = map()!;
    final enriched = map(
      homeThrows: homeVisits,
      awayThrows: correctedAwayVisits,
    )!;

    for (final player in enriched['game']['players']) {
      final statistics = player['statistics'] as Map<String, dynamic>;
      for (final key in [
        'first9Scored',
        'first9Darts',
        'firstNineAverage',
        'sixties',
        'checkoutSuccesses',
        'checkoutDarts',
      ]) {
        statistics.remove(key);
      }
    }

    expect(enriched, original);
  });

  test('MAP-ENR-03: rejects incomplete enrichment source', () {
    expect(() => map(homeThrows: homeVisits), throwsStateError);

    expect(() => map(awayThrows: correctedAwayVisits), throwsStateError);
  });

  test('MAP-ENR-04: rejects inconsistent source statistics', () {
    expect(
      () => map(homeThrows: homeVisits, awayThrows: awayVisits),
      throwsStateError,
    );
  });

  test('MAP-ENR-05: preserves publication exclusions', () {
    expect(
      map(
        division: 'TEST',
        homeThrows: homeVisits,
        awayThrows: correctedAwayVisits,
      ),
      isNull,
    );

    expect(
      map(
        verified: false,
        homeThrows: homeVisits,
        awayThrows: correctedAwayVisits,
      ),
      isNull,
    );

    expect(
      map(
        homeBond: 'DUMMY',
        homeThrows: homeVisits,
        awayThrows: correctedAwayVisits,
      ),
      isNull,
    );
  });

  List<DartThrow> completeSingle() {
    final ordered = <DartThrow>[];

    void add(
      int leg,
      int player,
      int before,
      int score, {
      int darts = 3,
      int attempts = 0,
    }) {
      ordered.add(
        DartThrow(
          gameId: 1,
          playerId: player,
          score: score,
          dartsUsed: darts,
          leg: leg,
          set: 1,
          remainingBefore: before,
          thrownAt: DateTime.utc(
            2026,
            12,
            3,
          ).add(Duration(seconds: ordered.length)),
          actualCheckoutDarts: attempts,
        ),
      );
    }

    for (var leg = 1; leg <= 3; leg++) {
      final winner = leg == 2 ? 2 : 1;
      final loser = winner == 1 ? 2 : 1;

      add(leg, winner, 501, 180);
      add(leg, loser, 501, 100);

      add(leg, winner, 321, 180);
      add(leg, loser, 401, 100);

      add(leg, winner, 141, 101);
      add(leg, loser, 301, 100);

      add(leg, winner, 40, 40, darts: 1, attempts: 1);
    }

    return ordered;
  }

  Map<String, dynamic> sourceStats(List<DartThrow> visits) {
    final darts = visits.fold<int>(0, (sum, v) => sum + v.dartsUsed);

    final scored = visits.fold<int>(0, (sum, v) => sum + v.score);

    return {
      'visits': visits.length,
      'darts': darts,
      'scored': scored,
      'average3Dart': scored * 3 / darts,
      'highestVisit': visits
          .map((v) => v.score)
          .reduce((a, b) => a > b ? a : b),
      'hundreds': visits.where((v) => v.score >= 100 && v.score < 140).length,
      'oneForties': visits.where((v) => v.score >= 140 && v.score < 180).length,
      'oneEighties': visits.where((v) => v.score == 180).length,
    };
  }

  Map<String, dynamic> mapComplete({
    bool invalidOrder = false,
    bool includeDetails = true,
  }) {
    final ordered = completeSingle();

    final home = ordered.where((v) => v.playerId == 1).toList();

    final away = ordered.where((v) => v.playerId == 2).toList();

    final source = result()
      ..['homeLegs'] = 2
      ..['awayLegs'] = 1
      ..['statistics'] = {'home': sourceStats(home), 'away': sourceStats(away)};

    if (invalidOrder) {
      final first = ordered[0];
      ordered[0] = ordered[2];
      ordered[2] = first;
    }

    return map(
      source: source,
      homeThrows: home,
      awayThrows: away,
      orderedThrows: includeDetails ? ordered : null,
    )!;
  }

  test('MAP-LEG-01: publishes complete official leg details', () {
    final payload = mapComplete();
    final game = payload['game'];
    final details = game['result'];

    expect(payload['schemaVersion'], 1);
    expect(payload['eventId'], 'match-1:single:2:revision:1');
    expect(payload['officialMatch'], isTrue);

    expect(details['status'], 'completed');
    expect(details['homeLegs'], 2);
    expect(details['awayLegs'], 1);

    final legs = details['legs'] as List;

    expect(legs.length, 3);
    expect(legs.map((leg) => leg['winner']), ['home', 'away', 'home']);

    for (final leg in legs) {
      expect(leg['visits'], hasLength(7));
      expect(leg['visits'].last['remainingAfter'], 0);
    }

    final home = game['players'][0]['statistics'];
    final away = game['players'][1]['statistics'];

    expect(home['checkoutSuccesses'], 2);
    expect(home['checkoutDarts'], 2);

    expect(away['checkoutSuccesses'], 1);
    expect(away['checkoutDarts'], 1);

    expect(mapComplete(), payload);
  });

  test('MAP-LEG-02: invalid leg order preserves publication', () {
    final payload = mapComplete(invalidOrder: true);
    final original = mapComplete(includeDetails: false);

    expect(payload, original);
    expect(payload['game']['result'], {'status': 'completed'});
  });

  test('MAP-LEG-03: historical publication remains compatible', () {
    final payload = map()!;

    expect(payload['game']['result'], {'status': 'completed'});

    expect(payload['game']['result'].containsKey('legs'), isFalse);
  });
}
