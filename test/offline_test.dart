import 'dart:async';
import 'dart:math';

import 'package:camera/camera.dart';
import 'package:dartverse/announcements.dart';
import 'package:dartverse/arena.dart';
import 'package:dartverse/board.dart';
import 'package:dartverse/social.dart';
import 'package:dartverse/store.dart' as local;
import 'package:dartverse/x01.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Store implements local.Store {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Clips implements VoicePack {
  final played = <String>[];
  @override
  bool has(String clip) => clip != 'score/0';
  @override
  Future<void> play(String clip) async {
    played.add(clip);
  }
}

void main() {
  testWidgets(
    'camera pause invalidates discovery and permission denial allows exit',
    (tester) async {
      final first = Completer<List<CameraDescription>>();
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) => Board(
                    _Store(),
                    (h) async => fail('no score'),
                    discover: () async {
                      if (++calls == 1) return first.future;
                      throw CameraException('CameraAccessDenied', 'denied');
                    },
                  ),
                ),
              ),
              child: const Text('Start'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Start'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(calls, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      first.complete([]);
      await tester.pump();
      expect(find.text('Keine Kamera gefunden'), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(find.textContaining('Systemeinstellungen'), findsOneWidget);
      await tester.tap(find.text('Zur manuellen Eingabe'));
      await tester.pumpAndSettle();
      expect(find.text('Start'), findsOneWidget);
    },
  );
  test('no audio without assets, disabled or incomplete visit', () async {
    final game = Game(Rules(['a', 'b'], start: 40));
    final clips = _Clips();
    final audio = Announcements(clips);
    game.throwDart(Hit(20, 3));
    await audio.afterDart(game);
    expect(clips.played, isEmpty);
    audio.enabled = true;
    await audio.afterDart(game);
    game.throwDart(Hit(0));
    await audio.afterDart(game);
    game.throwDart(Hit(0));
    game.throwDart(Hit(0));
    await audio.afterDart(game);
    game.throwDart(Hit(20, 2));
    await audio.afterDart(game);
    await Announcements().afterDart(game);
    expect(clips.played, ['bust', 'checkout']);
  });
  test('result payload keeps match identity and winner', () async {
    final signed = await signData(await algorithm.newKeyPair(), {
      'type': 'dartverse/result/1',
      'id': 'game',
      'winner': 'A',
    });
    expect((await verifyData(signed)).data['winner'], 'A');
    await expectLater(
      verifyData(signed.replaceFirst('game', 'other')),
      throwsFormatException,
    );
  });
  test('seeded scoring strength over 6000 individual throws per level', () {
    final averages = <double>[];
    for (int level = 0; level < 6; level++) {
      final g = Game(Rules(['a', 'b']));
      final rng = Random(72);
      int points = 0;
      for (int i = 0; i < 6000; i++) {
        points += aim(g, level, rng, rng.nextDouble() * .24 - .12).value;
      }
      averages.add(points / 2000);
    }
    for (int i = 1; i < averages.length; i++) {
      expect(
        averages[i],
        greaterThan(averages[i - 1]),
        reason: averages.toString(),
      );
    }
  });
  test('64 player world tournament completes and replays', () {
    final a = Arena(
      Mode.world,
      List.generate(64, (i) => 'cpu:${i % 6}:$i'),
      start: 501,
    );
    a.auto(Random(42));
    expect(a.results.length, 63);
    expect(Arena.read(a.json).winners, a.winners);
    expect(a.undo(), isNull);
  });
}
