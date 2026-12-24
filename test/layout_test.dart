import 'package:dartverse/arena.dart';
import 'package:dartverse/play.dart';
import 'package:dartverse/store.dart' as local;
import 'package:dartverse/x01.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _ReadOnly implements local.Store {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final width in [320.0, 360.0, 390.0]) {
    testWidgets('all modes have reachable pads on $width', (tester) async {
      await tester.binding.setSurfaceSize(Size(width, 568));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final people = <local.Profile>[
        for (final id in ['a', 'b'])
          (
            name: 'Spieler $id mit sehr langem Namen',
            id: id,
            photo: null,
            created: '2026-01-01',
          ),
      ];
      for (final m in Mode.values) {
        final ids = m.duel
            ? [
                'a',
                for (var i = 1; i < (m == Mode.bot ? 2 : 8); i++) 'cpu:2:$i',
              ]
            : ['a', 'b'];
        final game = Arena(m, ids)..hit(Hit(0));
        await tester.pumpWidget(
          MaterialApp(
            home: Play(
              _ReadOnly(),
              local.Session.start(game),
              people,
              key: ValueKey(m),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(find.text('Bull 50'), 130);
        await tester.pumpAndSettle();
        expect(
          find.text('Bull 50').hitTestable(),
          findsOneWidget,
          reason: m.name,
        );
        expect(tester.takeException(), isNull, reason: m.name);
      }
    });
  }
}
