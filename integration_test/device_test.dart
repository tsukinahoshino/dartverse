import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:dartverse/heatmap.dart';
import 'package:dartverse/main.dart';
import 'package:dartverse/store.dart' as local;
import 'package:dartverse/x01.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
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
    await db.db.close();
    db = await local.Store.open(databaseFactory, path);
    expect((await db.stats(ids.first))['matches'], 1);
    expect(await db.db.query('throws'), hasLength(1));
  });
}
