import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';

import 'capture.dart';
import 'scan.dart';
import 'vision.dart';
import 'store.dart' show Store, LocalData;
import 'x01.dart';

Hit project(Offset center, Offset top, Offset point) {
  final axis = top - center;
  if (axis.distance < 30) throw ArgumentError('Kalibrierung zu klein');
  final v = point - center;
  return classify(
    Offset(v.dx * -axis.dy + v.dy * axis.dx, v.dx * -axis.dx - v.dy * axis.dy) *
        (170 / axis.distanceSquared),
  );
}

enum Receipt { next, end, failed }

typedef Submit = Future<Receipt> Function(Hit);
Future<void> board(BuildContext context, Store store, Submit submit) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => Board(store, submit)),
    );

class Board extends StatefulWidget {
  final Store store;
  final Submit submit;
  final Future<List<CameraDescription>> Function() discover;
  const Board(
    this.store,
    this.submit, {
    super.key,
    this.discover = availableCameras,
  });
  @override
  State<Board> createState() => _BoardState();
}

class _BoardState extends State<Board> with WidgetsBindingObserver {
  final gate = CameraGate();
  final clock = Stopwatch()..start();
  Future<void> queue = Future.value();
  List<CameraDescription> cameras = [];
  int selected = 0, last = -1000, accepted = 0, shots = 0;
  CameraController? camera;
  Worker? worker;
  ui.Image? preview;
  Look? view;
  String? error;
  String message = 'Board ausrichten · 20 oben';
  String key = '';

  // Calibration. [fit] is null while only four points are marked by hand.
  List<Offset> anchors = [];
  Calibration? grid;
  Fit? fit;
  int? adjusting, picked;

  // Scanning.
  Armed? armed;
  Sighting? sighting;
  Offset? tip;
  double? confidence;
  bool automatic = false, manual = false, clear = false;
  bool processing = false, searching = false;
  final pending = PendingThrow();
  bool foreground = true;
  static const numbers = [20, 6, 3, 11];
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    restart();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = state == AppLifecycleState.resumed;
    if (active == foreground) return;
    foreground = active;
    restart();
  }

  /// Ends everything that belongs to the current camera session.
  void reset() {
    gate.invalidate();
    halt();
  }

  /// Ends scanning. Pictures keep coming.
  void halt() {
    armed = null;
    sighting = null;
    release();
    automatic = false;
    adjusting = null;
    picked = null;
  }

  /// Drops the current proposal.
  void release() {
    tip = null;
    confidence = null;
    manual = false;
    clear = false;
    pending.cancel();
  }

  void restart() {
    reset();
    final token = gate.generation;
    preview?.dispose();
    preview = null;
    view = null;
    anchors = [];
    grid = null;
    fit = null;
    error = null;
    message = 'Board ausrichten · 20 oben';
    if (mounted) setState(() {});
    queue = queue.then((_) async {
      await closeCamera();
      try {
        await worker?.run(Lab.rest, true);
      } on StateError {
        worker = null; // The isolate has ended, start a new one below.
      }
      if (!mounted || !foreground || !gate.active(token)) return;
      try {
        if (cameras.isEmpty) {
          final devices = await widget.discover();
          if (!mounted || !gate.active(token)) return;
          cameras = devices.toList();
          cameras.sort(
            (a, b) => a.lensDirection.index.compareTo(b.lensDirection.index),
          );
          if (cameras.isEmpty) {
            throw const FormatException('Keine Kamera gefunden');
          }
          final back = cameras.indexWhere(
            (c) => c.lensDirection == CameraLensDirection.back,
          );
          selected = max(0, back);
        }
        if (worker == null) {
          final started = await Worker.start();
          if (!mounted) return started.stop();
          worker = started;
        }
        final desc = cameras[selected];
        final c = CameraController(
          desc,
          ResolutionPreset.high,
          enableAudio: false,
          imageFormatGroup: Platform.isIOS
              ? ImageFormatGroup.bgra8888
              : ImageFormatGroup.yuv420,
        );
        camera = c;
        await c.initialize();
        if (!mounted || !gate.active(token)) return;
        await c.startImageStream((image) => receive(image, c, token));
      } catch (e) {
        fail(e, token);
      }
    });
  }

  Future<void> closeCamera() async {
    final c = camera;
    camera = null;
    if (c == null) return;
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
    } catch (_) {}
    try {
      await c.dispose();
    } catch (_) {}
  }

  void fail(Object e, int token) {
    if (!mounted || !gate.active(token)) return;
    reset();
    setState(
      () => error = e is CameraException && e.code.startsWith('CameraAccess')
          ? 'Kamerazugriff in den Systemeinstellungen erlauben.'
          : e is FormatException
          ? e.message
          : 'Kamera nicht verfügbar. Manuelle Eingabe bleibt möglich.',
    );
    queue = queue.then((_) => closeCamera());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    gate.invalidate();
    queue = queue.then((_) async {
      await closeCamera();
      worker?.stop();
    });
    preview?.dispose();
    super.dispose();
  }

  /// At most ten pictures per second and never more than one at a time. The
  /// camera drops everything in between, so no backlog can build up.
  Future<void> receive(CameraImage image, CameraController c, int token) async {
    if (!mounted ||
        !gate.active(token) ||
        processing ||
        gate.saving ||
        clock.elapsedMilliseconds - last < 100) {
      return;
    }
    processing = true;
    last = clock.elapsedMilliseconds;
    try {
      final desc = c.description;
      final rotation = Platform.isIOS ? 0 : desc.sensorOrientation;
      final id =
          'camera/v2/${desc.name}/${image.width}x${image.height}/$rotation';
      if (view != null && key != id) {
        restart();
        return;
      }
      final next = await worker!.run(Lab.look, (
        ++shots,
        pack(image, rotation),
      ));
      if (!mounted || !gate.active(token) || gate.saving) return;
      final ready = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        next.rgba.materialize().asUint8List(),
        next.w,
        next.h,
        ui.PixelFormat.rgba8888,
        ready.complete,
      );
      final picture = await ready.future;
      if (!mounted || !gate.active(token) || gate.saving) {
        picture.dispose();
        return;
      }
      final first = view == null;
      preview?.dispose();
      preview = picture;
      view = next;
      key = id;
      final due = follow(armed == null ? null : next.sighting);
      setState(() {});
      if (first) await recall(token);
      if (due && mounted && ModalRoute.of(context)?.isCurrent == true) {
        await commit(token);
      }
    } catch (e) {
      fail(e, token);
    } finally {
      processing = false;
    }
  }

  /// Takes over the result of both scans. True when a dart may be booked.
  bool follow(Sighting? next) {
    sighting = next;
    if (next == null) return false;
    if (next.phase == Phase.moved) {
      halt();
      anchors = [];
      grid = null;
      fit = null;
      message = 'Kamera oder Board bewegt · neu kalibrieren';
      return false;
    }
    if (manual) return false;
    final dart = next.dart;
    if (dart == null) {
      release();
      return false;
    }
    if (tip == null || (dart.tip - tip!).distance > 2) pending.cancel();
    tip = dart.tip;
    confidence = dart.confidence;
    clear = certain(next, grid!);
    if (!clear || !automatic) {
      pending.cancel();
      return false;
    }
    return pending.ready(last, dart.tip, classify(grid!.board(dart.tip)).label);
  }

  /// Offers the saved mapping, checked against the first picture.
  Future<void> recall(int token) async {
    final saved = await widget.store.pref(key);
    if (!mounted || !gate.active(token) || saved.isEmpty) return;
    final List<Offset> old;
    Fit? before;
    try {
      final w = view!.w;
      Offset point(List p) => Offset(p[0] * w.toDouble(), p[1] * w.toDouble());
      old = [for (final p in saved['anchors']) point(p)];
      before = Fit.solve([
        for (final p in saved['points'])
          (id: p[0], point: point([p[1], p[2]]), manual: p[3]),
      ]);
      Calibration(old);
    } catch (_) {
      return; // Unreadable values, calibrate again.
    }
    final now = await search(before?.grid.anchors() ?? old);
    if (!mounted || !gate.active(token) || armed != null) return;
    setState(() {
      if (now != null) {
        final moved = [
          for (final (i, p) in now.grid.anchors().indexed)
            (p - (before?.grid.anchors() ?? old)[i]).distance,
        ].reduce(max);
        adopt(now);
        message = moved > now.grid.radius * .02
            ? 'Kamera oder Board seit dem letzten Mal bewegt · neu gemessen'
            : 'Gespeichertes Raster passt';
      } else {
        fit = null;
        mark(old);
        message = 'Gespeichertes Raster nicht bestätigt · prüfen';
      }
    });
  }

  /// Measures the board pattern near [near] or searches the whole picture.
  Future<Fit?> search(List<Offset> near) async {
    final token = gate.generation;
    setState(() => searching = true);
    try {
      final result = await worker!.run(Lab.find, (view!.id, near));
      if (!mounted || !gate.active(token)) return null;
      if (near.isEmpty && result.fit == null) mark(result.anchors);
      return result.fit;
    } catch (_) {
      return null;
    } finally {
      searching = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> seek() async {
    halt();
    final token = gate.generation;
    final found = await search([]);
    if (!mounted || !gate.active(token)) return;
    setState(() {
      if (found != null) {
        adopt(found);
      } else {
        fit = null;
        message = anchors.length == 4
            ? 'Ring gefunden, Felder unklar · Punkte korrigieren'
            : 'Board unklar · manuell markieren';
      }
    });
  }

  void adopt(Fit next) {
    fit = next;
    grid = next.grid;
    anchors = next.grid.anchors();
    message = 'Raster und D20 prüfen';
  }

  /// Four outer double centres, set by hand or estimated from the ring.
  void mark(List<Offset> points) {
    halt();
    fit = null;
    grid = null;
    anchors = points;
    message = 'Außenkante mittig · D20, D6, D3, D11';
    if (points.length == 4) {
      try {
        grid = Calibration(points);
        message = 'Raster und D20 prüfen · Punkte einzeln korrigierbar';
      } on FormatException catch (e) {
        message = e.message;
      }
    }
  }

  /// Improves four marks with corners that are visible in the picture.
  Future<void> improve() async {
    if (grid == null) return;
    final token = gate.generation;
    final found = await search(anchors);
    if (mounted && gate.active(token) && found != null) {
      setState(() => adopt(found));
    }
  }

  void tap(Offset p) {
    var measure = false;
    setState(() {
      if (armed != null) {
        release();
        manual = true;
        tip = p;
      } else if (fit != null) {
        nudge(fit!, p);
      } else if (adjusting != null || anchors.length < 4) {
        mark(
          adjusting == null
              ? [...anchors, p]
              : ([...anchors]..[adjusting!] = p),
        );
        measure = grid != null;
      }
    });
    if (measure) improve();
  }

  /// The first tap picks a corner, the next one places it.
  void nudge(Fit f, Offset p) {
    final id = picked;
    if (id == null) {
      final near = f.points.reduce(
        (a, b) => (a.point - p).distance <= (b.point - p).distance ? a : b,
      );
      if ((near.point - p).distance < 24) {
        picked = near.id;
        message = 'Neue Position des Punkts antippen';
      }
      return;
    }
    picked = null;
    final next = f.move(id, p);
    if (next == null) {
      message = 'Punkt passt nicht zum Raster';
      return;
    }
    adopt(next);
    if (next.outliers.contains(id)) {
      message = 'Punkt weicht ab und zählt nicht mit';
    }
  }

  Future<void> start() async {
    final token = gate.generation;
    if (!gate.begin(token)) return;
    setState(() {});
    try {
      final w = view!.w;
      await widget.store.put(key, {
        'anchors': [
          for (final p in anchors) [p.dx / w, p.dy / w],
        ],
        'points': [
          for (final p in fit?.points ?? const <Corner>[])
            [p.id, p.point.dx / w, p.point.dy / w, p.manual],
        ],
      });
    } catch (_) {
      gate.saving = false;
      if (mounted) {
        setState(
          () => message = 'Kalibrierung konnte nicht gespeichert werden',
        );
      }
      return;
    }
    try {
      if (!mounted || !gate.active(token)) return;
      final state = await worker!.run(Lab.arm, (view!.id, grid!));
      if (!mounted || !gate.active(token)) return;
      if (state == Armed.off) {
        message = 'Raster passt nicht mehr zum Bild · neu kalibrieren';
      } else {
        picked = null;
        adjusting = null;
        armed = state;
        message = 'Bereit · nacheinander werfen';
      }
    } catch (e) {
      fail(e, token);
    } finally {
      gate.saving = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> renew() async {
    final token = gate.generation;
    if (!gate.begin(token)) return;
    setState(() {
      release();
      sighting = null;
      message = 'Neue Referenz · nächster Dart';
    });
    try {
      await worker!.run(Lab.discard, view!.id);
    } catch (e) {
      fail(e, token);
    } finally {
      gate.saving = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> commit(int token) async {
    if (!mounted ||
        ModalRoute.of(context)?.isCurrent != true ||
        tip == null ||
        armed == null ||
        gate.saving ||
        !gate.active(token)) {
      return;
    }
    final position = tip!;
    // A corrected tip is a position chosen by hand, not a detection.
    final h = locate(
      grid!.board(position),
      manual ? HitSource.board : HitSource.camera,
      confidence: manual ? null : confidence,
    );
    final picture = view!.id;
    setState(() {
      release();
      sighting = null;
    });
    Receipt receipt;
    Object? lost;
    try {
      receipt =
          await gate.write(token, () async {
            final result = await widget.submit(h);
            // The dart is stored. Until it is part of the reference no other
            // picture may propose it again.
            if (result == Receipt.next && gate.active(token)) {
              try {
                await worker!.run(Lab.accept, (picture, position));
              } catch (e) {
                lost = e;
              }
            }
            return result;
          }) ??
          Receipt.failed;
    } catch (_) {
      receipt = Receipt.failed;
    }
    if (!mounted) return;
    if (receipt == Receipt.failed) {
      setState(() {
        halt();
        message = 'Nicht gespeichert · Spielstand prüfen';
      });
      return;
    }
    accepted++;
    if (receipt == Receipt.end || accepted >= 3) {
      gate.invalidate();
      setState(() {});
      if (ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context);
      return;
    }
    if (lost case final e?) return fail(e, token);
    if (gate.active(token)) {
      message = '${h.label} gespeichert · nächster Dart';
    }
    setState(() {});
  }

  /// What the scans see right now.
  String get status => switch (sighting?.phase) {
    _ when manual => 'Manuell gesetzt',
    Phase.unsettled => 'Bewegung oder unklare Form · steckt ein Dart, Spitze antippen, sonst neue Referenz setzen',
    Phase.light => 'Lichtänderung · warten',
    Phase.hidden => 'Board verdeckt',
    Phase.known => 'Gebuchter Dart hat sich bewegt',
    Phase.gone => 'Gebuchter Dart fehlt · neue Referenz setzen',
    Phase.agreed when pending.start != null =>
      'Beide Scans einig · Übernahme nach 1,8 s',
    Phase.agreed when clear => 'Beide Scans einig · Treffer prüfen',
    Phase.agreed => 'Beide Scans einig · bitte bestätigen',
    Phase.doubtful => 'Unsicher · bitte prüfen',
    _ => 'Spitze zum Korrigieren antippen',
  };

  /// How far the calibration can be trusted.
  String get quality {
    final f = fit;
    if (f == null) {
      return 'Nur vier Punkte · zu wenige Ecken der Ringe messbar. Bewegungen werden nicht erkannt, die Automatik bleibt aus.';
    }
    final off = f.outliers.length;
    return '${f.used} von $cornerCount Ecken gemessen'
        '${off == 0 ? '' : ' · $off verworfen'}'
        ' · mittlere Abweichung ${f.error.toStringAsFixed(1).replaceAll('.', ',')} mm';
  }

  @override
  Widget build(BuildContext context) {
    final f = view;
    final hit = tip == null ? null : classify(grid!.board(tip!));
    return PopScope(
      canPop: !gate.saving,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Kamera · Testbetrieb'),
          actions: [
            if (cameras.length > 1)
              IconButton(
                tooltip: 'Kamera wechseln',
                onPressed: gate.saving
                    ? null
                    : () {
                        selected = (selected + 1) % cameras.length;
                        restart();
                      },
                icon: const Icon(Icons.cameraswitch),
              ),
          ],
        ),
        body: SafeArea(
          child: AbsorbPointer(
            absorbing: gate.saving || searching,
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                if (error != null) ...[
                  Text(error!),
                  TextButton(
                    onPressed: restart,
                    child: const Text('Erneut versuchen'),
                  ),
                ] else if (f == null) ...[
                  const LinearProgressIndicator(),
                  const Text('Kamera startet …'),
                ] else ...[
                  Text(
                    adjusting != null
                        ? 'D${numbers[adjusting!]} antippen'
                        : armed == null && anchors.length < 4
                        ? '$message · Jetzt D${numbers[anchors.length]}'
                        : message,
                  ),
                  Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.sizeOf(context).height * .49,
                      ),
                      child: AspectRatio(
                        aspectRatio: f.w / f.h,
                        child: LayoutBuilder(
                          builder: (_, box) => GestureDetector(
                            onTapUp: (e) =>
                                tap(e.localPosition * (f.w / box.maxWidth)),
                            child: CustomPaint(
                              foregroundPainter: _Overlay(
                                f.w,
                                armed == null && fit == null
                                    ? anchors
                                    : const [],
                                grid,
                                tip,
                                fit: armed == null ? fit : null,
                                picked: picked,
                                scans: manual
                                    ? const []
                                    : [?sighting?.a, ?sighting?.b],
                              ),
                              child: RawImage(image: preview, fit: BoxFit.fill),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (armed == null) ...[
                    Wrap(
                      children: [
                        TextButton(
                          onPressed: seek,
                          child: const Text('Board suchen'),
                        ),
                        if (fit case final now?) ...[
                          TextButton(
                            onPressed: () => setState(() {
                              if (now.turn() case final next?) adopt(next);
                            }),
                            child: const Text('Zwei Felder drehen'),
                          ),
                          if (picked case final id?)
                            TextButton(
                              onPressed: () => setState(() {
                                picked = null;
                                if (now.drop(id) case final next?) {
                                  adopt(next);
                                } else {
                                  message = 'Punkt wird noch gebraucht';
                                }
                              }),
                              child: const Text('Punkt entfernen'),
                            ),
                        ] else
                          for (int i = 0; i < anchors.length; i++)
                            TextButton(
                              onPressed: () => setState(() => adjusting = i),
                              child: Text('D${numbers[i]}'),
                            ),
                      ],
                    ),
                    if (grid != null) ...[
                      Text(quality),
                      FilledButton(
                        onPressed: start,
                        child: const Text(
                          'Raster bestätigen · Referenz setzen',
                        ),
                      ),
                    ],
                    Text(
                      fit == null
                          ? 'Gerät fixieren. Board suchen oder die Außenkante der vier Doppel markieren. Vor dem Wurf bestätigen.'
                          : 'Die Linien müssen auf den Drähten liegen und D20 oben. Zum Nachjustieren einen Punkt und dann seine richtige Stelle antippen.',
                    ),
                  ] else ...[
                    if (hit != null)
                      FilledButton(
                        onPressed: () => commit(gate.generation),
                        child: Text('${hit.label} · ${hit.value} übernehmen'),
                      ),
                    Text(status),
                    if (hit != null && confidence != null)
                      Text(
                        'Konfidenz ${confidence!.toStringAsFixed(2).replaceAll('.', ',')} · Schätzwert, keine Wahrscheinlichkeit',
                      ),
                    TextButton(
                      onPressed: renew,
                      child: Text(
                        hit == null
                            ? 'Neue Referenz setzen'
                            : 'Verwerfen · neue Referenz',
                      ),
                    ),
                    SwitchListTile(
                      title: const Text('Automatisch buchen'),
                      subtitle: Text(
                        armed == Armed.watched
                            ? 'Experimentell · Nur wenn beide Scans einig sind. Doppel, Triple und Miss immer bestätigen.'
                            : 'Zu wenige Ecken der Ringe sichtbar.',
                      ),
                      value: automatic,
                      onChanged: armed == Armed.watched
                          ? (v) => setState(() {
                              automatic = v;
                              pending.cancel();
                            })
                          : null,
                    ),
                  ],
                  TextButton(
                    onPressed: () => setState(() => mark([])),
                    child: const Text('Neu kalibrieren'),
                  ),
                ],
                if (gate.saving || searching) const LinearProgressIndicator(),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Zur manuellen Eingabe'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Overlay extends CustomPainter {
  final int width;
  final List<Offset> points, scans;
  final Calibration? grid;
  final Offset? tip;
  final Fit? fit;
  final int? picked;
  _Overlay(
    this.width,
    this.points,
    this.grid,
    this.tip, {
    this.fit,
    this.picked,
    this.scans = const [],
  });
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / width);
    Paint pen(Color color, [double width = 1]) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = color;
    void label(String text, Offset at) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: const TextStyle(
            color: Colors.white,
            backgroundColor: Colors.black,
            fontSize: 14,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(canvas, at);
      painter.dispose();
    }

    final line = pen(Colors.tealAccent);
    final g = grid;
    if (g != null) {
      for (final r in [6.35, 15.9, 99.0, 107.0, 162.0, 170.0]) {
        final path = Path()
          ..addPolygon([
            for (int i = 0; i < 100; i++)
              g.image(Offset.fromDirection(i * pi / 50, r)),
          ], true);
        canvas.drawPath(path, line);
      }
      for (int i = 0; i < 20; i++) {
        final a = pi * (i + .5) / 10;
        canvas.drawLine(
          g.image(Offset.fromDirection(a, 16)),
          g.image(Offset.fromDirection(a, 170)),
          line,
        );
      }
    }
    if (fit case final f?) {
      for (final p in f.points) {
        final bad = f.outliers.contains(p.id);
        canvas.drawCircle(
          p.point,
          p.id == picked ? 9 : 4,
          pen(
            p.id == picked
                ? Colors.amber
                : bad
                ? Colors.redAccent
                : p.manual
                ? Colors.lightBlueAccent
                : Colors.white,
            2,
          ),
        );
      }
      label('20', f.grid.image(const Offset(0, -190)) - const Offset(8, 9));
    }
    for (final (i, p) in points.indexed) {
      label('${_BoardState.numbers[i]}', p + const Offset(3, 3));
      canvas.drawCircle(p, 3, line);
    }
    for (final p in scans) {
      canvas.drawCircle(p, 3, pen(Colors.lightBlueAccent));
    }
    if (tip != null) canvas.drawCircle(tip!, 6, pen(Colors.amber, 3));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Overlay old) => true;
}
