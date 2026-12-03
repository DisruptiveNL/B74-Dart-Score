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
      expect(find.text('CHECKOUT!'), findsOneWidget);
      await tester.tap(find.text('DART 2'));
      await tester.pumpAndSettle();
      expect(find.text('CHECKOUT BEVESTIGEN'), findsOneWidget);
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
