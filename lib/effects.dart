import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'palette.dart';
import 'x01.dart';

enum Cheer { maximum, checkout, bust }

typedef CheerCue = ({int id, Cheer cheer, String name});

/// What the visit completed after [visitsBefore] earns, if anything.
Cheer? cheerOf(Game g, int visitsBefore) {
  if (g.visits.length <= visitsBefore) return null;
  final v = g.visits[visitsBefore];
  if (v.checkout) return Cheer.checkout;
  if (v.bust) return Cheer.bust;
  return v.score == 180 ? Cheer.maximum : null;
}

/// Celebrates 180, checkout and bust above [child]. It never takes input, so
/// the next dart can be entered at once. With reduced motion only a still
/// banner appears.
class CheerOverlay extends StatefulWidget {
  final CheerCue? cue;
  final Widget child;
  const CheerOverlay({required this.cue, required this.child, super.key});
  @override
  State<CheerOverlay> createState() => _CheerOverlayState();
}

class _CheerOverlayState extends State<CheerOverlay>
    with SingleTickerProviderStateMixin {
  // The banner must stay readable when the system shortens animations.
  late final run = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
    animationBehavior: AnimationBehavior.preserve,
    value: 1,
  );

  @override
  void didUpdateWidget(CheerOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.cue == null) {
      run.value = 1;
    } else if (widget.cue!.id != oldWidget.cue?.id) {
      run.forward(from: 0);
    }
  }

  @override
  void dispose() {
    run.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: run,
              builder: (context, _) {
                final cue = widget.cue, t = run.value;
                if (cue == null || t >= 1) return const SizedBox();
                return _banner(cue, t, still);
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _banner(CheerCue cue, double t, bool still) {
    final (text, color) = switch (cue.cheer) {
      Cheer.maximum => ('180!', gold),
      Cheer.checkout => ('CHECKOUT', mint),
      Cheer.bust => ('BUST', const Color(0xffff7d66)),
    };
    final fade = still ? 1.0 : min(1.0, min(t / .08, (1 - t) / .2));
    var scale = 1.0;
    var shake = 0.0;
    if (!still) {
      scale = .6 + .4 * Curves.easeOutBack.transform(min(1, t / .3));
      if (cue.cheer == Cheer.bust) shake = 14 * sin(t * 38) * max(0, .6 - t);
    }
    return Semantics(
      liveRegion: true,
      label: '$text ${cue.name}',
      excludeSemantics: true,
      child: Opacity(
        opacity: fade.clamp(0, 1),
        child: CustomPaint(
          painter: still ? null : _Burst(cue.cheer, t, color),
          child: Align(
            alignment: const Alignment(0, -.35),
            child: Transform.translate(
              offset: Offset(shake, 0),
              child: Transform.scale(
                scale: scale,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xee081221),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: color, width: 2),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FittedBox(
                        child: Text(
                          text,
                          style: TextStyle(
                            color: color,
                            fontSize: 44,
                            letterSpacing: 3,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      Text(cue.name, overflow: TextOverflow.ellipsis),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Burst extends CustomPainter {
  final Cheer cheer;
  final double t;
  final Color color;
  _Burst(this.cheer, this.t, this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final centre = Offset(size.width / 2, size.height * .325);
    if (cheer == Cheer.bust) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()..color = color.withValues(alpha: .22 * max(0, 1 - 2 * t)),
      );
      return;
    }
    final grow = Curves.easeOutCubic.transform(t);
    for (var i = 0; i < (cheer == Cheer.maximum ? 44 : 28); i++) {
      // Fixed pattern, the same every time.
      final a = i * 2.39996, reach = 90 + (i * 53 % 130);
      final p =
          centre +
          Offset.fromDirection(a, grow * reach) +
          Offset(0, 90 * t * t);
      canvas.drawCircle(
        p,
        (2 + i % 4) * (1 - t),
        Paint()..color = [color, mint, gold, Colors.white][i % 4],
      );
    }
    if (cheer == Cheer.checkout) {
      for (final delay in [0.0, .15]) {
        final r = ((t - delay) / .6).clamp(0.0, 1.0);
        canvas.drawCircle(
          centre,
          40 + 150 * r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..color = color.withValues(alpha: 1 - r),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Burst old) => old.t != t;
}
