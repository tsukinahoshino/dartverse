import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

import 'x01.dart';

/// A recorded dart with its place, the input of the analysis.
typedef Throw = ({
  int player,
  int match,
  int leg,
  int visit,
  int dart,
  Hit hit,
});

List<Throw> throwsOf(List<Hit> hits, List<Place> places, {int match = 0}) => [
  for (final (i, hit) in hits.indexed)
    (
      player: places[i].player,
      match: match,
      leg: places[i].leg,
      visit: places[i].visit,
      dart: places[i].dart,
      hit: hit,
    ),
];

/// A camera dart that the two scans were not sure about.
bool unsure(Hit h) =>
    h.mark?.source == HitSource.camera && (h.mark!.confidence ?? 0) < .5;

/// The visit shown at the board. [start] is its position in the dart history,
/// [open] is false once the visit is complete.
typedef Turn = ({int start, int player, bool open, List<Hit> darts});

/// The visit in progress with [running] darts, or else the last complete visit
/// of a player accepted by [human].
Turn? turnOf(
  List<Hit> hits,
  List<Place> places,
  int running, {
  bool Function(int player)? human,
}) {
  var end = hits.length;
  if (running == 0) {
    while (end > 0 && !(human?.call(places[end - 1].player) ?? true)) {
      end--;
    }
  }
  if (end == 0) return null;
  var start = end - 1;
  while (start > 0 && places[start - 1].visit == places[end - 1].visit) {
    start--;
  }
  return (
    start: start,
    player: places[end - 1].player,
    open: running > 0,
    darts: hits.sublist(start, end),
  );
}

typedef Visit = ({
  int player,
  List<Hit> darts,
  int score,
  bool bust,
  bool checkout,
});

/// Figures of one player in a running X01 match.
class Live {
  final double average, firstNine, checkoutRate;
  final int highest, hundred, oneForty, maximum;
  final int tries, checkouts, darts, legs, sets;

  /// Newest first.
  final List<Visit> visits;
  Live._(Player p, this.visits)
    : average = p.avg,
      firstNine = 3 * p.totals['nine']! / max(1, p.totals['nineDarts']!),
      checkoutRate = 100 * p.totals['wins']! / max(1, p.totals['tries']!),
      highest = visits.fold(0, (best, v) => max(best, v.score)),
      hundred = p.totals['100']!,
      oneForty = p.totals['140']!,
      maximum = p.totals['180']!,
      tries = p.totals['tries']!,
      checkouts = p.totals['wins']!,
      darts = p.totals['darts']!,
      legs = p.totals['wins']!,
      sets = p.sets;
  factory Live(Game g, int player) => Live._(g.players[player], [
    for (final v in g.visits.reversed)
      if (v.player == player) v,
  ]);
}

/// Field counts. Every dart counts, with or without a position.
class Breakdown {
  int darts = 0, located = 0, points = 0;
  final fields = <(int, int), int>{};
  Breakdown(Iterable<Hit> hits) {
    for (final h in hits) {
      darts++;
      points += h.value;
      if (h.mark?.x != null) located++;
      final key = (h.segment, h.multiplier);
      fields[key] = (fields[key] ?? 0) + 1;
    }
  }
  int _count(bool Function(int segment, int multiplier) test) => fields.entries
      .where((e) => test(e.key.$1, e.key.$2))
      .fold(0, (sum, e) => sum + e.value);
  int get singles => _count((s, m) => s > 0 && s <= 20 && m == 1);
  int get doubles => _count((s, m) => s <= 20 && m == 2);
  int get triples => _count((s, m) => m == 3);
  int get bull => _count((s, m) => s == 25 && m == 1);
  int get bullseye => _count((s, m) => s == 25 && m == 2);
  int get miss => _count((s, m) => s == 0);
  double share(int count) => 100 * count / max(1, darts);

  /// Most frequent fields first.
  List<(Hit, int)> top(int limit) {
    final list = [
      for (final e in fields.entries) (Hit(e.key.$1, e.key.$2), e.value),
    ];
    list.sort(
      (a, b) => b.$2 != a.$2
          ? b.$2.compareTo(a.$2)
          : b.$1.value.compareTo(a.$1.value),
    );
    return list.take(limit).toList();
  }
}

/// Darts per place on a square grid over the board. Every dart adds a Gaussian
/// with peak 1, so a value of 3 is about three darts at that spot.
class Density {
  static const extent = 1.4, spread = .055, side = 101;
  static double coordinate(int i) => -extent + 2 * extent * i / (side - 1);
  final values = Float32List(side * side);
  double peak = 0;
  Density(Iterable<Offset> spots) {
    const step = 2 * extent / (side - 1), reach = 3 * spread;
    for (final p in spots) {
      final left = max(0, ((p.dx - reach + extent) / step).ceil());
      final right = min(side - 1, ((p.dx + reach + extent) / step).floor());
      final top = max(0, ((p.dy - reach + extent) / step).ceil());
      final bottom = min(side - 1, ((p.dy + reach + extent) / step).floor());
      for (var y = top; y <= bottom; y++) {
        for (var x = left; x <= right; x++) {
          final dx = coordinate(x) - p.dx, dy = coordinate(y) - p.dy;
          values[y * side + x] += exp(
            -(dx * dx + dy * dy) / (2 * spread * spread),
          );
        }
      }
    }
    for (final v in values) {
      peak = max(peak, v);
    }
  }
}

typedef Hotspot = ({Offset at, Hit field, int darts});

/// The densest groups of at least two darts, largest first. A group holds the
/// darts within [reach] board radii around one of them. Its field is the one
/// recorded most often in the group.
List<Hotspot> hotspots(
  Iterable<Hit> hits, {
  int limit = 3,
  double reach = .09,
}) {
  final open = [
    for (final h in hits)
      if (h.mark?.x != null) (Offset(h.mark!.x!, h.mark!.y!), h),
  ];
  final result = <Hotspot>[];
  while (result.length < limit) {
    var best = <(Offset, Hit)>[];
    for (final (centre, _) in open) {
      final near = [
        for (final d in open)
          if ((d.$1 - centre).distance <= reach) d,
      ];
      if (near.length > best.length) best = near;
    }
    if (best.length < 2) break;
    final fields = Breakdown([for (final d in best) d.$2]).top(1);
    result.add((
      at:
          best.fold(Offset.zero, (sum, d) => sum + d.$1) /
          best.length.toDouble(),
      field: fields.single.$1,
      darts: best.length,
    ));
    open.removeWhere(best.contains);
  }
  return result;
}
