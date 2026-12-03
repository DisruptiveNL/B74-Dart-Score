import 'package:dartscore_app/models/dart_throw.dart';
import 'package:dartscore_app/services/statistics_single_leg_details.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  List<DartThrow> fixture() {
    final visits = <DartThrow>[];

    void add(
      int leg,
      int player,
      int before,
      int score, {
      int darts = 3,
      bool bust = false,
      int? attempts,
    }) {
      visits.add(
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
          ).add(Duration(seconds: visits.length)),
          bust: bust,
          actualCheckoutDarts: attempts,
        ),
      );
    }

    void playLeg(int leg, int winner) {
      final loser = winner == 1 ? 2 : 1;

      add(leg, winner, 501, 180, attempts: 0);
      add(leg, loser, 501, 100, attempts: 0);

      add(leg, winner, 321, 180, attempts: 0);
      add(leg, loser, 401, 100, attempts: 0);

      add(leg, winner, 141, 101, attempts: 0);
      add(leg, loser, 301, 100, attempts: 0);

      add(leg, winner, 40, 0, darts: 2, bust: true, attempts: 2);

      add(leg, loser, 201, 100, attempts: 0);

      add(leg, winner, 40, 40, darts: 1, attempts: leg == 2 ? null : 1);
    }

    playLeg(1, 1);
    playLeg(2, 2);
    playLeg(3, 1);

    return visits;
  }

  List<Map<String, dynamic>>? calculate(
    List<DartThrow> visits, {
    int homeLegs = 2,
    int awayLegs = 1,
  }) => StatisticsSingleLegDetails.calculate(
    throws: visits,
    homePlayerId: 1,
    awayPlayerId: 2,
    homeLegs: homeLegs,
    awayLegs: awayLegs,
  );

  test('LEG-01: complete single preserves all three legs', () {
    final result = calculate(fixture())!;

    expect(result.length, 3);
    expect(result.map((l) => l['leg']), [1, 2, 3]);
    expect(result.map((l) => l['winner']), ['home', 'away', 'home']);

    for (final leg in result) {
      expect(leg['visits'], hasLength(9));
    }
  });

  test('LEG-02: each leg resets both players to 501', () {
    final result = calculate(fixture())!;

    for (final leg in result) {
      final visits = leg['visits'] as List;

      expect(visits[0]['remainingBefore'], 501);
      expect(visits[1]['remainingBefore'], 501);
    }

    expect(result[0]['visits'][0]['side'], 'home');
    expect(result[1]['visits'][0]['side'], 'away');
  });

  test('LEG-03: chronological visits and scores preserved', () {
    final visits = calculate(fixture())![0]['visits'] as List;

    expect(visits.map((v) => v['side']), [
      'home',
      'away',
      'home',
      'away',
      'home',
      'away',
      'home',
      'away',
      'home',
    ]);

    expect(visits[0]['score'], 180);
    expect(visits[0]['remainingAfter'], 321);
    expect(visits[4]['remainingAfter'], 40);
    expect(visits.last['remainingAfter'], 0);
  });

  test('LEG-04: bust retains remaining score and attempts', () {
    final bust = calculate(fixture())![0]['visits'][6];

    expect(bust['bust'], isTrue);
    expect(bust['score'], 0);
    expect(bust['darts'], 2);
    expect(bust['remainingBefore'], 40);
    expect(bust['remainingAfter'], 40);
    expect(bust['checkoutDarts'], 2);
  });

  test('LEG-05: unknown checkout coverage remains null', () {
    final result = calculate(fixture())!;

    expect(result[0]['visits'][8]['checkoutDarts'], 1);
    expect(result[1]['visits'][8]['checkoutDarts'], isNull);
    expect(result[2]['visits'][8]['checkoutDarts'], 1);
  });

  test('LEG-06: rejects inconsistent official result', () {
    expect(calculate(fixture(), homeLegs: 1, awayLegs: 2), isNull);
  });

  test('LEG-07: rejects incomplete final leg', () {
    final visits = fixture()..removeLast();

    expect(calculate(visits), isNull);
  });

  test('LEG-08: rejects missing source visit', () {
    final visits = fixture()..removeAt(2);

    expect(calculate(visits), isNull);
  });

  test('LEG-09: rejects incorrect chronological order', () {
    final visits = fixture();
    final first = visits[0];

    visits[0] = visits[2];
    visits[2] = first;

    expect(calculate(visits), isNull);
  });

  test('LEG-10: empty historical source has no leg details', () {
    expect(calculate([]), isNull);
  });

  test('LEG-11: excludes local identifiers from publication', () {
    final result = calculate(fixture())!;

    for (final leg in result) {
      for (final visit in leg['visits'] as List) {
        expect((visit as Map).keys.toSet(), {
          'side',
          'score',
          'darts',
          'remainingBefore',
          'remainingAfter',
          'bust',
          'checkoutDarts',
        });
      }
    }
  });
}
