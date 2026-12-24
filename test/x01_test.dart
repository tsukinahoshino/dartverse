import 'package:dartverse/x01.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const ids = ['a', 'b'];
  Game game(int n, {Entry entry = Entry.single, Exit exit = Exit.double}) =>
      Game(Rules(ids, start: n, entry: entry, exit: exit));
  test('301, 501, 701 and custom scores rotate after three darts', () {
    for (final n in [301, 501, 701, 234]) {
      final g = game(n)
        ..throwDart(Hit(20, 3))
        ..throwDart(Hit(0))
        ..throwDart(Hit(25));
      expect(g.turn, 1);
      expect(g.players.first.left, n - 85);
      expect(g.players.first.last, 85);
      expect(g.players.first.avg, 85);
    }
  });
  for (final (label, last) in [
    ('overshoot', Hit(20, 2)),
    ('one left', Hit(19)),
    ('wrong out', Hit(20)),
  ]) {
    test('bust: $label', () {
      final g = game(40)
        ..throwDart(Hit(20))
        ..throwDart(last);
      final p = g.players.first;
      expect(g.turn, 1);
      expect(p.left, 40);
      expect(p.last, 0);
      expect(p.avg, 0);
      expect(p.totals['nine'], 0);
      expect(p.totals['darts'], 2);
      expect(p.totals['tries'], 2);
      final undo = g.undo();
      expect(undo.current.left, 20);
      expect(undo.current.avg, 60);
    });
  }
  test('double and bull checkouts on dart one or two, undo reopens', () {
    for (final h in [Hit(20, 2), Hit(25, 2)]) {
      for (final extra in [0, 1]) {
        final g = game(h.value + extra);
        if (extra == 1) {
          g.throwDart(Hit(1));
        }
        g.throwDart(h);
        expect(g.winner, 0);
        expect(g.current.totals['matches'], 1);
        expect(g.current.totals['tries'], 1);
        expect(g.current.avg, 3 * (extra + h.value) / (extra + 1));
        expect(g.undo().winner, isNull);
        expect(() => g.throwDart(h), throwsStateError);
      }
    }
  });
  test('in filters, master out, straight out and impossible starts', () {
    final g = game(60, entry: Entry.triple, exit: Exit.master)
      ..throwDart(Hit(20, 2))
      ..throwDart(Hit(20, 3));
    expect(g.winner, 0);
    expect(g.current.avg, 90);
    expect((game(50, entry: Entry.double)..throwDart(Hit(25, 2))).winner, 0);
    expect((game(25, exit: Exit.single)..throwDart(Hit(25))).winner, 0);
    expect(() => game(1), throwsArgumentError);
    expect(() => Hit(25, 3), throwsArgumentError);
    expect(() => Hit(21), throwsArgumentError);
  });
  test(
    'best of legs and first to sets with three players and rotating starter',
    () {
      final g = Game(
        Rules(['a', 'b', 'c'], start: 2, legs: 3, bestLegs: true, sets: 2),
      );
      for (var i = 0; i < 4; i++) {
        expect(g.turn, i % 3);
        while (g.turn != 0) {
          g.throwDart(Hit(2));
        }
        g.throwDart(Hit(1, 2));
        expect(g.previous, 0);
        if (i == 1) {
          expect(g.players.first.legs, 0);
          expect(g.players.first.sets, 1);
        }
      }
      expect(g.winner, 0);
      expect(g.current.totals['wins'], 4);
      expect(g.undo().current.sets, 1);
    },
  );
  test('first nine includes actual darts, 180 thresholds are inclusive', () {
    final g = game(701);
    for (var i = 0; i < 3; i++) {
      for (var j = 0; j < 3; j++) {
        g.throwDart(Hit(20, 3));
      }
      for (var j = 0; j < 3; j++) {
        g.throwDart(Hit(0));
      }
    }
    g.throwDart(Hit(10));
    final t = g.current.totals;
    expect(t['nine'], 540);
    expect(t['nineDarts'], 9);
    expect(g.current.avg, 165);
    for (final key in ['100', '140', '180']) {
      expect(t[key], 3);
    }
  });
  test('bust spanning darts nine and ten rolls back both averages', () {
    final g = game(40)..throwDart(Hit(20, 3));
    void blanks() {
      for (var i = 0; i < 3; i++) {
        g.throwDart(Hit(0));
      }
    }

    for (var i = 0; i < 5; i++) {
      blanks();
    }
    g.throwDart(Hit(10));
    g.throwDart(Hit(10));
    g.throwDart(Hit(20, 2));
    final t = g.players.first.totals;
    expect(t['nineDarts'], 9);
    expect(t['darts'], 10);
    expect(t['nine'], 0);
    expect(t['points'], 0);
  });
}
