import 'dart:io';
import 'dart:math';

import 'package:dartverse/arena.dart';
import 'package:dartverse/dartboard.dart';
import 'package:dartverse/heatmap.dart';
import 'package:dartverse/live.dart';
import 'package:dartverse/match.dart';
import 'package:dartverse/score.dart';
import 'package:dartverse/store.dart' as local;
import 'package:dartverse/tally.dart';
import 'package:dartverse/vision.dart' show classify;
import 'package:dartverse/x01.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class Memory implements local.Store {
  final saved = <local.Match>[];
  @override
  Future<void> save(local.Match m) async => saved.add(m);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

local.Match match(Game g) => local.Match('m', '2026-12-25T10:00:00Z', g);

const names = ['Lotte', 'Mika'];

Future<void> open(
  WidgetTester tester,
  Game g,
  Memory store, {
  bool archive = false,
  bool reduced = false,
}) async {
  tester.view.physicalSize = const Size(390, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
        child: child!,
      ),
      home: Score(store, match(g), names, archive: archive),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> key(WidgetTester tester, String label) async {
  final button = find.widgetWithText(FilledButton, label);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pump();
}

Future<void> triple20(WidgetTester tester) async {
  await tester.ensureVisible(find.text('Triple'));
  await tester.tap(find.text('Triple'));
  await tester.pump();
  await key(tester, '20');
}

/// Lotte wins a 101 double out leg: T17 (51), then Bull 50.
Game finished({bool positions = true}) {
  final g = Game(Rules(['a', 'b'], start: 101));
  final first = placed(const Offset(0, .8));
  g.throwDart(
    positions ? Hit(first.segment, first.multiplier, first.mark) : Hit(3),
  );
  g.throwDart(Hit(19, 2));
  g.throwDart(Hit(10));
  for (var i = 0; i < 3; i++) {
    g.throwDart(Hit(1));
  }
  // 101 - 3 - 38 - 10 = 50
  g.throwDart(Hit(25, 2));
  return g;
}

void main() {
  test('a tilted board maps screen points back to the same place', () {
    const size = Size(360, 320);
    const poses = [
      Pose(),
      Pose(pitch: .38, yaw: -.1),
      Pose(pitch: -.8, yaw: .8, zoom: 3, pan: Offset(40, -25)),
    ];
    for (final pose in poses) {
      for (final at in const [Offset.zero, Offset(.6, -.7), Offset(-1, .4)]) {
        final back = pose.unproject(size, pose.project(size, at.dx, at.dy));
        expect((back - at).distance, lessThan(1e-6));
      }
    }
  });

  test('drawn fields are the fields that are scored', () {
    final random = Random(4);
    for (var i = 0; i < 3000; i++) {
      final mm = Offset.fromDirection(
        random.nextDouble() * 2 * pi,
        random.nextDouble() * 169,
      );
      final hit = classify(mm);
      expect(
        fieldPath(hit.segment, hit.multiplier).contains(mm),
        isTrue,
        reason: '${hit.label} at $mm',
      );
    }
  });

  test('live figures and hotspots come from the recorded darts', () {
    final g = Game(Rules(['a', 'b']));
    for (var i = 0; i < 3; i++) {
      g.throwDart(Hit(20, 3));
    }
    final live = Live(g, 0);
    expect(live.average, 180);
    expect(live.firstNine, 180);
    expect(live.highest, 180);
    expect(live.maximum, 1);
    expect(live.darts, 3);
    expect(Live(g, 1).darts, 0);

    final a = placed(const Offset(0, -.6)), b = placed(const Offset(.02, -.61));
    final groups = hotspots([a, b, Hit(20, 3), placed(const Offset(.5, .5))]);
    expect(groups.single.darts, 2);
  });

  test('a correction never moves later darts to someone else', () {
    final g = Game(Rules(['a', 'b'], start: 101));
    g.throwDart(Hit(20));
    g.throwDart(Hit(20));
    g.throwDart(Hit(20));
    g.throwDart(Hit(1));
    final fixed = g.corrected(1, Hit(5))!;
    expect(fixed.history[1].label, 'S5');
    expect(fixed.places, g.places);
    // T20 T20 would bust at the second dart and shift all that follows.
    final h = Game(g.rules, [Hit(20, 3), ...g.history.skip(1)]);
    expect(h.corrected(1, Hit(20, 3)), isNull);

    final arena = Arena(Mode.clock, ['a', 'b'])..hit(Hit(1));
    expect(arena.corrected(0, Hit(2))!.hits.single.label, 'S2');
  });

  test('a corrected dart replaces its database row', () async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('dv-fix-');
    final store = await local.Store.open(
      databaseFactoryFfi,
      '${dir.path}/t.db',
    );
    addTearDown(() async {
      await store.db.close();
      await dir.delete(recursive: true);
    });
    for (final id in ['a', 'b']) {
      await store.db.insert('profiles', {
        'id': id,
        'name': id,
        'created': '2026-01-01T00:00:00Z',
      });
    }
    final g = Game(Rules(['a', 'b']))..throwDart(placed(const Offset(0, -.6)));
    final first = match(g);
    await store.save(first);
    final fixed = g.corrected(0, retyped(g.history[0], Hit(5)))!;
    await store.save(first.withGame(fixed));
    final rows = await store.db.query('throws');
    expect(rows, hasLength(1));
    expect(rows.single.values, contains('score'));
  });

  testWidgets('statistics open during a match without any heatmap', (t) async {
    final g = Game(Rules(['a', 'b']))..throwDart(Hit(20, 3));
    await open(t, g, Memory());
    expect(find.byType(Analysis), findsNothing);
    await t.tap(find.byTooltip('Live-Statistik'));
    await t.pumpAndSettle();
    expect(find.byType(LiveSheet), findsOneWidget);
    expect(find.text('Checkout-Quote'), findsOneWidget);
    expect(find.byType(Analysis), findsNothing);
    await t.tapAt(const Offset(20, 40));
    await t.pumpAndSettle();
    expect(find.byType(LiveSheet), findsNothing);
    expect(find.byType(Dartboard), findsOneWidget);
  });

  testWidgets('an uncertain camera dart can be corrected', (t) async {
    final g = Game(Rules(['a', 'b']))
      ..throwDart(
        Hit(20, 1, Mark(HitSource.camera, x: 0, y: -.8, confidence: .3)),
      );
    final store = Memory();
    await open(t, g, store);
    await t.ensureVisible(find.text('Korrigieren'));
    await t.tap(find.text('Korrigieren'));
    await t.pumpAndSettle();
    await key(t, '5');
    await t.pumpAndSettle();
    final dart = store.saved.last.game.history.single;
    expect(dart.label, 'S5');
    expect(dart.mark!.source, HitSource.score);
    expect(dart.mark!.x, isNull);
    expect(find.text('Korrigieren'), findsNothing);
  });

  testWidgets('a dart tapped on the board keeps its position', (t) async {
    final store = Memory();
    await open(t, Game(Rules(['a', 'b'])), store);
    await t.tap(find.byTooltip('Am Board eingeben'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byType(Dartboard));
    await t.pumpAndSettle();
    await t.tapAt(t.getCenter(find.byType(Dartboard)) + const Offset(0, 56));
    await t.pumpAndSettle();
    final dart = store.saved.last.game.history.single;
    expect(dart.mark!.source, HitSource.board);
    expect(dart.mark!.x, isNotNull);
  });

  testWidgets('the next dart is accepted while a 180 is celebrated', (t) async {
    final store = Memory();
    await open(t, Game(Rules(['a', 'b'])), store);
    for (var i = 0; i < 3; i++) {
      await triple20(t);
    }
    await t.pump(const Duration(milliseconds: 100));
    await key(t, '1');
    expect(store.saved.last.game.history, hasLength(4));
    await t.pumpAndSettle();
  });

  testWidgets('reduced motion starts no dart flight', (t) async {
    await open(t, Game(Rules(['a', 'b'])), Memory(), reduced: true);
    await triple20(t);
    final board = t.state<DartboardState>(find.byType(Dartboard));
    expect(board.flight.isAnimating, isFalse);
    await t.pumpAndSettle();
  });

  testWidgets('the finished match shows the analysis', (t) async {
    await open(t, finished(), Memory(), archive: true);
    expect(find.byType(Analysis), findsOneWidget);
    expect(find.textContaining('haben keine Position'), findsOneWidget);
  });

  testWidgets('without positions nothing is invented', (t) async {
    await open(t, finished(positions: false), Memory(), archive: true);
    expect(find.textContaining('Keine Positionsdaten'), findsOneWidget);
    for (final board in t.widgetList<Dartboard>(find.byType(Dartboard))) {
      expect(board.dots, isEmpty);
      expect(board.pegs, isEmpty);
    }
  });
}
