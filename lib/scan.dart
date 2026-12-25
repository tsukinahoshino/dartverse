import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

import 'vision.dart';
import 'x01.dart' show Hit;

/// A dart-like object. [axis] points from the flight end [tail] to the tip.
///
/// [slim] objects are long and narrow. [clear] ones also stand alone and have
/// a flight and a point that can be told apart. [confidence] rates the weakest
/// criterion from 0 to 1. A clear dart reaches at least 0.5. It is a
/// heuristic, not a measured probability.
typedef Candidate = ({
  Offset tip,
  Offset tail,
  Offset axis,
  bool slim,
  bool clear,
  double confidence,
  int area,
});

// Mask values. Light changes scale all colours alike, objects rarely do.
// Faint pixels belong to an object only if they touch a distinct one.
const _light = 1, _faint = 2, _object = 3;

/// Whether a colour change looks like shadow or additional light on the same
/// surface. Dark surfaces do not tell.
bool _lighting(int r, int g, int b, num r0, num g0, num b0) {
  final before = r0 + g0 + b0;
  if (before < 120) return false;
  // Reflections make bright fields even brighter, darts hardly ever do.
  if (r0 > 100 && g0 > 100 && b0 > 100 && r > r0 && g > g0 && b > b0) {
    return true;
  }
  final k = (r + g + b) / before;
  bool scaled(int now, num old) => (now - k * old).abs() < 7 + .09 * k * old;
  return k > .3 && k < 3 && scaled(r, r0) && scaled(g, g0) && scaled(b, b0);
}

/// Connected object pixels of [mask], largest first. Single missing pixels,
/// for example at a wire, do not separate them.
List<List<int>> _parts(Uint8List mask, int w) {
  final left = Uint8List(mask.length);
  for (int i = 0; i < mask.length; i++) {
    if (mask[i] >= _faint) left[i] = 1;
  }
  final parts = <List<int>>[];
  for (int i = 0; i < left.length; i++) {
    if (left[i] == 0 || mask[i] != _object) continue;
    left[i] = 0;
    final part = [i];
    int distinct = 0;
    for (int k = 0; k < part.length; k++) {
      final j = part[k], x = j % w;
      if (mask[j] == _object) distinct++;
      for (int dy = -2 * w; dy <= 2 * w; dy += w) {
        for (int dx = -2; dx <= 2; dx++) {
          final next = j + dy + dx;
          if (x + dx >= 0 &&
              x + dx < w &&
              next >= 0 &&
              next < left.length &&
              left[next] == 1) {
            left[next] = 0;
            part.add(next);
          }
        }
      }
    }
    // Sensor noise, not worth counting.
    if (part.length >= 6 && distinct * 4 >= part.length) parts.add(part);
  }
  return parts..sort((a, b) => b.length.compareTo(a.length));
}

typedef _Line = ({Offset c, Offset axis, double lo, double hi, double width});

/// Centre, principal axis and extent.
_Line _line(List<int> part, int w) {
  double cx = 0, cy = 0;
  for (final i in part) {
    cx += i % w;
    cy += i ~/ w;
  }
  final c = Offset(cx, cy) / part.length.toDouble();
  double xx = 0, xy = 0, yy = 0;
  for (final i in part) {
    final dx = i % w - c.dx, dy = i ~/ w - c.dy;
    xx += dx * dx;
    xy += dx * dy;
    yy += dy * dy;
  }
  final axis = Offset.fromDirection(atan2(2 * xy, xx - yy) / 2);
  double lo = 0, hi = 0, width = 0;
  for (final i in part) {
    final q = Offset(i % w - c.dx, i ~/ w - c.dy), d = dot(q, axis);
    lo = min(lo, d);
    hi = max(hi, d);
    width = max(width, cross(q, axis).abs());
  }
  return (c: c, axis: axis, lo: lo, hi: hi, width: width);
}

/// Point, barrel and flight often differ in contrast to the board. Joins parts
/// that continue the line of a longer one after a short gap.
List<List<int>> _join(List<List<int>> parts, int w) {
  final rest = [...parts], joined = <List<int>>[];
  while (rest.isNotEmpty) {
    var part = rest.removeAt(0);
    var line = _line(part, w);
    for (int k = 0; k < rest.length; k++) {
      if (line.hi - line.lo < line.width * 3) break;
      double lo = double.infinity, hi = -lo, off = 0;
      for (final i in rest[k]) {
        final q = Offset(i % w - line.c.dx, i ~/ w - line.c.dy);
        final d = dot(q, line.axis);
        lo = min(lo, d);
        hi = max(hi, d);
        off = max(off, cross(q, line.axis).abs());
      }
      if (off > max(line.width * 1.3, 4) ||
          lo > line.hi + 14 ||
          hi < line.lo - 14) {
        continue;
      }
      part = [...part, ...rest.removeAt(k)];
      line = _line(part, w);
      k = -1;
    }
    joined.add(part);
  }
  return joined..sort((a, b) => b.length.compareTo(a.length));
}

/// Reads the narrower end of a joined area as the tip.
Candidate? _shape(List<int> part, int w, int h, bool isolated) {
  final (:c, :axis, :lo, :hi, :width) = _line(part, w);
  final edge = part.any(
    (i) => i % w < 2 || i % w >= w - 2 || i < 2 * w || i >= (h - 2) * w,
  );
  final length = hi - lo;
  if (length < 12 || length < width * 3 || length > min(w, h) * .7) return null;
  int first = 0, last = 0;
  for (final i in part) {
    final d = dot(Offset(i % w - c.dx, i ~/ w - c.dy), axis);
    if (d < lo + length * .22) first++;
    if (d > hi - length * .22) last++;
  }
  // The ends may lie beside the axis, a bent outline shifts the tip.
  final forward = first > last;
  final end = forward ? hi : lo;
  double side = 0;
  int count = 0;
  for (final i in part) {
    final q = Offset(i % w - c.dx, i ~/ w - c.dy);
    if ((dot(q, axis) - end).abs() <= 1.5) {
      side += cross(axis, q);
      count++;
    }
  }
  final weakest = [
    length / 26,
    length / (width * 5),
    max(first, last) / (min(first, last) * 2.2),
  ].reduce(min);
  final slim = !edge && length >= 26 && length > width * 5;
  return (
    tip: c + axis * end + Offset(-axis.dy, axis.dx) * (side / max(1, count)),
    tail: c + axis * (forward ? lo : hi),
    axis: forward ? axis : -axis,
    slim: slim,
    clear: slim && isolated && max(first, last) > min(first, last) * 2.2,
    confidence: min(1.0, weakest / 2) * (isolated && !edge ? 1 : .5),
    area: part.length,
  );
}

/// Follows the narrow point through pixels that only look like a shadow.
/// A dart and its shadow meet exactly there.
Candidate _extend(Candidate c, Uint8List mask, int w, int h, double length) {
  // Faint pixels alone are noise, most of all along the wires.
  bool marked(Offset p) {
    final x = p.dx.round(), y = p.dy.round();
    if (x < 0 || y < 0 || x >= w || y >= h) return false;
    return mask[y * w + x] == _light || mask[y * w + x] == _object;
  }

  final side = Offset(-c.axis.dy, c.axis.dx) * 5;
  var tip = c.tip;
  int gap = 0;
  for (double d = 1; d <= length && gap < 3; d++) {
    final p = c.tip + c.axis * d;
    // A broad shadow is not the point of a dart.
    if (marked(p + side) && marked(p - side)) break;
    if (!marked(p)) {
      gap++;
    } else {
      gap = 0;
      tip = p;
    }
  }
  return _at(c, tip);
}

/// Darts among connected parts, largest first.
List<({Candidate dart, List<int> pixels})> _objects(
  List<List<int>> parts,
  Uint8List mask,
  int w,
  int h,
  int limit,
) {
  final total = parts.fold(0, (a, p) => a + p.length);
  return [
    for (final p in _join(parts, w).take(limit))
      if (p.length >= 18)
        if (_shape(p, w, h, p.length >= total * .9) case final c?)
          (dart: _extend(c, mask, w, h, 36), pixels: p),
  ];
}

/// One scan alone or a flickering outline never counts as sure.
Candidate _doubt(Candidate c, [double? confidence]) => (
  tip: c.tip,
  tail: c.tail,
  axis: c.axis,
  slim: c.slim,
  clear: false,
  confidence: min(.49, confidence ?? c.confidence * .5),
  area: c.area,
);

Candidate _at(Candidate c, Offset tip) => (
  tip: tip,
  tail: c.tail,
  axis: c.axis,
  slim: c.slim,
  clear: c.clear,
  confidence: c.confidence,
  area: c.area,
);

/// Same resting object in two pictures. The flight end is easy to see and must
/// stay in place. The thin point may be lost in single pictures.
bool _rests(Candidate a, Candidate b) =>
    (a.tail - b.tail).distance <= 4 &&
    dot(a.axis, b.axis) > .99 &&
    cross(b.axis, b.tip - a.tip).abs() <= 6;

/// Combines several pictures of a resting object. The point counts as far as
/// at least two pictures show it.
Candidate _settled(List<Candidate> trail) {
  final c = trail.last;
  final along = [for (final e in trail) dot(e.tip - c.tip, c.axis)]..sort();
  final reach = along[max(0, along.length - 2)];
  final across = [
    for (final e in trail)
      if ((dot(e.tip - c.tip, c.axis) - reach).abs() <= 3)
        cross(c.axis, e.tip - c.tip),
  ]..sort();
  return _at(
    c,
    c.tip +
        c.axis * reach +
        Offset(-c.axis.dy, c.axis.dx) * across[across.length ~/ 2],
  );
}

/// What the comparison with the reference picture shows.
enum Change { none, unsettled, light, object }

/// Scan B. Compares the picture before a throw with the current one and
/// follows a new object until it rests.
class Detector {
  final Frame reference;
  final int _tile, _cols, _rows;
  final Uint8List _rough;
  final Float32List _part;

  /// Expected light per pixel, gain in 1/1024. Integers keep the loops fast.
  final Int32List _gain, _lift;
  final Int32List _left;
  final Uint8List mask;
  Change change = Change.none;

  Detector(Frame before) : this._(before.copy());
  Detector._(this.reference)
    : _tile = max(16, min(reference.w, reference.h) ~/ 12),
      _cols = (reference.w / max(16, min(reference.w, reference.h) ~/ 12))
          .ceil(),
      _rows = (reference.h / max(16, min(reference.w, reference.h) ~/ 12))
          .ceil(),
      _rough = Uint8List(reference.gray.length),
      _gain = Int32List(reference.gray.length),
      _lift = Int32List(reference.gray.length),
      _part = Float32List(reference.w),
      _left = Int32List(reference.w),
      mask = Uint8List(reference.gray.length) {
    for (int x = 0; x < reference.w; x++) {
      final u = ((x + .5) / _tile - .5).clamp(0.0, _cols - 1.0);
      _left[x] = u.floor();
      _part[x] = u - u.floor();
    }
    // Tiny vibrations show at strong edges first.
    final w = reference.w, g = reference.gray;
    for (int i = w; i < g.length - w; i++) {
      _rough[i] =
          max((g[i + 1] - g[i - 1]).abs(), (g[i + w] - g[i - w]).abs()) ~/ 4;
    }
  }
  final _trail = <Candidate>[];
  int _calm = 0;

  /// Local light as gain and offset for every tile. Shadows scale the picture,
  /// reflections and haze also lift dark fields. Each tile offers its typical
  /// dark and bright pixels, a robust line through those of the surrounding
  /// tiles ignores slim objects.
  (Float64List, Float64List)? _tones(Frame f) {
    final tiles = _cols * _rows, w = f.w;
    final before = reference.gray, now = f.gray;
    // Reference and current value of the dark and the bright part.
    final from = Float64List(tiles * 2), to = Float64List(tiles * 2);
    final samples = Int32List(_tile * _tile), values = Int32List(_tile * _tile);
    for (int tile = 0; tile < tiles; tile++) {
      final tx = tile % _cols, ty = tile ~/ _cols;
      int n = 0;
      for (int y = ty * _tile; y < min(f.h, (ty + 1) * _tile); y += 3) {
        for (int x = tx * _tile; x < min(w, (tx + 1) * _tile); x += 3) {
          final i = y * w + x;
          samples[n++] = before[i] << 8 | now[i];
        }
      }
      Int32List.sublistView(samples, 0, n).sort();
      final low = samples[n ~/ 10] >> 8, high = samples[n * 9 ~/ 10] >> 8;
      // One typical value for even areas, two for a dark and a bright part.
      int split = n;
      if (high - low >= 40) {
        final middle = (low + high) ~/ 2;
        split = 0;
        while (samples[split] >> 8 <= middle) {
          split++;
        }
      }
      for (int part = 0; part < 2; part++) {
        final a = part == 0 ? 0 : split, b = part == 0 ? split : n;
        final k = tile * 2 + part;
        from[k] = -1;
        if (b - a < n * .15) continue;
        for (int i = a; i < b; i++) {
          values[i - a] = samples[i] & 255;
        }
        Int32List.sublistView(values, 0, b - a).sort();
        from[k] = (samples[(a + b) ~/ 2] >> 8).toDouble();
        to[k] = values[(b - a) ~/ 2].toDouble();
      }
    }
    final gain = Float64List(tiles), lift = Float64List(tiles);
    final near = Int32List(18);
    final slopes = Float64List(153), rest = Float64List(18);
    double middle(Float64List values, int n) {
      Float64List.sublistView(values, 0, n).sort();
      return values[n ~/ 2];
    }

    for (int tile = 0; tile < tiles; tile++) {
      final tx = tile % _cols, ty = tile ~/ _cols;
      int n = 0, pairs = 0;
      for (int y = max(0, ty - 1); y <= min(_rows - 1, ty + 1); y++) {
        for (int x = max(0, tx - 1); x <= min(_cols - 1, tx + 1); x++) {
          final k = (y * _cols + x) * 2;
          if (from[k] >= 0) near[n++] = k;
          if (from[k + 1] >= 0) near[n++] = k + 1;
        }
      }
      for (int i = 0; i < n; i++) {
        for (int j = 0; j < i; j++) {
          final d = from[near[i]] - from[near[j]];
          if (d.abs() < 40) continue;
          slopes[pairs++] = (to[near[i]] - to[near[j]]) / d;
        }
      }
      if (pairs < 4) {
        // Even areas do not tell gain and offset apart, both explain them.
        for (int i = 0; i < n; i++) {
          rest[i] = (to[near[i]] + 8) / (from[near[i]] + 8);
        }
        gain[tile] = middle(rest, n);
        lift[tile] = 8 * gain[tile] - 8;
      } else {
        final k = middle(slopes, pairs).clamp(.2, 3.0);
        for (int i = 0; i < n; i++) {
          rest[i] = to[near[i]] - k * from[near[i]];
        }
        gain[tile] = k;
        lift[tile] = middle(rest, n);
      }
    }
    // Too dark or too bright for a comparison.
    final all = _middle([
      for (int i = 0; i < tiles; i++) gain[i] + lift[i] / 100,
    ]);
    return all < .4 || all > 2.5 ? null : (gain, lift);
  }

  static double _middle(List<double> v) => (v..sort())[v.length ~/ 2];

  Candidate? observe(Frame f) {
    if (f.w != reference.w || f.h != reference.h) {
      throw ArgumentError('Bildformat');
    }
    final result = _compare(f);
    if (result == null ||
        _trail.isNotEmpty &&
            (!_rests(_trail.last, result) ||
                (_trail.last.area - result.area).abs() >
                    max(_trail.last.area, result.area) * .5)) {
      _trail.clear();
    }
    if (result == null) return null;
    _trail.add(result);
    if (_trail.length < 4) return null;
    if (_trail.length > 5) _trail.removeAt(0);
    final c = _settled(_trail);
    return _trail.every((e) => e.clear) ? c : _doubt(c, c.confidence);
  }

  Candidate? _compare(Frame f) {
    final w = f.w, h = f.h, n = f.gray.length;
    mask.fillRange(0, n, 0);
    final tones = _tones(f);
    if (tones == null) {
      _calm = 0;
      change = Change.light;
      return null;
    }
    _spread(tones.$1, _gain, 1024);
    _spread(tones.$2, _lift, 1);
    final gain = _gain, lift = _lift;
    final a = f.rgba, b = reference.rgba;
    final cast = [
      for (int c = 0; c < 3; c++)
        _middle([
          1.0,
          for (int i = c; i < n; i += 97)
            if (b[i * 4 + c] > 30)
              (a[i * 4 + c] - lift[i]) * 1024 / (b[i * 4 + c] * gain[i]),
        ]).clamp(.8, 1.25),
    ];
    // The threshold follows the noise of this picture.
    final noise = Int32List(256);
    int seen = 0;
    for (int i = 0; i < n; i += 7) {
      noise[_delta(f, i).abs()]++;
      seen++;
    }
    int k = 0, sum = noise[0];
    while (sum * 2 < seen) {
      sum += noise[++k];
    }
    final limit = (14 + 6 * k).clamp(20, 60);
    final [castR, castG, castB] = [for (final c in cast) (c * 1024).round()];
    final now = f.gray, old = reference.gray;
    int objects = 0, light = 0;
    for (int i = 0; i < n; i++) {
      final e = gain[i], o = lift[i], j = i * 4;
      int d = (now[i] - _byte((old[i] * e >> 10) + o)).abs();
      // Colours have more noise than the brightness.
      final red = _byte((b[j] * e * castR >> 20) + o),
          green = _byte((b[j + 1] * e * castG >> 20) + o),
          blue = _byte((b[j + 2] * e * castB >> 20) + o);
      final dr = (a[j] - red).abs() * 13 >> 4,
          dg = (a[j + 1] - green).abs() * 13 >> 4,
          db = (a[j + 2] - blue).abs() * 13 >> 4;
      if (dr > d) d = dr;
      if (dg > d) d = dg;
      if (db > d) d = db;
      final need = limit + (_rough[i] * e >> 10);
      if (d <= need * .55) continue;
      if (_lighting(a[j], a[j + 1], a[j + 2], b[j], b[j + 1], b[j + 2])) {
        if (d <= need) continue;
        mask[i] = _light;
        light++;
      } else if (d <= need) {
        mask[i] = _faint;
      } else {
        mask[i] = _object;
        objects++;
      }
    }
    // Hands, players and moved cameras change far more than a dart.
    if (objects >= n * .045) {
      _calm = 0;
      change = Change.unsettled;
      return null;
    }
    // Reflections have no outline, whatever their shape. A dart may stick in
    // the middle of one.
    final parts = <List<int>>[];
    for (final part in objects < 18 ? const <List<int>>[] : _parts(mask, w)) {
      final soft = part.length >= 18 && _sharpness(f, part) < .15;
      final inside = soft || part.length > n * .01
          ? _slim(f, part, limit)
          : const <int>[];
      if (inside.isNotEmpty) parts.add(inside);
      final own = inside.toSet();
      final rest = [
        for (final i in part)
          if (!own.contains(i)) i,
      ];
      if (!soft) {
        if (rest.isNotEmpty) parts.add(rest);
        continue;
      }
      for (final i in rest) {
        mask[i] = _light;
      }
      light += rest.length;
    }
    objects = parts.fold(0, (a, p) => a + p.length);
    // Two darts at once or a bundle of lines are no single throw. Something
    // broad next to a dart only makes it doubtful.
    final found = _objects(parts, mask, w, h, 6);
    final slim = found.fold(0, (a, o) => a + o.pixels.length);
    if (found.isNotEmpty) {
      final (:dart, :pixels) = found.first;
      if (pixels.length >= slim * .55 && pixels.length >= objects * .1) {
        _calm = 0;
        change = Change.object;
        return _sharpness(f, pixels) < .25 ? _doubt(dart) : dart;
      }
    }
    change = objects >= 18
        ? Change.unsettled
        : light >= 40
        ? Change.light
        : Change.none;
    _calm = objects < 18 ? _calm + 1 : 0;
    // Slow light changes and resting shadows become part of the reference.
    if (_calm > 3) _follow(f);
    return null;
  }

  /// Interpolates between the centres of the tiles.
  void _spread(Float64List tiles, Int32List out, int scale) {
    final w = reference.w, h = reference.h;
    final line = Float64List(_cols + 1);
    for (int y = 0; y < h; y++) {
      final v = ((y + .5) / _tile - .5).clamp(0.0, _rows - 1.0);
      final y0 = v.floor(), y1 = min(_rows - 1, y0 + 1), fy = v - y0;
      for (int c = 0; c < _cols; c++) {
        line[c] = tiles[y0 * _cols + c] * (1 - fy) + tiles[y1 * _cols + c] * fy;
      }
      line[_cols] = line[_cols - 1];
      for (int x = 0; x < w; x++) {
        final c = _left[x];
        final v = line[c] + (line[c + 1] - line[c]) * _part[x];
        out[y * w + x] = (v * scale).round();
      }
    }
  }

  /// Difference to the brightness that the reference lets expect.
  int _delta(Frame f, int i) =>
      f.gray[i] - _byte((reference.gray[i] * _gain[i] >> 10) + _lift[i]);

  static int _byte(int v) => v < 0
      ? 0
      : v > 255
      ? 255
      : v;

  /// Steepest change of the difference relative to its height. Reflections and
  /// shadows fade out, the outline of a dart does not.
  double _sharpness(Frame f, List<int> part) {
    final w = f.w;
    final height = <int>[], slope = <int>[];
    for (final i in part) {
      if (i < w || i >= mask.length - w) continue;
      height.add(_delta(f, i).abs());
      slope.add(
        max(
          (_delta(f, i + 1) - _delta(f, i - 1)).abs(),
          (_delta(f, i + w) - _delta(f, i - w)).abs(),
        ),
      );
    }
    if (height.isEmpty) return 0;
    height.sort();
    slope.sort();
    final k = height.length * 85 ~/ 100;
    return slope[k] / 2 / max(1, height[k]);
  }

  /// Pixels of a slim object that stands out from a soft change around it.
  List<int> _slim(Frame f, List<int> part, int limit) {
    final w = f.w, h = f.h;
    const reach = 9;
    int left = w, right = 0, top = h, bottom = 0;
    for (final i in part) {
      left = min(left, i % w);
      right = max(right, i % w);
      top = min(top, i ~/ w);
      bottom = max(bottom, i ~/ w);
    }
    left = max(0, left - reach);
    top = max(0, top - reach);
    right = min(w - 1, right + reach);
    bottom = min(h - 1, bottom + reach);
    // Sums over rectangles give the mean around every pixel.
    final cols = right - left + 2;
    final sums = Float64List(cols * (bottom - top + 2));
    for (int y = top; y <= bottom; y++) {
      double row = 0;
      for (int x = left; x <= right; x++) {
        row += _delta(f, y * w + x);
        final k = (y - top + 1) * cols + x - left + 1;
        sums[k] = sums[k - cols] + row;
      }
    }
    final own = Uint8List(mask.length);
    for (final i in part) {
      final x = i % w, y = i ~/ w;
      final x0 = max(left, x - reach) - left,
          x1 = min(right, x + reach) - left + 1,
          y0 = max(top, y - reach) - top,
          y1 = min(bottom, y + reach) - top + 1;
      final mean =
          (sums[y1 * cols + x1] -
              sums[y0 * cols + x1] -
              sums[y1 * cols + x0] +
              sums[y0 * cols + x0]) /
          ((x1 - x0) * (y1 - y0));
      if ((_delta(f, i) - mean).abs() >
          limit * .8 + (_rough[i] * _gain[i] >> 10)) {
        own[i] = _object;
      }
    }
    final found = _objects(_parts(own, w), own, w, h, 1).firstOrNull;
    return found != null && found.dart.slim ? found.pixels : const [];
  }

  /// Moves the reference towards the current picture where no object is.
  void _follow(Frame f) {
    final a = f.rgba, b = reference.rgba;
    int blend(int from, int to) {
      final d = to - from;
      return from + (d.abs() < 8 ? d.sign : d ~/ 8);
    }

    for (int i = 0; i < mask.length; i++) {
      if (mask[i] > _light) continue;
      reference.gray[i] = blend(reference.gray[i], f.gray[i]);
      for (int c = i * 4; c < i * 4 + 3; c++) {
        b[c] = blend(b[c], a[c]);
      }
    }
  }
}

/// Scan A. Looks at a single picture without any memory of earlier ones.
///
/// The calibration splits the board into fields of one colour each, including
/// the black border with the numbers. Pixels that differ from the usual colour
/// of their own field belong to a dart.
class BoardScan {
  static const _fields = 102, _outside = 255, _wire = 254;
  final Calibration grid;
  final int w, h;
  final Uint8List _field;
  BoardScan(this.grid, this.w, this.h) : _field = Uint8List(w * h) {
    final margin = max(1.2, 190 / grid.radius);
    for (int i = 0; i < _field.length; i++) {
      final p = grid.board(Offset((i % w).toDouble(), (i ~/ w).toDouble()));
      _field[i] = _fieldAt(p, margin);
    }
  }
  static int _fieldAt(Offset p, double margin) {
    final r = p.distance;
    if (r > 222) return _outside;
    for (final edge in const [6.35, 15.9, 99, 107, 162, 170]) {
      if ((r - edge).abs() < margin) return _wire;
    }
    if (r < 6.35) return 80;
    if (r < 15.9) return 81;
    final turn = (p.direction + pi / 2) * 10 / pi;
    final sector = turn.round();
    if (r * sin((.5 - (turn - sector).abs()) * pi / 10) < margin) return _wire;
    // Fields 80 and 81 are the bull.
    return switch (r) {
          < 99 => 0,
          < 107 => 20,
          < 162 => 40,
          < 170 => 60,
          _ => 82,
        } +
        sector % 20;
  }

  /// Foreign pixels. [known] pixels are left out.
  Uint8List foreign(Frame f, [Uint8List? known]) {
    final a = f.rgba, n = _field.length;
    final mask = Uint8List(n);
    final bins = Int32List(_fields * 3 * 64), size = Int32List(_fields);
    for (int i = 0; i < n; i++) {
      final k = _field[i];
      if (k >= _wire) continue;
      size[k]++;
      for (int c = 0; c < 3; c++) {
        bins[(k * 3 + c) * 64 + (a[i * 4 + c] >> 2)]++;
      }
    }
    int middle(Int32List bins, int start, int n) {
      int sum = bins[start], k = 0;
      while (sum * 2 < n) {
        sum += bins[start + ++k];
      }
      return k * 4 + 2;
    }

    final usual = [
      for (int k = 0; k < _fields * 3; k++) middle(bins, k * 64, size[k ~/ 3]),
    ];
    int off(int i, int k) => max(
      (a[i * 4] - usual[k * 3]).abs(),
      max(
        (a[i * 4 + 1] - usual[k * 3 + 1]).abs(),
        (a[i * 4 + 2] - usual[k * 3 + 2]).abs(),
      ),
    );
    final spread = Int32List(_fields * 64);
    for (int i = 0; i < n; i++) {
      final k = _field[i];
      if (k < _wire) spread[k * 64 + (off(i, k) >> 2)]++;
    }
    final limits = [
      for (int k = 0; k < _fields; k++)
        (14 + 5.0 * middle(spread, k * 64, size[k])).clamp(28.0, 75.0),
    ];
    for (int i = 0; i < n; i++) {
      final k = _field[i];
      if (k >= _wire || known != null && known[i] != 0) continue;
      final d = off(i, k);
      if (d <= limits[k] * .55) continue;
      final distinct = d > limits[k];
      mask[i] =
          _lighting(
            a[i * 4],
            a[i * 4 + 1],
            a[i * 4 + 2],
            usual[k * 3],
            usual[k * 3 + 1],
            usual[k * 3 + 2],
          )
          ? (distinct ? _light : 0)
          : (distinct ? _object : _faint);
    }
    // Close the gaps that the wires leave in a dart.
    final span = max(2, (2.6 * grid.radius / 170).ceil());
    final gaps = <int>[];
    for (int i = 0; i < n; i++) {
      if (_field[i] != _wire || known != null && known[i] != 0) continue;
      final x = i % w, y = i ~/ w;
      if (x < span || y < span || x >= w - span || y >= h - span) continue;
      for (final step in [1, w, w + 1, w - 1]) {
        bool a = false, b = false;
        for (int s = 1; s <= span; s++) {
          a |= mask[i + step * s] >= _faint;
          b |= mask[i - step * s] >= _faint;
        }
        if (a && b) {
          gaps.add(i);
          break;
        }
      }
    }
    for (final i in gaps) {
      mask[i] = _object;
    }
    return mask;
  }

  List<Candidate> find(Uint8List mask) => [
    for (final o in _objects(_parts(mask, w), mask, w, h, 4)) o.dart,
  ];
  bool covers(int i) => _field[i] < _wire;
}

enum Phase {
  /// Waiting for a dart.
  ready,

  /// Something moves in front of the board or has no clear shape.
  unsettled,

  /// Only the light changed.
  light,

  /// The board is covered.
  hidden,

  /// Camera or board moved, the calibration is no longer valid.
  moved,

  /// An already booked dart moved a little.
  known,

  /// A booked dart is missing.
  gone,

  /// Both scans agree.
  agreed,

  /// Only one scan sees a dart or they disagree.
  doubtful,
}

/// Result for one picture. [a] and [b] are the tips of the single scans.
typedef Sighting = ({Phase phase, Candidate? dart, Offset? a, Offset? b});

/// Whether a dart may be booked without asking. Doubles, triples, misses and
/// everything close to a wire always need the player.
bool certain(Sighting s, Calibration grid) =>
    s.phase == Phase.agreed &&
    s.dart!.confidence >= .5 &&
    grid.safe(s.dart!.tip);

/// Runs both scans, compares them and remembers booked darts.
class Scanner {
  final Calibration grid;
  final Watch watch;
  final BoardScan model;
  Detector _change;
  final Uint8List _known;
  final Uint8List _own; // Pixels of booked darts, without a border.
  final _booked = <({Candidate dart, List<int> pixels})>[];
  final _tips = <Offset>[];
  final _seen = <List<Candidate>>[]; // Scan A of the last pictures.
  int _again = 0;
  bool _moved = false;

  Scanner(Frame f, this.grid)
    : watch = Watch(f, grid),
      model = BoardScan(grid, f.w, f.h),
      _change = Detector(f),
      _known = Uint8List(f.w * f.h),
      _own = Uint8List(f.w * f.h) {
    // Darts, labels and worn spots that are already there are not throws.
    _remember(model.foreign(f));
  }

  /// Marks connected objects with a border of one pixel.
  void _remember(Uint8List mask) {
    final w = model.w;
    for (final part in _parts(mask, w)) {
      for (final i in part) {
        if (i <= w || i >= mask.length - w - 1) continue;
        for (int y = -w; y <= w; y += w) {
          _known.fillRange(i + y - 1, i + y + 2, 1);
        }
      }
    }
  }

  /// Takes the picture with a booked dart as the new reference.
  void accept(Frame f, Offset tip) {
    _change.observe(f);
    final (w, h) = (model.w, model.h);
    final mask = _change.mask;
    final part = _objects(_parts(mask, w), mask, w, h, 1).firstOrNull;
    if (part != null) {
      _booked.add((dart: _at(part.dart, tip), pixels: part.pixels));
      for (final i in part.pixels) {
        _own[i] = 1;
      }
    }
    _tips.add(tip);
    _remember(_change.mask);
    _remember(model.foreign(f, _known));
    _renew(f);
  }

  /// Takes the current picture as the new reference without a new dart.
  void discard(Frame f) {
    final now = model.foreign(f);
    _booked.removeWhere((e) {
      if (_sticks(e.pixels, now)) return false;
      _tips.remove(e.dart.tip);
      return true;
    });
    _own.fillRange(0, _own.length, 0);
    for (final e in _booked) {
      for (final i in e.pixels) {
        _own[i] = 1;
      }
    }
    _known.fillRange(0, _known.length, 0);
    _remember(now);
    _renew(f);
  }

  /// Whether a booked dart is still visible at its place.
  bool _sticks(List<int> pixels, Uint8List now) {
    int inside = 0, seen = 0;
    for (final i in pixels) {
      if (!model.covers(i)) continue;
      inside++;
      if (now[i] >= _faint) seen++;
    }
    return inside < 20 || seen > inside * .35;
  }

  void _renew(Frame f) {
    _change = Detector(f);
    _seen.clear();
    _again = 0;
  }

  /// The object of scan A that ends where [c] ends in most of the last
  /// pictures. Without a visible flight it cannot tell its own direction.
  Candidate? _steady(Candidate c, int frames, {double reach = 8}) {
    if (_seen.length < frames) return null;
    final trail = <Candidate>[];
    for (final objects in _seen.skip(_seen.length - frames)) {
      for (final e in objects) {
        final o = dot(e.axis, c.axis) < 0 ? _turned(e) : e;
        final d = o.tip - c.tip;
        if (cross(c.axis, d).abs() <= 3 &&
            dot(c.axis, d).abs() <= reach &&
            dot(o.axis, c.axis) > .98) {
          trail.add(o);
          break;
        }
      }
    }
    if (trail.length < frames - 1) return null;
    final result = _settled(trail);
    return trail.every((e) => e.clear)
        ? result
        : _doubt(result, result.confidence);
  }

  static Candidate _turned(Candidate c) => (
    tip: c.tail,
    tail: c.tip,
    axis: -c.axis,
    slim: c.slim,
    clear: false,
    confidence: c.confidence,
    area: c.area,
  );

  Sighting _report(Phase phase, {Candidate? dart, Offset? a, Offset? b}) =>
      // A proposal this weak would only mislead.
      dart != null && dart.confidence < .15
      ? (phase: Phase.unsettled, dart: null, a: a, b: b)
      : (phase: phase, dart: dart, a: a, b: b);

  Sighting observe(Frame f) {
    if (_moved) return _report(Phase.moved);
    switch (watch.check(f)) {
      case Drift.moved:
        _moved = true;
        return _report(Phase.moved);
      case Drift.hidden:
        _seen.clear();
        return _report(Phase.hidden);
      case Drift.steady:
    }
    final b = _change.observe(f);
    final seen = model.find(model.foreign(f, _known));
    _seen.add(seen);
    if (_seen.length > 9) _seen.removeAt(0);
    final mm = max(1.0, grid.radius / 170);
    final (changed, old) = _booked.isEmpty ? (0, .0) : _overlap();

    if (old > .3 && changed >= 18) {
      final size = _booked.fold(0, (a, e) => max(a, e.pixels.length));
      if (changed > size * .25) {
        final now = model.foreign(f);
        if (_booked.any((e) => !_sticks(e.pixels, now))) {
          return _report(Phase.gone, b: b?.tip);
        }
      } else if (b == null) {
        // Thin outlines around a booked dart that was pushed aside.
        if (++_again >= 8) discard(f);
        return _report(Phase.known);
      }
    }
    if (b == null) {
      _again = 0;
      // A dart that only scan A sees must rest longer.
      if (_change.change != Change.unsettled && seen.length == 1) {
        final a = _steady(seen.single, 9);
        if (a != null && a.clear) {
          return _report(Phase.doubtful, dart: _doubt(a), a: a.tip);
        }
      }
      return _report(switch (_change.change) {
        Change.none => Phase.ready,
        Change.light => Phase.light,
        _ => Phase.unsettled,
      });
    }
    // A pushed dart leaves its old place, so half of the change lies there. A
    // new one right beside it hardly touches the old place.
    if (old > .3 && _booked.any((e) => _within(b, e.dart, 6 * mm))) {
      if (++_again >= 3) discard(f);
      return _report(Phase.known, b: b.tip);
    }
    _again = 0;
    final a = _steady(b, 4, reach: 48);
    if (a == null) {
      // Two separate opinions. The better one is offered.
      final other = seen.length == 1 ? _steady(seen.single, 4) : null;
      return _report(
        Phase.doubtful,
        dart: _doubt(
          other != null && other.confidence > b.confidence ? other : b,
        ),
        a: seen.length == 1 ? seen.single.tip : null,
        b: b.tip,
      );
    }
    final support = (a.confidence + b.confidence) * .35;
    if ((a.tip - b.tip).distance > 4 * mm) {
      // Same line, different length. A large gap means a lost point.
      final apart = dot(a.tip - b.tip, b.axis);
      final longer = apart > 0 ? a : b;
      final better = a.confidence > b.confidence ? a : b;
      return _report(
        Phase.doubtful,
        dart: _doubt(apart.abs() > 12 ? longer : better, support),
        a: a.tip,
        b: b.tip,
      );
    }
    final tip = (a.tip + b.tip) / 2;
    final fieldA = classify(grid.board(a.tip)),
        fieldB = classify(grid.board(b.tip)),
        field = classify(grid.board(tip));
    bool same(Hit x) =>
        x.segment == field.segment && x.multiplier == field.multiplier;
    // One scan has to see the whole dart, the other one the same point.
    final clear =
        (a.clear || b.clear) &&
        a.slim &&
        b.slim &&
        same(fieldA) &&
        same(fieldB) &&
        !_hiddenTip(tip) &&
        _tips.every((e) => (e - tip).distance > 8 * mm);
    final closeness = 1 - (a.tip - b.tip).distance / (4 * mm) * .3;
    // Two pixels further it would count differently.
    final border = const [
      Offset(2, 0),
      Offset(-2, 0),
      Offset(0, 2),
      Offset(0, -2),
    ].any((d) => !same(classify(grid.board(tip + d))));
    final quality = !clear
        ? min(.49, support)
        : a.clear && b.clear
        ? min(a.confidence, b.confidence)
        : (a.confidence + b.confidence) * .4;
    return _report(
      clear ? Phase.agreed : Phase.doubtful,
      dart: (
        tip: tip,
        tail: b.tail,
        axis: b.axis,
        slim: b.slim,
        clear: clear,
        // Two estimates that agree are still estimates.
        confidence: min(.95, quality * closeness * (border ? .7 : 1)),
        area: b.area,
      ),
      a: a.tip,
      b: b.tip,
    );
  }

  /// Whether [part] covers the same line as [dart] and nothing beyond it.
  static bool _within(Candidate part, Candidate dart, double slack) {
    final length = (dart.tip - dart.tail).distance;
    return dot(part.axis, dart.axis) > .985 &&
        [part.tip, part.tail].every((p) {
          final along = dot(p - dart.tail, dart.axis);
          return along > -slack &&
              along < length + slack &&
              cross(p - dart.tail, dart.axis).abs() < slack;
        });
  }

  /// The tip ends at another dart and may continue behind it.
  bool _hiddenTip(Offset tip) {
    final w = model.w, h = model.h;
    for (int y = -3; y <= 3; y++) {
      for (int x = -3; x <= 3; x++) {
        final px = tip.dx.round() + x, py = tip.dy.round() + y;
        if (px >= 0 &&
            py >= 0 &&
            px < w &&
            py < h &&
            _known[py * w + px] != 0) {
          return true;
        }
      }
    }
    return false;
  }

  /// Number of changed pixels and the share of them on booked darts.
  (int, double) _overlap() {
    int all = 0, old = 0;
    for (int i = 0; i < _own.length; i++) {
      if (_change.mask[i] != _object) continue;
      all++;
      old += _own[i];
    }
    return (all, all == 0 ? 0 : old / all);
  }
}
