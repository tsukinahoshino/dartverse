import 'dart:math';

enum Entry { single, double, triple }

enum Exit { single, double, master }

class Hit {
  final int segment, multiplier;
  Hit(this.segment, [this.multiplier = 1]) {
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
}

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
    if (ids.length < 2 ||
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
  void throwDart(Hit h) {
    if (winner != null) {
      throw StateError('Match ended');
    }
    final p = current;
    if (visit.isEmpty) {
      visitStart = p.left;
    }
    history.add(h);
    visit.add(h);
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
        p.add('matches');
        return;
      }
      for (final other in players) {
        other.legs = 0;
      }
    }
    if (rules.rotate) {
      starter = (starter + 1) % players.length;
    }
    _reset();
  }
}
