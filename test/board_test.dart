import 'dart:async';
import 'dart:typed_data';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:dartverse/board.dart';
import 'package:dartverse/store.dart' as local;
import 'package:dartverse/vision.dart';
import 'package:dartverse/x01.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'synthetic.dart';

/// A phone in portrait orientation whose sensor delivers landscape pictures.
class FakeCamera extends CameraPlatform {
  final _frames = StreamController<CameraImageData>.broadcast();
  int opened = 0, closed = 0;
  bool get streaming => _frames.hasListener;
  @override
  Future<int> createCameraWithSettings(
    CameraDescription description,
    MediaSettings settings,
  ) async => ++opened;
  @override
  Future<void> initializeCamera(
    int cameraId, {
    ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown,
  }) async {}
  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int cameraId) =>
      Stream.value(
        CameraInitializedEvent(
          cameraId,
          1280,
          720,
          ExposureMode.auto,
          true,
          FocusMode.auto,
          true,
        ),
      );
  @override
  Stream<CameraErrorEvent> onCameraError(int cameraId) =>
      StreamController<CameraErrorEvent>().stream;
  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      StreamController<DeviceOrientationChangedEvent>().stream;
  @override
  bool supportsImageStreaming() => true;
  @override
  Stream<CameraImageData> onStreamedFrameAvailable(
    int cameraId, {
    CameraImageStreamOptions? options,
  }) => _frames.stream;
  @override
  Future<void> dispose(int cameraId) async => closed++;

  /// Turns an upright 360x640 picture into a 1280x720 sensor picture.
  void show(Frame f) {
    const w = 1280, h = 720;
    final y = Uint8List(w * h);
    final u = Uint8List(w * h ~/ 4), v = Uint8List(w * h ~/ 4);
    for (int row = 0; row < h; row++) {
      for (int x = 0; x < w; x++) {
        final i = ((x ~/ 2) * f.w + f.w - 1 - row ~/ 2) * 4;
        final r = f.rgba[i], g = f.rgba[i + 1], b = f.rgba[i + 2];
        y[row * w + x] = 16 + ((66 * r + 129 * g + 25 * b + 128) >> 8);
        if (row.isEven && x.isEven) {
          final k = row ~/ 2 * (w ~/ 2) + x ~/ 2;
          u[k] = 128 + ((-38 * r - 74 * g + 112 * b + 128) >> 8);
          v[k] = 128 + ((112 * r - 94 * g - 18 * b + 128) >> 8);
        }
      }
    }
    CameraImagePlane plane(Uint8List bytes, int row) =>
        CameraImagePlane(bytes: bytes, bytesPerRow: row, bytesPerPixel: 1);
    _frames.add(
      CameraImageData(
        format: const CameraImageFormat(ImageFormatGroup.yuv420, raw: 35),
        width: w,
        height: h,
        planes: [plane(y, w), plane(u, w ~/ 2), plane(v, w ~/ 2)],
      ),
    );
  }
}

const position = Camera(
  center: Offset(184, 300),
  x: Offset(.92, .05),
  y: Offset(-.08, .97),
  tilt: Offset(.0004, -.0006),
);

/// Opens the camera page and feeds it with pictures.
class Session {
  final WidgetTester tester;
  final FakeCamera camera;
  final local.Store store;
  final List<Hit> hits;
  Session(this.tester, this.camera, this.store, this.hits);
  static final studio = Studio(position, h: 640);
  static final shifted = Studio(position.moved(const Offset(4, 2)), h: 640);
  int _seed = 0;

  static Future<Session> open(
    WidgetTester tester, {
    Receipt Function(int count)? answer,
  }) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final camera = CameraPlatform.instance = FakeCamera();
    sqfliteFfiInit();
    final store = (await tester.runAsync(
      () => local.Store.open(databaseFactoryFfiNoIsolate, inMemoryDatabasePath),
    ))!;
    addTearDown(store.db.close);
    final hits = <Hit>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push<void>(
              context,
              MaterialPageRoute(
                builder: (_) => Board(
                  store,
                  (hit) async {
                    hits.add(hit);
                    return answer?.call(hits.length) ?? Receipt.next;
                  },
                  discover: () async => const [
                    CameraDescription(
                      name: 'back',
                      lensDirection: CameraLensDirection.back,
                      sensorOrientation: 90,
                    ),
                  ],
                ),
              ),
            ),
            child: const Text('Start'),
          ),
        ),
      ),
    );
    final session = Session(tester, camera, store, hits);
    await tester.tap(find.text('Start'));
    await session.until(() => camera.streaming);
    return session;
  }

  /// Lets isolate, database and image decoder work in real time.
  Future<void> until(bool Function() done, {String? reason}) async {
    for (int i = 0; i < 400; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (done()) return;
    }
    fail(reason ?? 'Zeit abgelaufen');
  }

  bool sees(Pattern text) => find.textContaining(text).evaluate().isNotEmpty;

  /// Sends pictures until [done].
  Future<void> show(
    bool Function() done, {
    List<Dart> darts = const [],
    Studio? from,
    int limit = 60,
  }) async {
    for (int i = 0; i < limit; i++) {
      camera.show((from ?? studio).shoot(darts: darts, seed: _seed++));
      await until(() => true);
      if (done()) return;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 90)),
      );
      await tester.pump();
      if (done()) return;
    }
    final texts = [
      for (final w in tester.widgetList<Text>(find.byType(Text))) w.data,
    ];
    fail('Nicht erreicht, sichtbar: $texts');
  }

  /// Shows the same board for a while.
  Future<void> rest(Duration time, List<Dart> darts) async {
    final clock = Stopwatch()..start();
    await show(() => clock.elapsed > time, darts: darts, limit: 200);
  }

  Future<void> tap(String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.pump();
    await tester.tap(find.text(text));
    await tester.pump();
  }

  /// Taps a place of the analysed picture.
  Future<void> point(Offset p) async {
    final picture = find.byType(RawImage);
    await tester.ensureVisible(picture);
    await tester.pump();
    final box = tester.getRect(picture);
    await tester.tapAt(box.topLeft + p * (box.width / 360));
    await tester.pump();
  }

  Future<void> calibrate() async {
    await show(() => sees('Board suchen'));
    await tap('Board suchen');
    await until(() => sees('von 20 Ecken gemessen'));
    await confirm();
  }

  Future<void> confirm() async {
    await tap('Raster bestätigen · Referenz setzen');
    await until(() => sees('Bereit · nacheinander werfen'));
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    await until(() => camera.closed == camera.opened);
  }
}

void main() {
  testWidgets('search, confirm, automatic booking and corrected tip', (
    tester,
  ) async {
    final s = await Session.open(tester);
    await s.calibrate();
    final saved = await tester.runAsync(() => s.store.db.query('preferences'));
    expect(saved!.single['id'], startsWith('camera/v2/back/1280x720/90'));

    // The first dart is offered and confirmed by hand.
    const one = Dart(Offset(42, -122), angle: 1.5);
    await s.show(() => s.sees('übernehmen'), darts: [one]);
    expect(s.hits, isEmpty);
    expect(find.text('S1 · 1 übernehmen'), findsOneWidget);
    expect(s.sees('Beide Scans einig'), isTrue);
    expect(s.sees('Konfidenz 0,'), isTrue);
    await s.tap('S1 · 1 übernehmen');
    await s.until(() => s.sees('S1 gespeichert · nächster Dart'));
    final first = s.hits.single;
    expect(first.mark!.source, HitSource.camera);
    expect(first.mark!.x, closeTo(42 / 170, .015));
    expect(first.mark!.y, closeTo(-122 / 170, .015));
    expect(first.mark!.confidence, inInclusiveRange(.1, 1));

    // It stays in the board and is not counted again.
    await s.rest(const Duration(seconds: 1), [one]);
    expect(s.hits, hasLength(1));
    expect(s.sees('übernehmen'), isFalse);

    // The second one is booked without a touch after it rested.
    await tester.ensureVisible(find.byType(Switch));
    await tester.tap(find.byType(Switch));
    await tester.pump();
    const two = Dart(Offset(-55, 62), angle: 1.8);
    await s.show(() => s.hits.length == 2, darts: [one, two]);
    expect(s.hits.last.label, 'S7');
    expect(s.hits.last.mark!.confidence, greaterThanOrEqualTo(.5));
    await s.until(() => s.sees('S7 gespeichert'));

    // A double always needs the player, however long it rests.
    const three = Dart(Offset(160, 40), angle: 2.1);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    await s.rest(const Duration(seconds: 4), [one, two, three]);
    expect(s.sees('D10 · 20 übernehmen'), isTrue);
    expect(s.hits, hasLength(2));
    // The player corrects the point. That is not booked by itself either.
    await s.point(position.image(const Offset(160, 40)));
    expect(s.sees('Manuell gesetzt'), isTrue);
    await s.rest(const Duration(milliseconds: 2600), [one, two, three]);
    expect(s.hits, hasLength(2));
    await s.tap('D10 · 20 übernehmen');
    await s.until(() => s.hits.length == 3);
    expect(s.hits.last.mark!.source, HitSource.board);
    expect(s.hits.last.mark!.confidence, isNull);
    // Three darts end the visit and close the camera.
    await s.until(() => find.byType(Board).evaluate().isEmpty);
    await s.until(() => s.camera.closed == s.camera.opened);
    expect(find.text('Start'), findsOneWidget);
  });

  testWidgets('movement, pause and return ask for the calibration', (
    tester,
  ) async {
    final s = await Session.open(tester);
    await s.calibrate();
    await s.show(() => s.sees('neu kalibrieren'), from: Session.shifted);
    expect(s.sees('Kamera oder Board bewegt'), isTrue);
    expect(find.byType(Switch), findsNothing);
    expect(s.sees('Raster bestätigen'), isFalse);
    // Pictures keep coming, a new search works at once.
    await s.show(() => true, from: Session.shifted);
    await s.tap('Board suchen');
    await s.until(() => s.sees('von 20 Ecken gemessen'));
    await s.confirm();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await s.until(() => s.camera.closed == 1);
    expect(s.camera.streaming, isFalse);
    expect(find.byType(Switch), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await s.until(() => s.camera.opened == 2 && s.camera.streaming);
    await s.show(
      () => s.sees('Gespeichertes Raster passt'),
      from: Session.shifted,
    );
    expect(find.byType(Switch), findsNothing);
    expect(s.hits, isEmpty);
    await s.close();
  });

  testWidgets('four marks are measured, corners can be adjusted', (
    tester,
  ) async {
    final s = await Session.open(tester);
    await s.show(() => s.sees('Jetzt D20'));
    for (final (i, p) in position.anchors.indexed) {
      expect(s.sees('Jetzt D${[20, 6, 3, 11][i]}'), isTrue);
      await s.point(p + Offset(i.isEven ? 4 : -4, 3));
    }
    await s.until(() => s.sees('von 20 Ecken gemessen'));
    expect(s.sees('verworfen'), isFalse);
    // Pick a corner, put it far away: it is set aside, not averaged.
    final corner = position.image(cornerAt(6));
    await s.point(corner);
    expect(s.sees('Neue Position des Punkts antippen'), isTrue);
    await s.point(corner + const Offset(-22, -9));
    expect(s.sees('Punkt weicht ab und zählt nicht mit'), isTrue);
    expect(s.sees('1 verworfen'), isTrue);
    await s.point(corner + const Offset(-22, -9));
    await s.tap('Punkt entfernen');
    expect(s.sees('verworfen'), isFalse);
    await s.close();
  });

  testWidgets('a rejected dart stops the scan but not the camera', (
    tester,
  ) async {
    final s = await Session.open(tester, answer: (_) => Receipt.failed);
    await s.calibrate();
    const dart = Dart(Offset(42, -122), angle: 1.5);
    await s.show(() => s.sees('übernehmen'), darts: [dart]);
    await s.tap('S1 · 1 übernehmen');
    await s.until(() => s.sees('Nicht gespeichert · Spielstand prüfen'));
    await s.rest(const Duration(seconds: 1), [dart]);
    expect(s.hits, hasLength(1));
    expect(s.sees('übernehmen'), isFalse);
    // Going on needs a new reference with the dart in the board.
    await s.confirm();
    await s.rest(const Duration(seconds: 1), [dart]);
    expect(s.sees('übernehmen'), isFalse);
    await s.close();
  });
}
