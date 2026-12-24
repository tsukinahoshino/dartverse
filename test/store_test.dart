import 'dart:io';
import 'dart:convert';

import 'package:dartverse/x01.dart';
import 'package:dartverse/store.dart' as local;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test(
    'v1 migration preserves profiles, finished results and playable visits',
    () async {
      sqfliteFfiInit();
      final dir = await Directory.systemTemp.createTemp('dv-upgrade-');
      final path = '${dir.path}/old.db';
      addTearDown(() => dir.delete(recursive: true));
      final legacy = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            await db.execute(
              'CREATE TABLE profiles(id TEXT PRIMARY KEY,name TEXT NOT NULL,photo BLOB,created TEXT NOT NULL)',
            );
            await db.execute(
              'CREATE TABLE games(id TEXT PRIMARY KEY,created TEXT NOT NULL,rules TEXT NOT NULL,hits TEXT NOT NULL,winner TEXT REFERENCES profiles(id))',
            );
            await db.execute(
              'CREATE TABLE results(game TEXT REFERENCES games(id),player TEXT REFERENCES profiles(id),stats TEXT NOT NULL,PRIMARY KEY(game,player))',
            );
          },
        ),
      );
      final rules = Rules(['a', 'b'], start: 40);
      for (final id in rules.ids) {
        await legacy.insert('profiles', {
          'id': id,
          'name': id,
          'created': '2026-01-01',
        });
      }
      for (final done in [false, true]) {
        await legacy.insert('games', {
          'id': done ? 'end' : 'live',
          'created': '2026-01-01',
          'rules': jsonEncode(rules.json),
          'hits': done ? '[[20,2]]' : '[[20,1]]',
          'winner': done ? 'a' : null,
        });
      }
      final end = Game(rules, [Hit(20, 2)]);
      for (final (i, p) in end.players.indexed) {
        await legacy.insert('results', {
          'game': 'end',
          'player': rules.ids[i],
          'stats': jsonEncode(p.totals),
        });
      }
      await legacy.close();
      final store = await local.Store.open(databaseFactoryFfi, path);
      addTearDown(store.db.close);
      expect(await store.db.getVersion(), 4);
      expect((await store.profiles()).length, 2);
      final live = (await store.games()).singleWhere((m) => m.id == 'live');
      live.game.throwDart(Hit(20));
      await store.save(live);
      final bust = (await store.games()).singleWhere((m) => m.id == 'live');
      expect(bust.game.players.first.left, 40);
      expect(bust.game.players.first.totals['points'], 0);
      final undone = bust.withGame(bust.game.undo());
      await store.save(undone);
      undone.game.throwDart(Hit(10, 2));
      await store.save(undone);
      final totals = await store.stats('a');
      expect(totals['matches'], 2);
      expect(totals['wins'], 2);
      expect(totals['tries'], 3);
      expect(totals['nine'], 80);
      expect(totals['nineDarts'], 3);
      expect(totals['darts'], 3);
      expect(totals['points'], 80);
    },
  );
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
    final stale = (await db.games()).single;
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
    stale.game.throwDart(Hit(0));
    await expectLater(db.save(stale), throwsStateError);
    expect((await db.games()).single.game.winner, 0);
    expect((await db.stats(ids.first))['matches'], 1);
    await db.save(copy.withGame(copy.game.undo()));
    expect((await db.stats(ids.first))['matches'], 0);
    expect((await db.games()).single.game.winner, isNull);
  });

  test('running match requires existing player IDs', () async {
    sqfliteFfiInit();
    final store = await local.Store.open(
      databaseFactoryFfi,
      inMemoryDatabasePath,
    );
    addTearDown(store.db.close);
    await expectLater(
      store.save(local.Match.start(Rules(['missing', 'other']))),
      throwsStateError,
    );
    expect(await store.games(), isEmpty);
  });
}
