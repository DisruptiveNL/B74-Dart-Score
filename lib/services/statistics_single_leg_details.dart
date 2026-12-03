import '../models/dart_throw.dart';

/// Builds optional leg details from ordered official Singles 501 visits.
/// No database, network or live-game side effects.
abstract final class StatisticsSingleLegDetails {
  static List<Map<String, dynamic>>? calculate({
    required List<DartThrow> throws,
    required int homePlayerId,
    required int awayPlayerId,
    required int homeLegs,
    required int awayLegs,
  }) {
    if (throws.isEmpty ||
        homePlayerId == awayPlayerId ||
        homeLegs < 0 ||
        awayLegs < 0) {
      return null;
    }

    final legs = <Map<String, dynamic>>[];
    var visits = <Map<String, dynamic>>[];

    var legNumber = 1;
    var homeRemaining = 501;
    var awayRemaining = 501;
    var homeWins = 0;
    var awayWins = 0;

    final gameId = throws.first.gameId;

    String? previousSide;
    var legFinished = false;

    for (final visit in throws) {
      if (visit.gameId != gameId ||
          visit.set != 1 ||
          visit.dartsUsed < 1 ||
          visit.dartsUsed > 3 ||
          visit.score < 0 ||
          visit.score > 180) {
        return null;
      }

      if (visit.leg != legNumber) {
        if (!legFinished || visit.leg != legNumber + 1) {
          return null;
        }

        legNumber++;
        homeRemaining = 501;
        awayRemaining = 501;
        previousSide = null;
        legFinished = false;
        visits = <Map<String, dynamic>>[];
      }

      if (legFinished) return null;

      final String side;

      if (visit.playerId == homePlayerId) {
        side = 'home';
      } else if (visit.playerId == awayPlayerId) {
        side = 'away';
      } else {
        return null;
      }

      if (side == previousSide) return null;

      final before = side == 'home' ? homeRemaining : awayRemaining;

      if (visit.remainingBefore != before) return null;

      final after = visit.remainingAfter;

      if (after < 0 || after > before || (visit.bust && visit.score != 0)) {
        return null;
      }

      final finished = !visit.bust && after == 0;

      var attempts = visit.actualCheckoutDarts;

      if (attempts != null &&
          (attempts < 0 ||
              attempts > visit.dartsUsed ||
              (finished && attempts == 0))) {
        attempts = null;
      }

      visits.add({
        'side': side,
        'score': visit.score,
        'darts': visit.dartsUsed,
        'remainingBefore': before,
        'remainingAfter': after,
        'bust': visit.bust,
        'checkoutDarts': attempts,
      });

      if (side == 'home') {
        homeRemaining = after;
      } else {
        awayRemaining = after;
      }

      previousSide = side;

      if (finished) {
        if (side == 'home') {
          homeWins++;
        } else {
          awayWins++;
        }

        legs.add({'leg': legNumber, 'winner': side, 'visits': visits});

        legFinished = true;
      }
    }

    if (!legFinished ||
        homeWins != homeLegs ||
        awayWins != awayLegs ||
        legs.length != homeLegs + awayLegs) {
      return null;
    }

    return legs;
  }
}
