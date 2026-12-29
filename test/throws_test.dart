import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dartverse/arena.dart';
import 'package:dartverse/backup.dart';
import 'package:dartverse/score.dart';
import 'package:dartverse/store.dart' as local;
import 'package:dartverse/vision.dart';
import 'package:dartverse/x01.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const a = '0123456789abcdef0123456789abcdef';
const b = 'fedcba9876543210fedcba9876543210';
const t20 = Offset(3, -103), d20 = Offset(-2, -166), s20 = Offset(4, -130);

Hit camera(Offset mm) => locate(mm, HitSource.camera, confidence: .75);

Future<local.Store> database() async {
  sqfliteFfiInit();
  final dir = await Directory.systemTemp.createTemp('dv-throws-');
  final store = await local.Store.open(databaseFactoryFfi, '${dir.path}/t.db');
  addTearDown(() async {
    await store.db.close();
    await dir.delete(recursive: true);
  });
  for (final id in [a, b]) {
    await store.db.insert('profiles', {
      'id': id,
      'name': id,
      'created': '2026-01-01T00:00:00Z',
    });
  }
  return store;
}

Future<List<Map<String, Object?>>> rows(local.Store store) =>
    store.db.query('throws', orderBy: 'matchId, seq');

Uint8List encode(Object? json) =>
    Uint8List.fromList(utf8.encode(jsonEncode(json)));

class _Memory implements local.Store {
  local.Match? saved;
  @override
  Future<void> save(local.Match m) async => saved = m;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('v3 migration keeps matches, sessions and settings', () async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('dv-v3-');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/old.db';
    final rules = Rules([a, b], start: 100);
    final arena = Arena(Mode.cricket, [a, b])..hit(Hit(20, 3));
    final old = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 3,
        onCreate: (db, _) async {
          for (final sql in [
            'CREATE TABLE sessions(id TEXT PRIMARY KEY, created TEXT NOT NULL, payload TEXT NOT NULL, revision INTEGER NOT NULL)',
            'CREATE TABLE preferences(id TEXT PRIMARY KEY, payload TEXT NOT NULL)',
            'CREATE TABLE friends(id TEXT PRIMARY KEY REFERENCES profiles(id), publicKey TEXT UNIQUE NOT NULL)',
            'CREATE TABLE signatures(game TEXT PRIMARY KEY REFERENCES games(id), payload TEXT NOT NULL)',
            'CREATE TABLE profiles(id TEXT PRIMARY KEY,name TEXT NOT NULL,photo BLOB,created TEXT NOT NULL)',
            'CREATE TABLE games(id TEXT PRIMARY KEY,created TEXT NOT NULL,rules TEXT NOT NULL,hits TEXT NOT NULL,winner TEXT REFERENCES profiles(id),revision INTEGER NOT NULL DEFAULT 0)',
            'CREATE TABLE results(game TEXT REFERENCES games(id),player TEXT REFERENCES profiles(id),stats TEXT NOT NULL,PRIMARY KEY(game,player))',
          ]) {
            await db.execute(sql);
          }
        },
      ),
    );
    for (final id in [a, b]) {
      await old.insert('profiles', {
        'id': id,
        'name': id,
        'created': '2026-01-01',
      });
    }
    await old.insert('games', {
      'id': 'old',
      'created': '2026-01-01',
      'rules': jsonEncode(rules.json),
      'hits': '[[20,1]]',
      'revision': 4,
    });
    await old.insert('sessions', {
      'id': 'session',
      'created': '2026-01-01',
      'payload': jsonEncode(arena.json),
      'revision': 2,
    });
    await old.insert('preferences', {'id': a, 'payload': '{"grams":22.0}'});
    await old.close();

    var store = await local.Store.open(databaseFactoryFfi, path);
    expect(await store.db.getVersion(), 4);
    expect(await rows(store), isEmpty);
    expect((await store.pref(a))['grams'], 22.0);
    expect((await store.sessions()).single.arena.scores, arena.scores);
    final match = (await store.games()).single;
    expect(match.revision, 4);
    expect(match.game.history.single.mark, isNull);
    // Continuing an old match only records the new dart.
    match.game.throwDart(camera(t20));
    await store.save(match);
    await store.db.close();

    store = await local.Store.open(databaseFactoryFfi, path);
    addTearDown(store.db.close);
    final row = (await rows(store)).single;
    expect(row['seq'], 1);
    expect(row['dart'], 2);
    final history = (await store.games()).single.game.history;
    expect(history.first.mark, isNull);
    expect(history.last.mark!.x, 3 / 170);
    expect(history.last.mark!.y, -103 / 170);
  });

  test('all fields are stored and survive reopening', () async {
    final store = await database();
    final at = DateTime.utc(2026, 5, 4, 3, 2, 1, 7, 9);
    final m = local.Match.start(Rules([a, b], start: 60, legs: 2));
    m.game
      ..throwDart(Hit(20, 1, Mark(HitSource.board, x: .1, y: -.75, at: at)))
      ..throwDart(camera(d20))
      ..throwDart(Hit(5).entered);
    await store.save(m);
    final [first, second, third] = await rows(store);
    expect(first, {
      'id': m.game.history.first.mark!.id,
      'matchId': m.id,
      'seq': 0,
      'playerId': a,
      'legId': '${m.id}:1',
      'visitId': '${m.id}:1:1',
      'dart': 1,
      'segment': 20,
      'multiplier': 1,
      'value': 20,
      'x': .1,
      'y': -.75,
      'source': 'board',
      'confidence': null,
      'thrownAt': '2026-05-04T03:02:01.007009Z',
    });
    expect(second['source'], 'camera');
    expect(second['confidence'], .75);
    expect(second['value'], 40);
    // The checkout ended leg 1, the next dart belongs to B in leg 2.
    expect(third['playerId'], b);
    expect(third['legId'], '${m.id}:2');
    expect(third['visitId'], '${m.id}:2:2');
    expect(third['dart'], 1);
    expect(third['source'], 'score');
    expect([third['x'], third['y'], third['confidence']], [null, null, null]);
    final restored = (await store.games()).single.game;
    expect(
      restored.history.map((h) => h.mark!.json).toList(),
      m.game.history.map((h) => h.mark!.json).toList(),
    );
  });

  test('undo removes only the last position, also across a leg', () async {
    final store = await database();
    var m = local.Match.start(Rules([a, b], start: 60, legs: 2));
    m.game
      ..throwDart(camera(s20))
      ..throwDart(camera(d20))
      ..throwDart(camera(s20));
    await store.save(m);
    final ids = [for (final r in await rows(store)) r['id']];
    for (final count in [2, 1]) {
      m = m.withGame(m.game.undo());
      await store.save(m);
      expect([
        for (final r in await rows(store)) r['id'],
      ], ids.take(count).toList());
    }
    m.game.throwDart(camera(d20));
    await store.save(m);
    final again = await rows(store);
    expect(again, hasLength(2));
    expect(again.first['id'], ids.first);
    expect(again.last['id'], isNot(ids[1]));
    expect(again.last['visitId'], '${m.id}:1:1');
    expect(again.last['dart'], 2);
    expect((await store.games()).single.game.history, hasLength(2));
  });

  test('session undo removes positions together with bot replies', () async {
    final store = await database();
    var arena = Arena(Mode.bot, [a, 'cpu:3:1']);
    var s = await store.record(local.Session.start(arena), arena);
    for (final mm in [s20, t20, s20]) {
      arena = s.arena.copy()..hit(camera(mm));
      s = await store.record(s, arena);
    }
    arena = s.arena.copy()..auto(Random(1));
    s = await store.record(s, arena);
    expect(s.arena.hits.length, greaterThan(3));
    expect(await rows(store), hasLength(3));
    final loaded = (await store.sessions()).single;
    expect(loaded.arena.hits[1].mark!.json, arena.hits[1].mark!.json);
    s = await store.record(loaded, loaded.arena.undo()!);
    expect(s.arena.hits, hasLength(2));
    expect((await rows(store)).map((r) => r['seq']), [0, 1]);
  });

  test('stale and duplicate writes leave score and positions intact', () async {
    final store = await database();
    final m = local.Match.start(Rules([a, b]));
    await store.save(m);
    final one = (await store.games()).single;
    final two = (await store.games()).single;
    one.game.throwDart(camera(t20));
    two.game.throwDart(camera(s20));
    final results = await Future.wait([
      for (final x in [one, two])
        store.save(x).then((_) => true, onError: (_) => false),
    ]);
    expect(results, [true, false]);
    expect((await rows(store)).single['id'], one.game.history.single.mark!.id);
    expect((await store.games()).single.game.history.single.label, 'T20');

    final hit = one.game.history.single;
    expect(() => one.game.throwDart(hit), throwsStateError);
    expect(one.game.history, hasLength(1));
    expect(one.game.players.first.totals['darts'], 1);
    final arena = Arena(Mode.high, [a])..hit(hit);
    expect(() => arena.hit(hit), throwsStateError);
    expect(arena.hits, hasLength(1));
    expect(arena.scores.single, 60);

    // A failing position write rolls the score back as well.
    final other = local.Match.start(Rules([a, b]))..game.throwDart(hit);
    await expectLater(store.save(other), throwsA(isA<DatabaseException>()));
    expect(await store.games(), hasLength(1));
    expect(await rows(store), hasLength(1));
  });

  test('visits never hold more than three darts in any mode', () {
    for (final mode in Mode.values.where((m) => m.index < Mode.cup.index)) {
      final arena = Arena(mode, [
        a,
        mode == Mode.bot ? 'cpu:5:1' : b,
      ], start: 301);
      final rng = Random(3);
      for (var i = 0; i < 200 && !arena.done; i++) {
        if (arena.waiting) arena.predict(arena.possible(true));
        arena.hit(Hit(rng.nextInt(21)));
      }
      expect(arena.places, hasLength(arena.hits.length));
      final visits = <int, List<Place>>{};
      for (final p in arena.places) {
        (visits[p.visit] ??= []).add(p);
      }
      for (final v in visits.values) {
        expect(v.map((p) => p.dart), [for (var i = 1; i <= v.length; i++) i]);
        expect(v.length, lessThanOrEqualTo(3));
        expect(v.map((p) => (p.player, p.leg)).toSet(), hasLength(1));
      }
    }
  });

  test('legs and visits keep counting across tournament pairings', () {
    final cup = Arena(Mode.cup, [
      for (var i = 0; i < 8; i++) 'cpu:5:$i',
    ], legs: 2)..auto(Random(5));
    expect(
      cup.places.last.leg,
      cup.results.fold(
        0,
        (n, g) => n + g.visits.where((v) => v.checkout).length,
      ),
    );
    expect(
      cup.places.last.visit,
      cup.results.fold(0, (n, g) => n + g.visits.length),
    );
  });

  test('coordinates do not depend on camera resolution', () {
    final marks = [
      for (final scale in [1.0, 2.7])
        locate(
          Calibration([
            for (final p in const [
              Offset(200, 30),
              Offset(370, 200),
              Offset(200, 370),
              Offset(30, 200),
            ])
              p * scale,
          ]).board(const Offset(285, 200) * scale),
          HitSource.camera,
        ).mark!,
    ];
    for (final m in marks) {
      expect(m.x, closeTo(.5, 1e-9));
      expect(m.y, closeTo(0, 1e-9));
    }
  });

  test('positions are never invented and invalid data is rejected', () {
    final typed = Hit(20, 3).entered.mark!;
    expect(typed.source, HitSource.score);
    expect([typed.x, typed.y, typed.confidence], [null, null, null]);
    final seen = camera(t20);
    expect(seen.entered, same(seen));
    // Behind the camera horizon the projection returns a placeholder.
    final far = camera(const Offset(1000, 1000));
    expect(far.segment, 0);
    expect(far.mark!.x, isNull);
    expect(
      locate(const Offset(1000, 1000), HitSource.board).mark!.source,
      HitSource.score,
    );
    for (final make in <Mark Function()>[
      () => Mark(HitSource.score, x: 0, y: 0),
      () => Mark(HitSource.board),
      () => Mark(HitSource.camera, x: 0),
      () => Mark(HitSource.camera, x: double.nan, y: 0),
      () => Mark(HitSource.camera, x: 9, y: 0),
      () => Mark(HitSource.camera, x: 0, y: 0, confidence: 1.1),
      () => Mark(HitSource.board, x: 0, y: 0, confidence: .5),
    ]) {
      expect(make, throwsArgumentError);
    }
  });

  test('backup restores positions and still accepts older exports', () async {
    final source = await database();
    final m = local.Match.start(Rules([a, b], start: 40));
    m.game
      ..throwDart(Hit(0).entered)
      ..throwDart(camera(d20));
    await source.save(m);
    final arena = Arena(Mode.high, [a])..hit(camera(t20));
    await source.record(local.Session.start(arena), arena);
    final bytes = await source.exportData();
    Map<String, dynamic> json() => jsonDecode(utf8.decode(bytes));

    final target = await database();
    final older = json()..remove('throws');
    await target.restore(encode(older));
    expect(await rows(target), isEmpty);
    expect(await target.games(), hasLength(1));
    // A newer export adds the missing positions, an older one keeps them.
    for (final data in [bytes, bytes, encode(older)]) {
      await target.restore(data);
      expect(await rows(target), await rows(source));
    }
    expect((await target.stats(a))['matches'], 1);
  });

  test('backup with inconsistent positions is rolled back', () async {
    final source = await database();
    final m = local.Match.start(Rules([a, b]))..game.throwDart(camera(t20));
    await source.save(m);
    final bytes = await source.exportData();
    final target = await database();
    for (final change in <void Function(Map<String, dynamic>)>[
      // Coordinates in another field.
      (t) => t[m.id][0][4] = .9,
      // No such dart.
      (t) => t[m.id][0][0] = 1,
      // Two entries for one dart.
      (t) => t[m.id].add(t[m.id][0]),
      // Keypad input with a position.
      (t) => t[m.id][0][2] = 'score',
      // No such match.
      (t) => t['other'] = t.remove(m.id),
    ]) {
      final data = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      change(data['throws']);
      await expectLater(target.restore(encode(data)), throwsA(anything));
      expect(await target.games(), isEmpty);
      expect(await rows(target), isEmpty);
    }
    await target.restore(bytes);
    expect(await rows(target), await rows(source));
  });

  testWidgets('keypad input is recorded without a position', (tester) async {
    final db = _Memory();
    final m = local.Match.start(Rules([a, b], start: 40));
    await tester.pumpWidget(MaterialApp(home: Score(db, m, ['Ada', 'Ben'])));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Miss'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Miss'));
    await tester.pumpAndSettle();
    final mark = db.saved!.game.history.single.mark!;
    expect(mark.source, HitSource.score);
    expect(mark.x, isNull);
  });
}
