import 'dart:math';
import 'dart:ui' show Rect;

import 'package:dartverse/scan.dart';
import 'package:dartverse/vision.dart';
import 'package:flutter_test/flutter_test.dart';

import 'synthetic.dart';

void main() {
  final front = Scene(const Camera());
  final oblique = Scene(Camera.oblique);

  test('both scans find three darts in different light', () {
    const darts = [
      Dart(Offset(3, -130), angle: 1.3, shadow: 2.0),
      Dart(Offset(-60, -40), angle: 1.5),
      Dart(Offset(80, 60), angle: 1.9, shadow: 2.6),
    ];
    int agreed = 0;
    for (final (name, light, tint, noise)
        in <(String, Light?, List<double>, double)>[
          ('even', null, [1, 1, 1], 2.5),
          ('from the side', (x, y) => .55 + .5 * x / 360, [1.05, 1, .9], 3),
          ('noisy', null, [1, 1, 1], 6),
        ]) {
      for (final scene in [front, oblique]) {
        final scanner = scene.scanner();
        final stuck = <Dart>[];
        for (final (i, dart) in darts.indexed) {
          stuck.add(dart);
          final s = scene.watch(
            scanner,
            stuck,
            light: (_) => light,
            tint: tint,
            noise: noise,
            seed: 10 * i,
          );
          expect(s.dart, isNotNull, reason: '$name $i');
          expect(scene.miss(s, dart), lessThan(2.5), reason: '$name $i');
          expect(scene.label(s.dart!.tip), classify(dart.tip).label);
          expect(s.dart!.confidence, inInclusiveRange(.12, .95));
          if (s.phase == Phase.agreed) {
            agreed++;
            // Each scan has its own result.
            expect((s.a! - s.b!).distance, lessThan(5));
          }
          scanner.accept(
            scene.studio.shoot(
              darts: stuck,
              light: light,
              tint: tint,
              noise: noise,
              seed: 90 + i,
            ),
            s.dart!.tip,
          );
          // Booked darts are part of the new reference.
          final rest = scene.watch(
            scanner,
            stuck,
            light: (_) => light,
            tint: tint,
            noise: noise,
            seed: 60 + 10 * i,
          );
          expect(rest.dart, isNull, reason: '$name $i');
        }
      }
    }
    // 18 throws. In the others one scan loses a part of the dart.
    expect(agreed, greaterThanOrEqualTo(15));
  });

  test('a dart must rest for several pictures', () {
    const dart = Dart(Offset(60, 40));
    final scanner = front.scanner();
    for (int i = 0; i < 3; i++) {
      expect(front.watch(scanner, [dart], count: 1, seed: i).dart, isNull);
    }
    expect(front.watch(scanner, [dart], count: 2, seed: 7).dart, isNotNull);
    // Something that keeps moving is never offered.
    final moving = front.scanner();
    for (int i = 0; i < 10; i++) {
      final s = front.watch(moving, [
        Dart(Offset(-60.0 + 8 * i, -30)),
      ], count: 1);
      expect(s.dart, isNull);
    }
  });

  test('the scans fail in different situations', () {
    // Scan A knows only the current picture and needs the board.
    const inside = Dart(Offset(-60, 30));
    final picture = front.studio.shoot(darts: [inside], seed: 4);
    final model = BoardScan(front.grid, picture.w, picture.h);
    final known = model.foreign(front.empty);
    final seen = model.find(model.foreign(picture, known)).single;
    expect((seen.tip - front.camera.image(inside.tip)).distance, lessThan(2.5));
    // Scan B compares with the reference and does not know the board.
    final late = Detector(picture);
    for (int i = 0; i < 6; i++) {
      expect(late.observe(picture), isNull);
    }
    // Next to the board only scan B sees a dart. That is never enough.
    final small = Scene(const Camera(x: Offset(.75, 0), y: Offset(0, .72)));
    const outside = Dart(Offset(150, 215), angle: 1.3, length: 70);
    final s = small.watch(small.scanner(), [outside]);
    expect(s.phase, Phase.doubtful);
    expect(s.a, isNull);
    expect(s.dart!.confidence, lessThan(.5));
    expect(small.label(s.dart!.tip), 'Miss');
    expect(certain(s, small.grid), isFalse);
  });

  test('a player in front of the board interrupts, then the dart counts', () {
    final scanner = oblique.scanner();
    const dart = Dart(Offset(70, -60), angle: 1.6);
    for (int i = 0; i < 6; i++) {
      final s = scanner.observe(
        oblique.studio.shoot(
          covers: [Rect.fromLTWH(20.0 + i * 12, 90, 260, 390)],
          seed: i,
        ),
      );
      expect(s.phase, isIn([Phase.hidden, Phase.unsettled]));
      expect(s.dart, isNull);
    }
    final s = oblique.watch(scanner, [dart], count: 8);
    expect(s.phase, Phase.agreed);
    expect(oblique.miss(s, dart), lessThan(2.5));
  });

  test('booked darts are recognised when they are pushed or taken out', () {
    for (final scene in [front, oblique]) {
      for (final dart in const [
        Dart(Offset(20, -60), angle: 1.4, shadow: 2.2),
        Dart(Offset(-70, 35), angle: 1.7),
      ]) {
        Scanner booked() {
          final scanner = scene.scanner();
          final s = scene.watch(scanner, [dart]);
          scanner.accept(scene.studio.shoot(darts: [dart]), s.dart!.tip);
          return scanner;
        }

        final pushed = Dart(
          dart.tip + const Offset(0, 3),
          angle: dart.angle + .01,
          shadow: dart.shadow,
        );
        final scanner = booked();
        final phases = <Phase>{};
        for (int i = 0; i < 14; i++) {
          final s = scene.watch(scanner, [pushed], count: 1, seed: 30 + i);
          expect(s.dart, isNull);
          phases.add(s.phase);
        }
        expect(phases, contains(Phase.known));
        // Afterwards the scanner is ready for the next dart again.
        const next = Dart(Offset(90, 80), angle: 1.9);
        final s = scene.watch(scanner, [pushed, next], seed: 60);
        expect(s.dart, isNotNull);
        expect(scene.miss(s, next), lessThan(2.5));

        final other = booked();
        expect(scene.watch(other, const []).phase, Phase.gone);
        other.discard(scene.studio.shoot(seed: 44));
        expect(scene.watch(other, const [], seed: 70).phase, Phase.ready);
      }
    }
  });

  test('darts close to each other are never booked in a wrong field', () {
    final rng = Random(3);
    int sure = 0, offered = 0;
    for (int i = 0; i < 6; i++) {
      final scene = i.isEven ? front : oblique;
      final first = Dart(
        Offset.fromDirection(
          rng.nextDouble() * 2 * pi,
          30 + rng.nextDouble() * 100,
        ),
        angle: 1.2 + rng.nextDouble() * .6,
      );
      for (final (by, turn) in const [
        (Offset(6, 2), .1),
        (Offset(4, 0), .4),
        (Offset(12, -4), -.2),
        (Offset(0, -40), .05),
      ]) {
        final second = Dart(first.tip + by, angle: first.angle + turn);
        final scanner = scene.scanner();
        final s = scene.watch(scanner, [first]);
        scanner.accept(
          scene.studio.shoot(darts: [first]),
          s.dart?.tip ?? scene.camera.image(first.tip),
        );
        final t = scene.watch(scanner, [first, second], seed: 40);
        if (t.dart != null) offered++;
        // The tip next to another one may be hidden behind it.
        if (by.distance < 7) expect(certain(t, scene.grid), isFalse);
        if (!certain(t, scene.grid)) continue;
        sure++;
        expect(scene.label(t.dart!.tip), classify(second.tip).label);
        expect(scene.miss(t, second), lessThan(2.5));
      }
    }
    expect(offered, greaterThan(12));
    expect(sure, greaterThan(3));
  });

  test('a parallel dart next to a booked one is not taken for the old one', () {
    for (final scene in [front, oblique]) {
      for (final tip in const [Offset(4, -103), Offset(-60, 40)]) {
        final first = Dart(tip, angle: 1.45);
        for (final (by, turn) in const [
          (Offset(5, 0), .0),
          (Offset(7, 0), .0),
          (Offset(-7, 1), .03),
          (Offset(9, -2), -.04),
        ]) {
          final second = Dart(tip + by, angle: first.angle + turn);
          final scanner = scene.scanner();
          scene.watch(scanner, [first]);
          scanner.accept(
            scene.studio.shoot(darts: [first]),
            scene.camera.image(first.tip),
          );
          // Long enough for everything that adapts by itself.
          final phases = {
            for (int i = 0; i < 14; i++)
              scene
                  .watch(scanner, [first, second], count: 1, seed: 40 + i)
                  .phase,
          };
          expect(
            phases.intersection({Phase.ready, Phase.light, Phase.known}),
            isEmpty,
            reason: '$tip $by',
          );
        }
      }
    }
  });

  test('random throws: what counts as certain is right', () {
    final rng = Random(7);
    int thrown = 0, right = 0, sure = 0;
    for (final (scene, light, noise) in <(Scene, Light?, double)>[
      (front, null, 2.5),
      (oblique, (x, y) => .55 + .5 * x / 360, 3),
    ]) {
      for (int visit = 0; visit < 6; visit++) {
        final scanner = scene.scanner();
        final darts = <Dart>[];
        for (int k = 0; k < 3; k++) {
          Dart dart;
          Offset end;
          // The whole dart has to be in the picture.
          do {
            final angle = 1.1 + rng.nextDouble() * .9;
            dart = Dart(
              Offset.fromDirection(
                rng.nextDouble() * 2 * pi,
                sqrt(rng.nextDouble()) * 160,
              ),
              angle: angle,
              shadow: rng.nextBool() ? angle + .5 + rng.nextDouble() : null,
            );
            end =
                scene.camera.image(dart.tip) +
                Offset.fromDirection(dart.angle, dart.length);
          } while (!const Rect.fromLTRB(12, 12, 348, 468).contains(end));
          darts.add(dart);
          final s = scene.watch(
            scanner,
            darts,
            light: (_) => light,
            noise: noise,
            seed: visit * 100 + k * 10,
          );
          final field = classify(dart.tip).label;
          thrown++;
          if (s.dart != null && scene.label(s.dart!.tip) == field) right++;
          if (certain(s, scene.grid)) {
            sure++;
            expect(scene.label(s.dart!.tip), field);
          }
          scanner.accept(
            scene.studio.shoot(darts: darts, light: light, noise: noise),
            scene.camera.image(dart.tip),
          );
        }
      }
    }
    expect(thrown, 36);
    expect(right, greaterThanOrEqualTo(31));
    expect(sure, greaterThanOrEqualTo(12));
  });

  test('two darts at once are never booked as a third place', () {
    for (final (scene, one, two) in [
      (front, const Offset(-70, -60), const Offset(60, -30)),
      (front, const Offset(10, -120), const Offset(40, -110)),
      (oblique, const Offset(-70, -60), const Offset(60, -30)),
      (oblique, const Offset(0, 40), const Offset(5, 60)),
    ]) {
      final darts = [Dart(one, angle: 1.3), Dart(two, angle: 1.8)];
      final s = scene.watch(scene.scanner(), darts, count: 10);
      // Unclear is fine. A sure dart has to be one of the two.
      if (certain(s, scene.grid)) {
        expect(
          darts.map((d) => scene.miss(s, d)).reduce(min),
          lessThan(2.5),
          reason: '$one $two',
        );
      }
    }
  });

  test('a moved camera stops the scanner for good', () {
    final scanner = front.scanner();
    final moved = Studio(front.camera.moved(const Offset(4, 2)));
    for (int i = 0; i < 6; i++) {
      final s = scanner.observe(
        moved.shoot(darts: [const Dart(Offset(20, 20))], seed: i),
      );
      expect(s.dart, isNull);
    }
    expect(scanner.observe(front.empty).phase, Phase.moved);
  });
}
