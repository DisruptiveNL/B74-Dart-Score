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
  }) => CompetitionSinglePublishMapper.map(
    completedResult: source ?? result(),
    division: division,
    matchType: matchType,
    homeBondNumber: homeBond,
    awayBondNumber: awayBond,
    officialMatchVerified: verified,
    homeThrows: homeThrows,
    awayThrows: awayThrows,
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
}
