import 'dart:math';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';

import 'arena.dart';
import 'x01.dart';

Hit project(Offset center, Offset top, Offset point) {
  final axis = top - center;
  if (axis.distance < 30) throw ArgumentError('Kalibrierung zu klein');
  final v = point - center;
  final r = v.distance / axis.distance * 170;
  if (r > 170) return Hit(0);
  if (r <= 6.35) return Hit(25, 2);
  if (r <= 15.9) return Hit(25);
  final n = sectors[((v.direction - axis.direction) * 10 / pi).round() % 20];
  return Hit(
    n,
    r >= 162
        ? 2
        : r >= 99 && r <= 107
        ? 3
        : 1,
  );
}

Future<Hit?> board(BuildContext context) => Navigator.push<Hit>(
  context,
  MaterialPageRoute(builder: (_) => const Board()),
);

class Board extends StatefulWidget {
  const Board({super.key});
  @override
  State<Board> createState() => _BoardState();
}

class _BoardState extends State<Board> with WidgetsBindingObserver {
  CameraController? camera;
  Offset? center, top, point;
  String? error;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    init();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && camera != null) {
      camera!.dispose();
      setState(() {
        camera = null;
        center = top = point = null;
        error = 'Kamera pausiert. Bitte erneut öffnen und kalibrieren.';
      });
    }
  }

  Future<void> init() async {
    try {
      final cameras = await availableCameras();
      if (!mounted) return;
      final c = CameraController(
        cameras.firstWhere((c) => c.lensDirection == CameraLensDirection.back),
        ResolutionPreset.high,
        enableAudio: false,
      );
      camera = c;
      await c.initialize();
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Kamera nicht verfügbar. Zurück zur manuellen Eingabe.',
        );
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    camera?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = camera;
    final h = point == null ? null : project(center!, top!, point!);
    return Scaffold(
      appBar: AppBar(title: const Text('Kamera · manuell')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(14),
          children: [
            const Text(
              'Experimentell · frontal ausrichten und Gerät fixieren. Keine automatische Erkennung.',
            ),
            Text(
              center == null
                  ? '1 · Bullseye antippen'
                  : top == null
                  ? '2 · Außenkante von D20 mittig antippen'
                  : '3 · Dartspitze antippen. Zum Korrigieren erneut tippen.',
            ),
            if (error != null)
              Text(error!)
            else if (c == null || !c.value.isInitialized)
              const LinearProgressIndicator()
            else
              GestureDetector(
                onTapUp: (e) => setState(() {
                  final p = e.localPosition;
                  if (center == null) {
                    center = p;
                  } else if (top == null) {
                    if ((center! - p).distance >= 30) top = p;
                  } else {
                    point = p;
                  }
                }),
                child: Stack(
                  children: [
                    CameraPreview(c),
                    for (final p in [center, top, point])
                      if (p != null)
                        Positioned(
                          left: p.dx - 10,
                          top: p.dy - 10,
                          child: const Icon(
                            Icons.add,
                            color: Colors.amber,
                            size: 20,
                          ),
                        ),
                  ],
                ),
              ),
            if (h != null)
              FilledButton(
                onPressed: () => Navigator.pop(context, h),
                child: Text('${h.label} · ${h.value} übernehmen'),
              ),
            TextButton(
              onPressed: () => setState(() {
                center = null;
                top = null;
                point = null;
              }),
              child: const Text('Neu kalibrieren'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Kamera schließen'),
            ),
          ],
        ),
      ),
    );
  }
}
