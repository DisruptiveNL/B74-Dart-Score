import 'package:dartscore_app/models/game.dart';
import 'package:dartscore_app/utils/b74_finish_validation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const mode = CheckoutMode.doubleOut;

  group('Smart checkout finishing darts', () {
    test('SMART-01: 40 allows all three finishing darts', () {
      expect(b74PossibleFinishDarts(40, mode), [1, 2, 3]);
    });

    test('SMART-02: bull allows all three finishing darts', () {
      expect(b74PossibleFinishDarts(50, mode), [1, 2, 3]);
    });

    test('SMART-03: 60 cannot finish with one dart', () {
      expect(b74PossibleFinishDarts(60, mode), [2, 3]);
    });

    test('SMART-04: 100 and 110 require at least two darts', () {
      expect(b74PossibleFinishDarts(100, mode), [2, 3]);
      expect(b74PossibleFinishDarts(110, mode), [2, 3]);
    });

    test('SMART-05: 120, 141 and 170 require three darts', () {
      for (final score in [120, 141, 170]) {
        expect(b74PossibleFinishDarts(score, mode), [3]);
      }
    });

    test('SMART-06: bogey numbers cannot finish', () {
      for (final score in [159, 162, 163, 165, 166, 168, 169]) {
        expect(b74PossibleFinishDarts(score, mode), isEmpty);
      }
    });

    test('SMART-07: straight-out remains supported', () {
      expect(b74PossibleFinishDarts(25, CheckoutMode.straightOut), [1, 2, 3]);
    });

    test('SMART-08: master-out remains supported', () {
      expect(b74PossibleFinishDarts(60, CheckoutMode.masterOut), [1, 2, 3]);
    });

    test('SMART-09: invalid remaining scores', () {
      for (final score in [-1, 0, 1, 171, 180]) {
        expect(b74PossibleFinishDarts(score, mode), isEmpty);
      }
    });
  });

  group('Smart actual double attempts', () {
    test('SMART-10: first dart checkout is one attempt', () {
      expect(b74PossibleDoubleAttempts(40, 1), [1]);
      expect(b74PossibleDoubleAttempts(50, 1), [1]);
    });

    test('SMART-11: second dart on 40 allows one or two', () {
      expect(b74PossibleDoubleAttempts(40, 2), [1, 2]);
    });

    test('SMART-12: third dart on 40 allows one to three', () {
      expect(b74PossibleDoubleAttempts(40, 3), [1, 2, 3]);
    });

    test('SMART-13: 100 with two darts has one attempt', () {
      expect(b74PossibleDoubleAttempts(100, 2), [1]);
    });

    test('SMART-14: 100 with three darts allows two attempts', () {
      expect(b74PossibleDoubleAttempts(100, 3), [1, 2]);
    });

    test('SMART-15: 170 has exactly one attempt', () {
      expect(b74PossibleDoubleAttempts(170, 3), [1]);
    });

    test('SMART-16: impossible finishes return no attempts', () {
      expect(b74PossibleDoubleAttempts(100, 1), isEmpty);
      expect(b74PossibleDoubleAttempts(170, 2), isEmpty);
      expect(b74PossibleDoubleAttempts(169, 3), isEmpty);
    });

    test('SMART-17: invalid dart counts return no attempts', () {
      expect(b74PossibleDoubleAttempts(40, 0), isEmpty);
      expect(b74PossibleDoubleAttempts(40, 4), isEmpty);
    });

    test('SMART-18: all valid finishes have valid attempt counts', () {
      for (var score = 2; score <= 180; score++) {
        for (var darts = 1; darts <= 3; darts++) {
          final valid = b74CanFinishInDarts(score, darts, mode);
          final attempts = b74PossibleDoubleAttempts(score, darts);

          expect(
            attempts.isNotEmpty,
            valid,
            reason: 'Score $score, darts $darts',
          );

          if (valid) {
            expect(attempts.first, 1);
            expect(attempts.every((n) => n >= 1 && n <= darts), isTrue);
          }
        }
      }
    });
  });
}
