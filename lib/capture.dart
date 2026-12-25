import 'dart:async';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:camera/camera.dart';

import 'scan.dart';
import 'vision.dart';

typedef Pixels = ({Uint8List bytes, int row, int step});
int read(Pixels p, int x, int y) => p.bytes[y * p.row + x * p.step];

/// Longest side of an analysed picture. The board must stay large enough for
/// the 8 mm rings, more pixels only cost time.
const longest = 640;

Frame sample(int width, int height, List<Pixels> planes, int rotation) {
  final scale = max(1, (max(width, height) / longest).ceil());
  final w = width ~/ scale, h = height ~/ scale;
  // Averaging a few pixels lowers the sensor noise.
  final side = scale == 1 ? 0 : scale ~/ 2;
  final f = rotation % 180 == 0 ? Frame(w, h) : Frame(h, w);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final i = switch (rotation) {
        90 => x * h + h - 1 - y,
        180 => (h - 1 - y) * w + w - 1 - x,
        270 => (w - 1 - x) * h + y,
        _ => y * w + x,
      };
      final a = x * scale, b = y * scale;
      final p = planes.first;
      final j = b * p.row + a * p.step;
      final right = side * p.step, down = side * p.row;
      int mean(int c) => side == 0
          ? p.bytes[j + c]
          : (p.bytes[j + c] +
                    p.bytes[j + c + right] +
                    p.bytes[j + c + down] +
                    p.bytes[j + c + right + down]) >>
                2;
      if (planes.length == 1) {
        f.pixel(i, mean(2), mean(1), mean(0));
      } else {
        final l = 298 * (mean(0) - 16);
        final u = read(planes[1], a ~/ 2, b ~/ 2) - 128,
            v = read(planes[2], a ~/ 2, b ~/ 2) - 128;
        f.pixel(
          i,
          (l + 409 * v + 128) >> 8,
          (l - 100 * u - 208 * v + 128) >> 8,
          (l + 516 * u + 128) >> 8,
        );
      }
    }
  }
  return f;
}

/// A camera picture on its way to another isolate. The bytes are copied once
/// because the camera reuses its buffers.
typedef Shot = ({
  int width,
  int height,
  int rotation,
  List<({TransferableTypedData bytes, int row, int step})> planes,
});

Shot pack(CameraImage image, int rotation) {
  final bgra = image.format.group == ImageFormatGroup.bgra8888;
  if (!bgra &&
      (image.format.group != ImageFormatGroup.yuv420 ||
          image.planes.length != 3)) {
    throw const FormatException('Kameraformat nicht unterstützt');
  }
  return (
    width: image.width,
    height: image.height,
    rotation: rotation,
    planes: [
      for (final p in image.planes)
        (
          bytes: TransferableTypedData.fromList([p.bytes]),
          row: p.bytesPerRow,
          step: p.bytesPerPixel ?? (bgra ? 4 : 1),
        ),
    ],
  );
}

/// An analysed picture. Show these same oriented pixels without mirroring.
typedef Look = ({
  int id,
  int w,
  int h,
  TransferableTypedData rgba,
  Sighting? sighting,
});

enum Armed {
  /// Ready, movements of camera and board are noticed.
  watched,

  /// Ready, but too few corners are visible to notice movements.
  blind,

  /// The mapping does not match the picture.
  off,
}

/// State of the analysis. Lives in the background isolate only. The static
/// functions are the jobs for [Worker.run], pictures are named by their id.
class Lab {
  final _frames = <int, Frame>{};
  Scanner? _scanner;
  Frame _frame(int id) =>
      _frames[id] ?? (throw const FormatException('Bild nicht mehr vorhanden'));

  /// Converts a picture and scans it once a reference is set.
  static Look look(Lab lab, (int, Shot) job) {
    final (id, shot) = job;
    final f = sample(shot.width, shot.height, [
      for (final p in shot.planes)
        (bytes: p.bytes.materialize().asUint8List(), row: p.row, step: p.step),
    ], shot.rotation);
    lab._frames[id] = f;
    // A tap refers to the picture on display, which is not always the last.
    while (lab._frames.length > 3) {
      lab._frames.remove(lab._frames.keys.first);
    }
    return (
      id: id,
      w: f.w,
      h: f.h,
      rgba: TransferableTypedData.fromList([f.rgba]),
      sighting: lab._scanner?.observe(f),
    );
  }

  /// Looks for the board around four marks, or in the whole picture.
  static ({List<Offset> anchors, Fit? fit}) find(
    Lab lab,
    (int, List<Offset>) job,
  ) {
    final (id, near) = job;
    final f = lab._frame(id);
    final anchors = near.isEmpty ? f.locate() : near;
    return (
      anchors: anchors,
      fit: anchors.isEmpty ? null : Fit.refine(f, anchors),
    );
  }

  /// Starts scanning with a picture of the empty board as reference.
  static Armed arm(Lab lab, (int, Calibration) job) {
    final scanner = Scanner(lab._frame(job.$1), job.$2);
    if (scanner.watch.off) return Armed.off;
    lab._scanner = scanner;
    return scanner.watch.able ? Armed.watched : Armed.blind;
  }

  static void accept(Lab lab, (int, Offset) job) =>
      lab._scanner?.accept(lab._frame(job.$1), job.$2);

  static void discard(Lab lab, int id) => lab._scanner?.discard(lab._frame(id));

  /// Forgets the reference and, after a [pause], also old pictures.
  static void rest(Lab lab, bool pause) {
    lab._scanner = null;
    if (pause) lab._frames.clear();
  }
}

/// Runs the analysis outside of the UI isolate, one job after another.
class Worker {
  final Isolate _isolate;
  final ReceivePort _port;
  final SendPort _send;
  final _open = <int, Completer<Object?>>{};
  int _count = 0;
  bool _stopped = false;
  Worker._(this._isolate, this._port, this._send);

  static Future<Worker> start() async {
    final port = ReceivePort();
    final messages = StreamIterator<Object?>(port);
    final Isolate isolate;
    try {
      isolate = await Isolate.spawn(
        _serve,
        port.sendPort,
        onExit: port.sendPort,
        debugName: 'dartverse-vision',
      );
    } catch (_) {
      port.close();
      rethrow;
    }
    await messages.moveNext();
    final worker = Worker._(isolate, port, messages.current! as SendPort);
    unawaited(worker._listen(messages));
    return worker;
  }

  Future<void> _listen(StreamIterator<Object?> messages) async {
    while (await messages.moveNext()) {
      final message = messages.current;
      // The isolate has ended.
      if (message is! (int, bool, Object?)) break;
      final (id, ok, value) = message;
      final job = _open.remove(id);
      ok ? job?.complete(value) : job?.completeError(value!);
    }
    stop();
  }

  static void _serve(SendPort reply) {
    final port = ReceivePort();
    final lab = Lab();
    reply.send(port.sendPort);
    port.listen((message) {
      final (id, job, value) = message as (int, Function, Object?);
      Object? result;
      bool ok = true;
      try {
        result = job(lab, value);
      } on FormatException catch (e) {
        ok = false;
        result = e;
      } catch (e) {
        ok = false;
        result = StateError('$e');
      }
      reply.send((id, ok, result));
    });
  }

  /// [job] must be a static function, [value] is copied to the isolate.
  Future<R> run<A, R>(R Function(Lab lab, A value) job, A value) async {
    if (_stopped) throw StateError('Bildanalyse beendet');
    final done = Completer<Object?>();
    _open[_count] = done;
    _send.send((_count++, job, value));
    return await done.future as R;
  }

  void stop() {
    if (_stopped) return;
    _stopped = true;
    _isolate.kill(priority: Isolate.immediate);
    _port.close();
    for (final job in _open.values) {
      job.completeError(StateError('Bildanalyse beendet'));
    }
    _open.clear();
  }
}

class CameraGate {
  int generation = 0;
  bool saving = false;
  int invalidate() => ++generation;
  bool active(int token) => token == generation;
  bool begin(int token) {
    if (!active(token) || saving) return false;
    saving = true;
    return true;
  }

  // A committed dart still counts across pause/resume. Only the matching
  // camera generation may reuse its frame as a reference.
  Future<T?> write<T extends Object>(
    int token,
    Future<T> Function() save,
  ) async {
    if (!begin(token)) return null;
    try {
      return await save();
    } finally {
      saving = false;
    }
  }
}
