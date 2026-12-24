import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dartverse/arena.dart';
import 'package:dartverse/store.dart' as local;
import 'package:dartverse/backup.dart';
import 'package:dartverse/social.dart';
import 'package:dartverse/board.dart';
import 'package:dartverse/x01.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('release configuration never falls back to signing with debug keys', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(gradle, contains('signingConfig = production'));
    expect(gradle, isNot(contains('getByName("debug")')));
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('version: 1.0.0+2'),
    );
  });
  test('seeded scoring rates improve with difficulty', () {
    final game = Game(Rules(['a', 'b']));
    double previous = 0;
    for (var skill = 0; skill < 6; skill++) {
      final rng = Random(81);
      var points = 0;
      for (var i = 0; i < 5000; i++) {
        points += aim(game, skill, rng, rng.nextDouble() * .24 - .12).value;
      }
      final avg = points * 3 / 5000;
      expect(avg, greaterThan(previous));
      previous = avg;
    }
  });
  test('invalid modes and unreachable round counts fail early', () {
    expect(() => Arena(Mode.cricket, ['a']), throwsArgumentError);
    expect(() => Arena(Mode.shanghai, ['a'], rounds: 21), throwsArgumentError);
    expect(() => Arena(Mode.cup, ['a', 'b']), throwsArgumentError);
    expect(() => Arena(Mode.bull, ['a'], rounds: 0), throwsArgumentError);
    expect(() => Arena(Mode.bot, ['a', 'cpu:6:3']), throwsArgumentError);
  });
  test('bot matches stop at the human and undo includes bot replies', () async {
    final a = Arena(Mode.bot, ['u', 'cpu:4:1']);
    for (var i = 0; i < 3; i++) {
      a.hit(Hit(20));
    }
    a.auto(Random(6));
    expect(a.turn, 0);
    expect(a.hits.length, 6);
    final undo = a.undo()!;
    expect(undo.hits.length, 2);
    expect(undo.game!.players.last.left, 501);
  });
  test('legal finish routes use remaining darts and respect entry', () {
    for (final n in [2, 40, 50, 100, 121, 170]) {
      final g = Game(Rules(['a', 'b'], start: n));
      final plan = route(g);
      expect(plan.length, inInclusiveRange(1, 3));
      for (final h in plan) {
        g.throwDart(h);
      }
      expect(g.winner, 0);
    }
    final g = Game(Rules(['a', 'b'], start: 170))..throwDart(Hit(0));
    expect(route(g), isEmpty);
    expect(
      route(Game(Rules(['a', 'b'], start: 40, entry: Entry.double)))
          .single
          .label,
      'D20',
    );
  });
  test(
    'cricket scores overflow only against open opponents and requires lead',
    () {
      final a = Arena(Mode.cricket, ['a', 'b', 'c']);
      void visit(int n, int m) {
        for (var i = 0; i < 3; i++) {
          a.hit(Hit(n, m));
        }
      }

      visit(20, 3);
      visit(20, 3);
      visit(20, 3);
      expect(a.scores, [120, 120, 0]);
      for (final n in [15, 16, 17]) {
        a.hit(Hit(n, 3));
      }
      for (var i = 0; i < 2; i++) {
        visit(0, 1);
      }
      a.hit(Hit(18, 3));
      a.hit(Hit(19, 3));
      a.hit(Hit(0));
      for (var i = 0; i < 2; i++) {
        visit(0, 1);
      }
      a.hit(Hit(25, 2));
      a.hit(Hit(25));
      expect(a.winners, ['a']);
    },
  );
  test('highscore complete rounds, ties, explicit stop and undo', () {
    final a = Arena(Mode.high, ['a', 'b'], rounds: 0);
    a.hit(Hit(20));
    expect(a.stop, throwsStateError);
    for (var i = 0; i < 5; i++) {
      a.hit(Hit(20));
    }
    a.stop();
    expect(a.winners, ['a', 'b']);
    expect(a.undo()!.scores, [60, 40]);
    expect(Arena.read(a.json).done, isTrue);
  });
  test('shanghai requires three distinct multipliers on this target', () {
    final a = Arena(Mode.shanghai, ['a', 'b'], rounds: 2);
    for (final h in [Hit(1), Hit(1), Hit(1), Hit(1, 2), Hit(1, 3), Hit(2)]) {
      a.hit(h);
    }
    expect(a.done, isFalse);
    expect(a.scores, [3, 5]);
    for (final m in [2, 3, 1]) {
      a.hit(Hit(2, m));
    }
    expect(a.winners, ['a']);
    expect(a.scores.first, 15);
  });
  for (final ring in [1, 2, 3]) {
    test('clock ring $ring with final bull', () {
      final a = Arena(Mode.clock, ['a'], ring: ring, bull: true);
      a.hit(Hit(1, ring == 1 ? 2 : 1));
      for (var n = 1; n <= 20; n++) {
        a.hit(Hit(n, ring));
      }
      expect(a.done, isFalse);
      a.hit(Hit(25, 2));
      expect(a.done, isTrue);
      expect(a.darts.single, 22);
    });
  }
  for (final mode in Mode.values.where((m) => m.training || m == Mode.high)) {
    test('${mode.label} restores a visit and records outcome', () {
      final a = Arena(mode, ['a'], rounds: 1);
      a.hit(switch (mode) {
        Mode.singles => Hit(1),
        Mode.doubles => Hit(1, 2),
        Mode.triples => Hit(1, 3),
        Mode.bull => Hit(25),
        Mode.finish => Hit(20, 2),
        _ => Hit(1),
      });
      final restored = Arena.read(a.json);
      while (!restored.done) {
        restored.hit(Hit(0));
      }
      expect(restored.scores, [1]);
      expect(restored.undo()!.done, isFalse);
    });
  }
  for (var level = 0; level < 6; level++) {
    test('bot $level plays legal darts and resumes', () {
      final a = Arena(Mode.bot, ['cpu:$level:1', 'u'], start: 301);
      final rng = Random(level);
      a.auto(rng);
      for (var i = 0; i < 300 && !a.done; i++) {
        a.hit(Hit(0));
        a.auto(rng);
      }
      expect(a.winners, ['cpu:$level:1']);
      expect(Arena.read(a.json).json, a.json);
      expect(a.undo()!.ids[a.undo()!.turn], 'u');
    });
  }
  for (final size in [8, 16, 32, 64]) {
    test('KO $size sequential rounds and replay', () {
      final a = Arena(
        Mode.cup,
        List.generate(size, (i) => 'cpu:3:$i'),
        start: 301,
      );
      a.auto(Random(42));
      expect(a.results.length, size - 1);
      expect(a.winners.length, 1);
      expect(Arena.read(a.json).winners, a.winners);
    });
  }
  test('repeated undo after restore removes each following bot visit', () {
    final game = Arena(Mode.bot, ['human', 'cpu:3:1']);
    final rng = Random(23);
    for (var i = 0; i < 2; i++) {
      for (var dart = 0; dart < 3; dart++) {
        game.hit(Hit(20));
      }
      game.auto(rng);
    }
    var restored = Arena.read(jsonDecode(jsonEncode(game.json)));
    expect(restored.hits, hasLength(12));
    for (final count in [8, 7, 6, 2, 1, 0]) {
      restored = restored.undo()!;
      expect(restored.hits, hasLength(count));
      expect(restored.turn, 0);
      expect(
        restored.game!.current.left,
        501 - 20 * (count >= 6 ? count - 3 : count),
      );
    }
    expect(restored.canUndo, isFalse);
    expect(restored.undo(), isNull);
  });
  test('long WM reaches the human even after 100000 bot darts', () {
    final a = Arena(
      Mode.world,
      [for (var i = 0; i < 31; i++) 'cpu:0:$i', 'human'],
      start: 701,
      legs: 7,
      sets: 5,
    );
    a.auto(Random(42));
    expect(a.hits.length, greaterThan(100000));
    expect(a.ids[a.turn], 'human');
    expect(a.results, hasLength(15));
    final restored = Arena.read(a.json);
    expect(restored.turn, a.turn);
    expect(restored.scores, a.scores);
    expect(restored.undo(), isNull);
    expect(restored.canUndo, isFalse);
    restored.hit(Hit(20));
    expect(restored.canUndo, isTrue);
    final previous = restored.undo()!;
    expect(previous.canUndo, isFalse);
    expect(previous.hits.length, a.hits.length);
  });
  test('WM raises leg and set targets', () {
    final a = Arena(
      Mode.world,
      List.generate(8, (i) => 'cpu:5:$i'),
      start: 301,
    );
    a.auto(Random(54));
    expect(a.results.last.rules.legs, greaterThan(a.results.first.rules.legs));
    expect(a.results.last.rules.sets, greaterThan(a.results.first.rules.sets));
  });
  test('calibrated board maps center, rings, sectors and misses', () {
    Hit at(double x, double y) =>
        project(Offset.zero, const Offset(0, -170), Offset(x, y));
    expect(at(0, 0).value, 50);
    expect(at(0, 12).value, 25);
    expect(at(0, -103).label, 'T20');
    expect(at(166, 0).label, 'D6');
    expect(at(0, 166).label, 'D3');
    expect(at(0, -171).value, 0);
  });
  test('signed identity roundtrip and distinct fingerprints', () async {
    final key = await algorithm.newKeyPair();
    final code = await signData(key, {'name': 'Ada'});
    final parsed = await verifyData(code);
    expect(parsed.data['name'], 'Ada');
    expect(await friendId(parsed.key), hasLength(16));
    final second = await verifyData(
      await signData(await algorithm.newKeyPair(), {'name': 'Ben'}),
    );
    expect(await friendId(second.key), isNot(await friendId(parsed.key)));
  });
  test('transactional merge, restored stats, session revisions and malformed backup rollback', () async {
    sqfliteFfiInit();
    Future<local.Store> database() async {
      final dir = await Directory.systemTemp.createTemp('dv-transfer-');
      addTearDown(() => dir.delete(recursive: true));
      final db = await local.Store.open(
        databaseFactoryFfi,
        '${dir.path}/data.db',
      );
      addTearDown(db.db.close);
      return db;
    }

    final db = await database();
    await db.profile('A', null);
    await db.profile('B', null);
    final ids = (await db.profiles()).map((p) => p.id).toList();
    final m = local.Match.start(Rules(ids, start: 40));
    m.game.throwDart(Hit(20, 2));
    await db.save(m);
    final a = Arena(Mode.cup, [...ids, for (var i = 0; i < 6; i++) 'cpu:2:$i'])
      ..hit(Hit(20));
    final s = await db.record(local.Session.start(a), a);
    a.hit(Hit(10));
    await db.record(s, a);
    await expectLater(db.record(s, a), throwsStateError);
    final bytes = await db.exportData();
    final target = await database();
    final broken = jsonDecode(utf8.decode(bytes));
    broken['sessions'][0]['payload'] = '{}';
    await expectLater(
      target.restore(Uint8List.fromList(utf8.encode(jsonEncode(broken)))),
      throwsA(anything),
    );
    expect(await target.profiles(), isEmpty);
    final settings = {
      'start': 501,
      'entry': 0,
      'exit': 1,
      'legs': 1,
      'sets': 1,
      'large': false,
      'contrast': false,
    };
    for (final key in ['start', 'legs', 'sets', 'entry', 'exit']) {
      final invalid = jsonDecode(utf8.decode(bytes));
      invalid['preferences'] = [
        {
          'id': 'defaults',
          'payload': jsonEncode({
            ...settings,
            key: (settings[key] as int).toDouble(),
          }),
        },
      ];
      await expectLater(
        target.restore(utf8.encode(jsonEncode(invalid))),
        throwsFormatException,
      );
      expect(await target.profiles(), isEmpty);
    }
    await target.restore(bytes);
    await target.restore(bytes);
    expect((await target.sessions()).single.arena.game!.current.left, 471);
    expect((await target.stats(ids.first))['matches'], 1);
    await db.put('defaults', {...settings, 'start': 501.0, 'legs': 2.0});
    expect((await db.pref('defaults'))['start'], isA<int>());
    await target.restore(await db.exportData());
    expect((await target.pref('defaults'))['legs'], isA<int>());
    expect((await target.pref('defaults'))['legs'], 2);
  });
}
