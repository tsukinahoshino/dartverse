import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:dartverse/arena.dart';
import 'package:dartverse/heatmap.dart';
import 'package:dartverse/main.dart';
import 'package:dartverse/store.dart' as local;
import 'package:dartverse/x01.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // iOS may switch accessibility on during a test. Flutter then holds its own
  // semantics handle and fails the test for not disposing it.
  binding.platformDispatcher.semanticsEnabledTestValue = false;
  testWidgets('native SQLite persists checkout across reopen', (tester) async {
    final path = '${await getDatabasesPath()}/dv-test-${local.newId()}.db';
    var db = await local.Store.open(databaseFactory, path);
    addTearDown(() async {
      await db.db.close();
      await deleteDatabase(path);
    });
    await db.profile('A', null);
    await db.profile('B', null);
    final ids = (await db.profiles()).map((p) => p.id).toList();
    await db.save(local.Match.start(Rules(ids, start: 40)));
    await tester.pumpWidget(Dartverse(db));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Fortsetzen'));
    await tester.pumpAndSettle();
    // No heatmap while the match runs.
    expect(find.byType(Analysis), findsNothing);
    await tester.tap(find.text('Double'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('20'));
    await tester.tap(find.text('20'));
    await tester.pumpAndSettle();
    expect(find.text('A gewinnt'), findsOneWidget);
    expect(find.byType(Analysis), findsOneWidget);
    // The winner shows before the native write is done; wait for it.
    for (var i = 0; i < 100 && (await db.db.query('results')).isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await db.db.close();
    db = await local.Store.open(databaseFactory, path);
    expect((await db.stats(ids.first))['matches'], 1);
    expect(await db.db.query('throws'), hasLength(1));
  });

  testWidgets('higher or lower resumes from native SQLite', (tester) async {
    final path = '${await getDatabasesPath()}/dv-test-${local.newId()}.db';
    var db = await local.Store.open(databaseFactory, path);
    addTearDown(() async {
      await db.db.close();
      await deleteDatabase(path);
    });
    await db.profile('A', null);
    final a = Arena(Mode.higherLower, [(await db.profiles()).single.id]);
    for (var i = 0; i < 3; i++) {
      a.hit(Hit(20).entered);
    }
    a.predict(false);
    await db.record(local.Session.start(a), a);
    await db.db.close();
    db = await local.Store.open(databaseFactory, path);
    final loaded = (await db.sessions()).single.arena;
    expect(loaded.references, [60]);
    expect(loaded.guess, isFalse);
  });
}
