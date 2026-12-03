import 'dart:convert';

import '../database/db_helper.dart';
import 'competition_match_catalog.dart';
import 'competition_single_publish_mapper.dart';
import 'competition_single_result_contract.dart';
import 'competition_statistics_policy.dart';

/// P1.4b.3a: local-only reconciliation of completed official singles.
///
/// No HTTP, no Dashboard coupling, and no changes to the competition result
/// lifecycle. A separate, explicitly approved step may activate delivery.
class StatisticsSinglePublishCoordinator {
  StatisticsSinglePublishCoordinator({
    DbHelper? database,
    CompetitionMatchCatalog? catalog,
  }) : _db = database ?? DbHelper.instance,
       _catalog = catalog ?? CompetitionMatchCatalog();

  final DbHelper _db;
  final CompetitionMatchCatalog _catalog;
  bool _running = false;

  /// Returns the number of eligible singles examined and queued.
  /// Already-queued identical revisions remain unchanged.
  Future<int> reconcileOnce() async {
    if (_running) return 0;
    _running = true;
    var queued = 0;
    try {
      // Inspect both active and archived matches. In addition,
      // inspect deletion receipts so an in-progress REMOVE/RETAIN cannot race
      // with new local publication. Do not delete any existing outbox entries.
      final matches = [
        ...await _catalog.load(),
        ...await _catalog.load(archived: true),
      ];
      final database = await _db.db;
      for (final match in matches) {
        if (!CompetitionStatisticsPolicy.eligibleForStatisticsPublication(
          match.division,
        )) {
          continue;
        }
        if (match.matchType != 'regular' && match.matchType != 'cup') continue;
        final tombstones = await database.query(
          'competition_deletion_tombstones',
          columns: ['match_id', 'retain_official_statistics'],
          where: 'match_id = ?',
          whereArgs: [match.id],
          limit: 1,
        );
        if (tombstones.isNotEmpty &&
            tombstones.single['retain_official_statistics'] != 1) {
          continue;
        }

        for (final single in match.singles) {
          try {
            final stored = await _db.competitionSingleResult(
              match.id,
              single.slot,
            );
            if (stored == null) continue;
            // ACKed competition results are still legitimate completed games.
            if (stored['status'] != 'completed' &&
                stored['status'] != 'archived') {
              continue;
            }
            final result = CompetitionSingleResultContract.decode(
              stored['payload'] as String,
            );
            if (result['matchId'] != match.id ||
                result['slot'] != single.slot ||
                result['homePlayerId'] != single.homeId ||
                result['awayPlayerId'] != single.awayId) {
              continue;
            }
            final existingOutbox = await database.query(
              'statistics_single_outbox',
              where: 'match_id = ? AND slot = ?',
              whereArgs: [match.id, single.slot],
              limit: 1,
            );

            // Existing publications belong to the durable outbox.
            // Never rebuild or revise them automatically.
            if (existingOutbox.isNotEmpty) continue;

            final gameId = await _db.competitionGameId(match.id, single.slot);
            if (gameId == null) continue;

            final game = await _db.getGame(gameId);
            if (game == null ||
                game.finishedAt == null ||
                game.startScore != 501 ||
                game.isTeamGame ||
                game.placementMode ||
                game.sets != 1) {
              continue;
            }

            Future<int> localId(String externalId, String? bondNumber) async {
              final rows = await database.query(
                'competition_player_links',
                columns: ['player_id', 'bond_number'],
                where: 'external_player_id = ?',
                whereArgs: [externalId],
              );

              if (rows.length != 1) {
                throw StateError('Missing competition player link');
              }

              final bond = bondNumber?.trim();

              if (bond == null || bond.isEmpty) {
                throw StateError('Missing competition bond number');
              }

              final playerId = rows.single['player_id'] as int;
              final linkedBond = rows.single['bond_number'];

              if (linkedBond != null && linkedBond != bond) {
                throw StateError('Competition bond number mismatch');
              }

              // A valid alias resolves to the same canonical local player.
              final canonical = await database.query(
                'competition_player_links',
                columns: ['player_id'],
                where: 'bond_number = ?',
                whereArgs: [bond],
              );

              if (canonical.length != 1 ||
                  canonical.single['player_id'] != playerId) {
                throw StateError('Competition player identity mismatch');
              }

              return playerId;
            }

            final home = await localId(single.homeId, single.homeBond);
            final away = await localId(single.awayId, single.awayBond);

            final participants = (await _db.getGamePlayerIds(gameId)).toSet();

            if (home == away ||
                participants.length != 2 ||
                !participants.contains(home) ||
                !participants.contains(away)) {
              continue;
            }

            final throws = await _db.getThrowsForGame(gameId);

            if (throws.any(
              (t) =>
                  t.gameId != gameId ||
                  (t.playerId != home && t.playerId != away),
            )) {
              continue;
            }

            final homeThrows = throws.where((t) => t.playerId == home).toList();
            final awayThrows = throws.where((t) => t.playerId == away).toList();

            int finishes(int playerId) => throws
                .where(
                  (t) =>
                      t.playerId == playerId &&
                      !t.bust &&
                      t.remainingAfter == 0,
                )
                .length;

            if (finishes(home) != result['homeLegs'] ||
                finishes(away) != result['awayLegs']) {
              continue;
            }

            final mapped = CompetitionSinglePublishMapper.map(
              completedResult: result,
              division: match.division,
              matchType: match.matchType,
              homeBondNumber: single.homeBond,
              awayBondNumber: single.awayBond,
              officialMatchVerified: true,
              revision: 1,
              homeThrows: homeThrows,
              awayThrows: awayThrows,
              orderedThrows: throws,
            );
            if (mapped == null) continue;
            // The mapper creates a JSON-compatible object; encode it exactly
            // once for durable, byte-stable retries.
            await _db.enqueueStatisticsSingle(
              matchId: match.id,
              slot: single.slot,
              revision: mapped['revision'] as int,
              payload: jsonEncode(mapped),
            );
            queued++;
          } catch (_) {
            // One malformed/unsupported single must not block the next.
            // No network activity is initiated by this coordinator.
          }
        }
      }
      return queued;
    } finally {
      _running = false;
    }
  }
}
