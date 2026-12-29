import 'dart:math';

import 'x01.dart';

enum Mode {
  high('Highscore'),
  cricket('Cricket'),
  clock('Around the Clock'),
  shanghai('Shanghai'),
  higherLower('Higher or Lower'),
  singles('Singles'),
  doubles('Doubles'),
  triples('Triples'),
  bull('Bull'),
  finish('Checkout'),
  free('Freies Training'),
  bot('Gegen Computer'),
  cup('K.-o.'),
  world('WM');

  const Mode(this.label);
  final String label;
  bool get duel => index >= bot.index;
  bool get training => index >= singles.index && index <= free.index;
}

const levels = [
  'Anfänger',
  'Hobbyspieler',
  'Fortgeschritten',
  'Vereinsspieler',
  'Profi',
  'Weltklasse',
];
const sectors = [
  20,
  1,
  18,
  4,
  13,
  6,
  10,
  15,
  2,
  17,
  3,
  19,
  7,
  16,
  8,
  11,
  14,
  9,
  12,
  5,
];
bool machine(String id) => id.startsWith('cpu:');
String botName(String id) =>
    '${levels[int.parse(id.split(":")[1])]} #${id.split(":").last}';

final _ranked = [...Rules.board]..sort((a, b) => b.value.compareTo(a.value));
final _routes = <String, List<Hit>>{};
List<Hit> route(Game g) {
  final p = g.current;
  if (p.left > 180) return [];
  List<Hit> search(int n, int darts, bool open) {
    final key = '${g.rules.entry}:${g.rules.exit}:$open:$n:$darts';
    return _routes.putIfAbsent(key, () {
      for (final h in _ranked) {
        if (!open && !g.rules.opens(h)) continue;
        if (n == h.value && g.rules.closes(h)) return [h];
        if (darts > 1 && n > h.value && n - h.value <= 60 * (darts - 1)) {
          final rest = search(n - h.value, darts - 1, true);
          if (rest.isNotEmpty) return [h, ...rest];
        }
      }
      return [];
    });
  }

  for (var count = 1; count <= 3 - g.visit.length; count++) {
    final r = search(p.left, count, p.open);
    if (r.isNotEmpty) return r;
  }
  return [];
}

Hit aim(Game g, int skill, Random rng, double form) {
  final p = g.current;
  final path = route(g);
  final target = path.isNotEmpty
      ? path.first
      : !p.open
      ? Hit(20, g.rules.entry.index + 1)
      : p.left > 100
      ? Hit(20, 3)
      : Hit(min(20, max(1, p.left - 40)));
  final pressure = g.players.any((other) => other != p && other.left <= 60);
  final factor = 1 + form - (pressure ? 0.12 : 0);
  final chance = (target.multiplier == 1
      ? [.34, .5, .66, .8, .91, .97]
      : target.multiplier == 2
      ? [.06, .12, .19, .28, .39, .5]
      : [.035, .08, .15, .23, .33, .45])[skill];
  if (rng.nextDouble() < chance * factor) return target;
  if (rng.nextDouble() <
      [.23, .16, .10, .06, .035, .015][skill] +
          (target.multiplier == 2 ? 0.25 : 0)) {
    return Hit(0);
  }
  if (target.segment == 25) {
    return rng.nextBool() ? Hit(25) : Hit(rng.nextInt(20) + 1);
  }
  final index = sectors.indexOf(target.segment);
  final adjacent =
      target.multiplier == 1 || rng.nextDouble() < .55 - skill * .07;
  return Hit(
    adjacent
        ? sectors[(index + (rng.nextBool() ? 1 : 19)) % 20]
        : target.segment,
    rng.nextDouble() < .06 ? 3 : 1,
  );
}

class Arena {
  final Mode mode;
  final List<String> ids;
  final int rounds, ring, legs, sets, start;
  final bool bull;
  late final scores = List.filled(ids.length, 0);
  late final darts = List.filled(ids.length, 0);
  late final marks = List.generate(ids.length, (_) => <int, int>{});
  final hits = <Hit>[];

  /// Higher or Lower: one prediction per scored visit in playing order, true
  /// means higher. The last one may still wait for its first dart.
  final guesses = <bool>[];
  late final references = List<int?>.filled(ids.length, null);
  late final attempts = List.filled(ids.length, 0);
  late final streaks = List.filled(ids.length, 0);
  late final bestStreaks = List.filled(ids.length, 0);

  /// Parallel to [hits]. Leg and visit numbers run on across paired matches.
  final places = <Place>[];
  final _booked = <String>{};
  int _legs = 0, _visits = 0;
  int? _lastHuman;
  bool get canUndo => _lastHuman != null;
  final results = <Game>[];
  final winners = <String>[];
  late List<String> bracket = [...ids];
  Game? game;
  int turn = 0, round = 1, slot = 0, remaining = 0, stage = 0;
  bool done = false;
  String notice = '';
  Arena(
    this.mode,
    List<String> players, {
    this.rounds = 10,
    this.ring = 1,
    this.bull = false,
    this.legs = 1,
    this.sets = 1,
    this.start = 501,
  }) : ids = List.unmodifiable(players) {
    if (ids.isEmpty ||
        ids.toSet().length != ids.length ||
        rounds < 0 ||
        rounds == 0 && mode != Mode.free && mode != Mode.high ||
        rounds > 999 ||
        ring < 1 ||
        ring > 3 ||
        legs < 1 ||
        sets < 1 ||
        start < 2 ||
        start > 1001 ||
        mode == Mode.shanghai && (rounds < 1 || rounds > 20) ||
        mode == Mode.cricket && ids.length < 2 ||
        mode == Mode.bot && ids.length != 2 ||
        mode.index >= Mode.cup.index && ![8, 16, 32, 64].contains(ids.length) ||
        ids.any(
          (id) =>
              machine(id) &&
              (!mode.duel || !RegExp(r'^cpu:[0-5]:[0-9]+$').hasMatch(id)),
        )) {
      throw ArgumentError('Ungültige Spielregeln');
    }
    if (mode.duel) _pair();
  }
  void _pair() {
    final extra = mode == Mode.world ? stage + 1 : 0;
    game = Game(
      Rules(
        bracket.sublist(0, 2),
        start: start,
        legs: legs + extra,
        sets: sets + extra ~/ 2,
      ),
    );
    turn = ids.indexOf(bracket.first);
  }

  int get target => switch (mode) {
    Mode.clock => scores[turn] == 20 ? 25 : scores[turn] + 1,
    Mode.shanghai => round,
    Mode.bull => 25,
    Mode.finish => remaining == 0 ? 40 + (round - 1) % 81 : remaining,
    _ => (round - 1) % 20 + 1,
  };
  bool get endless => mode == Mode.high || mode == Mode.free;

  /// The first visit of each player only sets the reference.
  bool get predicting => mode == Mode.higherLower && !done && round > 1;
  int get _scored => (round - 2) * ids.length + turn;

  /// Prediction for the running or coming visit.
  bool? get guess =>
      predicting && _scored < guesses.length ? guesses[_scored] : null;

  /// No dart can be booked before the prediction.
  bool get waiting => predicting && guess == null;

  /// Nothing is higher than 180 or lower than 0.
  bool possible(bool higher) => references[turn] != (higher ? 180 : 0);

  /// Chooses or changes the prediction until the first dart of the visit.
  void predict(bool higher) {
    if (!predicting || slot != 0 || !possible(higher)) {
      throw StateError('Keine Vorhersage möglich');
    }
    if (_scored < guesses.length) {
      guesses[_scored] = higher;
    } else {
      guesses.add(higher);
    }
  }

  /// Share of correct predictions in percent, null before the first one.
  double? hitRate(int i) =>
      attempts[i] == 0 ? null : 100 * scores[i] / attempts[i];

  void _judge(int i) {
    final sum = hits.skip(hits.length - 3).fold(0, (n, h) => n + h.value);
    final before = references[i];
    references[i] = sum;
    if (round == 1) return;
    attempts[i]++;
    final higher = guesses[_scored];
    if (sum != before && sum > before! == higher) {
      scores[i]++;
      bestStreaks[i] = max(bestStreaks[i], ++streaks[i]);
      notice = 'Richtig · +1';
    } else {
      streaks[i] = 0;
      notice = sum == before
          ? 'Gleichstand · kein Punkt'
          : 'Falsch · kein Punkt';
    }
  }

  void stop() {
    if (!endless ||
        rounds != 0 ||
        slot != 0 ||
        turn != 0 ||
        hits.isEmpty ||
        done) {
      throw StateError('Runde noch offen');
    }
    _rank();
  }

  void _rank() {
    done = true;
    for (final (i, s) in scores.indexed) {
      if (s == scores.reduce(max)) winners.add(ids[i]);
    }
  }

  void hit(Hit h) {
    if (done) throw StateError('Beendet');
    if (waiting) throw StateError('Erst Höher oder Niedriger wählen');
    if (h.mark != null && !_booked.add(h.mark!.id)) {
      throw StateError('Dart bereits gebucht');
    }
    final thrown = game?.visit.length ?? slot;
    if (thrown == 0) _visits++;
    places.add((
      player: turn,
      leg: _legs + (game?.leg ?? 1),
      visit: _visits,
      dart: thrown + 1,
    ));
    if (!machine(ids[turn])) _lastHuman = hits.length;
    hits.add(h);
    darts[turn]++;
    notice = '';
    final i = turn;
    if (mode.duel) {
      final g = game!..throwDart(h);
      notice = g.notice;
      if (g.winner != null) {
        final winner = g.rules.ids[g.winner!];
        results.add(g);
        _legs += g.leg;
        scores[ids.indexOf(winner)]++;
        bracket.removeRange(0, 2);
        bracket.add(winner);
        if (bracket.length == 1) {
          done = true;
          winners.add(winner);
          return;
        }
        if (bracket.length == ids.length >> (stage + 1)) {
          stage++;
        }
        _pair();
      } else {
        turn = ids.indexOf(g.rules.ids[g.turn]);
      }
      return;
    }
    final n = h.segment, m = h.multiplier, t = target;
    slot++;
    switch (mode) {
      case Mode.high:
      case Mode.free:
        scores[i] += h.value;
      case Mode.cricket:
        if (n >= 15) {
          final count = (marks[i][n] ?? 0) + m;
          marks[i][n] = min(3, count);
          if (marks.any((a) => (a[n] ?? 0) < 3)) {
            scores[i] += max(0, count - 3) * n;
          }
        }
        if (marks[i].values.fold(0, (a, b) => a + b) == 21 &&
            scores[i] == scores.reduce(max)) {
          done = true;
          winners.add(ids[i]);
        }
      case Mode.clock:
        if (n == t && (t == 25 || m == ring)) {
          scores[i]++;
          if (scores[i] == (bull ? 21 : 20)) {
            done = true;
            winners.add(ids[i]);
          }
        }
      case Mode.shanghai:
        if (n == t) {
          scores[i] += h.value;
          marks[i][m] = 1;
        }
        if (marks[i].length == 3) {
          done = true;
          winners.add(ids[i]);
          notice = 'Shanghai!';
        }
      case Mode.finish:
        remaining = t - h.value;
        if (remaining == 0 && m == 2) {
          scores[i]++;
          notice = 'Checkout';
          slot = 3;
        } else if (remaining <= 1) {
          notice = 'Bust';
          slot = 3;
        }
      case Mode.bull:
        if (n == 25) scores[i]++;
      case Mode.higherLower:
        if (slot == 3) _judge(i);
      case Mode.singles:
      case Mode.doubles:
      case Mode.triples:
        if (n == t && m == mode.index - Mode.singles.index + 1) scores[i]++;
      default:
        throw StateError('Modus');
    }
    if (slot == 3 && !done) {
      if (mode == Mode.shanghai) marks[i].clear();
      remaining = 0;
      slot = 0;
      turn = (i + 1) % ids.length;
      if (turn == 0) {
        // Higher or Lower adds the reference round to the scored ones.
        final last = mode == Mode.higherLower ? rounds + 1 : rounds;
        if (round == last && mode != Mode.clock && mode != Mode.cricket) {
          _rank();
        } else {
          round++;
        }
      }
    }
  }

  void auto(Random rng) {
    var dartsInLeg = 0;
    var form = 0.0;
    while (!done && machine(ids[turn])) {
      // Bound a stalled leg, not the combined length of a tournament.
      if (++dartsInLeg > 100000) throw StateError('Simulation abgebrochen');
      final active = game!;
      if (game!.visit.isEmpty) form = rng.nextDouble() * .24 - .12;
      hit(aim(game!, int.parse(ids[turn].split(':')[1]), rng, form));
      if (active.visit.isEmpty && active.visits.last.checkout) dartsInLeg = 0;
    }
  }

  Map<String, dynamic> get json => {
    'mode': mode.name,
    'ids': ids,
    'rounds': rounds,
    'ring': ring,
    'bull': bull,
    'legs': legs,
    'sets': sets,
    'start': start,
    'hits': [for (final h in hits) h.json],
    // Only this mode adds the key, older payloads stay byte for byte.
    if (mode == Mode.higherLower) 'guesses': guesses,
    'done': done,
  };
  factory Arena.read(
    Map<String, dynamic> j, [
    Map<int, Mark> marks = const {},
  ]) {
    final a = Arena(
      Mode.values.byName(j['mode']),
      List<String>.from(j['ids']),
      rounds: j['rounds'],
      ring: j['ring'],
      bull: j['bull'],
      legs: j['legs'],
      sets: j['sets'],
      start: j['start'],
    );
    final guesses = List<bool>.from(j['guesses'] as List? ?? const []);
    a._play(readHits(j['hits'], marks), guesses);
    if (a.guesses.length != guesses.length) {
      throw const FormatException('Vorhersagen');
    }
    if (j['done'] == true && !a.done) a.stop();
    if (a.done != j['done']) throw FormatException('Status');
    return a;
  }

  /// Independent copy that keeps capture data.
  Arena copy() {
    final next = _replay(hits);
    if (done && !next.done) next.stop();
    return next;
  }

  /// Like [Game.corrected]. A finished game is not corrected.
  Arena? corrected(int index, Hit hit) {
    if (done) return null;
    final darts = [...hits];
    darts[index] = hit;
    try {
      final next = _replay(darts);
      for (final (i, place) in places.indexed) {
        if (next.places[i] != place) return null;
      }
      // A waiting prediction was made against the old reference.
      if (next.guess != null &&
          next.slot == 0 &&
          next.references[next.turn] != references[turn]) {
        next.guesses.removeLast();
      }
      return next;
    } on StateError {
      return null;
    }
  }

  Arena? undo() {
    final end = _lastHuman;
    return end == null ? null : _replay(hits.take(end));
  }

  /// Books [darts], each scored visit preceded by its prediction.
  void _play(Iterable<Hit> darts, List<bool> predictions) {
    bool due() => predicting && slot == 0 && _scored < predictions.length;
    for (final h in darts) {
      if (due()) predict(predictions[_scored]);
      hit(h);
    }
    // A prediction still waiting for its visit.
    if (due() && possible(predictions[_scored])) predict(predictions[_scored]);
  }

  Arena _replay(Iterable<Hit> darts) {
    final next = Arena(
      mode,
      ids,
      rounds: rounds,
      ring: ring,
      bull: bull,
      legs: legs,
      sets: sets,
      start: start,
    );
    next._play(darts, guesses);
    return next;
  }
}
