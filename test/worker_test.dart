import 'dart:isolate';
import 'dart:typed_data';

import 'package:dartverse/capture.dart';
import 'package:dartverse/scan.dart';
import 'package:dartverse/vision.dart';
import 'package:flutter_test/flutter_test.dart';

import 'synthetic.dart';

Shot shot(Frame f) => (
  width: f.w,
  height: f.h,
  rotation: 0,
  planes: [
    (
      bytes: TransferableTypedData.fromList([
        Uint8List.fromList([
          for (int i = 0; i < f.w * f.h; i++)
            for (final c in [2, 1, 0, 3]) f.rgba[i * 4 + c],
        ]),
      ]),
      row: f.w * 4,
      step: 4,
    ),
  ],
);

String? where(Lab lab, void _) => Isolate.current.debugName;
Never crash(Lab lab, void _) => throw ArgumentError('kaputt');
void quit(Lab lab, void _) => Isolate.exit();

void main() {
  late Worker worker;
  setUp(() async => worker = await Worker.start());
  tearDown(() => worker.stop());

  test('the whole analysis runs in the background isolate', () async {
    expect(await worker.run(where, null), 'dartverse-vision');
    expect(Isolate.current.debugName, isNot('dartverse-vision'));

    const camera = Camera.oblique;
    final studio = Studio(camera);
    final empty = studio.shoot();
    final first = await worker.run(Lab.look, (1, shot(empty)));
    expect((first.id, first.w, first.h), (1, 360, 480));
    expect(first.rgba.materialize().asUint8List(), empty.rgba);
    expect(first.sighting, isNull);

    final found = await worker.run(Lab.find, (1, const <Offset>[]));
    expect(found.fit!.used, greaterThanOrEqualTo(Fit.minimum));
    expect(await worker.run(Lab.arm, (1, found.fit!.grid)), Armed.watched);

    const dart = Dart(Offset(60, 45), angle: 1.6);
    // Several pictures may wait, the answers keep their order.
    final looks = await Future.wait([
      for (int i = 0; i < 6; i++)
        worker.run(Lab.look, (
          2 + i,
          shot(studio.shoot(darts: [dart], seed: 3 + i)),
        )),
    ]);
    expect(looks.map((l) => l.id), [2, 3, 4, 5, 6, 7]);
    expect(looks.first.sighting!.dart, isNull);
    final s = looks.last.sighting!;
    expect(s.phase, Phase.agreed);
    expect((s.dart!.tip - camera.image(dart.tip)).distance, lessThan(2.5));

    await worker.run(Lab.accept, (7, s.dart!.tip));
    final next = await worker.run(Lab.look, (
      8,
      shot(studio.shoot(darts: [dart], seed: 20)),
    ));
    expect(next.sighting!.dart, isNull);
    // Old pictures are not kept.
    await expectLater(worker.run(Lab.discard, 1), throwsFormatException);
    await worker.run(Lab.rest, true);
    expect((await worker.run(Lab.look, (9, shot(empty)))).sighting, isNull);
  });

  test(
    'a calibration without visible corners cannot notice movements',
    () async {
      // Grey instead of red and green, as with a worn board or bad light.
      final f = Studio(const Camera()).shoot();
      for (int i = 0; i < f.gray.length; i++) {
        f.pixel(i, f.gray[i], f.gray[i], f.gray[i]);
      }
      await worker.run(Lab.look, (1, shot(f)));
      expect(
        (await worker.run(Lab.find, (1, const <Offset>[]))).anchors,
        isEmpty,
      );
      final marks = const Camera().anchors;
      expect((await worker.run(Lab.find, (1, marks))).fit, isNull);
      expect(await worker.run(Lab.arm, (1, Calibration(marks))), Armed.blind);
      // The four marks of another picture do not fit.
      await worker.run(Lab.look, (2, shot(Studio(const Camera()).shoot())));
      final old = const Camera().moved(const Offset(4, 2)).anchors;
      expect(await worker.run(Lab.arm, (2, Calibration(old))), Armed.off);
    },
  );

  test('errors reach the caller and the worker keeps going', () async {
    await expectLater(worker.run(crash, null), throwsStateError);
    expect(await worker.run(where, null), 'dartverse-vision');
  });

  test('stopping ends open jobs instead of leaving them unanswered', () async {
    final open = expectLater(worker.run(where, null), throwsStateError);
    worker.stop();
    await open;
    await expectLater(worker.run(where, null), throwsStateError);
  });

  test('an isolate that ends by itself is noticed', () async {
    await expectLater(worker.run(quit, null), throwsStateError);
    await expectLater(worker.run(where, null), throwsStateError);
  });
}
