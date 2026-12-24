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
    saved = m;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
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
  for (final width in [320.0, 390.0]) {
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
