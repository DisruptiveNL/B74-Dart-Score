import 'package:dartscore_app/models/dart_throw.dart';
import 'package:dartscore_app/services/statistics_single_enrichment.dart';
import 'package:flutter_test/flutter_test.dart';

DartThrow visit(
  int score, {
  int leg = 1,
  int darts = 3,
  int remaining = 501,
  bool bust = false,
  String? hits,
  int checkoutDarts = 0,
  int? actualCheckoutDarts,
}) {
  return DartThrow(
    gameId: 1,
    playerId: 1,
    score: score,
    dartsUsed: darts,
    leg: leg,
    set: 1,
    remainingBefore: remaining,
    thrownAt: DateTime.utc(2026, 1, 1),
    bust: bust,
    hitsJson: hits,
    checkoutDarts: checkoutDarts,
    actualCheckoutDarts: actualCheckoutDarts,
  );
}

Map<String, dynamic> calculate(List<DartThrow> throws, int darts, int scored) {
  return StatisticsSingleEnrichment.calculate(
    throws: throws,
    original: {'visits': throws.length, 'darts': darts, 'scored': scored},
  );
}

void main() {
  test('ENR-08: complete coverage publishes actual attempts', () {
    final result = calculate(
      [
        visit(180, actualCheckoutDarts: 0),
        visit(180, remaining: 321, actualCheckoutDarts: 0),
        visit(101, remaining: 141, actualCheckoutDarts: 0),
        visit(0, remaining: 40, actualCheckoutDarts: 3),
        visit(40, remaining: 40, darts: 2, actualCheckoutDarts: 2),
      ],
      14,
      501,
    );

    expect(result['checkoutSuccesses'], 1);
    expect(result['checkoutDarts'], 5);
  });

  test('ENR-09: incomplete coverage remains unknown', () {
    final result = calculate(
      [
        visit(0, remaining: 40),
        visit(40, remaining: 40, darts: 1, actualCheckoutDarts: 1),
      ],
      4,
      40,
    );

    expect(result['checkoutSuccesses'], 1);
    expect(result['checkoutDarts'], isNull);
  });

  test('ENR-10: known zero differs from unknown', () {
    final result = calculate([visit(100, actualCheckoutDarts: 0)], 3, 100);

    expect(result['checkoutSuccesses'], 0);
    expect(result['checkoutDarts'], 0);
  });

  test('ENR-11: bust attempts are included', () {
    final result = calculate(
      [
        visit(0, remaining: 40, darts: 2, bust: true, actualCheckoutDarts: 2),
        visit(40, remaining: 40, darts: 1, actualCheckoutDarts: 1),
      ],
      3,
      40,
    );

    expect(result['checkoutSuccesses'], 1);
    expect(result['checkoutDarts'], 3);
  });

  test('ENR-12: invalid attempts never produce a percentage', () {
    for (final attempts in [-1, 0, 2, 4]) {
      final result = calculate(
        [visit(40, remaining: 40, darts: 1, actualCheckoutDarts: attempts)],
        1,
        40,
      );

      expect(result['checkoutSuccesses'], 1);
      expect(result['checkoutDarts'], isNull);
    }
  });

  test('ENR-01: first nine resets for every leg', () {
    final result = calculate(
      [
        visit(60),
        visit(100),
        visit(140),
        visit(80),
        visit(45, leg: 2),
        visit(60, leg: 2),
        visit(85, leg: 2),
        visit(100, leg: 2),
      ],
      24,
      670,
    );

    expect(result['first9Scored'], 490);
    expect(result['first9Darts'], 18);
    expect(result['firstNineAverage'], closeTo(81.6666667, 0.000001));
  });

  test('ENR-02: actual darts and busts count in first nine', () {
    final result = calculate(
      [
        visit(180),
        visit(180),
        visit(141, darts: 3, remaining: 141),
        visit(60, leg: 2),
        visit(0, leg: 2, bust: true, darts: 1),
      ],
      13,
      561,
    );

    expect(result['first9Scored'], 561);
    expect(result['first9Darts'], 13);
    expect(result['firstNineAverage'], closeTo(561 * 3 / 13, 0.000001));
  });

  test('ENR-03: sixties are disjoint and exclude busts', () {
    final result = calculate(
      [
        visit(59),
        visit(60),
        visit(99),
        visit(100),
        visit(140),
        visit(180),
        visit(80, bust: true),
      ],
      21,
      638,
    );

    expect(result['sixties'], 2);
  });

  test('ENR-04: finishes known but checkout coverage unknown', () {
    final result = calculate(
      [visit(40, remaining: 40, darts: 1, checkoutDarts: 1)],
      1,
      40,
    );

    expect(result['checkoutSuccesses'], 1);
    expect(result['checkoutDarts'], isNull);
  });

  test('ENR-05: unverified hits never imply checkout coverage', () {
    final result = calculate(
      [
        visit(
          40,
          remaining: 40,
          darts: 1,
          hits: '[{"f":20,"m":2}]',
          checkoutDarts: 1,
        ),
      ],
      1,
      40,
    );

    expect(result['checkoutSuccesses'], 1);
    expect(result['checkoutDarts'], isNull);
  });

  test('ENR-06: missing source visits rejected', () {
    expect(() => calculate([], 0, 0), throwsStateError);
  });

  test('ENR-07: inconsistent source totals rejected', () {
    expect(() => calculate([visit(60)], 3, 100), throwsStateError);
  });
}
