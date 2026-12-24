import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';

import 'capture.dart';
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
  int selected = 0, last = -1000, accepted = 0;
  CameraController? camera;
  ui.Image? preview;
  Frame? frame;
  String? error;
  String message = 'Board ausrichten · 20 oben';
  String key = '';
  List<Offset> anchors = [];
  Calibration? grid;
  Detector? detector;
  Offset? tip;
  double? confidence;
  bool automatic = false, manual = false, clear = false, processing = false;
  final pending = PendingThrow();
  final booked = <Offset>[];
  int? adjusting;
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

  void reset() {
    gate.invalidate();
    booked.clear();
    detector = null;
    tip = null;
    pending.cancel();
    manual = false;
    clear = false;
    automatic = false;
    adjusting = null;
  }

  void restart() {
    reset();
    final token = gate.generation;
    preview?.dispose();
    preview = null;
    frame = null;
    anchors = [];
    grid = null;
    error = null;
    message = 'Board ausrichten · 20 oben';
    if (mounted) setState(() {});
    queue = queue.then((_) async {
      await closeCamera();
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
        final desc = cameras[selected];
        final c = CameraController(
          desc,
          ResolutionPreset.medium,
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
    queue = queue.then((_) => closeCamera());
    preview?.dispose();
    super.dispose();
  }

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
      final f = convertFrame(image, rotation);
      final id =
          'camera/v1/${desc.name}/${image.width}x${image.height}/$rotation';
      if (frame == null) {
        key = id;
        final saved = await widget.store.pref(key);
        if (!mounted || !gate.active(token)) return;
        if (saved['points'] is List) {
          try {
            final points = [
              for (final p in saved['points']) Offset(p[0], p[1]),
            ];
            grid = Calibration(points);
            anchors = points;
            message = 'Gespeichertes Raster prüfen';
          } catch (_) {
            grid = null;
            anchors = [];
          }
        }
      } else if (key != id) {
        restart();
        return;
      }
      final ready = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        f.rgba,
        f.w,
        f.h,
        ui.PixelFormat.rgba8888,
        ready.complete,
      );
      final next = await ready.future;
      if (!mounted || !gate.active(token) || gate.saving) {
        next.dispose();
        return;
      }
      preview?.dispose();
      preview = next;
      frame = f;
      bool due = false;
      if (detector != null && !manual) {
        final found = detector!.observe(f);
        if (found == null || tip == null || (found.tip - tip!).distance > 2) {
          pending.cancel();
        }
        tip = found?.tip;
        confidence = found?.confidence;
        clear =
            found != null &&
            found.clear &&
            grid!.safe(found.tip) &&
            booked.every((p) => (p - found.tip).distance > 8);
        if (!clear || !automatic) {
          pending.cancel();
        } else {
          due = pending.ready(
            last,
            found!.tip,
            classify(grid!.board(found.tip)).label,
          );
        }
      }
      setState(() {});
      if (due && ModalRoute.of(context)?.isCurrent == true) {
        await commit(token);
      }
    } catch (e) {
      fail(e, token);
    } finally {
      processing = false;
    }
  }

  void edit(List<Offset> points) {
    automatic = false;
    detector = null;
    tip = null;
    manual = false;
    pending.cancel();
    clear = false;
    anchors = points;
    grid = null;
    adjusting = null;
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

  void tap(Offset p) {
    if (detector != null) {
      manual = true;
      tip = p;
      pending.cancel();
      clear = false;
      return;
    }
    if (adjusting != null) {
      edit([...anchors]..[adjusting!] = p);
    } else if (anchors.length < 4) {
      edit([...anchors, p]);
    }
  }

  Future<void> arm() async {
    final token = gate.generation;
    if (!gate.begin(token)) return;
    setState(() {});
    try {
      await widget.store.put(key, {
        'points': [
          for (final p in anchors) [p.dx, p.dy],
        ],
      });
      if (mounted && gate.active(token)) {
        detector = Detector(frame!);
        message = 'Bereit · nacheinander werfen';
      }
    } catch (_) {
      message = 'Kalibrierung konnte nicht gespeichert werden';
    } finally {
      gate.saving = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> commit(int token) async {
    if (!mounted ||
        ModalRoute.of(context)?.isCurrent != true ||
        tip == null ||
        detector == null ||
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
    final reference = frame!;
    setState(() {
      pending.cancel();
      tip = null;
      manual = false;
      clear = false;
    });
    Receipt receipt;
    try {
      receipt =
          await gate.write(token, () => widget.submit(h)) ?? Receipt.failed;
    } catch (_) {
      receipt = Receipt.failed;
    }
    if (!mounted) return;
    if (receipt == Receipt.failed) {
      setState(() {
        detector = null;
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
    if (gate.active(token)) {
      booked.add(position);
      detector = Detector(reference);
      message = '${h.label} gespeichert · nächster Dart';
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final f = frame;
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
            absorbing: gate.saving,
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
                        : detector == null && anchors.length < 4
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
                            onTapUp: (e) => setState(
                              () => tap(e.localPosition * (f.w / box.maxWidth)),
                            ),
                            child: CustomPaint(
                              foregroundPainter: _Overlay(
                                f.w,
                                anchors,
                                grid,
                                tip,
                              ),
                              child: RawImage(image: preview, fit: BoxFit.fill),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (detector == null) ...[
                    Wrap(
                      children: [
                        TextButton(
                          onPressed: () => setState(() {
                            final found = f.locate();
                            edit(found);
                            if (found.isEmpty) {
                              message = 'Ring unklar · manuell markieren';
                            }
                          }),
                          child: const Text('Ring suchen'),
                        ),
                        for (int i = 0; i < anchors.length; i++)
                          TextButton(
                            onPressed: () => setState(() => adjusting = i),
                            child: Text('D${numbers[i]}'),
                          ),
                      ],
                    ),
                    if (grid != null)
                      FilledButton(
                        onPressed: arm,
                        child: const Text(
                          'Raster bestätigen · Referenz setzen',
                        ),
                      ),
                    const Text(
                      'Gerät fixieren. Außenkante der vier Doppel markieren. Vor dem Wurf bestätigen.',
                    ),
                  ] else ...[
                    if (hit != null)
                      FilledButton(
                        onPressed: () => commit(gate.generation),
                        child: Text('${hit.label} · ${hit.value} übernehmen'),
                      ),
                    Text(
                      manual
                          ? 'Manuell korrigiert'
                          : hit == null
                          ? 'Spitze zum Korrigieren antippen'
                          : pending.start != null
                          ? 'Automatische Übernahme nach 1,8 s'
                          : clear
                          ? 'Treffer prüfen'
                          : 'Unsicher · bitte bestätigen',
                    ),
                    if (hit != null)
                      TextButton(
                        onPressed: () => setState(() {
                          tip = null;
                          pending.cancel();
                          manual = false;
                          detector = Detector(f);
                        }),
                        child: const Text('Verwerfen · neue Referenz'),
                      ),
                    SwitchListTile(
                      title: const Text('Automatisch buchen'),
                      subtitle: const Text(
                        'Experimentell · Doppel, Triple und Miss immer bestätigen.',
                      ),
                      value: automatic,
                      onChanged: (v) => setState(() {
                        automatic = v;
                        pending.cancel();
                      }),
                    ),
                  ],
                  TextButton(
                    onPressed: () => setState(() => edit([])),
                    child: const Text('Neu kalibrieren'),
                  ),
                ],
                if (gate.saving) const LinearProgressIndicator(),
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
  final List<Offset> points;
  final Calibration? grid;
  final Offset? tip;
  _Overlay(this.width, this.points, this.grid, this.tip);
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / width);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = Colors.tealAccent;
    final g = grid;
    if (g != null) {
      for (final r in [6.35, 15.9, 99.0, 107.0, 162.0, 170.0]) {
        final path = Path()
          ..addPolygon([
            for (int i = 0; i < 100; i++)
              g.image(Offset.fromDirection(i * pi / 50, r)),
          ], true);
        canvas.drawPath(path, pen);
      }
      for (int i = 0; i < 20; i++) {
        final a = pi * (i + .5) / 10;
        canvas.drawLine(
          g.image(Offset.fromDirection(a, 16)),
          g.image(Offset.fromDirection(a, 170)),
          pen,
        );
      }
    }
    for (final (i, p) in points.indexed) {
      final label = TextPainter(
        text: TextSpan(
          text: '${_BoardState.numbers[i]}',
          style: const TextStyle(
            color: Colors.white,
            backgroundColor: Colors.black,
            fontSize: 14,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, p + const Offset(3, 3));
      label.dispose();
      canvas.drawCircle(p, 3, pen);
    }
    if (tip != null) {
      canvas.drawCircle(
        tip!,
        6,
        pen
          ..color = Colors.amber
          ..strokeWidth = 3,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Overlay old) =>
      old.grid != grid || old.tip != tip || old.points != points;
}
