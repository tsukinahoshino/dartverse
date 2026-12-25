import 'dart:math';

import 'package:dartverse/scan.dart';
import 'package:flutter_test/flutter_test.dart';

import 'synthetic.dart';

void main() {
  final front = Scene(const Camera());
  final oblique = Scene(Camera.oblique);

  group('without a dart nothing is offered:', () {
    final scenes = <(String, Light Function(int)?, Light?, List<double>)>[
      (
        'soft wandering shadow',
        (i) => shade(.45, side: (x, y) => i * 9 - x, soft: 40),
        null,
        const [1, 1, 1],
      ),
      (
        'hard wandering shadow',
        (i) => shade(.45, side: (x, y) => i * 14 - x, soft: 3),
        null,
        const [1, 1, 1],
      ),
      (
        'shadow that comes to rest',
        (i) =>
            shade(.45, side: (x, y) => min(i, 12) * 14 - x + y * .2, soft: 3),
        null,
        const [1, 1, 1],
      ),
      (
        'shadow of an arm',
        (i) => shade(
          .5,
          side: (x, y) => 14 - (x - 140 - y * .3 - min(i, 10) * 3).abs(),
          soft: 5,
        ),
        null,
        const [1, 1, 1],
      ),
      (
        'slim shadow',
        (_) => shade(.5, side: (x, y) => 4 - (x - 140 - y * .3).abs(), soft: 2),
        null,
        const [1, 1, 1],
      ),
      (
        'round reflection',
        null,
        (x, y) => .7 * exp(-(pow(x - 150, 2) + pow(y - 200, 2)) / 300),
        const [1, 1, 1],
      ),
      (
        'long reflection',
        null,
        (x, y) =>
            .6 * exp(-pow(x - 150 - y * .2, 2) / 20 - pow(y - 200, 2) / 900),
        const [1, 1, 1],
      ),
      (
        'automatic exposure',
        (i) =>
            (x, y) => 1 - .4 * min(1, i / 3),
        null,
        const [1, 1, 1],
      ),
      ('changed white balance', null, null, const [1.1, 1, .82]),
    ];
    for (final (name, light, glare, tint) in scenes) {
      test(name, () {
        for (final scene in [front, oblique]) {
          final scanner = scene.scanner();
          for (int i = 0; i < 20; i++) {
            final s = scene.watch(
              scanner,
              const [],
              count: 1,
              seed: i,
              light: light == null ? null : (_) => light(i),
              glare: glare,
              tint: tint,
            );
            expect(s.dart, isNull, reason: 'picture $i, ${s.phase}');
            expect(s.phase, isNot(Phase.moved));
          }
        }
      });
    }
  });

  test('a dart is found although a shadow arrives with it', () {
    const dart = Dart(Offset(-30, -55), angle: 1.4, shadow: 2.1);
    for (final light in <Light Function(int)>[
      (_) => shade(.45, side: (x, y) => 150 - x, soft: 40),
      (_) => shade(.45, side: (x, y) => y - 250, soft: 3),
      (i) => shade(.4, side: (x, y) => 260 + i * 6 - y, soft: 25),
    ]) {
      final s = front.watch(front.scanner(), [dart], light: light, count: 8);
      expect(s.dart, isNotNull);
      expect(front.miss(s, dart), lessThan(2.5));
    }
  });

  group('reflections of random shape and size', () {
    final rng = Random(5);
    final spots = <Light>[
      for (int i = 0; i < 16; i++)
        () {
          final x0 = 110 + rng.nextDouble() * 140,
              y0 = 150 + rng.nextDouble() * 170,
              wide = i.isEven
                  ? 15 + rng.nextDouble() * 30
                  : 300 + rng.nextDouble() * 2500,
              high = 300 + rng.nextDouble() * 2000,
              strength = .25 + rng.nextDouble() * .5,
              tilt = rng.nextDouble() * .8 - .4;
          return (double x, double y) =>
              strength *
              exp(
                -pow(x - x0 - (y - y0) * tilt, 2) / wide -
                    pow(y - y0, 2) / high,
              );
        }(),
    ];

    test('may look doubtful but never like a sure dart', () {
      int offered = 0;
      for (final (i, glare) in spots.indexed) {
        final scene = i % 4 < 2 ? front : oblique;
        final s = scene.watch(
          scene.scanner(),
          const [],
          glare: glare,
          count: 10,
        );
        expect(s.phase, isNot(Phase.agreed));
        if (s.dart == null) continue;
        offered++;
        expect(s.dart!.confidence, lessThan(.5));
      }
      expect(offered, lessThanOrEqualTo(4));
    });

    test('hide few darts that arrive at the same time', () {
      int right = 0;
      for (final (i, glare) in spots.indexed) {
        final scene = i % 4 < 2 ? front : oblique;
        final dart = Dart(
          Offset(rng.nextDouble() * 120 - 60, rng.nextDouble() * 100 - 90),
          angle: 1.2 + rng.nextDouble() * .7,
        );
        final s = scene.watch(scene.scanner(), [dart], glare: glare, count: 7);
        // A dart that is not recognised is reported as unclear, not as light.
        if (s.dart == null) {
          expect(s.phase, Phase.unsettled);
          continue;
        }
        final close = scene.miss(s, dart) < 2.5;
        if (close) right++;
        if (s.phase == Phase.agreed) expect(close, isTrue);
      }
      expect(right, greaterThanOrEqualTo(11));
    });
  });

  test('a dart in the middle of a reflection is found', () {
    const dart = Dart(Offset(-75, -20), angle: 1.6);
    final middle =
        oblique.camera.image(dart.tip) + Offset.fromDirection(dart.angle, 60);
    for (final size in [900, 2500, 4000, 7000]) {
      final s = oblique.watch(
        oblique.scanner(),
        [dart],
        glare: (x, y) =>
            .45 * exp(-(pow(x - middle.dx, 2) + pow(y - middle.dy, 2)) / size),
      );
      expect(s.dart, isNotNull, reason: '$size');
      expect(oblique.miss(s, dart), lessThan(2.5), reason: '$size');
    }
  });

  test('a shadow that stays becomes part of the reference', () {
    const dart = Dart(Offset(-75, -20), angle: 1.6);
    for (final light in [
      shade(.45, side: (x, y) => x - 200 - y * .1, soft: 3),
      shade(.45, side: (x, y) => x - 200 - y * .1, soft: 40),
    ]) {
      final scanner = front.scanner();
      Sighting watch(List<Dart> darts, int count, int seed) => front.watch(
        scanner,
        darts,
        count: count,
        seed: seed,
        light: (_) => light,
      );
      expect(watch(const [], 3, 0).phase, Phase.light);
      expect(watch(const [], 30, 10).phase, Phase.ready);
      final s = watch([dart], 6, 70);
      expect(s.phase, Phase.agreed);
      expect(front.miss(s, dart), lessThan(2.5));
    }
  });

  test('a room that slowly gets darker does not hide a dart', () {
    final scanner = front.scanner();
    Light dim(int i) =>
        (x, y) => 1 - .012 * i;
    for (int i = 0; i < 40; i++) {
      final s = front.watch(
        scanner,
        const [],
        count: 1,
        seed: i,
        light: (_) => dim(i),
      );
      expect(s.dart, isNull);
    }
    const dart = Dart(Offset(45, 70));
    final s = front.watch(scanner, [dart], seed: 50, light: (_) => dim(40));
    expect(s.dart, isNotNull);
    expect(front.miss(s, dart), lessThan(2.5));
  });
}
