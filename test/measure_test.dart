import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:camera/camera.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:dartverse/capture.dart';
import 'package:dartverse/scan.dart';
import 'package:dartverse/vision.dart';
import 'package:flutter_test/flutter_test.dart';

import 'synthetic.dart';

/// Measures the recognition on reproducible picture sequences. All pictures
/// are drawn by `synthetic.dart`. The figures say nothing about a real board.

typedef Conditions = ({
  String name,
  Light? light,
  Light? glare,
  List<double> tint,
  double noise,
  bool shadow,
});

Conditions _c(
  String name, {
  Light? light,
  Light? glare,
  List<double> tint = const [1, 1, 1],
  double noise = 2.5,
  bool shadow = false,
}) => (
  name: name,
  light: light,
  glare: glare,
  tint: tint,
  noise: noise,
  shadow: shadow,
);

final conditions = [
  _c('gleichmäßig'),
  _c('Seitenlicht', light: (x, y) => .55 + .5 * x / 360),
  _c('dunkel (50 %)', light: (x, y) => .5),
  _c('hell (125 %)', light: (x, y) => 1.25),
  _c('warmes Licht', tint: const [1.08, 1, .86]),
  _c('starkes Rauschen', noise: 7),
  _c('Dart mit Schlagschatten', shadow: true),
  _c(
    'Reflex auf dem Board',
    glare: (x, y) => .45 * exp(-(pow(x - 140, 2) + pow(y - 200, 2)) / 900),
  ),
];

/// Every sector once with alternating rings, bull, bullseye and misses.
final targets = <Offset>[
  for (int i = 0; i < 20; i++)
    Offset.fromDirection(
      -pi / 2 + i * pi / 10,
      const [135.0, 103.0, 166.0, 60.0][i % 4],
    ),
  const Offset(0, 11), // Single bull.
  const Offset(1, -1), // Bullseye.
  const Offset(-9, -6),
  for (final turn in [.3, 2.2, 4.4]) Offset.fromDirection(turn, 195),
];

/// A dart whose flight stays inside the picture.
Dart? _dart(Camera camera, Offset tip, int i, bool shadow) {
  for (int k = 0; k < 12; k++) {
    final angle = 1.2 + ((i + k) % 12) * pi / 6;
    final end = camera.image(tip) + Offset.fromDirection(angle, 120);
    if (const Rect.fromLTRB(12, 12, 348, 468).contains(end)) {
      return Dart(tip, angle: angle, shadow: shadow ? angle + .8 : null);
    }
  }
  return null;
}

double _at(List<double> sorted, double q) =>
    sorted[(q * (sorted.length - 1)).round()];

String _percent(int part, int all) =>
    '${(100 * part / all).toStringAsFixed(1)} %';

void main() {
  final scenes = [Scene(const Camera()), Scene(Camera.oblique)];

  test('recognition rate and position deviation', () {
    int all = 0, found = 0, right = 0, sure = 0, sureWrong = 0;
    final deviations = <double>[], pictures = <int>[];
    final report = StringBuffer(
      '\nBedingung | angeboten | Feld richtig | sicher | sicher und falsch\n',
    );
    for (final (c, condition) in conditions.indexed) {
      int n = 0, f = 0, r = 0, s = 0, w = 0;
      for (final (i, target) in targets.indexed) {
        final scene = scenes[(i + c) % 2];
        final dart = _dart(scene.camera, target, i, condition.shadow);
        if (dart == null) continue;
        final scanner = scene.scanner();
        Sighting? seen;
        for (int k = 0; k < 8; k++) {
          seen = scanner.observe(
            scene.studio.shoot(
              darts: [dart],
              light: condition.light,
              glare: condition.glare,
              tint: condition.tint,
              noise: condition.noise,
              seed: 1000 * c + 20 * i + k,
            ),
          );
          if (seen.dart != null) {
            pictures.add(k + 1);
            break;
          }
        }
        n++;
        if (seen?.dart == null) continue;
        f++;
        final ok = scene.label(seen!.dart!.tip) == classify(target).label;
        if (ok) r++;
        deviations.add((scene.grid.board(seen.dart!.tip) - target).distance);
        if (certain(seen, scene.grid)) {
          s++;
          if (!ok) w++;
        }
      }
      report.writeln('${condition.name} | $f/$n | $r/$n | $s/$n | $w');
      all += n;
      found += f;
      right += r;
      sure += s;
      sureWrong += w;
    }
    deviations.sort();
    pictures.sort();
    report
      ..writeln(
        'Gesamt: $all Würfe, angeboten ${_percent(found, all)}, '
        'Feld richtig ${_percent(right, all)}, sicher ${_percent(sure, all)}, '
        'sicher und falsch $sureWrong',
      )
      ..writeln(
        'Positionsabweichung in mm: Median ${_at(deviations, .5).toStringAsFixed(2)}, '
        '95 % ${_at(deviations, .95).toStringAsFixed(2)}, '
        'Maximum ${deviations.last.toStringAsFixed(1)}',
      )
      ..writeln(
        'Bilder bis zum Angebot: Median ${pictures[pictures.length ~/ 2]}, '
        'Maximum ${pictures.last}',
      );
    printOnFailure('$report');
    stdout.writeln(report);
    // Floors against regressions, well below the measured values.
    expect(right / all, greaterThan(.7));
    expect(sureWrong, 0);
  });

  test('false alarms without any dart', () {
    final random = Random(11);
    Light reflection() {
      final x0 = 100 + random.nextDouble() * 160,
          y0 = 140 + random.nextDouble() * 190,
          wide = 20 + random.nextDouble() * 2500,
          high = 300 + random.nextDouble() * 2000,
          strength = .25 + random.nextDouble() * .5;
      return (x, y) =>
          strength * exp(-pow(x - x0, 2) / wide - pow(y - y0, 2) / high);
    }

    final spots = [for (int i = 0; i < 20; i++) reflection()];
    final groups =
        <
          String,
          List<({Light? Function(int) light, Light? glare, Rect? hand})>
        >{
          'wandernde Schatten': [
            for (final (speed, soft) in [
              (6, 40.0),
              (9, 25.0),
              (14, 3.0),
              (22, 8.0),
            ])
              (
                light: (i) =>
                    shade(.45, side: (x, y) => i * speed - x, soft: soft),
                glare: null,
                hand: null,
              ),
          ],
          'ruhende Schattenkante': [
            for (final at in [110.0, 160.0, 210.0, 260.0])
              (
                light: (_) => shade(.45, side: (x, y) => at - x + y * .2),
                glare: null,
                hand: null,
              ),
          ],
          'Belichtungswechsel': [
            for (final to in [.6, .75, 1.2, 1.35])
              (
                light: (i) =>
                    (x, y) => 1 + (to - 1) * min(1, i / 3),
                glare: null,
                hand: null,
              ),
          ],
          'Reflexe': [
            for (final spot in spots)
              (light: (_) => null, glare: spot, hand: null),
          ],
          'Hand vor dem Board': [
            for (final x in [80.0, 140.0, 200.0, 250.0])
              (
                light: (_) => null,
                glare: null,
                hand: Rect.fromLTWH(x, 180, 60, 130),
              ),
          ],
        };
    final report = StringBuffer(
      '\nStörung ohne Dart | Folgen | mit Angebot | als sicher gebucht\n',
    );
    int all = 0, offered = 0, booked = 0;
    for (final MapEntry(key: name, value: cases) in groups.entries) {
      int o = 0, b = 0;
      for (final (n, c) in cases.indexed) {
        final scene = scenes[n % 2];
        final scanner = scene.scanner();
        bool anyOffer = false, anySure = false;
        for (int i = 0; i < 16; i++) {
          final s = scanner.observe(
            scene.studio.shoot(
              light: c.light(i),
              glare: c.glare,
              covers: [?c.hand],
              seed: 50 * n + i,
            ),
          );
          if (s.dart != null) anyOffer = true;
          if (certain(s, scene.grid)) anySure = true;
        }
        if (anyOffer) o++;
        if (anySure) b++;
      }
      report.writeln('$name | ${cases.length} | $o | $b');
      all += cases.length;
      offered += o;
      booked += b;
    }
    report.writeln(
      'Gesamt: $all Folgen, Fehlalarm als Vorschlag ${_percent(offered, all)}, '
      'fälschlich als sicher $booked',
    );
    stdout.writeln(report);
    expect(booked, 0);
    expect(offered / all, lessThan(.2));
  });

  test('latency, picture rate and memory', () {
    final studio = Studio(const Camera(center: Offset(180, 310)), h: 640);
    final empty = studio.shoot();
    final watch = Stopwatch()..start();
    final grid = Fit.refine(empty, empty.locate())!.grid;
    final calibration = watch.elapsedMicroseconds / 1000;
    final frames = [
      for (int i = 0; i < 12; i++)
        studio.shoot(darts: [const Dart(Offset(40, -60))], seed: i),
    ];

    // A 1280x720 sensor picture as Android delivers it.
    CameraImagePlane plane(int length, int row) => CameraImagePlane(
      bytes: Uint8List(length)..fillRange(0, length, 128),
      bytesPerRow: row,
      bytesPerPixel: 1,
    );
    final sensor = CameraImage.fromPlatformInterface(
      CameraImageData(
        format: const CameraImageFormat(ImageFormatGroup.yuv420, raw: 35),
        width: 1280,
        height: 720,
        planes: [
          plane(1280 * 720, 1280),
          plane(640 * 360, 640),
          plane(640 * 360, 640),
        ],
      ),
    );

    List<double> time(int runs, void Function(int i) work) {
      final result = <double>[];
      for (int i = 0; i < runs; i++) {
        final t = Stopwatch()..start();
        work(i);
        result.add(t.elapsedMicroseconds / 1000);
      }
      return result..sort();
    }

    final scanner = Scanner(empty, grid);
    time(30, (i) => scanner.observe(frames[i % 12])); // Warm up.
    final memory = ProcessInfo.currentRss;
    final analysis = time(300, (i) => scanner.observe(frames[i % 12]));
    final grown = ProcessInfo.currentRss - memory;
    final convert = time(60, (_) => pack(sensor, 90));

    String line(List<double> t) =>
        'Median ${_at(t, .5).toStringAsFixed(1)} ms, '
        '95 % ${_at(t, .95).toStringAsFixed(1)} ms';
    stdout.writeln(
      '\nRechner: ${Platform.numberOfProcessors} Kerne ${Platform.operatingSystem}, JIT, kein Telefon\n'
      'Kalibrierung suchen und messen: ${calibration.toStringAsFixed(0)} ms\n'
      'Bildumwandlung 1280x720: ${line(convert)}\n'
      'Beide Scans je Bild (360x640): ${line(analysis)}\n'
      'Rechnerisch möglich: ${(1000 / (_at(analysis, .5) + _at(convert, .5))).toStringAsFixed(0)} Bilder/s '
      '(die App wertet höchstens 10 je Sekunde aus)\n'
      'Speicherzuwachs über 300 Bilder: ${(grown / 1048576).toStringAsFixed(1)} MB, '
      'Prozessmaximum ${(ProcessInfo.maxRss / 1048576).toStringAsFixed(0)} MB (gesamter Testprozess)\n',
    );
    // A leak of one picture per pass would exceed this many times.
    expect(grown, lessThan(150 * 1048576));
  });
}
