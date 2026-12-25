import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'arena.dart' show sectors;
import 'palette.dart';
import 'vision.dart' show classify;
import 'x01.dart';

// Radii of a steel-tip board in millimetres. Public positions are in board
// radii like [Mark]: the outer edge of the double ring is 1.
const _bullseye = 6.35, _bull = 15.9, _tripleIn = 99.0, _tripleOut = 107.0;
const _doubleIn = 162.0, _doubleOut = 170.0;
const boardEdge = 225.5, _thickness = 38.0;

/// Outer edge of the whole board in board radii.
const rim = boardEdge / _doubleOut;

/// Colour per player for darts and dots.
const playerColors = [mint, gold, Color(0xffff8fbf), Color(0xff82c8ff)];
Color playerColor(int player) => playerColors[player % playerColors.length];

const _dark = Color(0xff111b2c), _light = Color(0xffe9ddc1);
const _red = Color(0xffd5485f), _green = Color(0xff1f9e83);

Rect _circle(double r) => Rect.fromCircle(center: Offset.zero, radius: r);

Path _ring(double inner, double outer) => Path()
  ..fillType = PathFillType.evenOdd
  ..addOval(_circle(outer))
  ..addOval(_circle(inner));

/// The area of a field in millimetres around the bull, 20 on top. Segment 0 is
/// the surround outside the double ring.
Path fieldPath(int segment, int multiplier) {
  if (segment == 0) return _ring(_doubleOut, boardEdge);
  if (segment == 25) {
    return multiplier == 2
        ? (Path()..addOval(_circle(_bullseye)))
        : _ring(_bullseye, _bull);
  }
  final middle = -pi / 2 + sectors.indexOf(segment) * pi / 10;
  Path wedge(double inner, double outer) => Path()
    ..arcTo(_circle(outer), middle - pi / 20, pi / 10, true)
    ..arcTo(_circle(inner), middle + pi / 20, -pi / 10, false)
    ..close();
  return switch (multiplier) {
    2 => wedge(_doubleIn, _doubleOut),
    3 => wedge(_tripleIn, _tripleOut),
    _ => wedge(
      _bull,
      _tripleIn,
    )..addPath(wedge(_tripleOut, _doubleIn), Offset.zero),
  };
}

/// How the board is seen: a rotation around its centre, seen from a camera at a
/// fixed [distance]. The board is flat, so this 2.5D projection of the face, its
/// rim and the darts is exact and needs no 3D engine.
class Pose {
  /// Camera distance in board radii. Smaller values distort more.
  static const distance = 5.0;
  static const limit = .85;
  final double yaw, pitch, zoom;
  final Offset pan;
  const Pose({
    this.yaw = 0,
    this.pitch = 0,
    this.zoom = 1,
    this.pan = Offset.zero,
  });

  /// x right, y down, z towards the viewer.
  (double, double, double) rotate(double x, double y, double z) {
    final cy = cos(yaw), sy = sin(yaw), cp = cos(pitch), sp = sin(pitch);
    final x1 = cy * x + sy * z, z1 = cy * z - sy * x;
    return (x1, cp * y - sp * z1, sp * y + cp * z1);
  }

  /// Pixels per board radius in the middle of the board.
  double unit(Size size) => size.shortestSide / (2 * 1.42) * zoom;

  Offset project(Size size, double x, double y, [double z = 0]) {
    final (rx, ry, rz) = rotate(x, y, z);
    return size.center(pan) +
        Offset(rx, ry) * (unit(size) * distance / (distance - rz));
  }

  /// Position on the face in board radii below a screen point.
  Offset unproject(Size size, Offset point) {
    final p = (point - size.center(pan)) / unit(size);
    final (ax, ay, az) = rotate(1, 0, 0);
    final (bx, by, bz) = rotate(0, 1, 0);
    final a = ax + p.dx * az / distance, b = bx + p.dx * bz / distance;
    final c = ay + p.dy * az / distance, d = by + p.dy * bz / distance;
    final det = a * d - b * c;
    return Offset((p.dx * d - b * p.dy) / det, (a * p.dy - p.dx * c) / det);
  }

  /// Canvas transform that draws face coordinates in millimetres.
  Float64List matrix(Size size) {
    const mm = 1 / _doubleOut;
    final (ax, ay, az) = rotate(1, 0, 0);
    final (bx, by, bz) = rotate(0, 1, 0);
    final s = unit(size), o = size.center(pan);
    return Float64List.fromList([
      mm * (s * ax - o.dx * az / distance),
      mm * (s * ay - o.dy * az / distance),
      0,
      -mm * az / distance,
      mm * (s * bx - o.dx * bz / distance),
      mm * (s * by - o.dy * bz / distance),
      0,
      -mm * bz / distance,
      0, 0, 1, 0, //
      o.dx, o.dy, 0, 1,
    ]);
  }

  Pose copy({double? yaw, double? pitch, double? zoom, Offset? pan}) => Pose(
    yaw: yaw ?? this.yaw,
    pitch: pitch ?? this.pitch,
    zoom: zoom ?? this.zoom,
    pan: pan ?? this.pan,
  );
}

/// A dart at a known position. [index] identifies it for the caller.
class Peg {
  final Offset at;
  final int index, number;
  final Color color;
  final bool uncertain, faded;
  const Peg(
    this.at, {
    this.index = 0,
    this.number = 0,
    this.color = mint,
    this.uncertain = false,
    this.faded = false,
  });
}

typedef Dot = ({Offset at, Color color});

/// A dart that was just thrown. A new [id] starts the impact animation.
typedef Flash = ({int id, Hit hit});

enum BoardUse {
  /// Turn and tilt the board, tap to select.
  orbit,

  /// Flat view, tap or drag to enter a position.
  aim,

  /// Flat view for analysis, drag to move when zoomed.
  map,
}

/// The position of a dart in board radii, null when it was entered without one.
Offset? spot(Hit h) =>
    h.mark?.x == null ? null : Offset(h.mark!.x!, h.mark!.y!);

class Dartboard extends StatefulWidget {
  final BoardUse use;
  final List<Peg> pegs;

  /// Fields that are filled, and fields that are only outlined as a hint.
  final List<Hit> lit, hints;
  final Flash? flash;
  final int? selected;
  final List<Dot> dots;

  /// Density layer in face millimetres, see `heatmap.dart`.
  final ui.Vertices? heat;
  final Map<(int, int), Color> shade;

  /// Board position chosen in [BoardUse.aim].
  final ValueChanged<Offset>? onAim;

  /// Tap with position, tolerance in board radii and the peg below the finger.
  final void Function(Offset at, double tolerance, int? peg)? onTap;
  final String label;
  const Dartboard({
    super.key,
    this.use = BoardUse.orbit,
    this.pegs = const [],
    this.lit = const [],
    this.hints = const [],
    this.flash,
    this.selected,
    this.dots = const [],
    this.heat,
    this.shade = const {},
    this.onAim,
    this.onTap,
    this.label = 'Dartboard',
  });
  @override
  State<Dartboard> createState() => DartboardState();
}

class DartboardState extends State<Dartboard>
    with SingleTickerProviderStateMixin {
  static const _slop = 10.0, _lift = 56.0;
  late final flight = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
    value: 1,
  );
  late Pose pose = home;
  Size size = Size.zero;
  double _base = 1, _travel = 0;
  int _fingers = 0;
  bool _several = false;
  Offset _down = Offset.zero;
  Offset? _cross;

  Pose get home => widget.use == BoardUse.orbit
      ? const Pose(pitch: .38, yaw: -.1)
      : const Pose();

  /// Claim every drag, the page must not scroll away below the finger.
  bool get _capture =>
      widget.use == BoardUse.aim ||
      widget.use == BoardUse.map && pose.zoom > 1.01;

  bool get still =>
      MediaQuery.disableAnimationsOf(context) ||
      MediaQuery.reduceMotionOf(context);

  @override
  void didUpdateWidget(Dartboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.use != widget.use) {
      pose = home;
      _cross = null;
    }
    if (widget.flash != null && widget.flash!.id != oldWidget.flash?.id) {
      if (still) {
        flight.value = 1;
      } else {
        flight.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    flight.dispose();
    super.dispose();
  }

  void reset() => setState(() => pose = home);

  void zoom(double factor) => setState(
    () => pose = _bounded(pose.copy(zoom: pose.zoom * factor), pose.pan),
  );

  Pose _bounded(Pose next, Offset pan) {
    final zoom = next.zoom.clamp(1.0, 4.0);
    final reach = size.shortestSide / 2 * (zoom - 1);
    return next.copy(
      zoom: zoom,
      pan: Offset(pan.dx.clamp(-reach, reach), pan.dy.clamp(-reach, reach)),
    );
  }

  void _update(ScaleUpdateDetails d) {
    var next = pose;
    var pan = pose.pan;
    if (d.pointerCount > 1) {
      final zoom = (_base * d.scale).clamp(1.0, 4.0);
      // Keep the point between the fingers in place.
      final focus = d.localFocalPoint - size.center(Offset.zero);
      pan = focus - (focus - pan) * (zoom / pose.zoom) + d.focalPointDelta;
      next = pose.copy(zoom: zoom);
    } else if (widget.use == BoardUse.orbit) {
      final k = 2.4 / max(1, size.shortestSide);
      next = pose.copy(
        yaw: (pose.yaw + d.focalPointDelta.dx * k).clamp(
          -Pose.limit,
          Pose.limit,
        ),
        pitch: (pose.pitch - d.focalPointDelta.dy * k).clamp(
          -Pose.limit,
          Pose.limit,
        ),
      );
    } else if (widget.use == BoardUse.map) {
      pan += d.focalPointDelta;
    } else {
      return;
    }
    setState(() => pose = _bounded(next, pan));
  }

  /// Screen point that a dragged finger aims at, above the finger itself.
  Offset _target(Offset finger) =>
      _travel > _slop ? finger - const Offset(0, _lift) : finger;

  void _move(PointerMoveEvent e) {
    if (_several) return;
    _travel = max(_travel, (e.localPosition - _down).distance);
    if (widget.use == BoardUse.aim && _travel > _slop) {
      setState(() => _cross = _target(e.localPosition));
    }
  }

  void _up(PointerUpEvent e) {
    _fingers = max(0, _fingers - 1);
    if (_fingers > 0) return;
    final several = _several;
    _several = false;
    if (_cross != null) setState(() => _cross = null);
    if (several) return;
    if (widget.use == BoardUse.aim) {
      final at = pose.unproject(size, _target(e.localPosition));
      // Beyond the board nothing is booked.
      if (at.distance <= rim) widget.onAim?.call(at);
      return;
    }
    if (_travel > _slop) return;
    final point = e.localPosition;
    int? peg;
    var near = 28.0;
    for (final p in widget.pegs) {
      final distance = (pose.project(size, p.at.dx, p.at.dy) - point).distance;
      if (distance < near) {
        near = distance;
        peg = p.index;
      }
    }
    widget.onTap?.call(pose.unproject(size, point), 24 / pose.unit(size), peg);
  }

  Widget _button(IconData icon, String tip, VoidCallback action) => IconButton(
    tooltip: tip,
    visualDensity: VisualDensity.compact,
    iconSize: 20,
    color: Colors.white70,
    onPressed: action,
    icon: Icon(icon),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      size = box.biggest;
      final scale =
          GestureRecognizerFactoryWithHandlers<ScaleGestureRecognizer>(
            ScaleGestureRecognizer.new,
            (r) => r
              ..onStart = ((_) => _base = pose.zoom)
              ..onUpdate = _update,
          );
      final eager =
          GestureRecognizerFactoryWithHandlers<_EagerScaleGestureRecognizer>(
            _EagerScaleGestureRecognizer.new,
            (r) => r
              ..onStart = ((_) => _base = pose.zoom)
              ..onUpdate = _update,
          );
      return Stack(
        children: [
          Positioned.fill(
            child: Semantics(
              label: widget.label,
              image: true,
              child: Listener(
                onPointerDown: (e) {
                  if (_fingers++ == 0) {
                    _down = e.localPosition;
                    _travel = 0;
                    _several = false;
                  } else {
                    _several = true;
                    if (_cross != null) setState(() => _cross = null);
                  }
                },
                onPointerMove: _move,
                onPointerUp: _up,
                onPointerCancel: (_) {
                  _fingers = max(0, _fingers - 1);
                  if (_cross != null) setState(() => _cross = null);
                },
                child: RawGestureDetector(
                  behavior: HitTestBehavior.opaque,
                  gestures: _capture
                      ? {_EagerScaleGestureRecognizer: eager}
                      : {ScaleGestureRecognizer: scale},
                  child: ClipRect(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        size: size,
                        painter: _BoardPainter(pose, widget, flight, _cross),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          // Small boards keep only the way back, two fingers zoom there.
          Positioned(
            right: 0,
            bottom: 0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (size.shortestSide >= 190) ...[
                  _button(Icons.add, 'Vergrößern', () => zoom(1.4)),
                  _button(Icons.remove, 'Verkleinern', () => zoom(1 / 1.4)),
                ],
                if (size.shortestSide >= 190 || pose.zoom > 1.01)
                  _button(Icons.center_focus_strong, 'Standardansicht', reset),
              ],
            ),
          ),
        ],
      );
    },
  );
}

/// Wins the gesture as soon as the finger is down.
class _EagerScaleGestureRecognizer extends ScaleGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

ui.Picture _record(void Function(Canvas) draw) {
  final recorder = ui.PictureRecorder();
  draw(Canvas(recorder));
  return recorder.endRecording();
}

void _text(
  Canvas canvas,
  String text,
  Offset middle,
  double size,
  Color color,
) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        fontSize: size,
        fontWeight: FontWeight.w800,
        color: color,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  painter.paint(canvas, middle - Offset(painter.width / 2, painter.height / 2));
  painter.dispose();
}

/// Fields and numbers never change, they are recorded once.
final ui.Picture _face = _record((canvas) {
  Paint fill(Color color) => Paint()..color = color;
  canvas.drawCircle(Offset.zero, boardEdge, fill(const Color(0xff0a1424)));
  for (final (i, n) in sectors.indexed) {
    final dark = i.isEven;
    canvas.drawPath(fieldPath(n, 1), fill(dark ? _dark : _light));
    for (final m in [2, 3]) {
      canvas.drawPath(fieldPath(n, m), fill(dark ? _red : _green));
    }
    _text(
      canvas,
      '$n',
      Offset.fromDirection(-pi / 2 + i * pi / 10, 197),
      25,
      const Color(0xfffff1d6),
    );
  }
  canvas.drawPath(fieldPath(25, 1), fill(_green));
  canvas.drawPath(fieldPath(25, 2), fill(_red));
});

/// The wire spider, drawn above highlights and density.
final ui.Picture _wires = _record((canvas) {
  for (final (color, shift) in [
    (const Color(0x99000000), const Offset(.7, 1)),
    (const Color(0xffaebbd0), Offset.zero),
  ]) {
    final wire = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = color;
    for (final r in [
      _bullseye,
      _bull,
      _tripleIn,
      _tripleOut,
      _doubleIn,
      _doubleOut,
    ]) {
      canvas.drawCircle(shift, r, wire);
    }
    for (var i = 0; i < 20; i++) {
      final a = -pi / 2 + (i + .5) * pi / 10;
      canvas.drawLine(
        shift + Offset.fromDirection(a, _bull),
        shift + Offset.fromDirection(a, _doubleOut),
        wire,
      );
    }
  }
  canvas.drawCircle(
    Offset.zero,
    boardEdge - 2,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..color = const Color(0xff2b4a6f),
  );
});

/// Direction of a stuck dart: out of the board, flight slightly up.
const _axis = (0.0, -.45, .893);

class _BoardPainter extends CustomPainter {
  final Pose pose;
  final Dartboard board;
  final Animation<double> flight;
  final Offset? cross;
  _BoardPainter(this.pose, this.board, this.flight, this.cross)
    : super(repaint: flight);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final t = flight.value;
    _body(canvas, size);
    canvas.save();
    canvas.transform(pose.matrix(size));
    _surface(canvas, t);
    canvas.restore();
    _dots(canvas, size);
    _pegs(canvas, size, t);
    _impact(canvas, size, t);
    _aim(canvas, size);
  }

  /// Shadow and the visible part of the rim give the disc its depth.
  void _body(Canvas canvas, Size size) {
    const r = rim, back = -_thickness / _doubleOut;
    Offset at(double a, double z) =>
        pose.project(size, cos(a) * r, sin(a) * r, z);
    const parts = 72;
    canvas.drawPath(
      Path()..addPolygon([
        for (var i = 0; i < parts; i++)
          at(i * 2 * pi / parts, back) + Offset(.04, .09) * pose.unit(size),
      ], true),
      Paint()
        ..color = const Color(0x80000000)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, .06 * pose.unit(size)),
    );
    for (var i = 0; i < parts; i++) {
      final a = i * 2 * pi / parts, b = (i + 1) * 2 * pi / parts;
      final m = (a + b) / 2;
      final (nx, ny, nz) = pose.rotate(cos(m), sin(m), 0);
      final (px, py, pz) = pose.rotate(cos(m) * r, sin(m) * r, back / 2);
      if (-nx * px - ny * py + nz * (Pose.distance - pz) <= 0) continue;
      canvas.drawPath(
        Path()
          ..addPolygon([at(a, 0), at(b, 0), at(b, back), at(a, back)], true),
        Paint()
          ..color = Color.lerp(
            const Color(0xff07101d),
            const Color(0xff31547c),
            (.5 - ny * .5 - nx * .2).clamp(0, 1),
          )!,
      );
    }
  }

  void _surface(Canvas canvas, double t) {
    canvas.drawPicture(_face);
    if (board.heat != null || board.shade.isNotEmpty) {
      canvas.drawCircle(
        Offset.zero,
        boardEdge,
        Paint()..color = const Color(0x99050b14),
      );
    }
    for (final e in board.shade.entries) {
      canvas.drawPath(fieldPath(e.key.$1, e.key.$2), Paint()..color = e.value);
    }
    if (board.heat case final heat?) {
      canvas.drawVertices(heat, BlendMode.dst, Paint());
    }
    for (final h in board.lit) {
      canvas.drawPath(
        fieldPath(h.segment, h.multiplier),
        Paint()..color = gold.withValues(alpha: .55),
      );
    }
    final flash = board.flash?.hit;
    if (flash != null && t < 1) {
      canvas.drawPath(
        fieldPath(flash.segment, flash.multiplier),
        Paint()..color = Colors.white.withValues(alpha: .75 * (1 - t)),
      );
    }
    canvas.drawPicture(_wires);
    for (final h in board.hints) {
      final path = fieldPath(h.segment, h.multiplier);
      canvas.drawPath(path, Paint()..color = mint.withValues(alpha: .3));
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = mint,
      );
    }
    // A soft lamp from above that stays in place while the board turns.
    final light = Offset(-70 - pose.yaw * 160, -90 + pose.pitch * 160);
    canvas.drawCircle(
      Offset.zero,
      boardEdge,
      Paint()
        ..shader = ui.Gradient.radial(
          light,
          boardEdge * 1.6,
          const [Color(0x24ffffff), Color(0x00000000), Color(0x66000000)],
          const [0, .45, 1],
        ),
    );
  }

  void _dots(Canvas canvas, Size size) {
    final radius = (pose.unit(size) * .016).clamp(2.2, 6.0);
    for (final d in board.dots) {
      final p = pose.project(size, d.at.dx, d.at.dy);
      canvas.drawCircle(p, radius + 1.2, Paint()..color = Colors.black87);
      canvas.drawCircle(p, radius, Paint()..color = d.color);
    }
  }

  void _pegs(Canvas canvas, Size size, double t) {
    final k = pose.unit(size);
    final (dx, dy, dz) = _axis;
    final flying = board.flash == null ? null : spot(board.flash!.hit);
    final order = [...board.pegs]
      ..sort(
        (a, b) => pose
            .rotate(a.at.dx, a.at.dy, 0)
            .$3
            .compareTo(pose.rotate(b.at.dx, b.at.dy, 0).$3),
      );
    for (final peg in order) {
      final lift = peg.at == flying && t < .4
          ? 1.8 * (1 - Curves.easeIn.transform(t / .4))
          : 0.0;
      final alpha = peg.faded ? .5 : 1.0;
      // A point on the dart, [s] radii from the tip, [side] across.
      Offset at(double s, [(double, double, double) side = (0, 0, 0)]) =>
          pose.project(
            size,
            peg.at.dx + dx * (s + lift) + side.$1,
            peg.at.dy + dy * (s + lift) + side.$2,
            dz * (s + lift) + side.$3,
          );
      Paint line(Color color, double width) => Paint()
        ..strokeCap = StrokeCap.round
        ..strokeWidth = width * k
        ..color = color.withValues(alpha: color.a * alpha);
      final tip = pose.project(size, peg.at.dx, peg.at.dy);
      canvas.drawLine(
        tip,
        pose.project(size, peg.at.dx + .17, peg.at.dy + .07),
        line(const Color(0x66000000), .03),
      );
      canvas.drawLine(at(0), at(.08), line(const Color(0xffd8dee8), .012));
      canvas.drawLine(at(.07), at(.27), line(const Color(0xff8d9bb3), .045));
      canvas.drawLine(at(.09), at(.25), line(const Color(0xffdbe4f2), .014));
      canvas.drawLine(at(.27), at(.41), line(const Color(0xff33415c), .022));
      const w = .085;
      // Two crossed planes, farther fins first.
      final fins =
          <(double, double, double)>[
            (w, 0, 0),
            (-w, 0, 0),
            (0, w * dz, -w * dy),
            (0, -w * dz, w * dy),
          ]..sort(
            (a, b) => pose
                .rotate(a.$1, a.$2, a.$3)
                .$3
                .compareTo(pose.rotate(b.$1, b.$2, b.$3).$3),
          );
      for (final (i, side) in fins.indexed) {
        canvas.drawPath(
          Path()..addPolygon([
            at(.36),
            at(.42, side),
            at(.54, side),
            at(.52),
          ], true),
          Paint()
            ..color = Color.lerp(
              Colors.black,
              peg.color,
              .6 + .13 * i,
            )!.withValues(alpha: .92 * alpha),
        );
      }
      if (lift > 0) continue;
      final dot = (k * .022).clamp(3.0, 7.0);
      canvas.drawCircle(tip, dot + 1.5, Paint()..color = Colors.black);
      canvas.drawCircle(tip, dot, Paint()..color = peg.color);
      Paint ring(Color color, double width) => Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = color;
      if (peg.uncertain) {
        for (var i = 0; i < 8; i++) {
          canvas.drawArc(
            Rect.fromCircle(center: tip, radius: dot + 8),
            i * pi / 4,
            pi / 7,
            false,
            ring(gold, 2.5),
          );
        }
      }
      if (peg.index == board.selected) {
        canvas.drawCircle(tip, dot + 12, ring(Colors.white, 2.5));
      }
      if (peg.number > 0) {
        final end = at(.6);
        canvas.drawCircle(end, 9, Paint()..color = const Color(0xee081221));
        _text(canvas, '${peg.number}', end, 12, peg.color);
      }
    }
  }

  void _impact(Canvas canvas, Size size, double t) {
    final flash = board.flash?.hit;
    if (flash == null || t < .4 || t >= 1) return;
    final at = spot(flash);
    if (at == null) return;
    final r = (t - .4) / .6;
    canvas.drawCircle(
      pose.project(size, at.dx, at.dy),
      pose.unit(size) * (.03 + .25 * Curves.easeOut.transform(r)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3 * (1 - r) + .5
        ..color = Colors.white.withValues(alpha: 1 - r),
    );
  }

  /// Crosshair above a dragging finger with the field it would book.
  void _aim(Canvas canvas, Size size) {
    final p = cross;
    if (p == null) return;
    final hit = classify(pose.unproject(size, p) * _doubleOut);
    final pen = Paint()
      ..strokeWidth = 1.5
      ..color = Colors.white;
    for (final d in const [Offset(1, 0), Offset(0, 1)]) {
      canvas.drawLine(p - d * 22, p - d * 6, pen);
      canvas.drawLine(p + d * 6, p + d * 22, pen);
    }
    canvas.drawCircle(p, 2, pen);
    final label = Offset(
      p.dx.clamp(34, max(34, size.width - 34)),
      max(14, p.dy - 36),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: label, width: 64, height: 24),
        const Radius.circular(12),
      ),
      Paint()..color = const Color(0xee081221),
    );
    _text(canvas, hit.label, label, 14, gold);
  }

  @override
  bool shouldRepaint(_BoardPainter old) => true;
}
