import '../models/dart_throw.dart';
import '../utils/throw_stats.dart';

/// Supplemental statistics for official Singles 501 publication.
/// Does not modify competition results or live statistics.
abstract final class StatisticsSingleEnrichment {
  static Map<String, dynamic> calculate({
    required List<DartThrow> throws,
    required Map<String, dynamic> original,
  }) {
    if (throws.isEmpty) {
      throw StateError('Missing source visits');
    }

    final stats = ThrowStats.fromThrows(throws);

    // Never enrich a result using unrelated or incomplete source data.
    if (stats.totalVisits != original['visits'] ||
        stats.totalDarts != original['darts'] ||
        stats.totalScored != original['scored']) {
      throw StateError('Source statistics mismatch');
    }

    final sixties = throws
        .where((t) => !t.bust && t.score >= 60 && t.score <= 99)
        .length;

    // Publish a denominator only when every source visit has
    // reliable, explicitly recorded double-attempt coverage.
    int? actualCheckoutDarts = 0;

    for (final visit in throws) {
      final attempts = visit.actualCheckoutDarts;
      final finished = !visit.bust && visit.remainingAfter == 0;

      if (attempts == null ||
          attempts < 0 ||
          attempts > 3 ||
          attempts > visit.dartsUsed ||
          (finished && attempts == 0)) {
        actualCheckoutDarts = null;
        break;
      }

      actualCheckoutDarts = actualCheckoutDarts! + attempts;
    }

    return {
      'first9Scored': stats.first9Scored,
      'first9Darts': stats.first9Darts,
      'firstNineAverage': stats.first9Darts > 0
          ? stats.first9Scored * 3 / stats.first9Darts
          : 0.0,
      'sixties': sixties,
      'checkoutSuccesses': throws
          .where((t) => !t.bust && t.remainingAfter == 0)
          .length,
      'checkoutDarts': actualCheckoutDarts,
    };
  }
}
