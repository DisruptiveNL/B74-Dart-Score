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

    // Checkout attempt coverage is not yet verified.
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
      'checkoutDarts': null,
    };
  }
}
