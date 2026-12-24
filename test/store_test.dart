import 'dart:io';

import 'package:dartverse/x01.dart';
import 'package:dartverse/store.dart' as local;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('SQLite reopen, finish, idempotent save and undo', () async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('dartverse-');
    Future<local.Store> open() =>
        local.Store.open(databaseFactoryFfi, '${dir.path}/test.db');
    var db = await open();
    addTearDown(() async {
      await db.db.close();
      await dir.delete(recursive: true);
    });
    await db.profile('A', null);
    await db.profile('B', null);
    final ids = (await db.profiles()).map((p) => p.id).toList();
    final m = local.Match.start(Rules(ids, start: 60, grams: 23.5));
    m.game.throwDart(Hit(20));
    await db.save(m);
    await db.db.close();
    db = await open();
    final copy = (await db.games()).single;
    expect(copy.id, m.id);
    expect(copy.game.rules.grams, 23.5);
    expect(copy.game.current.left, 40);
    copy.game.throwDart(Hit(20, 2));
    await db.save(copy);
    await db.save(copy);
    await db.db.close();
    db = await open();
    expect((await db.games()).single.game.winner, 0);
    expect((await db.stats(ids.first))['matches'], 1);
    await db.save(copy.withGame(copy.game.undo()));
    expect((await db.stats(ids.first))['matches'], 0);
    expect((await db.games()).single.game.winner, isNull);
  });
}
