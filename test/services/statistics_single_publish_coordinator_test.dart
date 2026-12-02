import 'dart:convert';
import 'package:dartscore_app/services/competition_single_publish_mapper.dart';

import 'package:dartscore_app/database/db_helper.dart';
import 'package:dartscore_app/models/game.dart';
import 'package:dartscore_app/models/dart_throw.dart';
import 'package:dartscore_app/services/competition_match_inbox.dart';
import 'package:dartscore_app/services/competition_sync_contract.dart';
import 'package:dartscore_app/services/competition_single_result_contract.dart';
import 'package:dartscore_app/services/statistics_single_publish_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_db.dart';

void main() {
  useInMemoryDatabase();

  for (final scenario in [
    'INT-01 official completed single creates enriched revision 1',
    'INT-02 existing pending revision 1 remains unchanged',
    'INT-03 acknowledged revision 2 remains unchanged',
    'INT-04 repeated reconciliation is idempotent',
  ]) {
    test(scenario, () async {
      final db = DbHelper.instance;
      const matchId = 'integration-match-1';

      final packet = <String, dynamic>{
        'type': CompetitionSyncContract.type,
        'version': CompetitionSyncContract.version,
        'matchId': matchId,
        'division': 'Eredivisie',
        'matchType': 'regular',
        'home': {'id': 'home', 'name': 'Home'},
        'away': {'id': 'away', 'name': 'Away'},
        'startingScore': 501,
        'singles': [
          for (var i = 1; i <= 4; i++)
            {
              'slot': i,
              'homePlayer': {
                'id': 'h$i',
                'name': 'Home $i',
                'bondNumber': '${1000 + i}',
              },
              'awayPlayer': {
                'id': 'a$i',
                'name': 'Away $i',
                'bondNumber': '${2000 + i}',
              },
            },
        ],
      };

      expect(
        await CompetitionMatchInbox().receive(
          CompetitionSyncContract.encode(packet),
        ),
        isTrue,
      );

      final database = await db.db;

      Future<int> playerId(String externalId) async {
        final rows = await database.query(
          'competition_player_links',
          where: 'external_player_id = ?',
          whereArgs: [externalId],
        );
        return rows.single['player_id'] as int;
      }

      final home = await playerId('h1');
      final away = await playerId('a1');
      final start = DateTime.utc(2026, 1, 1);

      final gameId = await db.insertGame(
        Game(startScore: 501, createdAt: start, legs: 3),
        [home, away],
        competitionMatchId: matchId,
        competitionSlot: 1,
        starterExternalId: 'h1',
      );

      var sequence = 0;

      Future<void> visit(int player, int leg, int score, int remaining) async {
        await db.insertThrow(
          DartThrow(
            gameId: gameId,
            playerId: player,
            score: score,
            dartsUsed: 3,
            leg: leg,
            set: 1,
            remainingBefore: remaining,
            thrownAt: start.add(Duration(seconds: sequence++)),
            checkoutDarts: 0,
          ),
        );
      }

      for (var leg = 1; leg <= 3; leg++) {
        await visit(home, leg, 180, 501);
        await visit(away, leg, 60, 501);
        await visit(home, leg, 180, 321);
        await visit(away, leg, 100, 441);
        await visit(home, leg, 141, 141);
      }

      final game = (await db.getGame(gameId))!;
      await db.updateGame(
        game.copyWith(finishedAt: start.add(const Duration(minutes: 10))),
      );

      final result = CompetitionSingleResultContract.encode({
        'type': CompetitionSingleResultContract.type,
        'version': CompetitionSingleResultContract.version,
        'resultId': CompetitionSingleResultContract.resultId(matchId, 1),
        'matchId': matchId,
        'slot': 1,
        'homePlayerId': 'h1',
        'awayPlayerId': 'a1',
        'homeLegs': 3,
        'awayLegs': 0,
        'winnerPlayerId': 'h1',
        'statistics': {
          'home': {
            'visits': 9,
            'darts': 27,
            'scored': 1503,
            'average3Dart': 167.0,
            'highestVisit': 180,
            'hundreds': 0,
            'oneForties': 3,
            'oneEighties': 6,
            'checkoutAttempts': 0,
          },
          'away': {
            'visits': 6,
            'darts': 18,
            'scored': 480,
            'average3Dart': 80.0,
            'highestVisit': 100,
            'hundreds': 3,
            'oneForties': 0,
            'oneEighties': 0,
            'checkoutAttempts': 0,
          },
        },
      });

      await db.saveCompletedCompetitionSingleResult(matchId, 1, result);

      final coordinator = StatisticsSinglePublishCoordinator();

      final legacy = scenario.startsWith('INT-02');

      if (legacy) {
        final original = CompetitionSinglePublishMapper.map(
          completedResult: CompetitionSingleResultContract.decode(result),
          division: 'Eredivisie',
          matchType: 'regular',
          homeBondNumber: '1001',
          awayBondNumber: '2001',
          officialMatchVerified: true,
        )!;

        await db.enqueueStatisticsSingle(
          matchId: matchId,
          slot: 1,
          revision: 1,
          payload: jsonEncode(original),
        );

        final before = await database.query('statistics_single_outbox');

        expect(before, hasLength(1));
        expect(before.single['revision'], 1);
        expect(before.single['status'], 'pending');

        await coordinator.reconcileOnce();
        await coordinator.reconcileOnce();

        expect(
          await database.query('statistics_single_outbox'),
          equals(before),
        );

        final stored = await db.competitionSingleResult(matchId, 1);
        expect(stored!['payload'], result);
        expect(stored['status'], 'completed');

        return;
      }
      await coordinator.reconcileOnce();

      final rows = await database.query('statistics_single_outbox');

      expect(rows, hasLength(1));
      expect(rows.single['match_id'], matchId);
      expect(rows.single['slot'], 1);
      expect(rows.single['revision'], 1);
      expect(rows.single['status'], 'pending');
      expect(rows.single['acknowledged_at'], isNull);

      final payload = jsonDecode(rows.single['payload'] as String);
      final players = payload['game']['players'] as List;

      final homeStats = players.singleWhere(
        (p) => p['bondNumber'] == '1001',
      )['statistics'];
      final awayStats = players.singleWhere(
        (p) => p['bondNumber'] == '2001',
      )['statistics'];

      expect(homeStats['first9Scored'], 1503);
      expect(homeStats['first9Darts'], 27);
      expect(homeStats['firstNineAverage'], 167.0);
      expect(homeStats['checkoutSuccesses'], 3);
      expect(homeStats['checkoutDarts'], isNull);

      expect(awayStats['first9Scored'], 480);
      expect(awayStats['first9Darts'], 18);
      expect(awayStats['firstNineAverage'], 80.0);
      expect(awayStats['sixties'], 3);
      expect(awayStats['checkoutSuccesses'], 0);
      expect(awayStats['checkoutDarts'], isNull);

      // Statistics publication must not change the competition result.
      final stored = await db.competitionSingleResult(matchId, 1);
      expect(stored!['payload'], result);
      expect(stored['status'], 'completed');

      if (scenario.startsWith('INT-03')) {
        final acknowledged =
            jsonDecode(rows.single['payload'] as String)
                as Map<String, dynamic>;

        acknowledged['revision'] = 2;
        acknowledged['eventId'] = '$matchId:single:1:revision:2';

        await db.enqueueStatisticsSingle(
          matchId: matchId,
          slot: 1,
          revision: 2,
          payload: jsonEncode(acknowledged),
        );

        await database.update(
          'statistics_single_outbox',
          {'status': 'acknowledged', 'acknowledged_at': 1796000000000},
          where: 'match_id = ? AND slot = ?',
          whereArgs: [matchId, 1],
        );

        final before = await database.query('statistics_single_outbox');

        await coordinator.reconcileOnce();

        expect(
          await database.query('statistics_single_outbox'),
          equals(before),
        );
      }

      if (scenario.startsWith('INT-04')) {
        final before = await database.query('statistics_single_outbox');

        await coordinator.reconcileOnce();
        await coordinator.reconcileOnce();

        expect(
          await database.query('statistics_single_outbox'),
          equals(before),
        );
      }
    });
  }
}
