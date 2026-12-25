import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

import 'arena.dart';
import 'x01.dart';

/// Solves an overdetermined linear system. Each row ends with its target.
List<double>? _least(List<List<double>> rows) {
  final n = rows.first.length - 1;
  final m = [
    for (int i = 0; i < n; i++)
      [
        for (int j = 0; j <= n; j++)
          rows.fold(0.0, (sum, r) => sum + r[i] * r[j]),
      ],
  ];
  for (int c = 0; c < n; c++) {
    int pivot = c;
    for (int r = c + 1; r < n; r++) {
      if (m[r][c].abs() > m[pivot][c].abs()) pivot = r;
    }
    if (m[pivot][c].abs() < 1e-12) return null;
    final row = m[pivot];
    m[pivot] = m[c];
    m[c] = row;
    for (int r = 0; r < n; r++) {
      if (r == c) continue;
      final k = m[r][c] / row[c];
      for (int j = c; j <= n; j++) {
        m[r][j] -= k * row[j];
      }
    }
  }
  return [for (int i = 0; i < n; i++) m[i][n] / m[i][i]];
}

double _median(List<double> values) => (values..sort())[values.length ~/ 2];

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

/// Projective mapping (homography) between board millimetres and image pixels.
///
/// Built from the outer double centres in order 20, 6, 3, 11. The intersection
/// of opposite diameters is the projected bull. [Calibration.fit] derives the
/// same mapping from any number of measured points.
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

  /// Least squares over all pairs. Null if the points do not define a mapping.
  static Calibration? fit(List<({Offset mm, Offset px})> pairs) {
    if (pairs.length < 4) return null;
    final n = pairs.length.toDouble();
    final mean = pairs.fold(Offset.zero, (a, e) => a + e.px) / n;
    final size = pairs.fold(0.0, (a, e) => a + (e.px - mean).distance) / n;
    if (size < 1) return null;
    final h = _least([
      for (final e in pairs) ...[
        () {
          final p = e.mm / 170, q = (e.px - mean) / size;
          return [
            p.dx,
            p.dy,
            1.0,
            .0,
            .0,
            .0,
            -p.dx * q.dx,
            -p.dy * q.dx,
            q.dx,
          ];
        }(),
        () {
          final p = e.mm / 170, q = (e.px - mean) / size;
          return [
            .0,
            .0,
            .0,
            p.dx,
            p.dy,
            1.0,
            -p.dx * q.dy,
            -p.dy * q.dy,
            q.dy,
          ];
        }(),
      ],
    ]);
    if (h == null) return null;
    Offset map(Offset p) =>
        mean +
        Offset(
              h[0] * p.dx + h[1] * p.dy + h[2],
              h[3] * p.dx + h[4] * p.dy + h[5],
            ) *
            (size / (1 + h[6] * p.dx + h[7] * p.dy));
    try {
      return Calibration([
        for (final p in const [
          Offset(0, -1),
          Offset(1, 0),
          Offset(0, 1),
          Offset(-1, 0),
        ])
          map(p),
      ]);
    } on FormatException {
      return null;
    }
  }

  /// Outer double centres of 20, 6, 3 and 11, turned by whole sectors.
  List<Offset> anchors([int sectors = 0]) => [
    for (int i = 0; i < 4; i++)
      image(Offset.fromDirection((i * 5 + sectors - 5) * pi / 10, 170)),
  ];

  /// Radius of the double ring in pixels, averaged over both axes.
  double get radius => sqrt(cross(u, v).abs());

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
  Frame copy() => Frame(w, h)
    ..rgba.setAll(0, rgba)
    ..gray.setAll(0, gray);
  void pixel(int i, int r, int g, int b) {
    final j = i * 4;
    rgba[j] = r.clamp(0, 255);
    rgba[j + 1] = g.clamp(0, 255);
    rgba[j + 2] = b.clamp(0, 255);
    rgba[j + 3] = 255;
    gray[i] = (rgba[j] * 77 + rgba[j + 1] * 150 + rgba[j + 2] * 29) >> 8;
  }

  /// Red is positive, green negative, relative to the brightness.
  double chroma(Offset p) {
    final x = p.dx.floor(), y = p.dy.floor();
    if (x < 0 || y < 0 || x + 1 >= w || y + 1 >= h) return double.nan;
    final fx = p.dx - x, fy = p.dy - y;
    double at(int i) {
      final r = rgba[i * 4], g = rgba[i * 4 + 1], b = rgba[i * 4 + 2];
      return (r - g) / (max(r, max(g, b)) + 12);
    }

    final i = y * w + x;
    return (at(i) * (1 - fx) + at(i + 1) * fx) * (1 - fy) +
        (at(i + w) * (1 - fx) + at(i + w + 1) * fx) * fy;
  }

  /// Estimates the double ring as an ellipse from saturated red and green
  /// pixels and turns it so that a red double points up. Returns the outer
  /// double centres of 20, 6, 3 and 11, or nothing without support around the
  /// circumference. Only the player can confirm that the red double is 20.
  List<Offset> locate() {
    final red = <int>[], green = <int>[];
    for (int i = 0; i < w * h; i++) {
      final r = rgba[i * 4], g = rgba[i * 4 + 1], b = rgba[i * 4 + 2];
      if (r - max(g, b) > 12 + r * .22) {
        red.add(i);
      } else if (g - r > 8 + g * .22 && g - b > 5 + g * .06) {
        green.add(i);
      }
    }
    // Wood and bricks look red, some walls are green. One colour is enough to
    // see the ring.
    for (final rim in [
      [...red, ...green],
      green,
      red,
    ]) {
      final found = _ring(rim, red, green);
      if (found.isNotEmpty) return found;
    }
    return [];
  }

  Offset _pixel(int i) => Offset((i % w).toDouble(), (i ~/ w).toDouble());

  /// Fits the ring to the outermost pixels of [source].
  List<Offset> _ring(List<int> source, List<int> red, List<int> green) {
    if (source.length < 60) return [];
    final middle = Offset(
      _median([for (final i in source) (i % w).toDouble()]),
      _median([for (final i in source) (i ~/ w).toDouble()]),
    );
    // Outermost colour per direction. Single stray pixels are cut off.
    const rays = 72;
    final reach = List.generate(rays, (_) => <double>[]);
    for (final i in source) {
      final q = _pixel(i) - middle;
      reach[(q.direction * rays / 2 / pi).floor() % rays].add(q.distance);
    }
    final ends = [
      for (final (i, r) in reach.indexed)
        if (r.length >= 3)
          Offset.fromDirection(
            (i + .5) * 2 * pi / rays,
            (r..sort())[(r.length - 1) * 97 ~/ 100],
          ),
    ];
    if (ends.length < rays * .35) return [];
    // Between the sectors of one colour only the bull is visible.
    final usual = ([for (final p in ends) p.distance]
      ..sort())[ends.length * 3 ~/ 4];
    var rim = [
      for (final p in ends)
        if (p.distance > usual * .5) p,
    ];
    final unit = min(w, h) / 2;
    Offset c = Offset.zero;
    double sxx = 0, sxy = 0, syy = 0;
    Offset flat(Offset p) =>
        Offset(sxx * p.dx + sxy * p.dy, sxy * p.dx + syy * p.dy);
    for (int round = 0; round < 6; round++) {
      if (rim.length < rays * .35) return [];
      final e = _least([
        for (final p in rim)
          () {
            final q = p / unit;
            return [q.dx * q.dx, q.dx * q.dy, q.dy * q.dy, q.dx, q.dy, 1.0];
          }(),
      ]);
      if (e == null) return [];
      final [a, b, d, k, l] = e;
      final det = 4 * a * d - b * b;
      if (det <= 0) return [];
      c = Offset(b * l - 2 * d * k, b * k - 2 * a * l) / det;
      final scale = 1 - (k * c.dx + l * c.dy) / 2;
      if (scale == 0 || a / scale <= 0) return [];
      // Symmetric square root maps the ellipse to the unit circle.
      final xx = a / scale, xy = b / 2 / scale, yy = d / scale;
      final root = sqrt(xx * yy - xy * xy), trace = sqrt(xx + yy + 2 * root);
      sxx = (xx + root) / trace / unit;
      sxy = xy / trace / unit;
      syy = (yy + root) / trace / unit;
      c = c * unit;
      final errors = [for (final p in rim) (flat(p - c).distance - 1).abs()];
      final limit = max(.025, _median([...errors]) * 3);
      final kept = [
        for (final (i, p) in rim.indexed)
          if (errors[i] <= limit) p,
      ];
      if (kept.length == rim.length) break;
      rim = kept;
    }
    final area = sxx * syy - sxy * sxy;
    if (area <= 0 || 1 / sqrt(area) < 32) return [];
    Offset spot(int i) => flat(_pixel(i) - middle - c);
    // Under perspective the bull is not the centre of the ellipse.
    var bull = Offset.zero;
    for (final range in [.35, .2, .13]) {
      final near = [
        for (final color in [red, green])
          for (final i in color)
            if (spot(i) case final q when (q - bull).distance < range) q,
      ];
      if (near.length < 15) {
        bull = Offset.zero;
        break;
      }
      bull = Offset(
        _median([for (final q in near) q.dx]),
        _median([for (final q in near) q.dy]),
      );
    }
    // Alternating doubles repeat ten times. Choose the red one nearest to
    // twelve o'clock.
    final bins = <int>{};
    double real = 0, imag = 0;
    int samples = 0;
    for (final (sign, color) in [(1, red), (-1, green)]) {
      for (final i in color) {
        final q = _shift(-bull, spot(i));
        if ((q.distance - .98).abs() > .035) continue;
        bins.add((q.direction * 12 / pi).floor() % 24);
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
        () {
          final d = _shift(
            bull,
            Offset.fromDirection(angle + (i - 1) * pi / 2),
          );
          return middle +
              c +
              Offset(syy * d.dx - sxy * d.dy, sxx * d.dy - sxy * d.dx) / area;
        }(),
    ];
  }

  /// Projective mapping of the unit circle onto itself that moves its centre
  /// to [to]. Straight lines stay straight.
  static Offset _shift(Offset to, Offset p) {
    final n = to.distanceSquared;
    if (n == 0 || n >= 1) return p;
    final along = to * (dot(p, to) / n);
    return (to + along + (p - along) * sqrt(1 - n)) / (1 + dot(p, to));
  }
}

/// A corner of the board pattern seen in the image. [id] counts the sector
/// boundaries clockwise from the one between 20 and 1.
typedef Corner = ({int id, Offset point, bool manual});

const cornerCount = 20;

/// Even corners lie on the outer double edge, odd ones on the outer triple
/// edge, so that both rings support the mapping.
Offset cornerAt(int id) =>
    Offset.fromDirection((id + .5) * pi / 10 - pi / 2, id.isEven ? 170 : 107);

/// Measures one corner near its expected place. The coloured band is searched
/// along the radius on both sides of the wire, then the change between red and
/// green along the band. Null if the image does not show both clearly.
Offset? _measure(
  Frame f,
  Calibration grid,
  int id,
  double outer,
  double range,
) {
  final angle = (id + .5) * pi / 10 - pi / 2;
  final sign = id.isEven ? 1 : -1; // Colour of the sector before the wire.
  final step = max(.25, 85 / grid.radius);
  double sample(double turn, double r) =>
      f.chroma(grid.image(Offset.fromDirection(angle + turn, r)));

  double? edge(double turn, int sign) {
    final from = outer - 8 - 7 - range;
    final values = [
      for (double r = from; r <= outer + 7 + range; r += step)
        sign * sample(turn, r),
    ];
    if (values.any((v) => v.isNaN)) return null;
    double mean(double a, double b) {
      final i = max(0, ((a - from) / step).round());
      final j = min(values.length, ((b - from) / step).round() + 1);
      double sum = 0;
      for (int k = i; k < j; k++) {
        sum += values[k];
      }
      return sum / (j - i);
    }

    double best = 0, at = double.nan;
    for (double r = outer - range; r <= outer + range; r += step) {
      final score =
          mean(r - 7, r - 1) -
          (mean(r - 13, r - 9.5) + mean(r + 1.5, r + 5)) / 2;
      if (score > best) {
        best = score;
        at = r;
      }
    }
    if (best < .18 || (at - outer).abs() > range - step) return null;
    final half = (mean(at - 6, at - 2) + mean(at + 2, at + 5)) / 2;
    for (double r = at - 3; r <= at + 3; r += step) {
      final i = ((r - from) / step).round();
      if (i < 1 || i >= values.length) continue;
      if (values[i - 1] >= half && values[i] < half) {
        final t = (values[i - 1] - half) / (values[i - 1] - values[i]);
        return from + (i - 1 + t) * step;
      }
    }
    return null;
  }

  const side = .07;
  final before = edge(-side, sign), after = edge(side, -sign);
  if (before == null || after == null || (before - after).abs() > 3) {
    return null;
  }
  final r = (before + after) / 2;
  final arc = step / outer, count = (.15 / arc).ceil();
  final values = [
    for (int i = -count; i <= count; i++)
      [
            for (final d in [2.5, 4.0, 5.5]) sample(i * arc, r - d),
          ].reduce((a, b) => a + b) *
          sign /
          3,
  ];
  if (values.any((v) => v.isNaN)) return null;
  final window = max(2, (.05 / arc).round());
  double best = 0;
  int at = -1;
  for (int i = window; i < values.length - window; i++) {
    double score = 0;
    for (int k = 1; k <= window; k++) {
      score += values[i - k] - values[i + k];
    }
    if (score > best) {
      best = score;
      at = i;
    }
  }
  if (at < 0 || best / window < .3) return null;
  double left = 0, right = 0;
  for (int k = 1; k <= window; k++) {
    left += values[at - k] / window;
    right += values[at + k] / window;
  }
  final half = (left + right) / 2;
  for (int i = at - window + 1; i <= at + window; i++) {
    if (values[i - 1] >= half && values[i] < half) {
      final t = (values[i - 1] - half) / (values[i - 1] - values[i]);
      return grid.image(
        Offset.fromDirection(angle + (i - 1 + t - count) * arc, r),
      );
    }
  }
  return null;
}

/// Corners that are really visible in [f]. Missing ones are left out, never
/// replaced by the expected position.
List<Corner> measure(Frame f, Calibration grid, {double range = 4}) => [
  for (int id = 0; id < cornerCount; id++)
    if (_measure(f, grid, id, cornerAt(id).distance, range) case final p?)
      (id: id, point: p, manual: false),
];

/// Mapping from measured corners with outliers set aside.
class Fit {
  /// Fewer corners do not count as a multi-point calibration.
  static const minimum = 12;
  final Calibration grid;
  final List<Corner> points;
  final Set<int> outliers;

  /// Root mean square distance of the used corners in millimetres.
  final double error;
  Fit._(this.grid, this.points, this.outliers, this.error);
  int get used => points.length - outliers.length;

  /// Null without enough consistent corners in all four quarters.
  static Fit? solve(List<Corner> points) {
    if (points.length < minimum) return null;
    final result = _robust([
      for (final p in points) (mm: cornerAt(p.id), px: p.point),
    ]);
    if (result == null) return null;
    final (grid, bad) = result;
    final good = [
      for (final (i, p) in points.indexed)
        if (!bad.contains(i)) p,
    ];
    if (good.length < minimum || {for (final p in good) p.id ~/ 5}.length < 4) {
      return null;
    }
    return Fit._(
      grid,
      List.unmodifiable(points),
      {for (final i in bad) points[i].id},
      sqrt(
        good.fold(
              0.0,
              (a, p) =>
                  a + (grid.board(p.point) - cornerAt(p.id)).distanceSquared,
            ) /
            good.length,
      ),
    );
  }

  /// Measures the corners around a rough mapping from four outer double
  /// centres. The double ring alone corrects larger errors first.
  static Fit? refine(Frame f, List<Offset> anchors) {
    Calibration grid;
    try {
      grid = Calibration(anchors);
    } on FormatException {
      return null;
    }
    for (final range in [14.0, 7.0]) {
      final result = _robust([
        for (int id = 0; id < cornerCount; id++)
          if (_measure(f, grid, id, 170, range) case final p?)
            (
              mm: Offset.fromDirection((id + .5) * pi / 10 - pi / 2, 170),
              px: p,
            ),
      ]);
      if (result == null) return null;
      grid = result.$1;
    }
    Fit? fit;
    for (int i = 0; i < 2; i++) {
      fit = solve(measure(f, grid));
      if (fit == null) return null;
      grid = fit.grid;
    }
    return fit;
  }

  Fit? move(int id, Offset point) => solve([
    for (final p in points)
      if (p.id != id) p,
    (id: id, point: point, manual: true),
  ]);
  Fit? drop(int id) => solve([
    for (final p in points)
      if (p.id != id) p,
  ]);

  /// Same corners, but 20 is two sectors further clockwise.
  Fit? turn() => solve([
    for (final p in points)
      (id: (p.id - 2) % cornerCount, point: p.point, manual: p.manual),
  ]);
}

/// Random samples with a fixed seed, so that equal images give equal results.
(Calibration, Set<int>)? _robust(List<({Offset mm, Offset px})> pairs) {
  if (pairs.length < 8) return null;
  final rng = Random(20);
  Set<int> misfits(Calibration grid) {
    final limit = max(1.5, grid.radius * .012);
    return {
      for (final (i, e) in pairs.indexed)
        if ((grid.image(e.mm) - e.px).distance > limit) i,
    };
  }

  Set<int>? best;
  for (int i = 0; i < 150; i++) {
    final pick = <int>{};
    while (pick.length < 4) {
      pick.add(rng.nextInt(pairs.length));
    }
    final grid = Calibration.fit([for (final k in pick) pairs[k]]);
    if (grid == null) continue;
    final bad = misfits(grid);
    if (best == null || bad.length < best.length) best = bad;
  }
  if (best == null) return null;
  Calibration? grid;
  for (int i = 0; i < 3; i++) {
    if (pairs.length - best!.length < 8) return null;
    grid = Calibration.fit([
      for (final (i, e) in pairs.indexed)
        if (!best.contains(i)) e,
    ]);
    if (grid == null) return null;
    best = misfits(grid);
  }
  return (grid!, best!);
}

enum Drift { steady, hidden, moved }

/// Notices when camera or board move after the reference picture [f].
class Watch {
  final Calibration grid;
  final Map<int, Offset> _home;
  int _off = 0, _gone = 0;
  Watch(Frame f, this.grid)
    : _home = {for (final p in measure(f, grid, range: 6)) p.id: p.point};

  /// Without enough visible corners a movement cannot be noticed.
  bool get able => _home.length >= Fit.minimum;

  /// The mapping did not match the board even in the reference picture.
  bool get off =>
      able &&
      _median([
            for (final MapEntry(key: id, value: p) in _home.entries)
              (p - grid.image(cornerAt(id))).distance,
          ]) >
          _limit;
  double get _limit => max(1.5, grid.radius * .009);

  Drift check(Frame f) {
    if (!able) return Drift.steady;
    final shifts = [
      for (final p in measure(f, grid, range: 6))
        if (_home[p.id] case final h?) (p.point - h).distance,
    ];
    // Players and hands hide corners. Darts hide a few of them at most.
    if (shifts.length < _home.length / 2) {
      _off = 0;
      if (++_gone % 5 != 0) return Drift.hidden;
      // A larger jump leaves the search range. Look for the board again.
      final found = f.locate();
      if (found.isEmpty) return Drift.hidden;
      try {
        final jump = (Calibration(found).center - grid.center).distance;
        return jump > grid.radius * .04 ? Drift.moved : Drift.hidden;
      } on FormatException {
        return Drift.hidden;
      }
    }
    _gone = 0;
    _off = _median(shifts) > _limit ? _off + 1 : 0;
    return _off >= 5 ? Drift.moved : Drift.steady;
  }
}

/// A moving endpoint, a pause in the stream or a changed score resets the delay.
/// Slow phones may need more than half a second for a picture.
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
        now - last! > 900 ||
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
