import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'dartboard.dart';
import 'palette.dart';
import 'tally.dart';
import 'vision.dart' show classify, locate;
import 'x01.dart';

/// A hit at a position chosen on the board, in board radii.
Hit placed(Offset at, {DateTime? thrown}) {
  final h = locate(at * 170, HitSource.board), m = h.mark!;
  return Hit(
    h.segment,
    h.multiplier,
    Mark(m.source, x: m.x, y: m.y, at: thrown),
  );
}

/// A correction by keypad. The field is known, a position is not.
Hit retyped(Hit old, Hit field) => Hit(
  field.segment,
  field.multiplier,
  Mark(HitSource.score, at: old.mark?.at),
);

/// Field of the hit at a place in the history, for messages.
String _named(Turn turn, int index) =>
    'Dart ${index - turn.start + 1} · ${turn.darts[index - turn.start].label}';

/// Height that keeps the input below the board reachable on a phone. A board
/// never gains from being taller than it is wide.
double boardHeight(Size body, {required bool aim}) => min(
  max(200.0, min(body.width, 560) - 24),
  aim
      ? (body.height - 330).clamp(260.0, 520.0)
      : (body.height - 485).clamp(210.0, 440.0),
);

/// On a short screen the keypad goes above the board, unless the board is
/// needed for input.
bool boardFirst(Size body, {required bool aim, required int? fixing}) =>
    aim || fixing != null || body.height >= 640;

/// The three darts of a visit. Tapping one corrects it.
class VisitStrip extends StatelessWidget {
  final Turn? turn;
  final String name;
  final int? selected;
  final ValueChanged<int?>? onSelect;
  const VisitStrip(
    this.turn, {
    this.name = '',
    this.selected,
    this.onSelect,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final t = turn;
    final sum = t?.darts.fold(0, (n, h) => n + h.value) ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          t == null || t.open
              ? 'Aktuelle Aufnahme · Dart ${(t?.darts.length ?? 0) + 1} von 3'
              : 'Letzte Aufnahme · $name',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11.5, color: Colors.white60),
        ),
        const SizedBox(height: 3),
        Row(
          children: [
            for (var i = 0; i < 3; i++) Expanded(child: _slot(i)),
            SizedBox(
              width: 52,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  t == null ? '–' : '$sum',
                  semanticsLabel: 'Summe der Aufnahme $sum',
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    color: gold,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _slot(int i) {
    final t = turn;
    final hit = t != null && i < t.darts.length ? t.darts[i] : null;
    final index = hit == null ? null : t!.start + i;
    final active = index != null && index == selected;
    final color = active
        ? Colors.white
        : hit != null && unsure(hit)
        ? gold
        : Colors.white12;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: InkWell(
        key: ValueKey('slot$i'),
        borderRadius: BorderRadius.circular(10),
        onTap: index == null || onSelect == null
            ? null
            : () => onSelect!(active ? null : index),
        child: Container(
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0x66081221),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: color, width: active ? 2 : 1),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              hit?.label ?? '–',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: hit == null ? Colors.white38 : Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The board of a running match with the darts of the shown visit. Positions
/// appear only where one is known, other darts light up their field.
class BoardPanel extends StatefulWidget {
  final Turn? turn;
  final double height;

  /// History index of the dart that is being corrected.
  final int? fixing;
  final ValueChanged<int?> onFix;
  final void Function(int index, Hit hit) onReplace;

  /// Darts are entered by tapping the board.
  final bool aim;
  final ValueChanged<Hit>? onEnter;
  final Flash? flash;
  final List<Hit> hints;
  const BoardPanel({
    required this.turn,
    required this.height,
    required this.fixing,
    required this.onFix,
    required this.onReplace,
    this.aim = false,
    this.onEnter,
    this.flash,
    this.hints = const [],
    super.key,
  });
  @override
  State<BoardPanel> createState() => _BoardPanelState();
}

class _BoardPanelState extends State<BoardPanel> {
  Hit? picked;

  @override
  void didUpdateWidget(BoardPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.flash?.id != widget.flash?.id) picked = null;
  }

  int? get _fixing {
    final i = widget.fixing, t = widget.turn;
    return i != null &&
            t != null &&
            i >= t.start &&
            i < t.start + t.darts.length
        ? i
        : null;
  }

  Widget _banner(String text, String action, VoidCallback run) => Container(
    margin: const EdgeInsets.only(bottom: 4),
    padding: const EdgeInsets.only(left: 12),
    decoration: BoxDecoration(
      color: const Color(0xff3a2d16),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(text, style: const TextStyle(color: gold, fontSize: 13)),
        ),
        TextButton(onPressed: run, child: Text(action)),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final t = widget.turn, fixing = _fixing;
    final darts = t?.darts ?? const <Hit>[];
    final doubt = t == null
        ? -1
        : darts.indexWhere((h) => unsure(h)) == -1
        ? -1
        : t.start + darts.indexWhere((h) => unsure(h));
    final aiming = widget.aim || fixing != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (fixing != null)
          _banner(
            '${_named(t!, fixing)} korrigieren: Stelle am Board antippen oder Taste wählen.',
            'Abbrechen',
            () => widget.onFix(null),
          )
        else if (doubt >= 0)
          _banner(
            'Unsicherer Kamera-Treffer: ${_named(t!, doubt)}',
            'Korrigieren',
            () => widget.onFix(doubt),
          ),
        SizedBox(
          height: widget.height,
          child: Stack(
            children: [
              Positioned.fill(
                child: Dartboard(
                  use: aiming ? BoardUse.aim : BoardUse.orbit,
                  label:
                      'Dartboard${darts.isEmpty ? "" : " mit ${darts.map((h) => h.label).join(", ")}"}',
                  flash: widget.flash,
                  selected: fixing,
                  hints: widget.hints,
                  pegs: [
                    for (final (i, h) in darts.indexed)
                      if (spot(h) case final at?)
                        Peg(
                          at,
                          index: t!.start + i,
                          number: i + 1,
                          color: playerColor(t.player),
                          uncertain: unsure(h),
                          faded: !t.open && fixing == null,
                        ),
                  ],
                  lit: [
                    for (final h in darts)
                      if (spot(h) == null && h.segment > 0) h,
                    if (fixing != null) t!.darts[fixing - t.start],
                    ?picked,
                  ],
                  onAim: (at) {
                    if (fixing != null) {
                      final old = t!.darts[fixing - t.start];
                      widget.onReplace(
                        fixing,
                        placed(at, thrown: old.mark?.at),
                      );
                    } else {
                      widget.onEnter?.call(placed(at));
                    }
                  },
                  onTap: (at, _, peg) {
                    if (peg != null) return widget.onFix(peg);
                    setState(() {
                      final field = at.distance > rim
                          ? null
                          : classify(at * 170);
                      picked = field?.label == picked?.label ? null : field;
                    });
                  },
                ),
              ),
              if (picked case final h? when !aiming)
                Positioned(
                  left: 4,
                  top: 0,
                  child: IgnorePointer(
                    child: Chip(
                      label: Text('Feld ${h.label} · ${h.value}'),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Switches between keypad and board input.
class InputSwitch extends StatelessWidget {
  final bool aim;
  final ValueChanged<bool> onChanged;
  const InputSwitch(this.aim, this.onChanged, {super.key});
  @override
  Widget build(BuildContext context) => IconButton.filledTonal(
    tooltip: aim ? 'Mit Tasten eingeben' : 'Am Board eingeben',
    onPressed: () => onChanged(!aim),
    icon: Icon(aim ? Icons.dialpad : Icons.touch_app_outlined),
  );
}

const shiftsLaterDarts =
    'So würden spätere Darts verschoben. Bitte mit Undo zurücknehmen und neu eingeben.';
const aimHelp =
    'Antippen oder ziehen: Das Fadenkreuz über dem Finger zeigt das Feld.';
