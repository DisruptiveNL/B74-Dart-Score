import 'package:provider/provider.dart';
import 'package:dartscore_app/models/game.dart';
import 'package:dartscore_app/providers/game_provider.dart';
import 'package:dartscore_app/widgets/b74_numeric_input.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_app.dart';
import '../support/test_db.dart';

void main() {
  group('Patch 10: checkout confirmation in numeric input', () {
    useInMemoryDatabase();

    late GameProvider game;

    setUp(() async {
      game = GameProvider();
      final players = await insertPlayers(['Ada', 'Zoe']);
      await game.startGame(
        Game(
          startScore: 501,
          checkoutMode: CheckoutMode.doubleOut,
          legs: 3,
          sets: 1,
          createdAt: DateTime.now(),
          startingOrder: StartingOrder.fixed,
        ),
        players,
      );
      // Ada reaches a valid D20 finish; Zoe's visits keep the turn order.
      await game.submitNumericVisit(180);
      await game.submitNumericVisit(0);
      await game.submitNumericVisit(180);
      await game.submitNumericVisit(0);
      await game.submitNumericVisit(101);
      await game.submitNumericVisit(0);
      expect(game.currentPlayerState.remaining, 40);
    });

    test('ACT-06: regular visit records zero double attempts', () async {
      final playerId = game.currentPlayerState.player.id;

      await game.submitNumericVisit(20, actualCheckoutDarts: 0);

      final visit = game.playerStates
          .firstWhere((state) => state.player.id == playerId)
          .throws
          .last;

      expect(visit.score, 20);
      expect(visit.dartsUsed, 3);
      expect(visit.actualCheckoutDarts, 0);
    });

    test('ACT-07: missed doubles are recorded', () async {
      final playerId = game.currentPlayerState.player.id;

      await game.submitNumericVisit(0, actualCheckoutDarts: 3);

      final visit = game.playerStates
          .firstWhere((state) => state.player.id == playerId)
          .throws
          .last;

      expect(visit.score, 0);
      expect(visit.bust, isFalse);
      expect(visit.actualCheckoutDarts, 3);
    });

    test('ACT-08: bust preserves actual double attempts', () async {
      final playerId = game.currentPlayerState.player.id;

      await game.submitNumericVisit(
        0,
        bust: true,
        bustDarts: 2,
        actualCheckoutDarts: 2,
      );

      final visit = game.playerStates
          .firstWhere((state) => state.player.id == playerId)
          .throws
          .last;

      expect(visit.bust, isTrue);
      expect(visit.dartsUsed, 2);
      expect(visit.remainingAfter, 40);
      expect(visit.actualCheckoutDarts, 2);
    });

    test('ACT-09: negative double attempts rejected', () async {
      final before = game.currentPlayerState.throws.length;
      final playerId = game.currentPlayerState.player.id;

      await expectLater(
        game.submitNumericVisit(0, actualCheckoutDarts: -1),
        throwsArgumentError,
      );

      expect(game.currentPlayerState.player.id, playerId);
      expect(game.currentPlayerState.throws.length, before);
      expect(game.currentPlayerState.remaining, 40);
    });

    test('ACT-10: attempts cannot exceed darts used', () async {
      final before = game.currentPlayerState.throws.length;
      final playerId = game.currentPlayerState.player.id;

      await expectLater(
        game.submitNumericVisit(
          0,
          bust: true,
          bustDarts: 1,
          actualCheckoutDarts: 2,
        ),
        throwsArgumentError,
      );

      expect(game.currentPlayerState.player.id, playerId);
      expect(game.currentPlayerState.throws.length, before);
      expect(game.currentPlayerState.remaining, 40);
    });

    test('ACT-11: double-out requires at least one attempt', () async {
      final before = game.currentPlayerState.throws.length;
      final playerId = game.currentPlayerState.player.id;

      await expectLater(
        game.submitNumericVisit(40, finishDart: 1, actualCheckoutDarts: 0),
        throwsArgumentError,
      );

      expect(game.currentPlayerState.player.id, playerId);
      expect(game.currentPlayerState.throws.length, before);
      expect(game.currentPlayerState.remaining, 40);
    });

    test('ACT-12: legacy callers preserve unknown coverage', () async {
      final playerId = game.currentPlayerState.player.id;

      await game.submitNumericVisit(0);

      final visit = game.playerStates
          .firstWhere((state) => state.player.id == playerId)
          .throws
          .last;

      expect(visit.actualCheckoutDarts, isNull);
    });

    testWidgets('ACT-13: cancelling double attempts preserves visit', (
      tester,
    ) async {
      final before = game.currentPlayerState.throws.length;
      final playerId = game.currentPlayerState.player.id;

      usePhoneSurface(tester, size: const Size(480, 960));

      await tester.pumpWidget(
        testApp(const Scaffold(body: B74NumericInput()), game: game),
      );

      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(OutlinedButton, '0').last);

      await tester.pump();
      await tester.tap(find.text('ACCEPT'));
      await tester.pumpAndSettle();

      expect(find.text('DUBBELPOGINGEN'), findsOneWidget);

      await tester.tap(find.text('ANNULEREN'));
      await tester.pumpAndSettle();

      expect(game.currentPlayerState.player.id, playerId);
      expect(game.currentPlayerState.throws.length, before);
      expect(game.currentPlayerState.remaining, 40);
      expect(find.text('DUBBELPOGINGEN'), findsNothing);

      final accept = find.widgetWithText(FilledButton, 'ACCEPT');

      expect(tester.widget<FilledButton>(accept).onPressed, isNotNull);
    });

    test('ACT-14: undo and redo preserve actual double attempts', () async {
      final playerId = game.currentPlayerState.player.id;
      final before = game.currentPlayerState.throws.length;

      await game.submitNumericVisit(0, actualCheckoutDarts: 3);

      await game.undoLastDart();

      final undone = game.playerStates.firstWhere(
        (state) => state.player.id == playerId,
      );

      expect(undone.throws.length, before);
      expect(undone.remaining, 40);

      await game.redoLastDart();

      final restored = game.playerStates.firstWhere(
        (state) => state.player.id == playerId,
      );

      expect(restored.throws.length, before + 1);
      expect(restored.throws.last.score, 0);
      expect(restored.throws.last.dartsUsed, 3);
      expect(restored.throws.last.actualCheckoutDarts, 3);
    });

    test('ACT-15: correction invalidates actual double attempts', () async {
      final playerId = game.currentPlayerState.player.id;

      await game.submitNumericVisit(0, actualCheckoutDarts: 3);

      final slot = game.playerStates.indexWhere(
        (state) => state.player.id == playerId,
      );

      final visit = game.playerStates[slot].throws.last;

      expect(visit.actualCheckoutDarts, 3);

      await game.correctNumericVisit(slot, visit.id!, 20, 3);

      final corrected = game.playerStates[slot].throws.last;

      expect(corrected.score, 20);
      expect(corrected.actualCheckoutDarts, isNull);
      expect(game.playerStates[slot].remaining, 20);
    });

    testWidgets('ACT-16: scoring above checkout range records zero', (
      tester,
    ) async {
      // Ada is on 40. Her visit returns the turn to Zoe on 501.
      await tester.runAsync(() async {
        await game.submitNumericVisit(0, actualCheckoutDarts: 2);
      });

      final playerId = game.currentPlayerState.player.id;
      final before = game.currentPlayerState.throws.length;

      expect(game.currentPlayerState.remaining, 501);

      usePhoneSurface(tester, size: const Size(480, 960));

      await tester.pumpWidget(
        testApp(const Scaffold(body: B74NumericInput()), game: game),
      );

      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(OutlinedButton, '100'));
      await tester.pump();

      await tester.tap(find.text('ACCEPT'));
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      });

      await tester.pumpAndSettle();

      expect(find.text('DUBBELPOGINGEN'), findsNothing);

      final state = game.playerStates.firstWhere(
        (state) => state.player.id == playerId,
      );

      expect(state.throws.length, before + 1);
      expect(state.throws.last.score, 100);
      expect(state.throws.last.actualCheckoutDarts, 0);
      expect(state.remaining, 401);
    });

    testWidgets('ACT-17: missed doubles selected through numeric input', (
      tester,
    ) async {
      final playerId = game.currentPlayerState.player.id;
      final before = game.currentPlayerState.throws.length;

      usePhoneSurface(tester, size: const Size(480, 960));

      await tester.pumpWidget(
        testApp(const Scaffold(body: B74NumericInput()), game: game),
      );

      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(OutlinedButton, '0').last);

      await tester.pump();
      await tester.tap(find.text('ACCEPT'));
      await tester.pumpAndSettle();

      expect(find.text('DUBBELPOGINGEN'), findsOneWidget);

      final dialog = find.byType(AlertDialog);

      await tester.tap(
        find.descendant(
          of: dialog,
          matching: find.widgetWithText(OutlinedButton, '3'),
        ),
      );

      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      });

      await tester.pumpAndSettle();

      final state = game.playerStates.firstWhere(
        (state) => state.player.id == playerId,
      );

      expect(state.throws.length, before + 1);
      expect(state.throws.last.score, 0);
      expect(state.throws.last.actualCheckoutDarts, 3);
      expect(state.remaining, 40);
      expect(find.text('DUBBELPOGINGEN'), findsNothing);
    });

    Future<void> openSmartCheckout(WidgetTester tester, int score) async {
      usePhoneSurface(tester, size: const Size(480, 960));

      await tester.pumpWidget(
        testApp(const Scaffold(body: B74NumericInput()), game: game),
      );

      await tester.pumpAndSettle();

      for (final digit in '$score'.split('')) {
        await tester.tap(find.widgetWithText(OutlinedButton, digit).last);
        await tester.pump();
      }

      await tester.tap(find.text('ACCEPT'));
      await tester.pumpAndSettle();
    }

    Future<void> prepareCheckout(int remaining) async {
      final players = await insertPlayers(['Smart A', 'Smart B']);

      await game.startGame(
        Game(
          startScore: 501,
          checkoutMode: CheckoutMode.doubleOut,
          legs: 3,
          sets: 1,
          createdAt: DateTime.now(),
          startingOrder: StartingOrder.fixed,
        ),
        players,
      );

      var points = 501 - remaining;

      while (points > 0) {
        final score = points > 180 ? 180 : points;
        await game.submitNumericVisit(score);
        await game.submitNumericVisit(0);
        points -= score;
      }

      expect(game.currentPlayerState.remaining, remaining);
    }

    test('SMART-PROVIDER-01: 170 rejects two double attempts', () async {
      await prepareCheckout(170);

      final before = game.currentPlayerState.throws.length;
      final playerId = game.currentPlayerState.player.id;

      await expectLater(
        game.submitNumericVisit(170, finishDart: 3, actualCheckoutDarts: 2),
        throwsArgumentError,
      );

      expect(game.currentPlayerState.player.id, playerId);
      expect(game.currentPlayerState.remaining, 170);
      expect(game.currentPlayerState.throws.length, before);
    });

    test(
      'SMART-PROVIDER-02: 100 rejects two attempts with two darts',
      () async {
        await prepareCheckout(100);

        final before = game.currentPlayerState.throws.length;

        await expectLater(
          game.submitNumericVisit(100, finishDart: 2, actualCheckoutDarts: 2),
          throwsArgumentError,
        );

        expect(game.currentPlayerState.remaining, 100);
        expect(game.currentPlayerState.throws.length, before);
      },
    );

    test('SMART-PROVIDER-03: 170 accepts one double attempt', () async {
      await prepareCheckout(170);

      final playerId = game.currentPlayerState.player.id;
      final before = game.currentPlayerState.throws.length;

      await game.submitNumericVisit(170, finishDart: 3, actualCheckoutDarts: 1);

      final state = game.playerStates.firstWhere(
        (state) => state.player.id == playerId,
      );

      expect(state.throws.length, before + 1);
      expect(state.throws.last.score, 170);
      expect(state.throws.last.actualCheckoutDarts, 1);
    });

    test('SMART-PROVIDER-04: legacy checkout remains supported', () async {
      await prepareCheckout(170);

      final playerId = game.currentPlayerState.player.id;

      await game.submitNumericVisit(170, finishDart: 3);

      final state = game.playerStates.firstWhere(
        (state) => state.player.id == playerId,
      );

      expect(state.throws.last.score, 170);
      expect(state.throws.last.actualCheckoutDarts, isNull);
    });

    testWidgets('SMART-UI-01: checkout uses one dialog', (tester) async {
      await openSmartCheckout(tester, 40);

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('CHECKOUT BEVESTIGEN'), findsOneWidget);
      expect(find.text('CHECKOUT!'), findsNothing);

      final confirm = find.widgetWithText(FilledButton, 'BEVESTIG CHECKOUT');

      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

      await tester.tap(find.text('DART 1'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);

      final attempt = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, '1'),
      );

      expect(attempt.selected, isTrue);
      expect(find.widgetWithText(ChoiceChip, '2'), findsNothing);
      expect(find.widgetWithText(ChoiceChip, '3'), findsNothing);

      expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
    });

    testWidgets('SMART-UI-02: changing finish resets attempts', (tester) async {
      await openSmartCheckout(tester, 40);

      await tester.tap(find.text('DART 3'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(ChoiceChip, '3'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('DART 2'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(ChoiceChip, '3'), findsNothing);

      final confirm = find.widgetWithText(FilledButton, 'BEVESTIG CHECKOUT');

      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

      await tester.tap(find.widgetWithText(ChoiceChip, '2'));
      await tester.pumpAndSettle();

      expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
    });

    testWidgets('SMART-UI-03: 100 disables first dart', (tester) async {
      await tester.runAsync(() => prepareCheckout(100));

      await openSmartCheckout(tester, 100);

      final first = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, 'DART 1'),
      );

      expect(first.onSelected, isNull);

      await tester.tap(find.text('DART 2'));
      await tester.pumpAndSettle();

      final attempt = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, '1'),
      );

      expect(attempt.selected, isTrue);
      expect(find.widgetWithText(ChoiceChip, '2'), findsNothing);
    });

    testWidgets('SMART-UI-04: 170 automatically selects both values', (
      tester,
    ) async {
      await tester.runAsync(() => prepareCheckout(170));

      final playerId = game.currentPlayerState.player.id;
      final before = game.currentPlayerState.throws.length;

      await openSmartCheckout(tester, 170);

      for (final n in [1, 2]) {
        final chip = tester.widget<ChoiceChip>(
          find.widgetWithText(ChoiceChip, 'DART $n'),
        );

        expect(chip.onSelected, isNull);
      }

      final third = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, 'DART 3'),
      );

      expect(third.selected, isTrue);

      final attempt = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, '1'),
      );

      expect(attempt.selected, isTrue);

      final confirm = find.widgetWithText(FilledButton, 'BEVESTIG CHECKOUT');

      expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);

      // Automatic selection must never commit the visit.
      expect(game.currentPlayerState.throws.length, before);

      await tester.tap(confirm);
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      });

      await tester.pumpAndSettle();

      final state = game.playerStates.firstWhere(
        (state) => state.player.id == playerId,
      );

      expect(state.throws.length, before + 1);
      expect(state.throws.last.score, 170);
      expect(state.throws.last.dartsUsed, 3);
      expect(state.throws.last.actualCheckoutDarts, 1);
    });

    testWidgets('SMART-UI-05: 169 cannot be confirmed', (tester) async {
      await tester.runAsync(() => prepareCheckout(169));

      final before = game.currentPlayerState.throws.length;
      final playerId = game.currentPlayerState.player.id;

      await openSmartCheckout(tester, 169);

      expect(find.byType(AlertDialog), findsNothing);

      expect(
        find.text('Geen geldige checkout mogelijk voor 169 punten'),
        findsOneWidget,
      );

      expect(game.currentPlayerState.player.id, playerId);
      expect(game.currentPlayerState.remaining, 169);
      expect(game.currentPlayerState.throws.length, before);
    });

    Future<void> settleVisit(WidgetTester tester) async {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      });
      await tester.pumpAndSettle();
    }

    Finder attemptButton(int n) => find.descendant(
      of: find.byType(AlertDialog),
      matching: find.widgetWithText(OutlinedButton, '$n'),
    );

    void expectAttemptChoices(List<int> allowed) {
      expect(find.text('DUBBELPOGINGEN'), findsOneWidget);

      for (final n in [0, 1, 2, 3]) {
        expect(
          attemptButton(n),
          allowed.contains(n) ? findsOneWidget : findsNothing,
        );
      }
    }

    testWidgets('VISIT-UI-01: 141 scoring 60 skips dialog', (tester) async {
      await tester.runAsync(() => prepareCheckout(141));

      final playerId = game.currentPlayerState.player.id;
      final before = game.currentPlayerState.throws.length;

      await openSmartCheckout(tester, 60);
      await settleVisit(tester);

      expect(find.byType(AlertDialog), findsNothing);

      final state = game.playerStates.firstWhere(
        (s) => s.player.id == playerId,
      );

      expect(state.throws.length, before + 1);
      expect(state.remaining, 81);
      expect(state.throws.last.score, 60);
      expect(state.throws.last.actualCheckoutDarts, 0);
    });

    testWidgets('VISIT-UI-02: 141 scoring zero skips dialog', (tester) async {
      await tester.runAsync(() => prepareCheckout(141));

      final playerId = game.currentPlayerState.player.id;
      final before = game.currentPlayerState.throws.length;

      await openSmartCheckout(tester, 0);
      await settleVisit(tester);

      expect(find.byType(AlertDialog), findsNothing);

      final state = game.playerStates.firstWhere(
        (s) => s.player.id == playerId,
      );

      expect(state.throws.length, before + 1);
      expect(state.remaining, 141);
      expect(state.throws.last.actualCheckoutDarts, 0);
    });

    testWidgets('VISIT-UI-03: 141 scoring 101 offers zero or one', (
      tester,
    ) async {
      await tester.runAsync(() => prepareCheckout(141));

      final playerId = game.currentPlayerState.player.id;
      final before = game.currentPlayerState.throws.length;

      await openSmartCheckout(tester, 101);

      expectAttemptChoices([0, 1]);

      expect(game.currentPlayerState.throws.length, before);

      await tester.tap(attemptButton(1));
      await tester.pumpAndSettle();
      await settleVisit(tester);

      final state = game.playerStates.firstWhere(
        (s) => s.player.id == playerId,
      );

      expect(state.throws.length, before + 1);
      expect(state.remaining, 40);
      expect(state.throws.last.actualCheckoutDarts, 1);
    });

    testWidgets('VISIT-UI-04: 141 scoring 120 can be cancelled', (
      tester,
    ) async {
      await tester.runAsync(() => prepareCheckout(141));

      final playerId = game.currentPlayerState.player.id;
      final before = game.currentPlayerState.throws.length;

      await openSmartCheckout(tester, 120);

      expectAttemptChoices([0, 1]);

      await tester.tap(find.text('ANNULEREN'));
      await tester.pumpAndSettle();

      expect(game.currentPlayerState.player.id, playerId);
      expect(game.currentPlayerState.remaining, 141);
      expect(game.currentPlayerState.throws.length, before);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('VISIT-UI-05: 169 scoring 120 skips dialog', (tester) async {
      await tester.runAsync(() => prepareCheckout(169));

      final playerId = game.currentPlayerState.player.id;
      final before = game.currentPlayerState.throws.length;

      await openSmartCheckout(tester, 120);
      await settleVisit(tester);

      expect(find.byType(AlertDialog), findsNothing);

      final state = game.playerStates.firstWhere(
        (s) => s.player.id == playerId,
      );

      expect(state.throws.length, before + 1);
      expect(state.remaining, 49);
      expect(state.throws.last.actualCheckoutDarts, 0);
    });

    testWidgets('VISIT-UI-06: 60 scoring 20 offers zero to two', (
      tester,
    ) async {
      await tester.runAsync(() => prepareCheckout(60));

      final playerId = game.currentPlayerState.player.id;
      final before = game.currentPlayerState.throws.length;

      await openSmartCheckout(tester, 20);

      expectAttemptChoices([0, 1, 2]);

      await tester.tap(attemptButton(2));
      await tester.pumpAndSettle();
      await settleVisit(tester);

      final state = game.playerStates.firstWhere(
        (s) => s.player.id == playerId,
      );

      expect(state.throws.length, before + 1);
      expect(state.remaining, 40);
      expect(state.throws.last.actualCheckoutDarts, 2);
    });

    testWidgets('VISIT-UI-07: 40 scoring zero retains all choices', (
      tester,
    ) async {
      await openSmartCheckout(tester, 0);

      expectAttemptChoices([0, 1, 2, 3]);
    });

    testWidgets('VISIT-UI-08: 141 checkout selects dart 3 and one attempt', (
      tester,
    ) async {
      await tester.runAsync(() => prepareCheckout(141));

      final playerId = game.currentPlayerState.player.id;
      final before = game.currentPlayerState.throws.length;

      await openSmartCheckout(tester, 141);

      expect(find.text('CHECKOUT BEVESTIGEN'), findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);

      for (final n in [1, 2]) {
        expect(
          tester
              .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'DART $n'))
              .onSelected,
          isNull,
        );
      }

      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'DART 3'))
            .selected,
        isTrue,
      );

      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '1'))
            .selected,
        isTrue,
      );

      expect(find.widgetWithText(ChoiceChip, '0'), findsNothing);
      expect(find.widgetWithText(ChoiceChip, '2'), findsNothing);
      expect(find.widgetWithText(ChoiceChip, '3'), findsNothing);

      expect(game.currentPlayerState.throws.length, before);

      await tester.tap(find.text('BEVESTIG CHECKOUT'));
      await tester.pumpAndSettle();
      await settleVisit(tester);

      final state = game.playerStates.firstWhere(
        (s) => s.player.id == playerId,
      );

      expect(state.throws.length, before + 1);
      expect(state.throws.last.score, 141);
      expect(state.throws.last.dartsUsed, 3);
      expect(state.throws.last.actualCheckoutDarts, 1);
    });

    testWidgets('VISIT-UI-09: 170 scoring 120 offers zero or one', (
      tester,
    ) async {
      await tester.runAsync(() => prepareCheckout(170));

      final playerId = game.currentPlayerState.player.id;
      final before = game.currentPlayerState.throws.length;

      await openSmartCheckout(tester, 120);

      expectAttemptChoices([0, 1]);

      await tester.tap(attemptButton(0));
      await tester.pumpAndSettle();
      await settleVisit(tester);

      final state = game.playerStates.firstWhere(
        (s) => s.player.id == playerId,
      );

      expect(state.throws.length, before + 1);
      expect(state.remaining, 50);
      expect(state.throws.last.actualCheckoutDarts, 0);
    });

    Future<void> expectRejectedVisit({
      required int remaining,
      required int score,
      required int attempts,
      bool bust = false,
      int? bustDarts,
    }) async {
      await prepareCheckout(remaining);

      final playerId = game.currentPlayerState.player.id;
      final before = game.currentPlayerState.throws.length;
      final totalBefore = game.playerStates.fold<int>(
        0,
        (sum, state) => sum + state.throws.length,
      );

      await expectLater(
        game.submitNumericVisit(
          score,
          bust: bust,
          bustDarts: bustDarts,
          actualCheckoutDarts: attempts,
        ),
        throwsArgumentError,
      );

      expect(game.currentPlayerState.player.id, playerId);
      expect(game.currentPlayerState.remaining, remaining);
      expect(game.currentPlayerState.throws.length, before);

      expect(
        game.playerStates.fold<int>(
          0,
          (sum, state) => sum + state.throws.length,
        ),
        totalBefore,
      );
    }

    test('VISIT-PROVIDER-01: 141 scoring 60 rejects one attempt', () async {
      await expectRejectedVisit(remaining: 141, score: 60, attempts: 1);
    });

    test('VISIT-PROVIDER-02: 141 scoring 101 rejects two attempts', () async {
      await expectRejectedVisit(remaining: 141, score: 101, attempts: 2);
    });

    test('VISIT-PROVIDER-03: 501 scoring 180 rejects one attempt', () async {
      await expectRejectedVisit(remaining: 501, score: 180, attempts: 1);
    });

    test('VISIT-PROVIDER-04: 141 bust rejects two attempts', () async {
      await expectRejectedVisit(
        remaining: 141,
        score: 0,
        attempts: 2,
        bust: true,
        bustDarts: 3,
      );
    });

    test('VISIT-PROVIDER-05: 141 bust accepts one attempt', () async {
      await prepareCheckout(141);

      final playerId = game.currentPlayerState.player.id;
      final before = game.currentPlayerState.throws.length;

      await game.submitNumericVisit(
        0,
        bust: true,
        bustDarts: 3,
        actualCheckoutDarts: 1,
      );

      final state = game.playerStates.firstWhere(
        (s) => s.player.id == playerId,
      );

      expect(state.throws.length, before + 1);
      expect(state.remaining, 141);
      expect(state.throws.last.score, 0);
      expect(state.throws.last.bust, isTrue);
      expect(state.throws.last.dartsUsed, 3);
      expect(state.throws.last.actualCheckoutDarts, 1);
    });

    test(
      'VISIT-PROVIDER-06: legacy visit preserves unknown attempts',
      () async {
        await prepareCheckout(141);

        final playerId = game.currentPlayerState.player.id;

        await game.submitNumericVisit(60);

        final state = game.playerStates.firstWhere(
          (s) => s.player.id == playerId,
        );

        expect(state.remaining, 81);
        expect(state.throws.last.actualCheckoutDarts, isNull);
      },
    );

    test('VISIT-PROVIDER-07: impossible early bust is rejected', () async {
      await expectRejectedVisit(
        remaining: 141,
        score: 0,
        attempts: 0,
        bust: true,
        bustDarts: 2,
      );
    });

    testWidgets('VISIT-BUST-UI-01: 141 disables early bust darts', (
      tester,
    ) async {
      await tester.runAsync(() => prepareCheckout(141));

      final playerId = game.currentPlayerState.player.id;
      final before = game.currentPlayerState.throws.length;

      await tester.pumpWidget(
        MaterialApp(
          home: ChangeNotifierProvider<GameProvider>.value(
            value: game,
            child: const Scaffold(body: B74NumericInput()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(OutlinedButton, 'BUST'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'ACCEPT'));
      await tester.pumpAndSettle();

      expect(find.text('Bij welke dart ontstond de BUST?'), findsOneWidget);

      for (final n in [1, 2]) {
        expect(
          tester
              .widget<TextButton>(find.widgetWithText(TextButton, 'DART $n'))
              .onPressed,
          isNull,
        );
      }

      final third = find.widgetWithText(TextButton, 'DART 3');

      expect(tester.widget<TextButton>(third).onPressed, isNotNull);

      await tester.tap(third);
      await tester.pumpAndSettle();

      expectAttemptChoices([0, 1]);

      await tester.tap(attemptButton(1));
      await tester.pumpAndSettle();
      await settleVisit(tester);

      final state = game.playerStates.firstWhere(
        (s) => s.player.id == playerId,
      );

      expect(state.throws.length, before + 1);
      expect(state.remaining, 141);
      expect(state.throws.last.bust, isTrue);
      expect(state.throws.last.score, 0);
      expect(state.throws.last.dartsUsed, 3);
      expect(state.throws.last.actualCheckoutDarts, 1);
    });

    testWidgets('VISIT-BUST-UI-02: 60 first dart bust records zero', (
      tester,
    ) async {
      await tester.runAsync(() => prepareCheckout(60));

      final playerId = game.currentPlayerState.player.id;
      final before = game.currentPlayerState.throws.length;

      await tester.pumpWidget(
        MaterialApp(
          home: ChangeNotifierProvider<GameProvider>.value(
            value: game,
            child: const Scaffold(body: B74NumericInput()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(OutlinedButton, 'BUST'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'ACCEPT'));
      await tester.pumpAndSettle();

      expect(find.text('Bij welke dart ontstond de BUST?'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'DART 1'));
      await tester.pumpAndSettle();
      await settleVisit(tester);

      expect(find.byType(AlertDialog), findsNothing);

      final state = game.playerStates.firstWhere(
        (s) => s.player.id == playerId,
      );

      expect(state.throws.length, before + 1);
      expect(state.remaining, 60);
      expect(state.throws.last.bust, isTrue);
      expect(state.throws.last.dartsUsed, 1);
      expect(state.throws.last.actualCheckoutDarts, 0);
    });

    testWidgets('VISIT-BUST-UI-03: cancelling attempts preserves visit', (
      tester,
    ) async {
      await tester.runAsync(() => prepareCheckout(141));

      final playerId = game.currentPlayerState.player.id;
      final before = game.currentPlayerState.throws.length;

      await tester.pumpWidget(
        MaterialApp(
          home: ChangeNotifierProvider<GameProvider>.value(
            value: game,
            child: const Scaffold(body: B74NumericInput()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(OutlinedButton, 'BUST'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'ACCEPT'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(TextButton, 'DART 3'));
      await tester.pumpAndSettle();

      expectAttemptChoices([0, 1]);

      await tester.tap(find.text('ANNULEREN'));
      await tester.pumpAndSettle();

      expect(game.currentPlayerState.player.id, playerId);
      expect(game.currentPlayerState.remaining, 141);
      expect(game.currentPlayerState.throws.length, before);
      expect(find.byType(AlertDialog), findsNothing);
    });

    Future<void> openConfirmation(WidgetTester tester) async {
      usePhoneSurface(tester, size: const Size(480, 960));
      await tester.pumpWidget(
        testApp(const Scaffold(body: B74NumericInput()), game: game),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, '4').last);
      await tester.pump();
      await tester.tap(find.widgetWithText(OutlinedButton, '0').last);
      await tester.pump();
      await tester.tap(find.text('ACCEPT'));
      await tester.pumpAndSettle();
      expect(find.text('CHECKOUT BEVESTIGEN'), findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.tap(find.text('DART 2'));
      await tester.pumpAndSettle();

      expect(find.text('CHECKOUT BEVESTIGEN'), findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);
    }

    testWidgets('ANNULEREN does not record a checkout or advance the leg', (
      tester,
    ) async {
      final beforeId = game.currentPlayerState.player.id;
      final beforeCount = game.currentPlayerState.throws.length;
      await openConfirmation(tester);
      await tester.tap(find.text('ANNULEREN'));
      await tester.pumpAndSettle();
      expect(game.currentPlayerState.player.id, beforeId);
      expect(game.currentPlayerState.remaining, 40);
      expect(game.currentPlayerState.throws.length, beforeCount);
      expect(find.text('40'), findsOneWidget);
    });

    testWidgets('BEVESTIG CHECKOUT commits the finish once', (tester) async {
      final finishingPlayer = game.currentPlayerState.player.id;
      final beforeCount = game.currentPlayerState.throws.length;
      await openConfirmation(tester);

      final confirmButton = find.widgetWithText(
        FilledButton,
        'BEVESTIG CHECKOUT',
      );

      expect(tester.widget<FilledButton>(confirmButton).onPressed, isNull);

      expect(find.widgetWithText(ChoiceChip, '3'), findsNothing);

      await tester.tap(find.widgetWithText(ChoiceChip, '2'));
      await tester.pumpAndSettle();

      expect(tester.widget<FilledButton>(confirmButton).onPressed, isNotNull);

      await tester.tap(confirmButton);
      await tester.pumpAndSettle();
      // Allow async database work to complete after the dialog route closes.
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      });
      await tester.pumpAndSettle();
      final finishingState = game.playerStates.firstWhere(
        (state) => state.player.id == finishingPlayer,
      );
      expect(
        finishingState.throws.length,
        beforeCount + 1,
        reason:
            'Checkout niet geregistreerd. '
            'Schermtekst: ${tester.widgetList<Text>(find.byType(Text)).map((w) => w.data).whereType<String>().join(' | ')}; '
            'leg: ${game.currentLeg}, speler: ${game.currentPlayerState.player.id}, '
            'remaining: ${finishingState.remaining}, gameOver: ${game.gameOver}, '
            'visibleErrors: ${tester.widgetList<Text>(find.byType(Text)).map((w) => w.data).whereType<String>().where((s) => s.contains('Error') || s.contains('Exception') || s.contains('Ongeldige') || s.contains('StateError')).join(' | ')}',
      );
      expect(finishingState.throws.last.score, 40);
      expect(finishingState.throws.last.dartsUsed, 2);
      expect(finishingState.throws.last.actualCheckoutDarts, 2);
      expect(find.text('CHECKOUT BEVESTIGEN'), findsNothing);
    });
  });
}
