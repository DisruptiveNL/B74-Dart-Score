import 'package:dartscore_app/utils/b74_finish_validation.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> attempts(
  int remaining,
  int score, {
  int darts = 3,
  bool bust = false,
}) => b74PossibleVisitDoubleAttempts(
  remaining: remaining,
  score: score,
  dartsUsed: darts,
  bust: bust,
);

void main() {
  group('Numeric visit double attempts', () {
    test('VISIT-01: 501 scoring visit has no attempts', () {
      expect(attempts(501, 180), [0]);
    });

    test('VISIT-02: 180 scoring visit has no attempts', () {
      expect(attempts(180, 100), [0]);
    });

    test('VISIT-03: 141 with zero scored has no attempts', () {
      expect(attempts(141, 0), [0]);
    });

    test('VISIT-04: 141 with 60 scored has no attempts', () {
      expect(attempts(141, 60), [0]);
    });

    test('VISIT-05: 141 with 101 scored allows one attempt', () {
      expect(attempts(141, 101), [0, 1]);
    });

    test('VISIT-06: 141 with 120 scored allows one attempt', () {
      expect(attempts(141, 120), [0, 1]);
    });

    test('VISIT-07: checkout 141 has one attempt', () {
      expect(attempts(141, 141), [1]);
    });

    test('VISIT-08: checkout 100 with two darts', () {
      expect(attempts(100, 100, darts: 2), [1]);
    });

    test('VISIT-09: checkout 100 with three darts', () {
      expect(attempts(100, 100), [1, 2]);
    });

    test('VISIT-10: 40 with zero scored allows zero to three', () {
      expect(attempts(40, 0), [0, 1, 2, 3]);
    });

    test('VISIT-11: first dart checkout 40', () {
      expect(attempts(40, 40, darts: 1), [1]);
    });

    test('VISIT-12: checkout 170', () {
      expect(attempts(170, 170), [1]);
    });

    test('VISIT-13: impossible checkout 169', () {
      expect(attempts(169, 169), isEmpty);
    });

    test('VISIT-14: bogey 169 with 120 scored', () {
      expect(attempts(169, 120), [0]);
    });

    test('VISIT-15: 170 with 120 scored allows one attempt', () {
      expect(attempts(170, 120), [0, 1]);
    });

    test('VISIT-16: 171 cannot reach a double before dart three', () {
      expect(attempts(171, 120), [0]);
    });

    test('VISIT-17: bull is a finishing double', () {
      expect(attempts(50, 0), [0, 1, 2, 3]);
    });

    test('VISIT-18: 60 with 20 scored allows two attempts', () {
      expect(attempts(60, 20), [0, 1, 2]);
    });

    test('VISIT-19: 41 with one scored allows two attempts', () {
      expect(attempts(41, 1), [0, 1, 2]);
    });

    test('VISIT-20: 40 with 39 scored must be bust', () {
      expect(attempts(40, 39), isEmpty);
    });

    test('VISIT-21: overscore without bust is invalid', () {
      expect(attempts(40, 60), isEmpty);
    });

    test('VISIT-22: non-finishing visit requires three darts', () {
      expect(attempts(100, 60, darts: 2), isEmpty);
    });

    test('VISIT-23: invalid numeric inputs', () {
      expect(attempts(1, 0), isEmpty);
      expect(attempts(40, -1), isEmpty);
      expect(attempts(501, 181), isEmpty);
      expect(attempts(40, 0, darts: 0), isEmpty);
      expect(attempts(40, 0, darts: 4), isEmpty);
    });
  });

  group('Bust visit double attempts', () {
    test('VISIT-24: bust on first dart at 40', () {
      expect(attempts(40, 0, darts: 1, bust: true), [0, 1]);
    });

    test('VISIT-25: bust on second dart at 40', () {
      expect(attempts(40, 0, darts: 2, bust: true), [0, 1, 2]);
    });

    test('VISIT-26: bust on third dart at 40', () {
      expect(attempts(40, 0, bust: true), [0, 1, 2, 3]);
    });

    test('VISIT-27: bust on first dart at 60', () {
      expect(attempts(60, 0, darts: 1, bust: true), [0]);
    });

    test('VISIT-28: bust on second dart at 100', () {
      expect(attempts(100, 0, darts: 2, bust: true), [0, 1]);
    });

    test('VISIT-29: bust on third dart at 141', () {
      expect(attempts(141, 0, bust: true), [0, 1]);
    });

    test('VISIT-30: bust at 501 is impossible', () {
      expect(attempts(501, 0, bust: true), isEmpty);
    });

    test('VISIT-31: bust cannot store positive score', () {
      expect(attempts(40, 20, bust: true), isEmpty);
    });

    test('VISIT-32: wrong finishing segment causes bust', () {
      expect(attempts(20, 0, darts: 1, bust: true), [0, 1]);
    });

    test('VISIT-33: impossible early bust', () {
      expect(attempts(141, 0, darts: 2, bust: true), isEmpty);
    });

    test('VISIT-34: bust at 171 has no double attempts', () {
      expect(attempts(171, 0, bust: true), [0]);
    });
  });

  group('Compatibility with existing checkout logic', () {
    test('VISIT-35: all checkout results remain identical', () {
      for (var remaining = 2; remaining <= 180; remaining++) {
        for (var darts = 1; darts <= 3; darts++) {
          expect(
            attempts(remaining, remaining, darts: darts),
            b74PossibleDoubleAttempts(remaining, darts),
            reason: 'Remaining $remaining, darts $darts',
          );
        }
      }
    });

    test('VISIT-36: all possible bust counts fit used darts', () {
      for (var remaining = 2; remaining <= 180; remaining++) {
        for (var darts = 1; darts <= 3; darts++) {
          final result = attempts(remaining, 0, darts: darts, bust: true);

          expect(result.every((n) => n >= 0 && n <= darts), isTrue);

          expect(result.toSet().length, result.length);
        }
      }
    });
  });
}
