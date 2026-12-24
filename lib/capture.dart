import 'dart:math';
import 'dart:typed_data';

import 'package:camera/camera.dart';

import 'vision.dart';

typedef Pixels = ({Uint8List bytes, int row, int step});
int read(Pixels p, int x, int y) => p.bytes[y * p.row + x * p.step];

Frame sample(int width, int height, List<Pixels> planes, int rotation) {
  final scale = max(1, (max(width, height) / 540).ceil());
  final w = width ~/ scale, h = height ~/ scale;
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
      if (planes.length == 1) {
        final j = b * p.row + a * p.step;
        f.pixel(i, p.bytes[j + 2], p.bytes[j + 1], p.bytes[j]);
      } else {
        final l = 298 * (read(p, a, b) - 16);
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

// Render these same oriented pixels without front-camera mirroring or cropping.
Frame convertFrame(CameraImage image, int rotation) {
  final bgra = image.format.group == ImageFormatGroup.bgra8888;
  if (!bgra &&
      (image.format.group != ImageFormatGroup.yuv420 ||
          image.planes.length != 3)) {
    throw const FormatException('Kameraformat nicht unterstützt');
  }
  return sample(image.width, image.height, [
    for (final p in image.planes)
      (
        bytes: p.bytes,
        row: p.bytesPerRow,
        step: p.bytesPerPixel ?? (bgra ? 4 : 1),
      ),
  ], rotation);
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
