import 'dart:io';

import 'package:dartverse/backup.dart';
import 'package:dartverse/main.dart';
import 'package:dartverse/play.dart';
import 'package:dartverse/social.dart';
import 'package:dartverse/store.dart' as local;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<local.Store> start(WidgetTester t, Size size, double scale) async {
  final store = (await t.runAsync(() async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('dv-home-');
    addTearDown(() => dir.delete(recursive: true));
    final db = await local.Store.open(databaseFactoryFfi, '${dir.path}/t.db');
    addTearDown(db.db.close);
    await db.profile('Spielerin mit sehr langem Namen', null);
    return db;
  }))!;
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearAllTestValues);
  await t.pumpWidget(Dartverse(store));
  await settle(t, find.text('DARTVERSE'));
  return store;
}

/// Lets the native database answer until [wanted] shows.
Future<void> settle(WidgetTester t, Finder wanted) async {
  for (var i = 0; i < 100 && wanted.evaluate().isEmpty; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await t.pump(const Duration(milliseconds: 50));
  }
  expect(wanted, findsWidgets);
}

/// Lets an opened page finish its database reads before the test ends.
Future<void> drain(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Finder bar(String label) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

Future<void> fromMenu(WidgetTester t, String title) async {
  await tap(t, find.byTooltip('Menü'));
  final entry = find.descendant(
    of: find.byType(Drawer),
    matching: find.text(title),
  );
  await t.scrollUntilVisible(
    entry,
    100,
    scrollable: find.descendant(
      of: find.byType(Drawer),
      matching: find.byType(Scrollable),
    ),
  );
  await tap(t, entry);
}

void main() {
  for (final (name, size, scale) in [
    ('klein', const Size(320, 568), 1.6),
    ('Handy', const Size(390, 844), 1.0),
    ('quer', const Size(844, 390), 1.6),
    ('Tablet', const Size(800, 1280), 1.0),
  ]) {
    testWidgets('bottom bar switches the three pages on $name', (t) async {
      await start(t, size, scale);
      await t.scrollUntilVisible(find.text('Turniere'), 100);
      await tap(t, bar('Online'));
      expect(find.text('ONLINE'), findsOneWidget);
      expect(find.textContaining('Noch nicht verfügbar'), findsOneWidget);
      await tap(t, bar('Statistik'));
      expect(find.text('STATISTIK'), findsOneWidget);
      expect(find.text('Entwicklung'), findsOneWidget);
      // Back leads to the start page before it leaves the app.
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('DARTVERSE'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('the side menu reaches the pages on $name', (t) async {
      await start(t, size, scale);
      await fromMenu(t, 'Statistiken');
      expect(find.text('STATISTIK'), findsOneWidget);
      await fromMenu(t, 'Online');
      expect(find.text('ONLINE'), findsOneWidget);
      await fromMenu(t, 'Startseite');
      expect(find.text('DARTVERSE'), findsOneWidget);
      await fromMenu(t, 'Weitere Spiele');
      expect(find.byType(Lobby), findsOneWidget);
      expect(t.takeException(), isNull);
      await drain(t);
    });
  }

  testWidgets('the side menu lists every destination', (t) async {
    await start(t, const Size(390, 1400), 1);
    await tap(t, find.byTooltip('Menü'));
    for (final title in [
      'Startseite',
      'Neues Match',
      'Weitere Spiele',
      'Training',
      'Gegen Computer',
      'Turniere',
      'Online',
      'Freunde',
      'Statistiken',
      'Entwicklung',
      'Profil',
      'Einstellungen',
    ]) {
      expect(
        find.descendant(of: find.byType(Drawer), matching: find.text(title)),
        findsOneWidget,
        reason: title,
      );
    }
  });

  testWidgets('a match can be played alone', (t) async {
    final store = await start(t, const Size(390, 844), 1);
    await fromMenu(t, 'Neues Match');
    await tap(t, find.text('Eigener'));
    await t.enterText(
      find.widgetWithText(TextFormField, 'Eigener Score'),
      '40',
    );
    await t.scrollUntilVisible(
      find.widgetWithText(FilledButton, 'Match starten'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tap(t, find.widgetWithText(FilledButton, 'Match starten'));
    await settle(t, find.byTooltip('Undo'));
    await t.pumpAndSettle();
    await tap(t, find.text('Double'));
    await tap(t, find.widgetWithText(FilledButton, '20'));
    await drain(t);
    expect(find.textContaining('· 1 Darts'), findsOneWidget);
    expect(find.textContaining('gewinnt'), findsNothing);
    final stats = (await t.runAsync(() async {
      return store.stats((await store.profiles()).single.id);
    }))!;
    expect((stats['wins'], stats['matches'], stats['darts']), (1, 0, 1));
    // The backup takes a solo match back.
    final copy = (await t.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('dv-solo-');
      addTearDown(() => dir.delete(recursive: true));
      final db = await local.Store.open(databaseFactoryFfi, '${dir.path}/t.db');
      await db.restore(await store.exportData());
      final games = await db.games();
      await db.db.close();
      return games;
    }))!;
    expect(copy.single.game.rules.solo, isTrue);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await drain(t);
  });

  testWidgets('dropdowns do not run into each other', (t) async {
    await start(t, const Size(390, 1400), 1);
    for (final page in ['Gegen Computer', 'Einstellungen']) {
      await fromMenu(t, page);
      await drain(t);
      final fields = find.byType(DropdownButtonFormField<int>);
      expect(fields.evaluate().length, greaterThan(3), reason: page);
      for (var i = 1; i < fields.evaluate().length; i++) {
        final gap =
            t.getTopLeft(fields.at(i)).dy -
            t.getBottomLeft(fields.at(i - 1)).dy;
        expect(gap, greaterThanOrEqualTo(12), reason: '$page $i');
      }
      await t.pageBack();
      await t.pumpAndSettle();
      await drain(t);
    }
  });

  testWidgets('friends open from the online page', (t) async {
    await start(t, const Size(390, 844), 1);
    await tap(t, bar('Online'));
    await t.ensureVisible(find.text('Freunde'));
    await t.tap(find.text('Freunde'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byType(Friends), findsOneWidget);
    await drain(t);
    await t.pumpWidget(const SizedBox());
  });
}
