import '../models/dart_throw.dart';
import 'statistics_single_enrichment.dart';
import 'statistics_single_leg_details.dart';
import 'competition_single_result_contract.dart';
import 'competition_statistics_policy.dart';

/// Pure P1.4a mapping only: no network, storage, or side effects.
///
/// [officialMatchVerified] must come from a trusted provenance check, not
/// merely from the division name or an unchecked field in an inbound packet.
abstract final class CompetitionSinglePublishMapper {
  static Map<String, dynamic>? map({
    required Map<String, dynamic> completedResult,
    required String? division,
    required String? matchType,
    required String? homeBondNumber,
    required String? awayBondNumber,
    required bool officialMatchVerified,
    int revision = 1,
    List<DartThrow>? homeThrows,
    List<DartThrow>? awayThrows,
    List<DartThrow>? orderedThrows,
  }) {
    if (!officialMatchVerified ||
        !CompetitionStatisticsPolicy.eligibleForStatisticsPublication(
          division,
        )) {
      return null;
    }
    if (matchType != 'regular' && matchType != 'cup') {
      return null;
    }
    if (revision < 1) throw const FormatException('Ongeldige revisie');
    CompetitionSingleResultContract.validate(completedResult);
    final stats = completedResult['statistics'] as Map<String, dynamic>;
    final home = stats['home'];
    final away = stats['away'];
    // Reglementaire dummy-resultaten bevatten geen echte spelstatistieken.
    if (home is! Map<String, dynamic> || away is! Map<String, dynamic>) {
      return null;
    }
    final homeBond = homeBondNumber?.trim();
    final awayBond = awayBondNumber?.trim();
    if (homeBond == null ||
        homeBond.isEmpty ||
        awayBond == null ||
        awayBond.isEmpty ||
        homeBond.toUpperCase() == 'DUMMY' ||
        awayBond.toUpperCase() == 'DUMMY' ||
        homeBond == awayBond) {
      return null;
    }

    if ((homeThrows == null) != (awayThrows == null)) {
      throw StateError('Incomplete single enrichment source');
    }

    Map<String, dynamic> playerStats(
      Map<String, dynamic> source,
      List<DartThrow>? throws,
    ) {
      final mapped = <String, dynamic>{};
      for (final field in [
        'visits',
        'darts',
        'scored',
        'highestVisit',
        'hundreds',
        'oneForties',
        'oneEighties',
      ]) {
        final value = source[field];
        if (value is! int || value < 0) {
          throw FormatException('Ongeldige statistiek: $field');
        }
        mapped[field] = value;
      }
      final average = source['average3Dart'];
      if (average is! num || !average.isFinite || average < 0) {
        throw const FormatException('Ongeldig 3-dartgemiddelde');
      }
      mapped['average3Dart'] = average.toDouble();
      // firstNineAverage is optional in the server contract. Dart Score's
      // persisted result does not currently include a first-nine average.
      if (throws != null) {
        mapped.addAll(
          StatisticsSingleEnrichment.calculate(
            throws: throws,
            original: mapped,
          ),
        );
      }
      return mapped;
    }

    final gameResult = <String, dynamic>{'status': 'completed'};

    if (orderedThrows != null &&
        homeThrows != null &&
        awayThrows != null &&
        homeThrows.isNotEmpty &&
        awayThrows.isNotEmpty) {
      final homeId = homeThrows.first.playerId;
      final awayId = awayThrows.first.playerId;

      final orderedHome = orderedThrows
          .where((t) => t.playerId == homeId)
          .toList();

      final orderedAway = orderedThrows
          .where((t) => t.playerId == awayId)
          .toList();

      bool sameVisits(List<DartThrow> a, List<DartThrow> b) {
        if (a.length != b.length) return false;

        for (var i = 0; i < a.length; i++) {
          if (!identical(a[i], b[i])) return false;
        }

        return true;
      }

      if (sameVisits(orderedHome, homeThrows) &&
          sameVisits(orderedAway, awayThrows)) {
        final homeLegs = completedResult['homeLegs'] as int;
        final awayLegs = completedResult['awayLegs'] as int;

        final legs = StatisticsSingleLegDetails.calculate(
          throws: orderedThrows,
          homePlayerId: homeId,
          awayPlayerId: awayId,
          homeLegs: homeLegs,
          awayLegs: awayLegs,
        );

        if (legs != null) {
          gameResult['homeLegs'] = homeLegs;
          gameResult['awayLegs'] = awayLegs;
          gameResult['legs'] = legs;
        }
      }
    }

    final matchId = completedResult['matchId'] as String;
    final slot = completedResult['slot'] as int;
    return {
      'schemaVersion': 1,
      'eventType': 'SINGLE_PUBLISH',
      'eventId': '$matchId:single:$slot:revision:$revision',
      'matchId': matchId,
      'revision': revision,
      'matchType': matchType,
      'division': division!.trim(),
      'officialMatch': true,
      'game': {
        'kind': 'single501',
        'slot': slot,
        'result': gameResult,
        'players': [
          {
            'playerId': completedResult['homePlayerId'],
            'bondNumber': homeBond,
            'statistics': playerStats(home, homeThrows),
          },
          {
            'playerId': completedResult['awayPlayerId'],
            'bondNumber': awayBond,
            'statistics': playerStats(away, awayThrows),
          },
        ],
      },
    };
  }
}
