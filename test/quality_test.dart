import 'dart:io';
import 'dart:math';

import 'package:dartverse/arena.dart';
import 'package:dartverse/heatmap.dart';
import 'package:dartverse/match.dart';
import 'package:dartverse/play.dart';
import 'package:dartverse/score.dart';
import 'package:dartverse/store.dart' as local;
import 'package:dartverse/tally.dart';
import 'package:dartverse/trends.dart';
import 'package:dartverse/x01.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class Fake implements local.Store {
  @override
  Future<void> save(local.Match m) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final people = <local.Profile>[
  for (final id in ['a', 'b'])
    (
      name: 'Spieler $id mit sehr langem Namen',
      id: id,
      photo: null,
      created: '2026-01-01T00:00:00Z',
    ),
];
const names = ['Spieler a mit sehr langem Namen', 'Mika'];

Future<local.Store> database() async {
  sqfliteFfiInit();
  final dir = await Directory.systemTemp.createTemp('dv-quality-');
  final store = await local.Store.open(databaseFactoryFfi, '${dir.path}/t.db');
  addTearDown(() async {
    await store.db.close();
    await dir.delete(recursive: true);
  });
  for (final p in people) {
    await store.db.insert('profiles', {
      'id': p.id,
      'name': p.name,
      'created': p.created,
    });
  }
  return store;
}

List<String> seats(Mode mode) => switch (mode) {
  Mode.bot => ['a', 'cpu:2:1'],
  Mode.cup || Mode.world => ['a', for (var i = 1; i < 8; i++) 'cpu:2:$i'],
  _ => ['a', 'b'],
};

/// A dart somewhere on the board, with its position.
Hit anywhere(Random rng) => placed(
  Offset.fromDirection(rng.nextDouble() * 2 * pi, sqrt(rng.nextDouble())),
);

/// The next dart of a human that brings the game forward.
Hit useful(Arena a, int i, Random rng) {
  if (rng.nextInt(4) == 0) return anywhere(rng);
  final g = a.game;
  if (g != null) {
    final path = route(g);
    return path.isEmpty ? Hit(20, 3) : path.first;
  }
  if (a.mode == Mode.cricket) {
    final field = const [20, 19, 18, 17, 16, 15, 25][i % 7];
    return Hit(field, field == 25 ? 2 : 3);
  }
  final target = a.target;
  if (target == 25) return Hit(25, 1);
  if (a.mode == Mode.finish) return Hit(20);
  return Hit(target.clamp(1, 20), 1 + i % 3);
}

Arena playToEnd(Mode mode) {
  final rng = Random(mode.index);
  final a = Arena(mode, seats(mode), rounds: 2, ring: 1, start: 101);
  for (var i = 0; i < 3000 && !a.done; i++) {
    a.auto(rng);
    if (!a.done) {
      if (a.waiting) a.predict(a.possible(true));
      // Like the screens, every dart of a human carries a source.
      a.hit(useful(a, i, rng).entered);
    }
  }
  return a;
}

List<Throw> darts() => [
  for (var match = 0; match < 2; match++)
    for (var leg = 1; leg <= 2; leg++)
      for (var player = 0; player < 2; player++)
        for (var dart = 0; dart < 3; dart++)
          (
            player: player,
            match: match,
            leg: leg,
            visit: leg * 2 + player,
            dart: dart + 1,
            // The second player types the third dart of each visit.
            hit: player == 1 && dart == 2
                ? Hit(20).entered
                : placed(Offset(.1 * dart, -.6)),
          ),
];

Future<void> screen(
  WidgetTester tester,
  Widget home,
  Size size, [
  double text = 1,
]) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(text)),
        child: child!,
      ),
      home: home,
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> reach(WidgetTester tester, Finder finder, String where) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  expect(finder.hitTestable(), findsOneWidget, reason: where);
}

void main() {
  for (final mode in Mode.values) {
    test(
      '${mode.label}: play, save, reload and undo keep every dart',
      () async {
        final store = await database();
        final played = playToEnd(mode);
        expect(played.done, isTrue);
        final fresh = local.Session.start(
          Arena(mode, seats(mode), rounds: 2, ring: 1, start: 101),
        );
        final saved = await store.record(fresh, played);
        final loaded = (await store.sessions()).single;
        expect(loaded.arena.json, played.json);
        expect(loaded.arena.places, played.places);
        expect(loaded.arena.winners, played.winners);
        List<(double?, double?, HitSource?)> marks(Arena a) => [
          for (final h in a.hits) (h.mark?.x, h.mark?.y, h.mark?.source),
        ];
        expect(marks(loaded.arena), marks(played));
        // Bots have no dart records, every human dart has one.
        int recorded(Arena a) => a.hits.where((h) => h.mark != null).length;
        expect(recorded(loaded.arena), greaterThan(0));
        expect(await store.db.query('throws'), hasLength(recorded(played)));

        final back = loaded.arena.undo()!;
        await store.record(saved, back);
        expect(await store.db.query('throws'), hasLength(recorded(back)));
        expect(back.hits.length, lessThan(played.hits.length));
      },
    );
  }

  test('highest visit ignores busts and spans legs, per player', () {
    final g = Game(Rules(['a', 'b'], start: 101, legs: 2));
    void visit(List<Hit> hits) => hits.forEach(g.throwDart);
    visit([Hit(20, 3), Hit(20), Hit(20)]); // Bust: 101 - 100 leaves 1.
    visit([Hit(19), Hit(1), Hit(1)]); // 21 for the second player.
    visit([Hit(17, 3), Hit(25, 2)]); // 101 checked out.
    visit([Hit(5), Hit(5), Hit(5)]);
    final first = Live(g, 0), second = Live(g, 1);
    expect(first.highest, 101);
    expect(first.legs, 1);
    expect(first.checkouts, 1);
    expect(first.hundred, 1);
    expect(first.visits.map((v) => v.bust), contains(true));
    expect(second.highest, 21);
    expect(second.checkouts, 0);
  });

  test('density adds up where darts cluster and colours stay in range', () {
    final spot = const Offset(0, -.6);
    final one = Density([spot]), three = Density([spot, spot, spot]);
    expect(three.peak, closeTo(3 * one.peak, 1e-5));
    expect(Density(const []).peak, 0);
    expect(heatMesh(Density(const []), 1), isNull);
    expect(heatMesh(one, one.peak), isNotNull);
    expect(heatColor(-1), heatColor(0));
    expect(heatColor(2), heatColor(1));
    expect(
      heatColor(1).computeLuminance(),
      greaterThan(heatColor(0).computeLuminance()),
    );
    // Darts far outside the picture must not break the grid.
    expect(Density(const [Offset(9, 9)]).peak, 0);
  });

  testWidgets('match, leg and player filters narrow the analysis', (t) async {
    await screen(
      t,
      AnalysisPage(
        darts: darts(),
        names: const ['Ada', 'Ben'],
        matches: const ['Erstes', 'Zweites'],
      ),
      const Size(420, 2400),
    );
    Finder summary(int all, int located) =>
        find.textContaining('$all Darts · $located mit Position');
    expect(summary(24, 20), findsOneWidget);
    await t.tap(find.widgetWithText(ChoiceChip, 'Ben'));
    await t.pumpAndSettle();
    expect(summary(12, 8), findsOneWidget);
    await t.tap(find.text('Alle Matches'));
    await t.pumpAndSettle();
    await t.tap(find.text('Zweites').last);
    await t.pumpAndSettle();
    expect(summary(6, 4), findsOneWidget);
    await t.tap(find.text('Gesamtes Match'));
    await t.pumpAndSettle();
    await t.tap(find.text('Leg 2').last);
    await t.pumpAndSettle();
    expect(summary(3, 2), findsOneWidget);
  });

  testWidgets('development view opens the analysis of finished games', (
    t,
  ) async {
    final store = (await t.runAsync(() async {
      final store = await database();
      final g = Game(Rules(['a', 'b'], start: 40))
        ..throwDart(placed(const Offset(0, -.97))); // D20 checks out.
      expect(g.winner, 0);
      final m = local.Match('m', '2026-12-25T10:00:00Z', g);
      await store.save(m);
      return store;
    }))!;
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: Trends(store, people)));
    for (var i = 0; i < 50 && find.byType(Card).evaluate().isEmpty; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Trefferanalyse öffnen'));
    await t.tap(find.text('Trefferanalyse öffnen'));
    await t.pumpAndSettle();
    expect(find.byType(AnalysisPage), findsOneWidget);
  });

  const sizes = {
    'klein': Size(320, 568),
    'Handy': Size(390, 844),
    'quer': Size(844, 390),
    'Tablet': Size(800, 1280),
  };
  for (final MapEntry(key: name, value: size) in sizes.entries) {
    for (final text in [1.0, 1.6]) {
      final where = '$name, Schrift $text';

      testWidgets('match view works on $where', (t) async {
        final g = Game(Rules(['a', 'b'], legs: 3))
          ..throwDart(placed(const Offset(0, -.6)))
          ..throwDart(
            Hit(20, 1, Mark(HitSource.camera, x: 0, y: -.8, confidence: .2)),
          );
        await screen(
          t,
          Score(Fake(), local.Match('m', '2026-12-25', g), names),
          size,
          text,
        );
        await reach(t, find.widgetWithText(FilledButton, '20'), where);
        await reach(t, find.text('Bull 50'), where);
        await reach(t, find.text('Korrigieren'), where);
        await t.tap(find.byTooltip('Live-Statistik'));
        await t.pumpAndSettle();
        expect(find.text('Checkout-Quote'), findsOneWidget);
        await t.tapAt(const Offset(5, 5));
        await t.pumpAndSettle();
        await reach(t, find.byTooltip('Am Board eingeben'), where);
        await t.tap(find.byTooltip('Am Board eingeben'));
        await t.pumpAndSettle();
        await reach(t, find.text('Miss'), where);
        expect(t.takeException(), isNull, reason: where);
      });

      testWidgets('finished games show their analysis on $where', (t) async {
        final g = Game(Rules(['a', 'b'], start: 40))
          ..throwDart(placed(const Offset(0, -.6)));
        while (g.winner == null) {
          g.throwDart(
            g.current.left.isEven && g.current.left <= 40
                ? Hit(g.current.left ~/ 2, 2)
                : Hit(1),
          );
        }
        await screen(
          t,
          Score(
            Fake(),
            local.Match('m', '2026-12-25', g),
            names,
            archive: true,
          ),
          size,
          text,
        );
        expect(find.byType(Analysis), findsOneWidget, reason: where);
        await reach(t, find.widgetWithText(FilterChip, 'Vergleich'), where);
        await t.tap(find.widgetWithText(FilterChip, 'Vergleich'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: where);
      });

      testWidgets('every mode fits on $where', (t) async {
        for (final mode in Mode.values) {
          final arena = Arena(mode, seats(mode))..hit(Hit(0));
          await screen(
            t,
            Play(
              Fake(),
              local.Session.start(arena),
              people,
              key: ValueKey(mode),
            ),
            size,
            text,
          );
          await reach(t, find.text('Bull 50'), '${mode.name}, $where');
          expect(t.takeException(), isNull, reason: '${mode.name}, $where');

          final over = playToEnd(mode);
          await screen(
            t,
            Play(
              Fake(),
              local.Session.start(over),
              people,
              key: ValueKey('done $mode'),
            ),
            size,
            text,
          );
          expect(
            t.takeException(),
            isNull,
            reason: '${mode.name} Ende, $where',
          );
        }
      });
    }
  }
}
