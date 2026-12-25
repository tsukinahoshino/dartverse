import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

import 'package:dartverse/scan.dart';
import 'package:dartverse/vision.dart';

/// Artificial pictures of a dartboard. They check the logic under known
/// conditions and say nothing about the accuracy at a real board.
///
/// The camera is described by its own numbers, not by [Calibration], so that
/// a mistake in the mapping cannot cancel itself out.
class Camera {
  final Offset center, x, y, tilt;

  /// Barrel distortion of a simple lens at a distance of 200 pixels.
  final double bend;
  const Camera({
    this.center = const Offset(180, 240),
    this.x = const Offset(.98, .02),
    this.y = const Offset(-.03, .94),
    this.tilt = Offset.zero,
    this.bend = 0,
  });

  /// Seen from below and from the side, slightly turned.
  static const oblique = Camera(
    center: Offset(186, 232),
    x: Offset(.88, .06),
    y: Offset(-.12, .97),
    tilt: Offset(.00065, -.0009),
  );
  Camera moved(Offset by) =>
      Camera(center: center + by, x: x, y: y, tilt: tilt, bend: bend);
  Offset image(Offset mm) {
    final p = (x * mm.dx + y * mm.dy) / (1 + tilt.dx * mm.dx + tilt.dy * mm.dy);
    return center + p * (1 - bend * p.distanceSquared / 40000);
  }

  Offset board(Offset px) {
    var q = px - center;
    if (bend != 0) {
      final seen = q;
      for (int i = 0; i < 6; i++) {
        q = seen / (1 - bend * q.distanceSquared / 40000);
      }
    }
    final a = x.dx - q.dx * tilt.dx, b = y.dx - q.dx * tilt.dy;
    final c = x.dy - q.dy * tilt.dx, d = y.dy - q.dy * tilt.dy;
    return Offset(q.dx * d - q.dy * b, q.dy * a - q.dx * c) / (a * d - b * c);
  }

  List<Offset> get anchors => [
    for (final p in const [
      Offset(0, -170),
      Offset(170, 0),
      Offset(0, 170),
      Offset(-170, 0),
    ])
      image(p),
  ];
}

const _darkDart = [
  [112, 112, 118],
  [62, 62, 68],
  [40, 60, 150],
  [30, 80, 210],
];

class Dart {
  final Offset tip; // Board millimetres.
  final double angle, length; // Direction of the flight in the picture.
  final double? shadow; // Direction of the shadow cast by the dart.
  const Dart(this.tip, {this.angle = 1.2, this.length = 120, this.shadow});
}

/// Sensor noise, close to a normal distribution.
final _grain = () {
  final rng = Random(9);
  double value() => rng.nextDouble() * 2 - 1;
  return Float32List.fromList([
    for (int i = 0; i < 99991; i++) value() + value() + value(),
  ]);
}();

typedef Light = double Function(double x, double y);

class Studio {
  final Camera camera;
  final int w, h;
  final List<int> wall;
  final Float32List _plate;
  Studio(
    this.camera, {
    this.w = 360,
    this.h = 480,
    this.wall = const [134, 122, 108],
  }) : _plate = Float32List(w * h * 3) {
    final grain = Random(5);
    for (int i = 0; i < w * h; i++) {
      final fibre = grain.nextDouble() * 12 - 6;
      for (final d in const [
        Offset(-.25, -.25),
        Offset(.25, -.25),
        Offset(-.25, .25),
        Offset(.25, .25),
      ]) {
        final p = camera.board(
          Offset((i % w).toDouble(), (i ~/ w).toDouble()) + d,
        );
        final color = _color(p);
        for (int c = 0; c < 3; c++) {
          _plate[i * 3 + c] += max(0.0, color[c] + fibre) / 4;
        }
      }
    }
  }

  List<int> _color(Offset p) {
    const wire = [150, 150, 148];
    final r = p.distance;
    final turn = (p.direction + pi / 2) * 10 / pi;
    final sector = turn.round();
    if (r > 226) {
      final wave = (sin(p.dx / 37) * cos(p.dy / 53) * 10).round();
      return [for (final c in wall) c + wave];
    }
    if (r > 171) {
      final digit = (r - 196).abs() < 8 && (turn - sector).abs() * r < 26;
      return digit ? const [200, 200, 200] : const [24, 24, 26];
    }
    for (final edge in const [6.35, 15.9, 99, 107, 162, 170]) {
      if ((r - edge).abs() < .6) return wire;
    }
    const red = [180, 32, 40], green = [22, 112, 64];
    if (r < 6.35) return red;
    if (r < 15.9) return green;
    if (r * sin((.5 - (turn - sector).abs()) * pi / 10) < .6) return wire;
    final even = sector.isEven;
    if (r > 162 || r > 99 && r < 107) return even ? red : green;
    return even ? const [30, 28, 27] : const [222, 206, 172];
  }

  /// [light] scales the board, [tint] each colour, [glare] adds white.
  /// [covers] hide the board like a hand or a player.
  Frame shoot({
    List<Dart> darts = const [],
    List<Rect> covers = const [],
    Light? light,
    Light? glare,
    List<double> tint = const [1, 1, 1],
    double noise = 2.5,
    int seed = 1,
  }) {
    final px = Float32List.fromList(_plate);
    void along(
      Offset from,
      double angle,
      double length,
      void Function(int i, int part, double cover) paint,
    ) {
      final axis = Offset.fromDirection(angle);
      final box = Rect.fromPoints(from, from + axis * length).inflate(10);
      for (
        int y = max(0, box.top.floor());
        y < min(h.toDouble(), box.bottom);
        y++
      ) {
        for (
          int x = max(0, box.left.floor());
          x < min(w.toDouble(), box.right);
          x++
        ) {
          final q = Offset(x.toDouble(), y.toDouble()) - from;
          final d = dot(q, axis) / length;
          if (d < 0 || d > 1) continue;
          final part = d < .25
              ? 0
              : d < .6
              ? 1
              : d < .78
              ? 2
              : 3;
          final half = const [1.1, 3.0, 1.8, 8.0][part];
          final cover = (half + .5 - cross(axis, q).abs()).clamp(0.0, 1.0);
          if (cover > 0) paint(y * w + x, part, cover);
        }
      }
    }

    for (final d in darts) {
      if (d.shadow case final angle?) {
        along(camera.image(d.tip), angle, d.length * .8, (i, _, cover) {
          for (int c = 0; c < 3; c++) {
            px[i * 3 + c] *= 1 - .4 * cover;
          }
        });
      }
    }
    for (final d in darts) {
      along(camera.image(d.tip), d.angle, d.length, (i, part, cover) {
        for (int c = 0; c < 3; c++) {
          px[i * 3 + c] += (_darkDart[part][c] - px[i * 3 + c]) * cover;
        }
      });
    }
    for (final r in covers) {
      for (int y = max(0, r.top.ceil()); y < min(h, r.bottom); y++) {
        for (int x = max(0, r.left.ceil()); x < min(w, r.right); x++) {
          final i = (y * w + x) * 3;
          px[i] = 196;
          px[i + 1] = 152;
          px[i + 2] = 128;
        }
      }
    }
    final f = Frame(w, h);
    int grain = Random(seed).nextInt(_grain.length);
    for (int i = 0; i < w * h; i++) {
      final x = (i % w).toDouble(), y = (i ~/ w).toDouble();
      final k = light?.call(x, y) ?? 1, add = (glare?.call(x, y) ?? 0) * 255;
      int value(int c) =>
          (px[i * 3 + c] * k * tint[c] +
                  add +
                  _grain[grain++ % _grain.length] * noise)
              .round();
      f.pixel(i, value(0), value(1), value(2));
    }
    return f;
  }
}

/// A shadow with a soft border [soft] pixels wide. Positive [side] is dark.
Light shade(
  double strength, {
  required double Function(double x, double y) side,
  double soft = 6,
}) =>
    (x, y) => 1 - strength * (side(x, y) / soft + .5).clamp(0.0, 1.0);

/// Board, calibration and pictures of one camera position.
class Scene {
  final Camera camera;
  final Studio studio;
  late final Frame empty = studio.shoot();
  late final Calibration grid = Fit.refine(empty, empty.locate())!.grid;
  Scene(this.camera) : studio = Studio(camera);
  Scanner scanner() => Scanner(empty, grid);

  /// Feeds several pictures and returns the last result.
  Sighting watch(
    Scanner scanner,
    List<Dart> darts, {
    int count = 6,
    int seed = 10,
    Light? Function(int i)? light,
    Light? glare,
    List<double> tint = const [1, 1, 1],
    double noise = 2.5,
  }) {
    late Sighting result;
    for (int i = 0; i < count; i++) {
      result = scanner.observe(
        studio.shoot(
          darts: darts,
          light: light?.call(i),
          glare: glare,
          tint: tint,
          noise: noise,
          seed: seed + i,
        ),
      );
    }
    return result;
  }

  String label(Offset tip) => classify(grid.board(tip)).label;
  double miss(Sighting s, Dart dart) =>
      (s.dart!.tip - camera.image(dart.tip)).distance;
}
