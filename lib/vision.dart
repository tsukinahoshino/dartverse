import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

import 'arena.dart';
import 'x01.dart';

double cross(Offset a, Offset b) => a.dx * b.dy - a.dy * b.dx;
double dot(Offset a, Offset b) => a.dx * b.dx + a.dy * b.dy;

Hit classify(Offset v) {
  final r = v.distance;
  if (r > 170.00001) return Hit(0);
  if (r <= 6.35) return Hit(25, 2);
  if (r <= 15.9) return Hit(25);
  final n = sectors[((v.direction + pi / 2) * 10 / pi).round() % 20];
  return Hit(
    n,
    r >= 162
        ? 2
        : r >= 99 && r <= 107
        ? 3
        : 1,
  );
}

/// Hit at a board position in millimetres, with normalized coordinates.
/// A miss too far out to be located keeps no position.
Hit locate(Offset mm, HitSource source, {double? confidence}) {
  final h = classify(mm), p = mm / 170;
  if (p.distance <= Mark.reach) {
    return Hit(
      h.segment,
      h.multiplier,
      Mark(source, x: p.dx, y: p.dy, confidence: confidence),
    );
  }
  return Hit(
    h.segment,
    h.multiplier,
    source == HitSource.camera
        ? Mark(source, confidence: confidence)
        : Mark(HitSource.score),
  );
}

/// Whether stored coordinates, if any, lie in the scored field.
/// Tolerates rounding directly on a wire.
bool fits(Hit h) {
  final m = h.mark;
  if (m == null || m.x == null) return true;
  final p = Offset(m.x!, m.y!) * 170;
  return const [
    Offset.zero,
    Offset(1e-6, 0),
    Offset(-1e-6, 0),
    Offset(0, 1e-6),
    Offset(0, -1e-6),
  ].any((d) {
    final c = classify(p + d);
    return c.segment == h.segment && c.multiplier == h.multiplier;
  });
}

/// Four outer double centres in order 20, 6, 3, 11.
/// The intersection of opposite diameters is the projected bull.
class Calibration {
  final Offset center, u, v;
  final double g, h;
  Calibration._(this.center, this.u, this.v, this.g, this.h);
  factory Calibration(List<Offset> p) {
    if (p.length != 4 || p.any((e) => !e.isFinite)) {
      throw const FormatException('Vier Punkte erforderlich');
    }
    final [top, right, bottom, left] = p;
    final x = right - left, y = bottom - top, d = cross(x, y);
    if (d < 2500 || d < x.distance * y.distance * .5) {
      throw const FormatException('Reihenfolge oder Größe prüfen');
    }
    final t = cross(top - left, y) / d, s = cross(top - left, x) / d;
    final g = 2 * t - 1, h = 2 * s - 1;
    if (sqrt(g * g + h * h) > .65) {
      throw const FormatException('Kamera frontaler ausrichten');
    }
    final c = left + x * t;
    return Calibration._(
      c,
      (right - c) * (1 + g),
      (bottom - c) * (1 + h),
      g,
      h,
    );
  }
  Offset image(Offset mm) {
    final p = mm / 170;
    return center + (u * p.dx + v * p.dy) / (1 + g * p.dx + h * p.dy);
  }

  Offset board(Offset pixel) {
    final q = pixel - center, a = u - q * g, b = v - q * h;
    final d = cross(a, b);
    if (d <= .00001) return const Offset(1000, 1000);
    return Offset(cross(q, b), cross(a, q)) * (170 / d);
  }

  bool safe(Offset pixel) {
    final v = board(pixel), r = v.distance;
    if (r > 170 || !v.isFinite) return false;
    // Keep every double (including D25) and triple subject to confirmation.
    if (classify(v).multiplier != 1) return false;
    final margin = max(
      4.0,
      [
        const Offset(3, 0),
        const Offset(0, 3),
      ].map((e) => (board(pixel + e) - v).distance).reduce(max),
    );
    if ([
      6.35,
      15.9,
      99,
      107,
      162,
      170,
    ].any((edge) => (r - edge).abs() <= margin)) {
      return false;
    }
    final fromWire = ((v.direction + pi / 2) % (pi / 10) - pi / 20).abs();
    return r <= 15.9 || r * sin(fromWire) > margin;
  }
}

class Frame {
  final int w, h;
  final Uint8List rgba, gray;
  Frame(this.w, this.h) : rgba = Uint8List(w * h * 4), gray = Uint8List(w * h);
  void pixel(int i, int r, int g, int b) {
    final j = i * 4;
    rgba[j] = r.clamp(0, 255);
    rgba[j + 1] = g.clamp(0, 255);
    rgba[j + 2] = b.clamp(0, 255);
    rgba[j + 3] = 255;
    gray[i] = (rgba[j] * 77 + rgba[j + 1] * 150 + rgba[j + 2] * 29) >> 8;
  }

  // Find an approximate outer ellipse using saturated red/green ring pixels.
  // Require support around the circumference. Number orientation needs confirmation.
  List<Offset> locate() {
    final xs = <int>[], ys = <int>[];
    for (int i = 0; i < w * h; i++) {
      final r = rgba[i * 4], g = rgba[i * 4 + 1], b = rgba[i * 4 + 2];
      if ((r > g + 32 && r > b + 28) || (g > r + 18 && g > b + 10)) {
        xs.add(i % w);
        ys.add(i ~/ w);
      }
    }
    if (xs.length < 100) return [];
    final a = xs.toList()..sort(), b = ys.toList()..sort();
    final k = xs.length ~/ 100;
    final l = a[k],
        r = a[a.length - 1 - k],
        t = b[k],
        bottom = b[b.length - 1 - k];
    final c = Offset((r + l) / 2, (bottom + t) / 2),
        rx = (r - l) * .507,
        ry = (bottom - t) * .507;
    if (min(rx, ry) < 32) return [];
    final bins = <int>{};
    double real = 0, imag = 0;
    int samples = 0;
    for (int i = 0; i < xs.length; i++) {
      final q = Offset((xs[i] - c.dx) / rx, (ys[i] - c.dy) / ry);
      if ((q.distance - 1).abs() < .065) {
        bins.add((q.direction * 12 / pi).floor() % 24);
        // Alternating doubles repeat ten times. Choose the red double
        // nearest twelve o'clock; only the player can confirm it is 20.
        final j = (ys[i] * w + xs[i]) * 4;
        final sign = rgba[j] > rgba[j + 1] ? 1 : -1;
        final phase = (q.direction + pi / 2) * 10;
        real += sign * cos(phase);
        imag += sign * sin(phase);
        samples++;
      }
    }
    if (bins.length < 19 || sqrt(real * real + imag * imag) < samples * .2) {
      return [];
    }
    final angle = atan2(imag, real) / 10;
    return [
      for (int i = 0; i < 4; i++)
        c + Offset(rx * sin(angle + i * pi / 2), -ry * cos(angle + i * pi / 2)),
    ];
  }
}

/// [confidence] rates the weakest shape criterion from 0 to 1. A clear dart
/// reaches at least 0.5. It is a heuristic, not a measured probability.
typedef Candidate = ({Offset tip, bool clear, double confidence});

/// A moving endpoint, a pause in the stream or a changed score resets the delay.
class PendingThrow {
  int? start, last;
  Offset? origin;
  String? label;
  void cancel() {
    start = null;
    last = null;
    origin = null;
    label = null;
  }

  bool ready(int now, Offset tip, String score) {
    if (start == null ||
        now - last! > 400 ||
        (tip - origin!).distance > 2 ||
        label != score) {
      start = now;
      origin = tip;
      label = score;
    }
    last = now;
    return now - start! >= 1800;
  }
}

class Detector {
  final Frame reference;
  Detector(this.reference);
  Candidate? _last;
  int _stable = 0;
  int _area = 0;
  Candidate? observe(Frame f) {
    if (f.w != reference.w || f.h != reference.h) {
      throw ArgumentError('Bildformat');
    }
    final n = f.gray.length, w = f.w;
    int delta = 0;
    for (var i = 0; i < n; i += 11) {
      delta += f.gray[i] - reference.gray[i];
    }
    final shift = (delta * 11 / n).round();
    final mask = Uint8List(n);
    int count = 0;
    for (int i = 0; i < n; i++) {
      if ((f.gray[i] - reference.gray[i] - shift).abs() > 36) {
        mask[i] = 1;
        count++;
      }
    }
    Candidate? result;
    int area = 0;
    if (count >= 18 && count < n * .045 && shift.abs() < 35) {
      final points = <Offset>[];
      for (int i = 0; i < n; i++) {
        if (mask[i] == 0) continue;
        final stack = [i];
        mask[i] = 0;
        final component = <Offset>[];
        while (stack.isNotEmpty) {
          final j = stack.removeLast(), x = j % w, y = j ~/ w;
          component.add(Offset(x.toDouble(), y.toDouble()));
          for (int dy = -1; dy <= 1; dy++) {
            for (int dx = -1; dx <= 1; dx++) {
              final next = j + dy * w + dx;
              if (x + dx >= 0 &&
                  x + dx < w &&
                  next >= 0 &&
                  next < n &&
                  mask[next] == 1) {
                stack.add(next);
                mask[next] = 0;
              }
            }
          }
        }
        if (component.length > points.length) {
          points
            ..clear()
            ..addAll(component);
        }
      }
      area = points.length;
      if (area >= 18 && area >= count * .55) {
        result = _tip(points, area >= count * .9);
      }
    }
    if (result == null) {
      _stable = 0;
      _last = null;
      return null;
    }
    final same =
        _last != null &&
        (_last!.tip - result.tip).distance <= 2 &&
        (_area - area).abs() <= area * .12 &&
        _last!.clear == result.clear;
    _stable = same ? _stable + 1 : 1;
    _area = area;
    _last = result;
    return _stable >= 4 ? result : null;
  }

  Candidate? _tip(List<Offset> points, bool isolated) {
    final c = points.reduce((a, b) => a + b) / points.length.toDouble();
    double xx = 0, xy = 0, yy = 0;
    for (final p in points) {
      final q = p - c;
      xx += q.dx * q.dx;
      xy += q.dx * q.dy;
      yy += q.dy * q.dy;
    }
    final angle = atan2(2 * xy, xx - yy) / 2;
    final axis = Offset(cos(angle), sin(angle));
    double lo = 0, hi = 0, width = 0;
    for (final p in points) {
      final d = dot(p - c, axis);
      lo = min(lo, d);
      hi = max(hi, d);
      width = max(width, cross(p - c, axis).abs());
    }
    final length = hi - lo;
    if (length < 12 ||
        length < width * 3 ||
        length > min(reference.w, reference.h) * .7) {
      return null;
    }
    int first = 0, last = 0;
    for (final p in points) {
      final d = dot(p - c, axis);
      if (d < lo + length * .22) first++;
      if (d > hi - length * .22) last++;
    }
    final tip = c + axis * (first <= last ? lo : hi);
    final edge = points.any(
      (p) =>
          p.dx < 2 ||
          p.dy < 2 ||
          p.dx >= reference.w - 2 ||
          p.dy >= reference.h - 2,
    );
    final weakest = [
      length / 26,
      length / (width * 5),
      max(first, last) / (min(first, last) * 2.2),
    ].reduce(min);
    return (
      tip: tip,
      confidence: min(1.0, weakest / 2) * (isolated && !edge ? 1 : .5),
      clear:
          isolated &&
          !edge &&
          length >= 26 &&
          length > width * 5 &&
          max(first, last) > min(first, last) * 2.2,
    );
  }
}
