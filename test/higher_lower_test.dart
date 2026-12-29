import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartverse/arena.dart';
import 'package:dartverse/backup.dart';
import 'package:dartverse/main.dart';
import 'package:dartverse/match.dart';
import 'package:dartverse/play.dart';
import 'package:dartverse/store.dart' as local;
import 'package:dartverse/trends.dart';
import 'package:dartverse/x01.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Arena game([List<String> ids = const ['a'], int rounds = 10]) =>
    Arena(Mode.higherLower, ids, rounds: rounds);

/// Three darts that add up to [sum].
List<Hit> thrown(int sum) {
  final fields = [Hit(0), for (final h in Rules.board) h];
  for (final x in fields) {
    for (final y in fields) {
      for (final z in fields) {
        if (x.value + y.value + z.value == sum) return [x, y, z];
      }
    }
  }
  throw ArgumentError('$sum');
}

void visit(Arena a, int sum, [bool? higher]) {
  if (higher != null) a.predict(higher);
  thrown(sum).forEach(a.hit);
}

Arena reread(Arena a) =>
    Arena.read(jsonDecode(jsonEncode(a.json)) as Map<String, dynamic>);

Future<String> path() async {
  sqfliteFfiInit();
  final dir = await Directory.systemTemp.createTemp('dv-hl-');
  addTearDown(() => dir.delete(recursive: true));
  return '${dir.path}/t.db';
}

Future<local.Store> open(String file) async {
  final store = await local.Store.open(databaseFactoryFfi, file);
  addTearDown(store.db.close);
  return store;
}

Future<List<String>> players(local.Store store, List<String> names) async {
  for (final n in names) {
    await store.profile(n, null);
  }
  return [for (final p in await store.profiles()) p.id];
}

void main() {
  group('rules', () {
    test('first visit sets the reference and scores nothing', () {
      final a = game();
      expect(a.predicting, isFalse);
      expect(() => a.predict(true), throwsStateError);
      visit(a, 60);
      expect(a.references, [60]);
      expect(a.scores, [0]);
      expect(a.attempts, [0]);
      expect(a.hitRate(0), isNull);
      expect(a.waiting, isTrue);
      expect(() => a.hit(Hit(20)), throwsStateError);
      expect(a.hits, hasLength(3));
    });

    test('higher and lower score, wrong and equal reset the streak', () {
      final a = game();
      visit(a, 60);
      visit(a, 80, true);
      expect(a.notice, 'Richtig · +1');
      visit(a, 40, false);
      expect((a.scores[0], a.streaks[0], a.bestStreaks[0]), (2, 2, 2));
      visit(a, 40, true); // Equal.
      expect(a.notice, 'Gleichstand · kein Punkt');
      expect((a.scores[0], a.streaks[0], a.bestStreaks[0]), (2, 0, 2));
      visit(a, 40, false); // Equal the other way round.
      expect(a.scores[0], 2);
      visit(a, 20, true); // Wrong.
      expect(a.notice, 'Falsch · kein Punkt');
      visit(a, 50, true);
      expect((a.scores[0], a.streaks[0], a.bestStreaks[0]), (3, 1, 2));
      expect(a.references, [50]);
      expect(a.attempts, [6]);
      expect(a.hitRate(0), 50);
    });

    test('0 and 180 offer only the possible direction', () {
      final a = game();
      visit(a, 0);
      expect((a.possible(true), a.possible(false)), (true, false));
      expect(() => a.predict(false), throwsStateError);
      visit(a, 180, true);
      expect(a.scores, [1]);
      expect((a.possible(true), a.possible(false)), (false, true));
      expect(() => a.predict(true), throwsStateError);
      visit(a, 100, false);
      expect(a.scores, [2]);
    });

    test('the prediction can change until the first dart', () {
      final a = game();
      visit(a, 60);
      a.predict(true);
      a.predict(false);
      expect(a.guess, isFalse);
      expect(a.guesses, [false]);
      a.hit(Hit(1));
      expect(() => a.predict(true), throwsStateError);
    });

    test('players keep their own reference, ties share the win', () {
      final a = game(['a', 'b', 'c'], 2);
      visit(a, 20);
      visit(a, 100);
      visit(a, 60);
      visit(a, 30, true); // a: 1
      visit(a, 90, false); // b: 1
      visit(a, 50, true); // c: 0
      visit(a, 40, true); // a: 2
      visit(a, 95, true); // b: 2
      expect(a.done, isFalse);
      visit(a, 45, false); // c: 1
      expect(a.done, isTrue);
      expect(a.scores, [2, 2, 1]);
      expect(a.references, [40, 95, 45]);
      expect(a.winners, ['a', 'b']);
      expect(a.darts, [9, 9, 9]);
      expect(a.waiting, isFalse);
      expect(() => a.predict(true), throwsStateError);
      expect(reread(a).json, a.json);
      expect(reread(a).winners, ['a', 'b']);
    });

    test('ten scored visits by default', () {
      final a = Arena(Mode.higherLower, ['a']);
      visit(a, 1);
      for (var i = 0; i < 10; i++) {
        expect(a.done, isFalse);
        visit(a, i + 2, true);
      }
      expect(a.done, isTrue);
      expect(a.scores, [10]);
      expect(a.bestStreaks, [10]);
    });

    test('needs a fixed round count', () {
      expect(
        () => Arena(Mode.higherLower, ['a'], rounds: 0),
        throwsArgumentError,
      );
    });

    test('other modes keep their stored format', () {
      for (final mode in [Mode.high, Mode.cricket, Mode.shanghai]) {
        expect(Arena(mode, ['a', 'b']).json.containsKey('guesses'), isFalse);
      }
    });
  });

  group('undo and restore', () {
    test('undo keeps the prediction of the reopened visit', () {
      final a = game(['a', 'b']);
      visit(a, 20);
      visit(a, 30);
      visit(a, 40, true);
      a.predict(false); // b waits.
      final one = a.undo()!;
      expect((one.turn, one.slot, one.guess), (0, 2, true));
      expect(one.scores, [0, 0]);
      expect(one.references, [20, 30]);
      expect(one.guesses, [true]);
      final start = one.undo()!.undo()!;
      expect((start.turn, start.slot, start.guess), (0, 0, true));
      start.predict(false);
      final before = start.undo()!;
      expect((before.turn, before.slot), (1, 2));
      expect(before.guesses, isEmpty);
    });

    test('undo restores the streak of a finished game', () {
      final a = game(['a'], 1);
      visit(a, 20);
      visit(a, 40, true);
      expect(a.done, isTrue);
      final back = a.undo()!;
      expect(back.done, isFalse);
      expect((back.scores[0], back.streaks[0], back.bestStreaks[0]), (0, 0, 0));
      back.hit(Hit(20));
      expect(back.done, isTrue);
    });

    test('a waiting prediction survives copy and reload', () {
      final a = game();
      visit(a, 60);
      a.predict(false);
      expect(a.copy().guess, isFalse);
      expect(reread(a).guess, isFalse);
      expect(reread(a).waiting, isFalse);
    });

    test('a changed reference drops the waiting prediction', () {
      final a = game();
      visit(a, 60);
      a.predict(false);
      final same = a.corrected(2, a.hits[2])!;
      expect(same.guess, isFalse);
      final changed = a.corrected(2, Hit(1))!;
      expect(changed.guess, isNull);
      expect(changed.waiting, isTrue);
      // A reference of 0 must not keep "lower".
      final zero = game();
      zero
        ..hit(Hit(0))
        ..hit(Hit(0))
        ..hit(Hit(5));
      zero.predict(false);
      final none = zero.corrected(2, Hit(0))!;
      expect(none.references, [0]);
      expect(none.guesses, isEmpty);
    });

    test('a correction rescores the finished visit', () {
      final a = game(['a', 'b']);
      visit(a, 20);
      visit(a, 30);
      a.predict(true);
      a
        ..hit(Hit(5))
        ..hit(Hit(5))
        ..hit(Hit(5));
      expect(a.scores, [0, 0]);
      final fixed = a.corrected(8, Hit(20))!;
      expect(fixed.scores, [1, 0]);
      expect(fixed.references, [30, 30]);
    });

    test('unusable predictions in a payload are rejected', () {
      final a = game();
      visit(a, 0);
      visit(a, 10, true);
      for (final guesses in [
        <bool>[],
        [false],
        [true, true, true],
      ]) {
        expect(
          () => Arena.read({...a.json, 'guesses': guesses}),
          throwsA(anything),
          reason: '$guesses',
        );
      }
    });
  });

  group('local data', () {
    test('state, predictions and darts survive a restart', () async {
      final file = await path();
      var store = await local.Store.open(databaseFactoryFfi, file);
      final ids = await players(store, ['A', 'B']);
      final a = game(ids, 2);
      for (final sum in [20, 30]) {
        thrown(sum).map((h) => h.entered).forEach(a.hit);
      }
      var s = await store.record(local.Session.start(a), a);
      final next = s.arena.copy()..predict(true);
      s = await store.record(s, next);
      await store.db.close();

      store = await open(file);
      var loaded = (await store.sessions()).single;
      expect(loaded.arena.json, next.json);
      expect(loaded.arena.guess, isTrue);
      expect(await store.db.query('throws'), hasLength(6));
      final played = loaded.arena.copy();
      thrown(60).map((h) => h.entered).forEach(played.hit);
      loaded = await store.record(loaded, played);
      await store.record(loaded, played.undo()!);
      expect(await store.db.query('throws'), hasLength(8));
      final undone = (await store.sessions()).single.arena;
      expect((undone.slot, undone.guess, undone.scores[0]), (2, true, 0));
    });

    test('backup merges games and rejects a broken prediction', () async {
      final source = await open(await path());
      final ids = await players(source, ['A']);
      final a = game(ids, 1);
      thrown(60).map((h) => h.entered).forEach(a.hit);
      a.predict(false);
      thrown(20).map((h) => h.entered).forEach(a.hit);
      await source.record(local.Session.start(a), a);
      final bytes = await source.exportData();

      final target = await open(await path());
      final broken = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final payload = jsonDecode(
        broken['sessions'][0]['payload'] as String,
      ) as Map<String, dynamic>;
      payload['guesses'] = <bool>[];
      broken['sessions'][0]['payload'] = jsonEncode(payload);
      await expectLater(
        target.restore(Uint8List.fromList(utf8.encode(jsonEncode(broken)))),
        throwsA(anything),
      );
      expect(await target.profiles(), isEmpty);

      await target.restore(bytes);
      await target.restore(bytes);
      final restored = (await target.sessions()).single.arena;
      expect(restored.json, a.json);
      expect(restored.scores, [1]);
      expect(restored.winners, ids);
      expect(await target.db.query('throws'), hasLength(6));
    });

    // No schema change: older databases only need the existing upgrades.
    for (final version in [1, 3]) {
      test('a v$version database upgrades and keeps its data', () async {
        final file = await path();
        final old = await databaseFactoryFfi.openDatabase(
          file,
          options: OpenDatabaseOptions(
            version: version,
            onCreate: (db, _) async {
              await db.execute(
                'CREATE TABLE profiles(id TEXT PRIMARY KEY,name TEXT NOT NULL,photo BLOB,created TEXT NOT NULL)',
              );
              await db.execute(
                'CREATE TABLE games(id TEXT PRIMARY KEY,created TEXT NOT NULL,rules TEXT NOT NULL,hits TEXT NOT NULL,winner TEXT REFERENCES profiles(id)${version < 2 ? '' : ',revision INTEGER NOT NULL DEFAULT 0'})',
              );
              await db.execute(
                'CREATE TABLE results(game TEXT REFERENCES games(id),player TEXT REFERENCES profiles(id),stats TEXT NOT NULL,PRIMARY KEY(game,player))',
              );
              if (version < 3) return;
              await db.execute(
                'CREATE TABLE sessions(id TEXT PRIMARY KEY, created TEXT NOT NULL, payload TEXT NOT NULL, revision INTEGER NOT NULL)',
              );
              await db.execute(
                'CREATE TABLE preferences(id TEXT PRIMARY KEY, payload TEXT NOT NULL)',
              );
              await db.execute(
                'CREATE TABLE friends(id TEXT PRIMARY KEY REFERENCES profiles(id), publicKey TEXT UNIQUE NOT NULL)',
              );
              await db.execute(
                'CREATE TABLE signatures(game TEXT PRIMARY KEY REFERENCES games(id), payload TEXT NOT NULL)',
              );
            },
          ),
        );
        await old.insert('profiles', {
          'id': 'a',
          'name': 'Ada',
          'created': '2026-01-01',
        });
        final payload = jsonEncode(
          (Arena(Mode.high, ['a'])..hit(Hit(20))).json,
        );
        if (version == 3) {
          await old.insert('sessions', {
            'id': 'high',
            'created': '2026-01-01',
            'payload': payload,
            'revision': 0,
          });
        }
        await old.close();

        final store = await open(file);
        expect(await store.db.getVersion(), 4);
        expect((await store.profiles()).single.name, 'Ada');
        final a = game(['a']);
        visit(a, 60);
        await store.record(local.Session.start(a), a);
        final sessions = await store.sessions();
        expect(sessions, hasLength(version == 3 ? 2 : 1));
        if (version == 3) {
          final row = await store.db.query(
            'sessions',
            where: 'id=?',
            whereArgs: ['high'],
          );
          expect(row.single['payload'], payload);
        }
      });
    }
  });

  group('screens', () {
    const size = Size(320, 568);

    /// Database work runs outside the test clock.
    Future<void> settle(WidgetTester t, [bool Function()? ready]) async {
      for (var i = 0; i < 100; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await t.pump(const Duration(milliseconds: 100));
        if (i > 3 && (ready?.call() ?? true)) break;
      }
      await t.pumpAndSettle();
    }

    Future<void> tap(WidgetTester t, Finder f) async {
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await settle(t);
    }

    void phone(WidgetTester t, [Size s = size]) {
      t.view.physicalSize = s;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
    }

    Finder higher = find.text('Höher');
    Finder lower = find.text('Niedriger');
    Finder pad = find.widgetWithText(FilledButton, '20');

    testWidgets('guess, throw, undo and resume', (t) async {
      final store = (await t.runAsync(() async => open(await path())))!;
      final ids = (await t.runAsync(() => players(store, ['Ada'])))!;
      final people = (await t.runAsync(store.profiles))!;
      final a = game(ids, 2);
      final s = (await t.runAsync(
        () => store.record(local.Session.start(a), a),
      ))!;
      phone(t);
      await t.pumpWidget(MaterialApp(home: Play(store, s, people)));
      await t.pumpAndSettle();
      expect(find.textContaining('Startwurf'), findsWidgets);
      expect(higher, findsNothing);
      // The experimental camera is not offered in this mode.
      expect(find.byIcon(Icons.camera_alt_outlined), findsNothing);
      for (var i = 0; i < 3; i++) {
        await tap(t, pad); // Reference 60.
      }
      expect(find.text('Zielwert 60 · höher oder niedriger?'), findsOneWidget);
      expect(higher.hitTestable(), findsOneWidget);
      expect(lower.hitTestable(), findsOneWidget);
      expect(pad, findsNothing);
      await tap(t, higher);
      expect(find.text('Ziel: höher als 60'), findsOneWidget);
      await tap(t, pad);
      expect(higher, findsNothing);
      await tap(t, find.byTooltip('Undo'));
      expect(find.text('Ziel: höher als 60'), findsOneWidget);
      expect(higher, findsOneWidget);

      // Leaving and opening again restores the state.
      final saved = (await t.runAsync(store.sessions))!.single;
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(
        MaterialApp(home: Play(store, saved, people, key: UniqueKey())),
      );
      await t.pumpAndSettle();
      expect(find.text('Ziel: höher als 60'), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        await tap(t, find.widgetWithText(FilledButton, 'Miss'));
      }
      expect(find.text('Ada: Falsch · kein Punkt'), findsOneWidget);
      // Reference 0: only "higher" can come true.
      expect(higher, findsOneWidget);
      expect(lower, findsNothing);
      await tap(t, higher);
      for (var i = 0; i < 3; i++) {
        await tap(t, pad);
      }
      expect(find.byIcon(Icons.emoji_events), findsOneWidget);
      expect(
        find.textContaining('Punkte 1 · Quote 50 % (1/2) · beste Serie 1'),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    });

    testWidgets('board input waits for the prediction', (t) async {
      final store = (await t.runAsync(() async => open(await path())))!;
      final ids = (await t.runAsync(() => players(store, ['Ada'])))!;
      final people = (await t.runAsync(store.profiles))!;
      final a = game(ids)..hit(Hit(20));
      final s = (await t.runAsync(
        () => store.record(local.Session.start(a), a),
      ))!;
      phone(t, const Size(390, 844));
      await t.pumpWidget(MaterialApp(home: Play(store, s, people)));
      await t.pumpAndSettle();
      await tap(t, find.byTooltip('Am Board eingeben'));
      for (var i = 0; i < 2; i++) {
        await tap(t, find.widgetWithText(FilledButton, 'Miss'));
      }
      expect(find.text('Miss'), findsNWidgets(2)); // Only the visit strip.
      expect(t.widget<BoardPanel>(find.byType(BoardPanel)).aim, isFalse);
      await tap(t, lower);
      expect(t.widget<BoardPanel>(find.byType(BoardPanel)).aim, isTrue);
      expect(t.takeException(), isNull);
    });

    testWidgets('listed under further games, starts with 10 visits', (t) async {
      final store = (await t.runAsync(() async => open(await path())))!;
      await t.runAsync(() => players(store, ['Ada', 'Ben']));
      phone(t, const Size(390, 844));
      await t.pumpWidget(Dartverse(store));
      await settle(t, () => find.text('Weitere Spiele').evaluate().isNotEmpty);
      await tap(t, find.text('Weitere Spiele'));
      await tap(t, find.widgetWithText(ChoiceChip, 'Higher or Lower'));
      expect(find.text('Gewertete Aufnahmen'), findsOneWidget);
      await tap(t, find.widgetWithText(FilterChip, 'Ben'));
      await tap(t, find.widgetWithText(FilledButton, 'Starten'));
      final a = (await t.runAsync(store.sessions))!.single.arena;
      expect((a.mode, a.rounds, a.ids.length), (Mode.higherLower, 10, 2));
      expect(t.takeException(), isNull);
    });

    testWidgets('records per round count in the development view', (t) async {
      final store = (await t.runAsync(() async => open(await path())))!;
      await t.runAsync(() async {
        final ids = await players(store, ['Ada']);
        for (final (rounds, sums) in [
          (1, [20, 30]),
          (2, [20, 30, 40]),
          (2, [20, 10, 5]),
        ]) {
          final a = game(ids, rounds);
          visit(a, sums.first);
          for (final sum in sums.skip(1)) {
            visit(a, sum, true);
          }
          await store.record(local.Session.start(a), a);
        }
      });
      final people = (await t.runAsync(store.profiles))!;
      phone(t, const Size(390, 844));
      await t.pumpWidget(MaterialApp(home: Trends(store, people)));
      await settle(
        t,
        () =>
            find.byType(DropdownButtonFormField<String>).evaluate().isNotEmpty,
      );
      await tap(t, find.text('X01'));
      await tap(t, find.text('Higher or Lower').last);
      expect(find.text('1 Wertungen · Rekord 1 Punkte'), findsOneWidget);
      expect(find.text('2 Wertungen · Rekord 2 Punkte'), findsOneWidget);
      expect(find.text('Beste Serie 2 · Trefferquote 60 %'), findsOneWidget);
      expect(find.textContaining('Bestleistung'), findsNothing);
      expect(t.takeException(), isNull);
    });

    for (final (name, s) in [
      ('klein', const Size(320, 568)),
      ('quer', const Size(844, 390)),
      ('Tablet', const Size(800, 1280)),
    ]) {
      testWidgets('prediction buttons fit on $name with large text', (t) async {
        final people = <local.Profile>[
          for (final id in ['a', 'b'])
            (
              id: id,
              name: 'Spieler $id mit sehr langem Namen',
              photo: null,
              created: '2026-01-01',
            ),
        ];
        final a = game(['a', 'b']);
        visit(a, 100);
        visit(a, 100);
        phone(t, s);
        await t.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.6)),
              child: child!,
            ),
            home: Play(_ReadOnly(), local.Session.start(a), people),
          ),
        );
        await t.pumpAndSettle();
        for (final f in [higher, lower]) {
          await t.ensureVisible(f);
          await t.pumpAndSettle();
          expect(f.hitTestable(), findsOneWidget, reason: name);
        }
        expect(t.takeException(), isNull, reason: name);
      });
    }
  });
}

class _ReadOnly implements local.Store {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
