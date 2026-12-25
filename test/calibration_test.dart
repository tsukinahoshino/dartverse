import 'dart:math';
import 'dart:ui' show Rect;

import 'package:dartverse/vision.dart';
import 'package:flutter_test/flutter_test.dart';

import 'synthetic.dart';

/// Largest distance between the measured and the real mapping in pixels.
double worst(Calibration grid, Camera camera) => [
  for (final r in [0.0, 60.0, 103.0, 166.0])
    for (int i = 0; i < 40; i++)
      () {
        final p = Offset.fromDirection(i * pi / 20, r);
        return (grid.image(p) - camera.image(p)).distance;
      }(),
].reduce(max);

void main() {
  test('finds and measures the board under perspective and coloured light', () {
    for (final (name, camera) in [
      ('front', const Camera()),
      ('oblique', Camera.oblique),
      ('turned', const Camera(x: Offset(.93, .2), y: Offset(-.2, .93))),
      // The right edge of the board is outside of the picture.
      ('cut off', const Camera(tilt: Offset(-.0012, .001))),
    ]) {
      final studio = Studio(camera);
      for (final (light, tint) in <(Light?, List<double>)>[
        (null, [1, 1, 1]),
        ((x, y) => .35 + .25 * x / 360, [1.05, 1, .8]),
        ((x, y) => 1.15, [1, 1, 1.1]),
      ]) {
        final f = studio.shoot(light: light, tint: tint);
        final anchors = f.locate();
        expect(anchors, hasLength(4), reason: name);
        for (final (i, p) in anchors.indexed) {
          expect((p - camera.anchors[i]).distance, lessThan(4), reason: name);
        }
        final fit = Fit.refine(f, anchors)!;
        expect(fit.used, greaterThanOrEqualTo(16), reason: name);
        expect(fit.outliers, isEmpty, reason: name);
        expect(fit.error, lessThan(.5), reason: name);
        expect(worst(fit.grid, camera), lessThan(2), reason: name);
      }
    }
  });

  test('walls in the colours of the rings do not disturb the search', () {
    for (final camera in const [Camera(), Camera.oblique]) {
      for (final (name, wall) in const [
        ('wood', [150, 100, 60]),
        ('bricks', [170, 80, 60]),
        ('green paint', [60, 120, 70]),
      ]) {
        final f = Studio(camera, wall: wall).shoot();
        final fit = Fit.refine(f, f.locate())!;
        expect(fit.used, greaterThanOrEqualTo(16), reason: name);
        expect(worst(fit.grid, camera), lessThan(2), reason: name);
      }
    }
  });

  test('a slightly curved lens shows as a larger deviation', () {
    Fit fit(double bend) {
      final f = Studio(Camera(bend: bend)).shoot();
      return Fit.refine(f, f.locate())!;
    }

    final straight = fit(0), curved = fit(.04);
    expect(curved.error, greaterThan(straight.error * 2));
    expect(worst(curved.grid, const Camera(bend: .04)), lessThan(3));
  });

  test('four rough marks are enough to start the measurement', () {
    const camera = Camera.oblique;
    final f = Studio(camera).shoot();
    final marks = [
      for (final (i, p) in camera.anchors.indexed)
        p + Offset.fromDirection(i * 2.0, 7),
    ];
    expect(worst(Calibration(marks), camera), greaterThan(5));
    expect(worst(Fit.refine(f, marks)!.grid, camera), lessThan(2));
  });

  test('plain or noisy pictures do not contain a board', () {
    final rng = Random(4);
    final noise = Frame(360, 480), wall = Frame(360, 480);
    for (int i = 0; i < 360 * 480; i++) {
      noise.pixel(i, rng.nextInt(256), rng.nextInt(256), rng.nextInt(256));
      wall.pixel(i, 180, 60, 60);
    }
    for (final f in [noise, wall]) {
      final found = f.locate();
      expect(found.isEmpty || Fit.refine(f, found) == null, isTrue);
      expect(Fit.refine(f, const Camera().anchors), isNull);
    }
  });

  test('hidden corners stay missing instead of being made up', () {
    const camera = Camera();
    final studio = Studio(camera);
    final grid = Calibration(camera.anchors);
    // Covers the upper left quarter.
    const hand = Rect.fromLTRB(0, 60, 180, 240);
    final seen = measure(studio.shoot(covers: [hand]), grid);
    expect(seen, isNotEmpty);
    for (final p in seen) {
      expect(hand.contains(p.point), isFalse);
      expect((p.point - camera.image(cornerAt(p.id))).distance, lessThan(1.5));
    }
    expect(seen.length, inInclusiveRange(12, 16));
    // Three quarters covered are not enough for a calibration.
    final less = measure(
      studio.shoot(covers: [hand, const Rect.fromLTRB(0, 240, 360, 480)]),
      grid,
    );
    expect(less.length, lessThan(Fit.minimum));
    expect(Fit.solve(less), isNull);
  });

  test('outliers are set aside and too many of them are refused', () {
    const camera = Camera.oblique;
    final points = Fit.refine(Studio(camera).shoot(), camera.anchors)!.points;
    List<Corner> broken(int count) => [
      for (final (i, p) in points.indexed)
        (
          id: p.id,
          point: i % 2 == 0 && i ~/ 2 < count
              ? p.point + Offset.fromDirection(i * 1.7, 14 + i.toDouble())
              : p.point,
          manual: false,
        ),
    ];
    final fit = Fit.solve(broken(4))!;
    expect(fit.outliers, {for (int i = 0; i < 4; i++) points[i * 2].id});
    expect(worst(fit.grid, camera), lessThan(2));
    // The average with the wrong points would be far off.
    final all = Calibration.fit([
      for (final p in broken(4)) (mm: cornerAt(p.id), px: p.point),
    ])!;
    expect(worst(all, camera), greaterThan(4));
    expect(Fit.solve(broken(9)), isNull);
  });

  test('corners can be moved, removed and renamed by hand', () {
    const camera = Camera();
    final fit = Fit.refine(Studio(camera).shoot(), camera.anchors)!;
    final id = fit.points[3].id;
    final right = camera.image(cornerAt(id));
    final moved = fit.move(id, right)!;
    expect(moved.points.singleWhere((p) => p.id == id).manual, isTrue);
    expect(moved.outliers, isEmpty);
    // A wrong correction is visible as an outlier and does no harm.
    final wrong = fit.move(id, right + const Offset(18, 5))!;
    expect(wrong.outliers, {id});
    expect(worst(wrong.grid, camera), lessThan(2));
    expect(fit.drop(id)!.points, hasLength(fit.points.length - 1));

    final turned = fit.turn()!;
    final next = Offset.fromDirection(2 * pi / 10 - pi / 2, 166);
    expect(classify(turned.grid.board(camera.image(next))).label, 'D20');
    var round = fit;
    for (int i = 0; i < 10; i++) {
      round = round.turn()!;
    }
    expect((round.grid.center - fit.grid.center).distance, lessThan(.01));
    expect(classify(round.grid.board(camera.image(next))).label, 'D18');
  });

  test(
    'movement of camera or board is noticed, a covered board is not one',
    () {
      const camera = Camera.oblique;
      final studio = Studio(camera);
      final first = studio.shoot();
      final grid = Fit.refine(first, first.locate())!.grid;
      Drift after(Watch watch, Frame Function(int i) picture, int count) {
        late Drift result;
        for (int i = 0; i < count; i++) {
          result = watch.check(picture(i));
        }
        return result;
      }

      Watch fresh() => Watch(first, grid);
      expect(fresh().able, isTrue);
      expect(fresh().off, isFalse);
      expect(after(fresh(), (i) => studio.shoot(seed: i), 12), Drift.steady);
      // A dart that hits makes the board shake for a moment.
      final shaken = Studio(camera.moved(const Offset(3, 1))).shoot();
      expect(
        after(fresh(), (i) => i % 4 == 0 ? shaken : first, 12),
        Drift.steady,
      );
      expect(after(fresh(), (_) => shaken, 5), Drift.moved);
      final pushed = Studio(camera.moved(const Offset(26, 12))).shoot();
      expect(after(fresh(), (_) => pushed, 5), Drift.moved);

      final watch = fresh();
      final covered = studio.shoot(
        covers: [const Rect.fromLTRB(60, 0, 330, 480)],
      );
      expect(after(watch, (_) => covered, 12), Drift.hidden);
      expect(after(watch, (_) => first, 3), Drift.steady);
      // An old calibration does not fit the new picture.
      expect(Watch(shaken, grid).off, isTrue);
    },
  );
}
