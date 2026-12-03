import 'dart:io';

import 'package:dartscore_app/database/db_helper.dart';
import 'package:dartscore_app/models/dart_throw.dart';
import 'package:dartscore_app/models/game.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory dir;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('b74_actual_checkout');
    DbHelper.debugDatabasePath = '${dir.path}/dartscore.db';
    await DbHelper.debugReset();
  });

  tearDown(() async {
    await DbHelper.debugReset();
    DbHelper.debugDatabasePath = null;
    await dir.delete(recursive: true);
  });

  Future<int> createGame(Database db) => db.insert('games', {
    'start_score': 501,
    'checkout_mode': CheckoutMode.doubleOut.index,
    'created_at': 1000,
  });

  DartThrow visit(int gameId, int? actual) => DartThrow(
    gameId: gameId,
    playerId: 1,
    score: 0,
    dartsUsed: 3,
    leg: 1,
    set: 1,
    remainingBefore: 40,
    thrownAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
    checkoutDarts: 3,
    actualCheckoutDarts: actual,
  );

  test('ACT-01: model preserves unknown and explicit values', () {
    for (final actual in <int?>[null, 0, 1, 2, 3]) {
      final original = visit(1, actual);
      final restored = DartThrow.fromMap(original.toMap());

      expect(restored.actualCheckoutDarts, actual);
      expect(restored.checkoutDarts, 3);
    }
  });

  test('ACT-02: legacy maps remain readable', () {
    final map = visit(1, null).toMap();
    map.remove('actual_checkout_darts');

    expect(DartThrow.fromMap(map).actualCheckoutDarts, isNull);
  });

  test('ACT-03: SQLite preserves explicit values after reopen', () async {
    final db = await DbHelper.instance.db;
    final gameId = await createGame(db);
    final ids = <int>[];
    final values = <int?>[null, 0, 1, 2, 3];

    for (final actual in values) {
      ids.add(await DbHelper.instance.insertThrow(visit(gameId, actual)));
    }

    await DbHelper.debugReset();
    final reopened = await DbHelper.instance.db;

    for (var i = 0; i < ids.length; i++) {
      final rows = await reopened.query(
        'dart_throws',
        where: 'id = ?',
        whereArgs: [ids[i]],
      );

      final restored = DartThrow.fromMap(
        Map<String, dynamic>.from(rows.single)..['set'] = rows.single['set_'],
      );
      expect(restored.actualCheckoutDarts, values[i]);
      expect(restored.checkoutDarts, 3);
    }
  });

  test('ACT-04: migration 36 to 37 preserves legacy data', () async {
    final db = await DbHelper.instance.db;
    final gameId = await createGame(db);

    final legacy = visit(gameId, null).toMap();
    legacy.remove('actual_checkout_darts');
    legacy['set_'] = legacy.remove('set');

    final id = await db.insert('dart_throws', legacy);

    await db.execute(
      'ALTER TABLE dart_throws DROP COLUMN actual_checkout_darts',
    );
    await db.execute('PRAGMA user_version = 36');
    await DbHelper.debugReset();

    final reopened = await DbHelper.instance.db;
    expect(await reopened.getVersion(), 37);

    final rows = await reopened.query(
      'dart_throws',
      where: 'id = ?',
      whereArgs: [id],
    );

    final restored = DartThrow.fromMap(
      Map<String, dynamic>.from(rows.single)..['set'] = rows.single['set_'],
    );
    expect(restored.actualCheckoutDarts, isNull);
    expect(restored.checkoutDarts, 3);
    expect(restored.remainingBefore, 40);
    expect(restored.dartsUsed, 3);
    expect(restored.gameId, gameId);
  });

  test('ACT-05: database rejects invalid attempt counts', () async {
    final db = await DbHelper.instance.db;
    final gameId = await createGame(db);

    for (final invalid in [-1, 4]) {
      await expectLater(
        DbHelper.instance.insertThrow(visit(gameId, invalid)),
        throwsA(
          isA<DatabaseException>().having(
            (e) => e.toString(),
            'constraint',
            contains('CHECK constraint failed'),
          ),
        ),
      );
    }
  });
}
