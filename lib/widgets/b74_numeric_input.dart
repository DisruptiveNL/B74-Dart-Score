import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/game.dart';
import '../providers/game_provider.dart';
import '../utils/b74_finish_validation.dart';

/// B74 competition numeric visit entry. No auto-accept or timer.
class B74NumericInput extends StatefulWidget {
  const B74NumericInput({super.key});
  @override
  State<B74NumericInput> createState() => _B74NumericInputState();
}

class _B74NumericInputState extends State<B74NumericInput> {
  String _value = '';
  bool _busy = false;
  bool _bust = false;
  String? _error;
  static const quick = [26, 30, 57, 41, 45, 60, 95, 100, 140, 180];

  void _set(String value, {bool bust = false}) => setState(() {
    _value = value;
    _bust = bust;
    _error = null;
  });

  Future<void> _accept(GameProvider provider) async {
    if (_busy || _value.isEmpty) return;

    final score = int.tryParse(_value);
    if (score == null || score < 0 || score > 180) {
      setState(() => _error = 'Voer een score van 0 t/m 180 in');
      return;
    }

    final bust = _bust;
    final remaining = provider.currentPlayerState.remaining;
    final playerId = provider.currentPlayerState.player.id;
    final leg = provider.currentLeg;
    final checkout = !bust && score == remaining;
    final doubleOut = provider.currentCheckoutMode == CheckoutMode.doubleOut;

    int? finishDart;
    int? bustDarts;
    int? actualCheckoutDarts;

    // Lock the entire confirmation flow, including dialogs.
    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      if (bust) {
        final validBustDarts = doubleOut
            ? [
                for (final n in [1, 2, 3])
                  if (b74PossibleVisitDoubleAttempts(
                    remaining: remaining,
                    score: 0,
                    dartsUsed: n,
                    bust: true,
                  ).isNotEmpty)
                    n,
              ]
            : [1, 2, 3];

        if (validBustDarts.isEmpty) {
          setState(() {
            _error = 'Geen geldige BUST mogelijk';
          });
          return;
        }

        bustDarts = await showDialog<int>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('BUST'),
            content: const Text('Bij welke dart ontstond de BUST?'),
            actions: [
              for (final n in [1, 2, 3])
                TextButton(
                  onPressed: validBustDarts.contains(n)
                      ? () => Navigator.pop(dialogContext, n)
                      : null,
                  child: Text('DART $n'),
                ),
            ],
          ),
        );

        if (bustDarts == null || !mounted) return;
      }

      if (checkout) {
        final validDarts = b74PossibleFinishDarts(
          remaining,
          provider.currentCheckoutMode,
        );

        if (validDarts.isEmpty) {
          setState(() {
            _error = 'Geen geldige checkout mogelijk voor $score punten';
          });
          return;
        }

        int? selectedFinish = validDarts.length == 1 ? validDarts.single : null;

        int? selectedAttempts;

        List<int> possibleAttempts() {
          final finish = selectedFinish;
          if (!doubleOut || finish == null) return const [];

          return b74PossibleVisitDoubleAttempts(
            remaining: remaining,
            score: score,
            dartsUsed: finish,
            bust: false,
          );
        }

        void updateAttempts() {
          final attempts = possibleAttempts();
          selectedAttempts = attempts.length == 1 ? attempts.single : null;
        }

        updateAttempts();

        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => StatefulBuilder(
            builder: (context, setDialogState) {
              final attempts = possibleAttempts();

              final canConfirm =
                  selectedFinish != null &&
                  (!doubleOut ||
                      (selectedAttempts != null &&
                          attempts.contains(selectedAttempts)));

              return AlertDialog(
                scrollable: true,
                title: const Text('CHECKOUT BEVESTIGEN'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Checkout: $score punten',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 16),
                    const Text('Met welke dart is de finish gegooid?'),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final n in [1, 2, 3])
                          ChoiceChip(
                            label: Text('DART $n'),
                            selected: selectedFinish == n,
                            onSelected: validDarts.contains(n)
                                ? (value) {
                                    setDialogState(() {
                                      selectedFinish = n;
                                      updateAttempts();
                                    });
                                  }
                                : null,
                          ),
                      ],
                    ),
                    if (validDarts.length == 1)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text('Finishdart automatisch bepaald.'),
                      ),
                    if (doubleOut && selectedFinish != null) ...[
                      const SizedBox(height: 16),
                      const Text('Aantal dubbelpogingen'),
                      const SizedBox(height: 4),
                      const Text('Inclusief de succesvolle dart.'),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final n in attempts)
                            ChoiceChip(
                              label: Text('$n'),
                              selected: selectedAttempts == n,
                              onSelected: (value) {
                                setDialogState(() {
                                  selectedAttempts = n;
                                });
                              },
                            ),
                        ],
                      ),
                      if (attempts.length == 1)
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: Text('Dubbelpogingen automatisch bepaald.'),
                        ),
                    ],
                    const SizedBox(height: 16),
                    const Text('Pas na bevestiging wordt de leg opgeslagen.'),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext, false),
                    child: const Text('ANNULEREN'),
                  ),
                  FilledButton(
                    onPressed: canConfirm
                        ? () => Navigator.pop(dialogContext, true)
                        : null,
                    child: const Text('BEVESTIG CHECKOUT'),
                  ),
                ],
              );
            },
          ),
        );

        if (confirmed != true || !mounted) return;

        finishDart = selectedFinish;

        if (doubleOut) {
          actualCheckoutDarts = selectedAttempts;
        }
      } else if (doubleOut) {
        final usedDarts = bust ? bustDarts! : 3;

        final validAttempts = b74PossibleVisitDoubleAttempts(
          remaining: remaining,
          score: bust ? 0 : score,
          dartsUsed: usedDarts,
          bust: bust,
        );

        if (validAttempts.isEmpty) {
          setState(() {
            _error = 'Geen geldige combinatie voor deze beurt';
          });
          return;
        }

        if (validAttempts.length == 1) {
          actualCheckoutDarts = validAttempts.single;
        } else {
          actualCheckoutDarts = await showDialog<int>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: const Text('DUBBELPOGINGEN'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Resterend: $remaining'),
                  Text(bust ? 'BUST' : 'Score: $score'),
                  const SizedBox(height: 12),
                  const Text('Hoeveel darts zijn op de dubbel gegooid?'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final n in validAttempts)
                        OutlinedButton(
                          onPressed: () => Navigator.pop(dialogContext, n),
                          child: Text('$n'),
                        ),
                    ],
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('ANNULEREN'),
                ),
              ],
            ),
          );

          if (actualCheckoutDarts == null || !mounted) return;
        }
      }

      if (!mounted) return;

      // Never apply a confirmation to another player or leg.
      if (provider.currentPlayerState.player.id != playerId ||
          provider.currentPlayerState.remaining != remaining ||
          provider.currentLeg != leg) {
        throw StateError(
          'Wedstrijdstatus gewijzigd. Voer de beurt opnieuw in.',
        );
      }

      await provider.submitNumericVisit(
        score,
        finishDart: finishDart,
        bust: bust,
        bustDarts: bustDarts,
        actualCheckoutDarts: actualCheckoutDarts,
      );

      if (mounted) _set('');
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<GameProvider>();
    final disabled = _busy || provider.inputLocked;
    // Compact tablet-first keypad: the complete numeric pad should fit without
    // scrolling at normal tablet sizes. Shorter screens can still scroll.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: Text(
            _bust ? 'BUST' : (_value.isEmpty ? '—' : _value),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final n in quick)
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(64, 38),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: disabled ? null : () => _set('$n'),
                        child: Text('$n'),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                for (final row in const [
                  ['1', '2', '3'],
                  ['4', '5', '6'],
                  ['7', '8', '9'],
                  ['CLEAR', '0', '⌫'],
                ])
                  Row(
                    children: [
                      for (final key in row)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 3,
                              vertical: 2,
                            ),
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 44),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                  vertical: 4,
                                ),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: disabled
                                  ? null
                                  : () {
                                      if (key == 'CLEAR') {
                                        _set('');
                                        return;
                                      }
                                      if (key == '⌫') {
                                        _set(
                                          _value.isEmpty
                                              ? ''
                                              : _value.substring(
                                                  0,
                                                  _value.length - 1,
                                                ),
                                        );
                                        return;
                                      }
                                      if (_value.length < 3) {
                                        _set('$_value$key');
                                      }
                                    },
                              child: Text(key),
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
        SizedBox(
          height: 38,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              IconButton(
                tooltip: 'Undo laatste beurt',
                icon: const Icon(Icons.undo_rounded),
                onPressed: disabled || !provider.canUndoDart
                    ? null
                    : () async {
                        await provider.undoLastDart();
                      },
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 44),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: disabled ? null : () => _set('0', bust: true),
                  child: const Text('BUST'),
                ),
              ),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: disabled || _value.isEmpty
                      ? null
                      : () => _accept(provider),
                  child: const Text('ACCEPT'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
