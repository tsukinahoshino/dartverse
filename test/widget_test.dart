import 'dart:typed_data';

import 'package:dartverse/main.dart';
import 'package:dartverse/store.dart' as local;
import 'package:dartverse/x01.dart';
import 'package:dartverse/score.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class MemoryStore implements local.Store {
  final list = <local.Profile>[];
  local.Match? saved;
  bool reject = false;
  @override
  Future<List<local.Profile>> profiles() async => list;
  @override
  Future<List<local.Match>> games() async => [?saved];
  @override
  Future<void> profile(
    String name,
    Uint8List? photo, [
    local.Profile? old,
  ]) async {
    list.add((name: name, id: name, photo: photo, created: '2026-01-01'));
  }

  @override
  Future<void> save(local.Match m) async {
    if (reject) {
      throw StateError('Schreibkonflikt');
    }
    saved = m;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('failed checkout save restores score and allows retry', (
    tester,
  ) async {
    final db = MemoryStore()..reject = true;
    final m = local.Match.start(
      Rules(['a', 'b'], start: 20, exit: Exit.single),
    );
    await tester.pumpWidget(MaterialApp(home: Score(db, m, ['Ada', 'Ben'])));
    await tester.pumpAndSettle();
    // The keypad key, the app bar may show the same rest score.
    final twenty = find.widgetWithText(FilledButton, '20');
    await tester.ensureVisible(twenty);
    await tester.tap(twenty);
    await tester.pumpAndSettle();
    expect(find.text('Schreibkonflikt'), findsOneWidget);
    expect(find.text('Ada gewinnt'), findsNothing);
    expect(m.game.history, isEmpty);
    db.reject = false;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(twenty);
    await tester.pumpAndSettle();
    expect(db.saved!.game.history.length, 1);
    expect(find.text('Ada gewinnt'), findsOneWidget);
  });
  testWidgets('onboard once then open setup', (tester) async {
    final db = MemoryStore();
    await tester.pumpWidget(Dartverse(db));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Ada');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(find.text('Hallo, Ada'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(Dartverse(db));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Neues Match'));
    await tester.pumpAndSettle();
    expect(find.text('Spieler hinzufügen'), findsOneWidget);
  });
  for (final width in [320.0, 360.0, 390.0]) {
    testWidgets('resume, bust, undo and bull on compact $width', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 568));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final db = MemoryStore();
      const a = 'Alexandra mit einem langen Namen';
      await db.profile(a, null);
      await db.profile('Ben', null);
      final m = local.Match.start(Rules([a, 'Ben'], start: 60));
      m.game.throwDart(Hit(10));
      await db.save(m);
      await tester.pumpWidget(Dartverse(db));
      await tester.pumpAndSettle();
      Future<void> tap(Finder f) async {
        if (f.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            f,
            150,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        expect(f.hitTestable(), findsOneWidget);
        await tester.tap(f);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await tap(find.textContaining('Fortsetzen'));
      await tap(find.text('Triple'));
      await tap(find.text('20'));
      expect(db.saved!.game.visits.last.bust, isTrue);
      await tap(find.byTooltip('Undo'));
      await tap(find.text('Bull 50'));
      expect(db.saved!.game.current.totals['darts'], 2);
      expect(find.text('$a gewinnt'), findsOneWidget);
      await tap(find.text('Zur Startseite'));
      expect(find.textContaining('Fortsetzen'), findsNothing);
    });
    testWidgets('checkout and undo on $width', (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 740));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final db = MemoryStore();
      final m = local.Match.start(Rules(['a', 'b'], start: 40));
      await tester.pumpWidget(MaterialApp(home: Score(db, m, ['Ada', 'Ben'])));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Double'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('20'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('20'));
      await tester.pumpAndSettle();
      expect(find.text('Ada gewinnt'), findsOneWidget);
      await tester.tap(find.byTooltip('Undo'));
      await tester.pumpAndSettle();
      expect(db.saved!.game.current.left, 40);
    });
  }
}
