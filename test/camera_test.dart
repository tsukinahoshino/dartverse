import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dartverse/arena.dart';
import 'package:dartverse/backup.dart';
import 'package:dartverse/capture.dart';
import 'package:dartverse/scan.dart';
import 'package:dartverse/store.dart' as local;
import 'package:dartverse/vision.dart';
import 'package:dartverse/x01.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const anchors = [
  Offset(200, 30),
  Offset(370, 200),
  Offset(200, 370),
  Offset(30, 200),
];
Frame synthetic(List<int> ys, {bool flight = true, int light = 0}) {
  final f = Frame(200, 200);
  f.gray.fillRange(0, 40000, 120 + light);
  for (final y in ys) {
    for (int x = 70; x < 130; x++) {
      final radius = flight && x > 116 ? 6 : 1;
      for (int k = -radius; k <= radius; k++) {
        f.gray[(y + k) * 200 + x] = 15 + light;
      }
    }
  }
  return f;
}

void main() {
  test(
    'pause during persistence keeps the receipt and discards stale reference',
    () async {
      final gate = CameraGate();
      final token = gate.generation;
      final stored = Completer<int>();
      final saving = gate.write(token, () => stored.future);
      final resumed = gate.invalidate();
      expect(
        await gate.write<int>(resumed, () => fail('duplicate write')),
        isNull,
      );
      stored.complete(1);
      expect(await saving, 1);
      expect(gate.active(token), isFalse);
      await expectLater(
        gate.write<int>(resumed, () async => throw StateError('rollback')),
        throwsStateError,
      );
      expect(await gate.write(resumed, () async => 2), 2);
    },
  );
  test('perspective maps independent tilted targets and all sectors', () {
    Offset camera(Offset p) =>
        const Offset(205, 195) +
        Offset(.9 * p.dx + .2 * p.dy, .7 * p.dy - .1 * p.dx) /
            (1 + .001 * p.dx - .0007 * p.dy);
    final grid = Calibration([
      for (final p in anchors) camera(p - const Offset(200, 200)),
    ]);
    for (int i = 0; i < 20; i++) {
      for (final (radius, m) in [(52.0, 1), (103.0, 3), (166.0, 2)]) {
        final p = Offset.fromDirection(-pi / 2 + i * pi / 10, radius);
        expect((grid.image(p) - camera(p)).distance, lessThan(.0001));
        final h = classify(grid.board(camera(p)));
        expect(h.json, [sectors[i], m]);
      }
    }
    expect(classify(grid.board(camera(Offset.zero))).value, 50);
    expect(classify(grid.board(camera(const Offset(0, 10)))).value, 25);
    expect(classify(grid.board(camera(const Offset(0, 172)))).value, 0);
    expect(() => Calibration(anchors.reversed.toList()), throwsFormatException);
    expect(
      () => Calibration(List.filled(4, Offset.zero)),
      throwsFormatException,
    );
  });
  test(
    'ring detector estimates centre and rotated D20 on a synthetic ellipse',
    () {
      final f = Frame(400, 400);
      expect(f.locate(), isEmpty);
      for (int y = 0; y < 400; y++) {
        for (int x = 0; x < 400; x++) {
          final q = Offset((x - 201) / 165, (y - 190) / 130);
          if (q.distance < .95 || q.distance > 1) continue;
          final red = cos(10 * (q.direction + pi / 2 - .11)) > 0;
          f.pixel(y * 400 + x, red ? 200 : 10, red ? 10 : 180, 5);
        }
      }
      final g = Calibration(f.locate());
      expect((g.center - const Offset(201, 190)).distance, lessThan(2));
      expect(
        (g.image(const Offset(0, -170)) - const Offset(219, 61)).distance,
        lessThan(4),
      );
    },
  );
  test('uncertainty at wire, sector boundary and miss prevents auto score', () {
    final grid = Calibration(anchors);
    expect(grid.safe(grid.center), isFalse);
    expect(grid.safe(grid.image(const Offset(0, -103))), isFalse);
    for (int i = 0; i < 20; i++) {
      final a = -pi / 2 + i * pi / 10;
      expect(grid.safe(grid.image(Offset.fromDirection(a, 130))), isTrue);
      expect(
        grid.safe(grid.image(Offset.fromDirection(a + pi / 20, 130))),
        isFalse,
      );
    }
    for (final p in [
      const Offset(0, -99),
      const Offset(0, -166),
      Offset.fromDirection(-pi / 2 + pi / 20, 130),
      const Offset(0, 175),
    ]) {
      expect(grid.safe(grid.image(p)), isFalse);
    }
    expect(grid.safe(grid.image(const Offset(0, -130))), isTrue);
  });
  test('three settled darts with changing illumination and no repeats', () {
    var detector = Detector(synthetic([]));
    final ys = <int>[];
    for (final y in [45, 80, 120]) {
      ys.add(y);
      final f = synthetic(ys, light: ys.length * 5);
      for (int i = 0; i < 3; i++) {
        expect(detector.observe(f), isNull);
      }
      final hit = detector.observe(f)!;
      expect(hit.clear, isTrue);
      expect((hit.tip - Offset(70, y.toDouble())).distance, lessThan(1));
      detector = Detector(f);
      for (int i = 0; i < 5; i++) {
        expect(detector.observe(f), isNull);
      }
    }
  });
  test('moving objects, multiple changes, and uncertain endpoints', () {
    final d = Detector(synthetic([]));
    for (int i = 0; i < 8; i++) {
      expect(d.observe(synthetic([40 + i * 5])), isNull);
    }
    for (int i = 0; i < 6; i++) {
      expect(d.observe(synthetic([40, 90])), isNull);
    }
    final ambiguous = synthetic([100], flight: false);
    for (int i = 0; i < 4; i++) {
      d.observe(ambiguous);
    }
    expect(d.observe(ambiguous)!.clear, isFalse);
  });
  test('padded BGRA and strided YUV with quarter turns', () {
    final p = (
      bytes: Uint8List.fromList([0, 0, 255, 255, 255, 0, 0, 255, 0, 0, 0, 0]),
      row: 12,
      step: 4,
    );
    expect(sample(2, 1, [p], 90).rgba, [255, 0, 0, 255, 0, 0, 255, 255]);
    expect(sample(2, 1, [p], 270).rgba, [0, 0, 255, 255, 255, 0, 0, 255]);
    final y = (
      bytes: Uint8List.fromList([16, 235, 0, 0, 235, 16, 0, 0]),
      row: 4,
      step: 1,
    );
    final uv = (bytes: Uint8List.fromList([128, 255]), row: 2, step: 2);
    expect(sample(2, 2, [y, uv, uv], 0).gray, [0, 255, 255, 0]);
  });
  test('camera generation excludes stale callbacks and concurrent writes', () {
    final gate = CameraGate();
    final old = gate.generation;
    expect(gate.begin(old), isTrue);
    expect(gate.begin(old), isFalse);
    final resumed = gate.invalidate();
    expect(gate.begin(resumed), isFalse);
    gate.saving = false;
    expect(gate.begin(old), isFalse);
    expect(gate.begin(resumed), isTrue);
  });
  test('slow pictures still complete the countdown', () {
    final pending = PendingThrow();
    expect(
      [
        for (int t = 0; t <= 2400; t += 800)
          pending.ready(t, Offset.zero, 'S5'),
      ],
      [false, false, false, true],
    );
  });
  test('countdown requires continuous agreement and cancels on correction', () {
    final pending = PendingThrow();
    for (int t = 0; t < 1800; t += 100) {
      expect(pending.ready(t, Offset.zero, 'S5'), isFalse);
    }
    expect(pending.ready(1800, Offset.zero, 'S5'), isTrue);
    expect(pending.ready(1900, Offset.zero, 'S20'), isFalse);
    expect(pending.ready(5000, Offset.zero, 'S20'), isFalse);
    pending.cancel();
    expect(pending.start, isNull);
  });
  test(
    'corrected tip, bust, restore, undo, checkout and local calibration',
    () async {
      sqfliteFfiInit();
      final db = await local.Store.open(
        databaseFactoryFfi,
        inMemoryDatabasePath,
      );
      addTearDown(db.db.close);
      await db.profile('A', null);
      await db.profile('B', null);
      final ids = (await db.profiles()).map((p) => p.id).toList();
      await db.put('camera/v1/test', {
        'points': [
          for (final p in anchors) [p.dx, p.dy],
        ],
      });
      final pref = await db.pref('camera/v1/test');
      final grid = Calibration([
        for (final p in pref['points']) Offset(p[0], p[1]),
      ]);
      final match = local.Match.start(Rules(ids, start: 40));
      match.game.throwDart(classify(grid.board(const Offset(200, 97))));
      expect(match.game.visits.last.bust, isTrue);
      await db.save(match);
      final resumed = (await db.games()).single;
      final corrected = resumed.withGame(resumed.game.undo());
      corrected.game.throwDart(classify(grid.board(const Offset(200, 34))));
      await db.save(corrected);
      await expectLater(db.save(resumed), throwsStateError);
      expect((await db.stats(ids.first))['matches'], 1);
      expect((await db.games()).single.game.history.single.label, 'D20');
      expect(utf8.decode(await db.exportData()), isNot(contains('camera/v1')));
    },
  );
}
