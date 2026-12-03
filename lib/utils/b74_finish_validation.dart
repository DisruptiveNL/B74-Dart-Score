import '../models/game.dart';

/// Whether an X01 checkout can be completed with exactly [dartsUsed] darts.
/// Earlier darts may miss; the final dart must satisfy the checkout mode.
/// This validates feasibility, not the actual fields thrown.
bool b74CanFinishInDarts(int remaining, int dartsUsed, CheckoutMode mode) {
  if (remaining <= 0 || dartsUsed < 1 || dartsUsed > 3) return false;
  final scores = <int>{0, 25, 50};
  for (var n = 1; n <= 20; n++) {
    scores.addAll([n, n * 2, n * 3]);
  }
  final finishes = switch (mode) {
    CheckoutMode.straightOut => scores.where((s) => s > 0).toSet(),
    CheckoutMode.doubleOut => <int>{50, for (var n = 1; n <= 20; n++) n * 2},
    CheckoutMode.masterOut => <int>{
      50,
      for (var n = 1; n <= 20; n++) n * 2,
      for (var n = 1; n <= 20; n++) n * 3,
    },
  };
  var prefixes = <int>{0};
  for (var dart = 1; dart <= dartsUsed; dart++) {
    if (dart == dartsUsed) {
      return prefixes.any((prefix) => finishes.contains(remaining - prefix));
    }
    prefixes = {
      for (final prefix in prefixes)
        for (final score in scores) prefix + score,
    };
  }
  return false;
}

/// Valid finishing dart counts for the selected checkout mode.
List<int> b74PossibleFinishDarts(int remaining, CheckoutMode mode) => [
  for (var darts = 1; darts <= 3; darts++)
    if (b74CanFinishInDarts(remaining, darts, mode)) darts,
];

/// Possible numbers of actual finishing-double attempts.
///
/// Earlier darts can miss their intended target. Numeric visit input
/// cannot identify that target, so ambiguous cases remain selectable.
/// The successful final double always counts as one attempt.
List<int> b74PossibleDoubleAttempts(int remaining, int dartsUsed) {
  if (!b74CanFinishInDarts(remaining, dartsUsed, CheckoutMode.doubleOut)) {
    return const [];
  }

  final scores = <int>{0, 25, 50};
  final doubles = <int>{50, for (var n = 1; n <= 20; n++) n * 2};

  for (var n = 1; n <= 20; n++) {
    scores.addAll([n, n * 2, n * 3]);
  }

  final possible = <int>{};

  void walk(int rest, int dartsLeft, int attempts) {
    if (dartsLeft == 1) {
      if (doubles.contains(rest)) {
        possible.add(attempts + 1);
      }
      return;
    }

    for (final score in scores) {
      final next = rest - score;

      // A checkout or bust ends the visit immediately.
      if (next < 2) continue;

      // The dart may have been aimed at a scoring/setup field.
      walk(next, dartsLeft - 1, attempts);

      // At a finishing double, it may also have been an attempt
      // that missed the intended target.
      if (doubles.contains(rest)) {
        walk(next, dartsLeft - 1, attempts + 1);
      }
    }
  }

  walk(remaining, dartsUsed, 0);

  return possible.toList()..sort();
}

/// Possible finishing-double attempt counts for a numeric double-out visit.
///
/// An attempt means a dart aimed at the double that would finish the leg
/// at that moment. Bull 50 is a finishing double.
///
/// Numeric scores do not reveal intended targets. Therefore this function
/// returns all compatible attempt counts rather than guessing one.
///
/// A bust stores score zero, regardless of points hit before the bust.
/// The final dart must cause the bust; earlier darts must not end the visit.
///
/// An empty result means no physically compatible visit was found.
List<int> b74PossibleVisitDoubleAttempts({
  required int remaining,
  required int score,
  required int dartsUsed,
  required bool bust,
}) {
  if (remaining < 2 ||
      score < 0 ||
      score > 180 ||
      dartsUsed < 1 ||
      dartsUsed > 3) {
    return const [];
  }

  if (bust && score != 0) return const [];

  final checkout = !bust && score == remaining;

  if (!bust && !checkout && dartsUsed != 3) {
    return const [];
  }

  final target = remaining - score;

  if (!bust && !checkout && target < 2) {
    return const [];
  }

  if (checkout) {
    return b74PossibleDoubleAttempts(remaining, dartsUsed);
  }

  final scores = <int>{0, 25, 50};
  final doubles = <int>{50, for (var n = 1; n <= 20; n++) n * 2};

  final nonDoubleScores = <int>{0, 25};

  for (var n = 1; n <= 20; n++) {
    scores.addAll([n, n * 2, n * 3]);
    nonDoubleScores.addAll([n, n * 3]);
  }

  final possible = <int>{};

  void walk(int rest, int left, int attempts) {
    final atDouble = doubles.contains(rest);

    for (final hit in scores) {
      final next = rest - hit;

      if (left == 1) {
        if (bust) {
          final overshoot = next < 0;
          final leavesOne = next == 1;
          final wrongFinish = next == 0 && nonDoubleScores.contains(hit);

          if (overshoot || leavesOne || wrongFinish) {
            possible.add(attempts);

            if (atDouble) {
              possible.add(attempts + 1);
            }
          }
        } else if (next == target && next >= 2) {
          possible.add(attempts);

          if (atDouble) {
            possible.add(attempts + 1);
          }
        }

        continue;
      }

      // An earlier checkout or bust would already end the visit.
      if (next < 2) continue;

      if (!bust && next < target) continue;

      // A scoring or setup dart.
      walk(next, left - 1, attempts);

      // A possible missed attempt at the current finishing double.
      if (atDouble) {
        walk(next, left - 1, attempts + 1);
      }
    }
  }

  walk(remaining, dartsUsed, 0);

  return possible.toList()..sort();
}
