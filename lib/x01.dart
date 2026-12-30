import 'dart:math';

enum Entry { single, double, triple }

enum Exit { single, double, master }

String newId() {
  final rng = Random.secure();
  return List.generate(
    16,
    (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// How a dart was entered. Names are stored, do not rename them.
enum HitSource { camera, board, score }

/// Capture data of one physical dart.
///
/// Coordinates are relative to the board, not to a camera image or display.
/// The bull is 0/0, the outer edge of the double ring has radius 1, x points
/// to D6 and y to D3. They stay null when the position is unknown.
class Mark {
  /// Beyond this radius a projected position carries no information.
  static const reach = 3.0;
  final String id;
  final HitSource source;
  final double? x, y, confidence;
  final DateTime at;
  Mark(this.source, {this.x, this.y, this.confidence, String? id, DateTime? at})
    : id = id ?? newId(),
      at = (at ?? DateTime.now()).toUtc() {
    final located = x != null && y != null;
    if ((x == null) != (y == null) ||
        located && !(sqrt(x! * x! + y! * y!) <= reach) ||
        source == HitSource.board && !located ||
        source == HitSource.score && located ||
        confidence != null &&
            (source != HitSource.camera ||
                !(confidence! >= 0 && confidence! <= 1)) ||
        !RegExp(r'^[0-9a-f]{32}$').hasMatch(this.id)) {
      throw ArgumentError('Ungültige Trefferdaten');
    }
  }
  List<Object?> get json => [
    id,
    source.name,
    x,
    y,
    confidence,
    at.toIso8601String(),
  ];
  factory Mark.read(List<Object?> j) => Mark(
    HitSource.values.byName(j[1] as String),
    x: (j[2] as num?)?.toDouble(),
    y: (j[3] as num?)?.toDouble(),
    confidence: (j[4] as num?)?.toDouble(),
    id: j[0] as String,
    at: DateTime.parse(j[5] as String),
  );
}

/// Where a dart belongs. Legs and visits count from 1 across the whole match.
typedef Place = ({int player, int leg, int visit, int dart});

class Hit {
  final int segment, multiplier;

  /// Null for bots and for darts recorded before capture data existed.
  final Mark? mark;
  Hit(this.segment, [this.multiplier = 1, this.mark]) {
    if (segment < 0 ||
        segment > 20 && segment != 25 ||
        multiplier < 1 ||
        multiplier > 3 ||
        segment == 25 && multiplier == 3 ||
        segment == 0 && multiplier != 1) {
      throw ArgumentError('Invalid dart');
    }
  }
  int get value => segment * multiplier;
  String get label => segment == 0
      ? 'Miss'
      : segment == 25
      ? (multiplier == 2 ? 'Bullseye' : 'Bull')
      : '${['', 'S', 'D', 'T'][multiplier]}$segment';
  List<int> get json => [segment, multiplier];

  /// Keypad input. Existing capture data wins, a position is never invented.
  Hit get entered =>
      mark == null ? Hit(segment, multiplier, Mark(HitSource.score)) : this;
}

/// Restores darts and attaches capture data by position in the history.
List<Hit> readHits(List json, [Map<int, Mark> marks = const {}]) => [
  for (final (i, h) in json.indexed) Hit(h[0], h[1], marks[i]),
];

class Rules {
  final List<String> ids;
  final int start, legs, sets;
  final bool bestLegs, bestSets, rotate;
  final Entry entry;
  final Exit exit;
  final double? grams;
  Rules(
    List<String> players, {
    this.start = 501,
    this.legs = 1,
    this.sets = 1,
    this.bestLegs = false,
    this.bestSets = false,
    this.rotate = true,
    this.entry = Entry.single,
    this.exit = Exit.double,
    this.grams,
  }) : ids = List.unmodifiable(players) {
    if (ids.isEmpty ||
        ids.toSet().length != ids.length ||
        start < 1 ||
        legs < 1 ||
        sets < 1 ||
        bestLegs && legs.isEven ||
        bestSets && sets.isEven ||
        grams != null && (!grams!.isFinite || grams! <= 0) ||
        !_possible()) {
      throw ArgumentError('Ungültige oder unspielbare Konfiguration');
    }
  }
  bool opens(Hit h) => entry == Entry.single || entry.index + 1 == h.multiplier;
  bool closes(Hit h) =>
      exit == Exit.single ||
      h.multiplier == 2 ||
      exit == Exit.master && h.multiplier == 3;
  static final board = [
    for (var m = 1; m <= 3; m++)
      for (var n = 1; n <= 20; n++) Hit(n, m),
    Hit(25),
    Hit(25, 2),
  ];
  bool _possible() => board.any(
    (h) =>
        opens(h) &&
        (h.value == start && closes(h) ||
            start - h.value >= (exit == Exit.single ? 1 : 2)),
  );
  int get legTarget => bestLegs ? legs ~/ 2 + 1 : legs;
  int get setTarget => bestSets ? sets ~/ 2 + 1 : sets;

  /// Played alone: finishing is not a victory over anyone.
  bool get solo => ids.length == 1;
  Map<String, dynamic> get json => {
    'ids': ids,
    'start': start,
    'legs': legs,
    'sets': sets,
    'bl': bestLegs,
    'bs': bestSets,
    'rotate': rotate,
    'in': entry.index,
    'out': exit.index,
    'g': grams,
  };
  factory Rules.read(Map<String, dynamic> j) => Rules(
    List<String>.from(j['ids']),
    start: j['start'],
    legs: j['legs'],
    sets: j['sets'],
    bestLegs: j['bl'],
    bestSets: j['bs'],
    rotate: j['rotate'],
    entry: Entry.values[j['in']],
    exit: Exit.values[j['out']],
    grams: j['g'],
  );
}

class Player {
  int left = 0, legs = 0, sets = 0, legDarts = 0;
  bool open = false;
  final totals = <String, int>{
    for (final k in [
      'points',
      'darts',
      'nine',
      'nineDarts',
      'tries',
      'wins',
      'matches',
      '100',
      '140',
      '180',
    ])
      k: 0,
  };
  void add(String k, [int n = 1]) => totals[k] = totals[k]! + n;
  int? last;
  double get avg => 3 * totals['points']! / max(1, totals['darts']!);
}

class Game {
  final Rules rules;
  final List<Hit> history = [];

  /// Parallel to [history].
  final places = <Place>[];
  final _booked = <String>{};
  int leg = 1;
  final visits =
      <({int player, List<Hit> darts, int score, bool bust, bool checkout})>[];
  late final players = List.generate(rules.ids.length, (_) => Player());
  int prior = 0, priorNine = 0;
  int turn = 0, starter = 0, visitStart = 0;
  int? winner;
  int previous = 0;
  String notice = '';
  final visit = <Hit>[];
  Player get current => players[turn];
  Game(this.rules, [Iterable<Hit> hits = const []]) {
    _reset();
    for (final h in hits) {
      throwDart(h);
    }
  }
  void _reset() {
    turn = starter;
    for (final p in players) {
      p.left = rules.start;
      p.open = rules.entry == Entry.single;
      p.legDarts = 0;
    }
  }

  Game undo() => Game(rules, history.take(max(0, history.length - 1)));

  /// The match with dart [index] replaced. Null when that would move a later
  /// dart to another player, leg or visit, or past the end of the match.
  Game? corrected(int index, Hit hit) {
    final darts = [...history];
    darts[index] = hit;
    try {
      final next = Game(rules, darts);
      for (final (i, place) in places.indexed) {
        if (next.places[i] != place) return null;
      }
      return next;
    } on StateError {
      return null;
    }
  }

  void throwDart(Hit h) {
    if (winner != null) {
      throw StateError('Match ended');
    }
    if (h.mark != null && !_booked.add(h.mark!.id)) {
      throw StateError('Dart bereits gebucht');
    }
    final p = current;
    if (visit.isEmpty) {
      visitStart = p.left;
    }
    history.add(h);
    visit.add(h);
    places.add((
      player: turn,
      leg: leg,
      visit: visits.length + 1,
      dart: visit.length,
    ));
    notice = '';
    // A try is a one-dart checkout opportunity, irrespective of intended target.
    if (p.left <= 60 &&
        Rules.board.any(
          (d) =>
              d.value == p.left &&
              rules.closes(d) &&
              (p.open || rules.opens(d)),
        )) {
      p.add('tries');
    }
    p.add('darts');
    p.legDarts++;
    if (p.legDarts <= 9) {
      p.add('nineDarts');
    }
    if (rules.opens(h)) {
      p.open = true;
    }
    final points = p.open ? h.value : 0;
    p.left -= points;
    final bust =
        p.left < 0 ||
        p.left == 1 && rules.exit != Exit.single ||
        p.left == 0 && !rules.closes(h);
    final checkout = !bust && p.left == 0;
    if (bust) {
      p.left = visitStart;
      p.add('points', -prior);
      p.add('nine', -priorNine);
    } else {
      p.add('points', points);
      prior += points;
      if (p.legDarts <= 9) {
        p.add('nine', points);
        priorNine += points;
      }
    }
    if (!bust && !checkout && visit.length < 3) {
      return;
    }
    final score = visitStart - p.left;
    previous = turn;
    visits.add((
      player: turn,
      darts: List.unmodifiable(visit),
      score: score,
      bust: bust,
      checkout: checkout,
    ));
    p.last = score;
    if (score >= 100) {
      p.add('100');
    }
    if (score >= 140) {
      p.add('140');
    }
    if (score == 180) {
      p.add('180');
    }
    visit.clear();
    prior = 0;
    priorNine = 0;
    if (!checkout) {
      if (bust) {
        notice = 'Bust · 0 Punkte';
      }
      turn = (turn + 1) % players.length;
      return;
    }
    notice = 'Checkout · $score';
    p.add('wins');
    p.legs++;
    if (p.legs >= rules.legTarget) {
      p.sets++;
      if (p.sets >= rules.setTarget) {
        winner = turn;
        if (!rules.solo) p.add('matches');
        return;
      }
      for (final other in players) {
        other.legs = 0;
      }
    }
    leg++;
    if (rules.rotate) {
      starter = (starter + 1) % players.length;
    }
    _reset();
  }
}
