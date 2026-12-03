import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dartscore_app/widgets/b74_doubles_numeric_input.dart';

void main() {
  late List<List<Object?>> submissions;

  setUp(() {
    submissions = [];
  });

  Future<void> enterCheckout(
    WidgetTester tester,
    int remaining, {
    String mode = 'double',
  }) async {
    tester.view.physicalSize = const Size(480, 960);
    tester.view.devicePixelRatio = 1;

    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: B74DoublesNumericInput(
            remaining: remaining,
            checkOut: mode,
            onSubmit: (score, bust, checkout, dart) async {
              submissions.add([score, bust, checkout, dart]);
            },
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    for (final digit in '$remaining'.split('')) {
      await tester.tap(find.widgetWithText(OutlinedButton, digit).last);
      await tester.pump();
    }

    await tester.tap(find.text('ACCEPT'));
    await tester.pumpAndSettle();
  }

  TextButton dartButton(WidgetTester tester, int dart) =>
      tester.widget<TextButton>(find.widgetWithText(TextButton, 'DART $dart'));

  testWidgets('SMART-701-01: 40 allows all finish darts', (tester) async {
    await enterCheckout(tester, 40);

    for (final dart in [1, 2, 3]) {
      expect(dartButton(tester, dart).onPressed, isNotNull);
    }

    expect(submissions, isEmpty);

    await tester.tap(find.text('DART 2'));
    await tester.pumpAndSettle();

    expect(submissions, [
      [40, false, true, 2],
    ]);
  });

  testWidgets('SMART-701-02: 100 disables dart one', (tester) async {
    await enterCheckout(tester, 100);

    expect(dartButton(tester, 1).onPressed, isNull);
    expect(dartButton(tester, 2).onPressed, isNotNull);
    expect(dartButton(tester, 3).onPressed, isNotNull);

    await tester.tap(find.text('DART 2'));
    await tester.pumpAndSettle();

    expect(submissions, [
      [100, false, true, 2],
    ]);
  });

  testWidgets('SMART-701-03: 170 requires dart three', (tester) async {
    await enterCheckout(tester, 170);

    expect(dartButton(tester, 1).onPressed, isNull);
    expect(dartButton(tester, 2).onPressed, isNull);
    expect(dartButton(tester, 3).onPressed, isNotNull);

    expect(submissions, isEmpty);

    await tester.tap(find.text('DART 3'));
    await tester.pumpAndSettle();

    expect(submissions, [
      [170, false, true, 3],
    ]);
  });

  testWidgets('SMART-701-04: 169 cannot finish', (tester) async {
    await enterCheckout(tester, 169);

    expect(find.byType(AlertDialog), findsNothing);

    expect(
      find.text('Geen geldige checkout mogelijk voor 169 punten'),
      findsOneWidget,
    );

    expect(submissions, isEmpty);
  });

  testWidgets('SMART-701-05: cancelling preserves input', (tester) async {
    await enterCheckout(tester, 40);

    await tester.tap(find.text('ANNULEREN'));
    await tester.pumpAndSettle();

    expect(submissions, isEmpty);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('40'), findsOneWidget);

    final accept = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'ACCEPT'),
    );

    expect(accept.onPressed, isNotNull);
  });

  testWidgets('SMART-701-06: straight-out allows 25', (tester) async {
    await enterCheckout(tester, 25, mode: 'straight');

    expect(dartButton(tester, 1).onPressed, isNotNull);

    await tester.tap(find.text('DART 1'));
    await tester.pumpAndSettle();

    expect(submissions, [
      [25, false, true, 1],
    ]);
  });

  testWidgets('SMART-701-07: master-out allows triple 20', (tester) async {
    await enterCheckout(tester, 60, mode: 'master');

    expect(dartButton(tester, 1).onPressed, isNotNull);

    await tester.tap(find.text('DART 1'));
    await tester.pumpAndSettle();

    expect(submissions, [
      [60, false, true, 1],
    ]);
  });

  testWidgets('SMART-701-08: double-out rejects one dart on 60', (
    tester,
  ) async {
    await enterCheckout(tester, 60);

    expect(dartButton(tester, 1).onPressed, isNull);
    expect(dartButton(tester, 2).onPressed, isNotNull);
    expect(dartButton(tester, 3).onPressed, isNotNull);

    expect(submissions, isEmpty);
  });
}
