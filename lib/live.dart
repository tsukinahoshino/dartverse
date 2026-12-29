import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'arena.dart';
import 'palette.dart';
import 'tally.dart';
import 'x01.dart';

String _number(double v) => v.toStringAsFixed(1).replaceAll('.', ',');

/// Live figures of a running match in a bottom sheet. Deliberately without any
/// picture of where darts landed, that is only shown after the match.
Future<void> showLive(
  BuildContext context, {
  required List<String> names,
  required int turn,
  Game? game,
  Arena? arena,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  backgroundColor: const Color(0xff0d1c30),
  constraints: BoxConstraints(
    maxWidth: 560,
    maxHeight: MediaQuery.sizeOf(context).height * .72,
  ),
  builder: (_) => LiveSheet(names: names, turn: turn, game: game, arena: arena),
);

class LiveSheet extends StatefulWidget {
  final List<String> names;
  final int turn;

  /// The running X01 game. Without one, [arena] supplies simpler figures.
  final Game? game;
  final Arena? arena;
  const LiveSheet({
    required this.names,
    required this.turn,
    this.game,
    this.arena,
    super.key,
  });
  @override
  State<LiveSheet> createState() => _LiveSheetState();
}

class _LiveSheetState extends State<LiveSheet> {
  late int player = widget.turn;

  Widget tile(String label, String value) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
    decoration: BoxDecoration(
      color: panel,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      children: [
        FittedBox(
          child: Text(
            value,
            style: const TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              color: mint,
            ),
          ),
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            style: const TextStyle(fontSize: 11.5, color: Colors.white70),
          ),
        ),
      ],
    ),
  );

  Widget tiles(List<(String, String)> values) => LayoutBuilder(
    builder: (_, box) {
      final width = (box.maxWidth - 16) / 3;
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (label, value) in values)
            SizedBox(width: width, child: tile(label, value)),
        ],
      );
    },
  );

  Widget visit(List<Hit> darts, String result, [Color? color]) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Expanded(child: Text(darts.map((d) => d.label).join('  ·  '))),
        Text(
          result,
          style: TextStyle(fontWeight: FontWeight.bold, color: color),
        ),
      ],
    ),
  );

  List<Widget> match(Game g) {
    final s = Live(g, player);
    return [
      tiles([
        ('Ø 3 Darts', _number(s.average)),
        ('First 9', _number(s.firstNine)),
        ('Höchste Aufnahme', s.visits.isEmpty ? '–' : '${s.highest}'),
        ('100+', '${s.hundred}'),
        ('140+', '${s.oneForty}'),
        ('180er', '${s.maximum}'),
        ('Checkout-Versuche', '${s.tries}'),
        ('Checkout-Quote', s.tries == 0 ? '–' : '${_number(s.checkoutRate)}%'),
        ('Geworfene Darts', '${s.darts}'),
        ('Gewonnene Legs', '${s.legs}'),
        ('Gewonnene Sets', '${s.sets}'),
        ('Legs im Satz', '${g.players[player].legs}'),
      ]),
      const SizedBox(height: 14),
      const Text('Letzte Aufnahmen', style: TextStyle(color: gold)),
      if (s.visits.isEmpty) const Text('Noch keine vollständige Aufnahme'),
      for (final v in s.visits.take(6))
        visit(
          v.darts,
          v.bust
              ? 'Bust · 0'
              : v.checkout
              ? 'Checkout · ${v.score}'
              : '${v.score}',
          v.bust ? const Color(0xffffae93) : null,
        ),
      const SizedBox(height: 10),
      const Text(
        '100+ enthält 140+ und 180. Ein Checkout-Versuch ist ein Dart, mit dem das Finish in einem Wurf möglich war.',
        style: TextStyle(fontSize: 12, color: Colors.white60),
      ),
    ];
  }

  List<Widget> other(Arena a) {
    final visits = <int, List<Hit>>{};
    for (final (i, h) in a.hits.indexed) {
      if (a.places[i].player == player) {
        (visits[a.places[i].visit] ??= []).add(h);
      }
    }
    int sum(List<Hit> darts) => darts.fold(0, (n, h) => n + h.value);
    final totals = visits.values.map(sum);
    return [
      tiles([
        ('Geworfene Darts', '${a.darts[player]}'),
        (
          a.mode.training && a.mode != Mode.free ? 'Treffer' : 'Punkte',
          '${a.scores[player]}',
        ),
        ('Höchste Aufnahme', totals.isEmpty ? '–' : '${totals.reduce(max)}'),
        if (a.mode == Mode.higherLower) ...[
          (
            'Trefferquote',
            a.hitRate(player) == null ? '–' : '${a.hitRate(player)!.round()}%',
          ),
          ('Serie', '${a.streaks[player]}'),
          ('Beste Serie', '${a.bestStreaks[player]}'),
        ],
      ]),
      const SizedBox(height: 14),
      const Text('Letzte Aufnahmen', style: TextStyle(color: gold)),
      if (visits.isEmpty) const Text('Noch kein Dart'),
      for (final darts in visits.values.toList().reversed.take(6))
        visit(darts, '${sum(darts)}'),
    ];
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Live-Statistik', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final (i, name) in widget.names.indexed)
                ChoiceChip(
                  label: Text(name, overflow: TextOverflow.ellipsis),
                  selected: player == i,
                  onSelected: (_) => setState(() => player = i),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (widget.game case final g?)
            ...match(g)
          else
            ...other(widget.arena!),
        ],
      ),
    ),
  );
}
