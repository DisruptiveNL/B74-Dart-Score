import 'dart:async';

import 'package:flutter/material.dart';
import '../services/b74_live_tv.dart';
import '../services/b74_online_live.dart';
import '../widgets/wifi_pairing.dart';
import '../database/db_helper.dart';
import '../services/competition_single_result_contract.dart';

import '../services/competition_match_catalog.dart';
import '../services/competition_statistics_policy.dart';
import '../services/statistics_single_publish_service.dart';
import '../services/competition_dummy_identity.dart';
import '../services/b74_doubles_session.dart';
import '../services/competition_sync_contract.dart';
import '../services/competition_result_sync_service.dart';
import 'competition_single_screen.dart';
import 'competition_doubles_screen.dart';
import 'competition_receive_screen.dart';

/// Imported competition matches. Scoring integration follows in Patch 02E.
class CompetitionMatchesScreen extends StatefulWidget {
  const CompetitionMatchesScreen({super.key});

  @override
  State<CompetitionMatchesScreen> createState() =>
      _CompetitionMatchesScreenState();
}

class _CompetitionMatchesScreenState extends State<CompetitionMatchesScreen> {
  late Future<List<CompetitionMatchSummary>> _matches;
  late Future<List<CompetitionDoublesSummary>> _doubles;
  late Future<List<CompetitionDoublesSummary>> _beers;
  Timer? _refreshTimer;
  bool _showArchive = false;

  @override
  void initState() {
    super.initState();
    _reload();

    _refreshTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (mounted) setState(_reload);
    });

    // Herstel een eerder goedgekeurde TV-koppeling zonder nieuwe QR-scan.
    B74LiveTv.instance.restore().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  void _reload() {
    final catalog = CompetitionMatchCatalog();
    _matches = catalog.load(archived: _showArchive);
    _doubles = catalog.loadDoubles(archived: _showArchive);
    _beers = catalog.loadBeers(archived: _showArchive);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Competities & Toernooien'),
      actions: [
        IconButton(
          tooltip: 'B74 Live TV koppelen of ontkoppelen',
          icon: Icon(
            B74LiveTv.instance.connected ? Icons.tv : Icons.tv_outlined,
          ),
          onPressed: () async {
            if (B74LiveTv.instance.connected) {
              final shouldDisconnect = await showDialog<bool>(
                context: context,
                builder: (dialogContext) => AlertDialog(
                  title: const Text('B74 Live TV'),
                  content: const Text(
                    'De TV is verbonden. Verbinding verbreken?',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext, false),
                      child: const Text('Annuleren'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext, true),
                      child: const Text('Ontkoppelen'),
                    ),
                  ],
                ),
              );
              if (shouldDisconnect == true) {
                await B74LiveTv.instance.disconnect();
              }
            } else {
              var busy = false;
              await showDialog<void>(
                context: context,
                builder: (dialogContext) => Dialog(
                  child: SizedBox(
                    width: 420,
                    height: 480,
                    child: Column(
                      children: [
                        const Padding(
                          padding: EdgeInsets.all(12),
                          child: Text('Scan de QR-code op de B74 Live TV'),
                        ),
                        Expanded(
                          child: QrScanner(
                            onScanned: (qr) async {
                              if (busy || !qr.startsWith('b74-live://')) return;
                              busy = true;
                              try {
                                await B74LiveTv.instance.connect(qr);
                                if (dialogContext.mounted) {
                                  Navigator.pop(dialogContext);
                                }
                              } catch (e) {
                                busy = false;
                                if (dialogContext.mounted) {
                                  ScaffoldMessenger.of(
                                    dialogContext,
                                  ).showSnackBar(
                                    SnackBar(
                                      content: Text('TV-koppeling mislukt: $e'),
                                    ),
                                  );
                                }
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }
            if (mounted) setState(() {});
          },
        ),
        IconButton(
          tooltip: B74OnlineLive.instance.enabled
              ? 'Online Live uitschakelen'
              : 'Online Live inschakelen',
          icon: Icon(
            B74OnlineLive.instance.enabled ? Icons.cloud : Icons.cloud_outlined,
            color: B74OnlineLive.instance.enabled ? Colors.green : null,
          ),
          onPressed: () async {
            final online = B74OnlineLive.instance;
            if (online.enabled) {
              await online.disable();
            } else {
              String? activationCode;
              if (!await online.hasToken()) {
                if (!context.mounted) return;
                final controller = TextEditingController();
                try {
                  activationCode = await showDialog<String>(
                    context: context,
                    builder: (dialogContext) => AlertDialog(
                      title: const Text('Online Live activeren'),
                      content: TextField(
                        controller: controller,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: const InputDecoration(
                          labelText: 'Activatiecode',
                        ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialogContext),
                          child: const Text('Annuleren'),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(
                            dialogContext,
                            controller.text.trim(),
                          ),
                          child: const Text('Activeren'),
                        ),
                      ],
                    ),
                  );
                } finally {
                  controller.dispose();
                }
                if (activationCode == null || activationCode.isEmpty) return;
              }
              try {
                await online.enable(activationCode: activationCode);
                B74LiveTv.instance.refreshClearedPresentations();
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Online Live niet gestart: $e')),
                  );
                }
              }
            }
            if (mounted) setState(() {});
          },
        ),
        IconButton(
          tooltip: 'Presentaties schonen',
          icon: const Icon(Icons.cleaning_services_outlined),
          onPressed: () {
            B74LiveTv.instance.clearPresentations();
          },
        ),
        IconButton(
          tooltip: 'Statistics Library configureren',
          icon: const Icon(Icons.bar_chart),
          onPressed: () async {
            final service = statisticsSinglePublishService;

            try {
              final configured = await service.hasToken();

              if (!context.mounted) return;

              if (configured) {
                final remove = await showDialog<bool>(
                  context: context,
                  builder: (dialogContext) => AlertDialog(
                    title: const Text('Statistics Library'),
                    content: const Text(
                      'Er is een activatiecode opgeslagen. '
                      'Wil je deze verwijderen?',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialogContext, false),
                        child: const Text('Behouden'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(dialogContext, true),
                        child: const Text('Verwijderen'),
                      ),
                    ],
                  ),
                );

                if (remove == true) {
                  await service.clearToken();
                }
              } else {
                final controller = TextEditingController();
                String? code;

                try {
                  code = await showDialog<String>(
                    context: context,
                    builder: (dialogContext) => AlertDialog(
                      title: const Text('Statistics Library'),
                      content: TextField(
                        controller: controller,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: const InputDecoration(
                          labelText: 'Activatiecode',
                        ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialogContext),
                          child: const Text('Annuleren'),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(
                            dialogContext,
                            controller.text.trim(),
                          ),
                          child: const Text('Opslaan'),
                        ),
                      ],
                    ),
                  );
                } finally {
                  controller.dispose();
                }

                if (code == null || code.isEmpty) return;

                await service.configure(code);
              }

              if (context.mounted) {
                setState(() {});
              }
            } catch (_) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Statistics Library-configuratie niet gewijzigd.',
                    ),
                  ),
                );
              }
            }
          },
        ),
        IconButton(
          tooltip: 'Wedstrijden ontvangen',
          icon: const Icon(Icons.wifi_tethering),
          onPressed: () async {
            await Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => const CompetitionReceiveScreen(),
              ),
            );
            if (mounted) setState(_reload);
          },
        ),
        IconButton(
          tooltip: 'Synchroniseren en vernieuwen',
          icon: const Icon(Icons.refresh),
          onPressed: () async {
            await competitionResultSync.syncOnce();
            if (mounted) setState(_reload);
          },
        ),
        // Reserveer de rechterbovenhoek voor de permanente B74-indicator.
        // Deze staat in de Navigator-overlay (Patch D).
        const SizedBox(width: 56),
      ],
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(
                value: false,
                label: Text('Actief'),
                icon: Icon(Icons.play_circle_outline),
              ),
              ButtonSegment(
                value: true,
                label: Text('Afgesloten'),
                icon: Icon(Icons.lock_outline),
              ),
            ],
            selected: {_showArchive},
            onSelectionChanged: (selected) => setState(() {
              _showArchive = selected.single;
              _reload();
            }),
          ),
        ),
        Expanded(
          child: FutureBuilder<List<Object>>(
            future: Future.wait<Object>([_matches, _doubles, _beers]),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: Text('Wedstrijden laden mislukt: ${snapshot.error}'),
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final matches =
                  snapshot.data![0] as List<CompetitionMatchSummary>;
              final doubles =
                  snapshot.data![1] as List<CompetitionDoublesSummary>;
              final beers =
                  snapshot.data![2] as List<CompetitionDoublesSummary>;
              if (matches.isEmpty && doubles.isEmpty && beers.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _showArchive
                          ? 'Geen afgesloten competitiewedstrijden gevonden.'
                          : 'Nog geen competitiewedstrijden ontvangen.\n'
                                'Synchroniseer eerst vanuit Competition Dashboard.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                );
              }
              final groups = <String, _CompetitionGroup>{};
              for (final match in matches) {
                groups
                        .putIfAbsent(
                          match.id,
                          () => _CompetitionGroup(match.id),
                        )
                        .singles =
                    match;
              }
              for (final item in doubles) {
                groups
                    .putIfAbsent(
                      item.matchId,
                      () => _CompetitionGroup(item.matchId),
                    )
                    .doubles
                    .add(item);
              }
              for (final item in beers) {
                groups
                    .putIfAbsent(
                      item.matchId,
                      () => _CompetitionGroup(item.matchId),
                    )
                    .beers
                    .add(item);
              }
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  for (final group in groups.values)
                    _CompetitionGroupCard(
                      group: group,
                      archived: _showArchive,
                      buildDoubles: (item) =>
                          _doublesTile(item, archived: _showArchive),
                      buildBeer: (item) =>
                          _beerTile(item, archived: _showArchive),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    ),
  );
  Widget _beerTile(
    CompetitionDoublesSummary item, {
    bool archived = false,
  }) => FutureBuilder<B74DoublesSession?>(
    key: ValueKey('beer-result-${item.gameId}'),
    future: B74DoublesSession.load(item.gameId),
    builder: (context, resultSnapshot) {
      final engine = resultSnapshot.data?.engine;
      final winner = engine?.winner;
      final finished = winner != null;
      final score = engine == null
          ? ''
          : '${engine.legsWon[0]}–${engine.legsWon[1]}';
      return FutureBuilder<Map<String, Object?>?>(
        future: DbHelper.instance.competitionDoublesResult(item.gameId),
        builder: (context, syncSnapshot) {
          final synced = syncSnapshot.data?['status'] == 'archived';
          final syncLabel = synced
              ? 'Gesynchroniseerd'
              : 'Wacht op synchronisatie';
          return Card(
            color: finished ? Colors.green.withValues(alpha: 0.14) : null,
            child: ListTile(
              key: ValueKey('beer-${item.gameId}'),
              title: Text(
                'Biergame — ${item.homeTeam} vs ${item.awayTeam}'
                '${finished ? '  •  $score' : ''}',
              ),
              subtitle: Text(
                '${item.homePlayers.join(' + ')}  vs  ${item.awayPlayers.join(' + ')}\n'
                '1001 · 1 leg · ${item.checkIn == 'double' ? 'Double In' : 'Straight In'} · Revisie ${item.revision}'
                '${finished ? '\nGespeeld · Winnaar: ${winner == 0 ? item.homeTeam : item.awayTeam} · $syncLabel' : (item.started ? ' · Gestart' : ' · Ontvangen')}'
                '${resultSnapshot.hasError || syncSnapshot.hasError ? '\nStatus laden mislukt' : ''}',
              ),
              isThreeLine: true,
              trailing: finished && !synced && !archived
                  ? IconButton(
                      tooltip: 'Resultaat opnieuw synchroniseren',
                      icon: const Icon(Icons.cloud_upload_outlined),
                      onPressed: () async {
                        await competitionResultSync.syncOnce();
                        if (!context.mounted) return;
                        final row = await DbHelper.instance
                            .competitionDoublesResult(item.gameId);
                        if (!context.mounted) return;
                        if (row?['status'] != 'archived') {
                          final reason =
                              competitionResultSync.teamError(item.gameId) ??
                              competitionResultSync.generalError ??
                              'Nog niet bevestigd door Dashboard. Controleer de verbinding en probeer opnieuw.';
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Koppel/biergame synchronisatie: $reason',
                              ),
                            ),
                          );
                        }
                        (context as Element).markNeedsBuild();
                      },
                    )
                  : Icon(finished ? Icons.cloud_done : Icons.chevron_right),
              onTap: archived
                  ? null
                  : () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => CompetitionDoublesScreen(match: item),
                        ),
                      );
                      if (context.mounted) {
                        (context as Element).markNeedsBuild();
                      }
                    },
            ),
          );
        },
      );
    },
  );

  Widget _doublesTile(
    CompetitionDoublesSummary item, {
    bool archived = false,
  }) => FutureBuilder<B74DoublesSession?>(
    key: ValueKey('doubles-result-${item.gameId}'),
    future: B74DoublesSession.load(item.gameId),
    builder: (context, resultSnapshot) {
      final session = resultSnapshot.data;
      final engine = session?.engine;
      final winner = engine?.winner;
      final finished = winner != null;
      final score = engine == null
          ? ''
          : '${engine.legsWon[0]}–${engine.legsWon[1]}';
      return FutureBuilder<Map<String, Object?>?>(
        future: DbHelper.instance.competitionDoublesResult(item.gameId),
        builder: (context, syncSnapshot) {
          final synced = syncSnapshot.data?['status'] == 'archived';
          final syncLabel = synced
              ? 'Gesynchroniseerd'
              : 'Wacht op synchronisatie';
          return Card(
            color: finished ? Colors.green.withValues(alpha: 0.14) : null,
            child: ListTile(
              key: ValueKey('doubles-${item.gameId}'),
              title: Text(
                'Koppel ${item.slot} — ${item.homeTeam} vs ${item.awayTeam}'
                '${finished ? '  •  $score' : ''}',
              ),
              subtitle: Text(
                '${item.homePlayers.join(' + ')}  vs  ${item.awayPlayers.join(' + ')}\n'
                '701 · Best of ${item.bestOf} · ${item.checkIn == 'double' ? 'Double In' : 'Straight In'} · Revisie ${item.revision}'
                '${finished ? '\nGespeeld · Winnaar: ${winner == 0 ? item.homeTeam : item.awayTeam} · $syncLabel' : (item.started ? ' · Gestart' : ' · Ontvangen')}'
                '${resultSnapshot.hasError ? '\nUitslag laden mislukt' : ''}',
              ),
              isThreeLine: true,
              trailing: finished && !synced && !archived
                  ? IconButton(
                      tooltip: 'Resultaat opnieuw synchroniseren',
                      icon: const Icon(Icons.cloud_upload_outlined),
                      onPressed: () async {
                        await competitionResultSync.syncOnce();
                        if (!context.mounted) return;
                        final row = await DbHelper.instance
                            .competitionDoublesResult(item.gameId);
                        if (!context.mounted) return;
                        if (row?['status'] != 'archived') {
                          final reason =
                              competitionResultSync.teamError(item.gameId) ??
                              competitionResultSync.generalError ??
                              'Nog niet bevestigd door Dashboard. Controleer de verbinding en probeer opnieuw.';
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Koppel/biergame synchronisatie: $reason',
                              ),
                            ),
                          );
                        }
                        (context as Element).markNeedsBuild();
                      },
                    )
                  : Icon(finished ? Icons.cloud_done : Icons.chevron_right),
              onTap: archived
                  ? null
                  : () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => CompetitionDoublesScreen(match: item),
                        ),
                      );
                      if (context.mounted) {
                        (context as Element).markNeedsBuild();
                      }
                    },
            ),
          );
        },
      );
    },
  );
}

class _MatchCard extends StatelessWidget {
  const _MatchCard({required this.match, required this.archived});
  final CompetitionMatchSummary match;
  final bool archived;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 16),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${match.home}  –  ${match.away}',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          Text(
            'Wedstrijdcode: ${match.id.length > 8 ? match.id.substring(0, 8).toUpperCase() : match.id}  •  Ontvangen: '
            '${DateTime.fromMillisecondsSinceEpoch(match.receivedAt).day}-'
            '${DateTime.fromMillisecondsSinceEpoch(match.receivedAt).month}-'
            '${DateTime.fromMillisecondsSinceEpoch(match.receivedAt).year}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 6),
          Text(
            '501 / Best of ${match.rules['bestOf']}  •  '
            '${_startLabel(match.rules['startPolicy'] as String)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          for (final single in match.singles)
            FutureBuilder<Map<String, Object?>?>(
              future: DbHelper.instance.competitionSingleResult(
                match.id,
                single.slot,
              ),
              builder: (context, snapshot) {
                final row = snapshot.data;
                Map<String, dynamic>? result;
                if (row?['payload'] is String) {
                  try {
                    result = CompetitionSingleResultContract.decode(
                      row!['payload'] as String,
                    );
                  } catch (_) {
                    /* Keep the list usable if a row is malformed. */
                  }
                }
                final finished = result != null;
                final archived = row?['status'] == 'archived';
                final winner = result?['winnerPlayerId'] == single.homeId
                    ? single.homePlayer
                    : single.awayPlayer;
                return Card(
                  clipBehavior: Clip.antiAlias,
                  color: finished ? Colors.green.withValues(alpha: 0.14) : null,
                  child: ListTile(
                    title: Text(
                      'Single ${single.slot}${finished ? '  •  ${result['homeLegs']}–${result['awayLegs']}' : ''}',
                    ),
                    subtitle: Text(
                      '${match.home}: ${single.homePlayer}${_bond(single.homeBond)}\n'
                      'VS\n${match.away}: ${single.awayPlayer}${_bond(single.awayBond)}'
                      '${finished ? '\nWinnaar: $winner  •  ${archived ? 'Gesynchroniseerd' : 'Wacht op synchronisatie'}' : ''}',
                    ),
                    isThreeLine: true,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          finished
                              ? (archived
                                    ? Icons.cloud_done
                                    : Icons.cloud_upload_outlined)
                              : Icons.chevron_right,
                        ),
                        if (CompetitionStatisticsPolicy.eligibleForStatisticsPublication(
                              match.division,
                            ) &&
                            !CompetitionDummyIdentity.isDummyBond(
                              single.homeBond,
                            ) &&
                            !CompetitionDummyIdentity.isDummyBond(
                              single.awayBond,
                            ) &&
                            (match.matchType == 'regular' ||
                                match.matchType == 'cup')) ...[
                          const SizedBox(width: 8),
                          _StatisticsStatusIcon(
                            matchId: match.id,
                            slot: single.slot,
                            finished: finished,
                          ),
                        ],
                      ],
                    ),
                    onTap: archived
                        ? null
                        : () async {
                            await Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) => CompetitionSingleScreen(
                                  match: match,
                                  single: single,
                                ),
                              ),
                            );
                            if (context.mounted) {
                              (context as Element).markNeedsBuild();
                            }
                          },
                  ),
                );
              },
            ),
        ],
      ),
    ),
  );

  static String _bond(String? bond) =>
      bond == null || bond.trim().isEmpty ? '' : ' ($bond)';

  static String _startLabel(String policy) => switch (policy) {
    CompetitionX01Rules.bull => 'Bullstart',
    CompetitionX01Rules.fixedHome => 'Thuis begint',
    _ => 'Uit begint',
  };
}

class _CompetitionGroup {
  _CompetitionGroup(this.id);
  final String id;
  CompetitionMatchSummary? singles;
  final List<CompetitionDoublesSummary> doubles = [];
  final List<CompetitionDoublesSummary> beers = [];
}

class _CompetitionGroupCard extends StatelessWidget {
  const _CompetitionGroupCard({
    required this.group,
    required this.archived,
    required this.buildDoubles,
    required this.buildBeer,
  });
  final _CompetitionGroup group;
  final bool archived;
  final Widget Function(CompetitionDoublesSummary) buildDoubles;
  final Widget Function(CompetitionDoublesSummary) buildBeer;

  @override
  Widget build(BuildContext context) {
    final match = group.singles;
    final other = group.doubles.isNotEmpty
        ? group.doubles.first
        : (group.beers.isNotEmpty ? group.beers.first : null);
    final home = match?.home ?? other?.homeTeam ?? 'Thuisteam onbekend';
    final away = match?.away ?? other?.awayTeam ?? 'Uitteam onbekend';
    final kind = match?.matchType;
    final title = kind == 'cup'
        ? 'BEKER'
        : kind == 'regular'
        ? 'COMPETITIE'
        : 'TYPE ONBEKEND';
    final doubleIn = match?.rules['checkIn'];
    final allDoubles = [...group.doubles]
      ..sort((a, b) => a.slot.compareTo(b.slot));
    final allBeers = [...group.beers]..sort((a, b) => a.slot.compareTo(b.slot));
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ExpansionTile(
        key: ValueKey('match-group-${group.id}'),
        leading: Icon(
          kind == 'cup' ? Icons.emoji_events : Icons.assignment_outlined,
        ),
        title: Text('$home – $away${archived ? '  ·  AFGESLOTEN' : ''}'),
        subtitle: Text(
          '$title · Wedstrijdcode: ${group.id}\n'
          '${match == null ? 'Singles nog niet ontvangen' : 'Singles ${match.singles.length}'}'
          ' · Koppels ${allDoubles.length} · Biergame ${allBeers.length}'
          '${doubleIn == 'double'
              ? ' · Double In (Singles)'
              : doubleIn == 'straight'
              ? ' · Straight In (Singles)'
              : ''}',
        ),
        children: [
          if (match != null) ...[
            const ListTile(title: Text('Singles 501')),
            _MatchCard(match: match, archived: archived),
          ],
          if (allDoubles.isNotEmpty) ...[
            const ListTile(title: Text('Koppels 701')),
            for (final item in allDoubles) buildDoubles(item),
          ],
          if (allBeers.isNotEmpty) ...[
            const ListTile(title: Text('Biergame 1001')),
            for (final item in allBeers) buildBeer(item),
          ],
        ],
      ),
    );
  }
}

class _StatisticsStatusIcon extends StatelessWidget {
  const _StatisticsStatusIcon({
    required this.matchId,
    required this.slot,
    required this.finished,
  });

  final String matchId;
  final int slot;
  final bool finished;

  Future<List<Map<String, Object?>>> _load() async {
    final database = await DbHelper.instance.db;

    return database.query(
      'statistics_single_outbox',
      columns: ['status', 'acknowledged_at'],
      where: 'match_id = ? AND slot = ?',
      whereArgs: [matchId, slot],
      limit: 1,
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, Object?>>>(
      future: _load(),
      builder: (context, snapshot) {
        final rows = snapshot.data;
        final row = rows != null && rows.isNotEmpty ? rows.single : null;

        final acknowledged =
            !snapshot.hasError &&
            finished &&
            row?['status'] == 'acknowledged' &&
            row?['acknowledged_at'] != null;

        final pending = finished && !acknowledged;

        final color = acknowledged
            ? Colors.green
            : pending
            ? Colors.orange
            : Colors.grey;

        final label = snapshot.hasError
            ? 'Statistiekstatus laden mislukt'
            : acknowledged
            ? 'Statistieken gepubliceerd en bevestigd'
            : pending
            ? 'Statistieken wachten op bevestiging'
            : 'Nog geen afgeronde Single';

        return Tooltip(
          message: label,
          child: SizedBox(
            width: 30,
            height: 28,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(Icons.bar_chart, color: color, size: 23),
                if (acknowledged)
                  const Positioned(
                    right: 0,
                    bottom: 0,
                    child: Icon(
                      Icons.check_circle,
                      color: Colors.green,
                      size: 13,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
