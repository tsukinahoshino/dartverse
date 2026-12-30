import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'arena.dart';
import 'store.dart' as local;
import 'palette.dart';
import 'score.dart';
import 'x01.dart';
import 'heatmap.dart';
import 'tally.dart';

class Trends extends StatefulWidget {
  final local.Store store;
  final List<local.Profile> people;
  const Trends(this.store, this.people, {super.key});
  @override
  State<Trends> createState() => _TrendsState();
}

class _TrendsState extends State<Trends> {
  late String id = widget.people.first.id;
  String mode = 'X01';
  int days = 0;
  late final data = (widget.store.games(), widget.store.sessions()).wait;
  bool recent(String date) =>
      days == 0 ||
      DateTime.parse(date)
          .isAfter(DateTime.now().subtract(Duration(days: days)));
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Entwicklung')),
    body: FutureBuilder(
      future: data,
      builder: (_, snapshot) {
        if (!snapshot.hasData) {
          return Center(child: Text(snapshot.hasError ? 'Lesefehler' : '…'));
        }
        final (games, sessions) = snapshot.data!;
        final rows = <({String date, double value, String label})>[];
        // The person's darts in completed games, for the analysis.
        final shots = <Throw>[];
        final played = <String>[];
        void collect(String label, List<Throw> darts, int index) {
          final own = [
            for (final d in darts)
              if (d.player == index)
                (
                  player: 0,
                  match: played.length,
                  leg: d.leg,
                  visit: d.visit,
                  dart: d.dart,
                  hit: d.hit,
                ),
          ];
          if (own.isEmpty) return;
          shots.addAll(own);
          played.add(label);
        }

        final total = Player().totals;
        int best = 0, sets = 0;
        void add(Game g) {
          final index = g.rules.ids.indexOf(id);
          if (index < 0) return;
          final p = g.players[index];
          sets += p.sets;
          for (final k in total.keys) {
            total[k] = total[k]! + p.totals[k]!;
          }
          for (final v in g.visits) {
            if (v.player == index && v.checkout) best = max(best, v.score);
          }
        }

        if (mode == 'X01') {
          for (final m in games) {
            final g = m.game;
            if (g.winner == null ||
                !recent(m.created) ||
                !g.rules.ids.contains(id)) {
              continue;
            }
            add(g);
            collect(
              '${m.created.substring(0, 10)} · ${g.rules.start}',
              throwsOf(g.history, g.places),
              g.rules.ids.indexOf(id),
            );
            rows.add((
              date: m.created,
              value: g.players[g.rules.ids.indexOf(id)].avg,
              label: g.rules.solo
                  ? 'Ø Solo'
                  : 'Ø ${g.rules.ids[g.winner!] == id ? "Sieg" : "Niederlage"}',
            ));
          }
        } else {
          for (final s in sessions) {
            final a = s.arena;
            if (a.mode.label != mode ||
                !recent(s.created) ||
                !a.done ||
                !a.ids.contains(id)) {
              continue;
            }
            final i = a.ids.indexOf(id);
            for (final g in a.results) {
              add(g);
            }
            collect(
              '${s.created.substring(0, 10)} · ${a.mode.label}',
              throwsOf(a.hits, a.places),
              i,
            );
            rows.add((
              date: s.created,
              value: (a.mode == Mode.clock ? a.darts[i] : a.scores[i])
                  .toDouble(),
              label: a.mode == Mode.higherLower
                  ? 'Punkte · Quote ${a.hitRate(i)?.round() ?? 0} % · Serie ${a.bestStreaks[i]}'
                  : a.mode == Mode.clock
                  ? (a.winners.contains(id) ? 'Ziel' : 'Darts')
                  : a.mode.duel
                  ? (a.winners.contains(id) ? 'Sieger · Siege' : 'Siege')
                  : '${a.darts[i]} Darts',
            ));
          }
        }
        final peak = rows.fold<double>(1, (n, r) => max(n, r.value));
        final byRounds = <int, int>{};
        if (mode == Mode.high.label) {
          for (final s in sessions) {
            final a = s.arena;
            if (a.mode != Mode.high ||
                !a.done ||
                !recent(s.created) ||
                !a.ids.contains(id)) {
              continue;
            }
            final i = a.ids.indexOf(id);
            final visits = a.darts[i] ~/ 3;
            byRounds[visits] = max(byRounds[visits] ?? 0, a.scores[i]);
          }
        }
        // Higher or Lower: points compare only between equal round counts.
        final points = <int, int>{};
        var streak = 0, correct = 0, attempts = 0;
        if (mode == Mode.higherLower.label) {
          for (final s in sessions) {
            final a = s.arena;
            if (a.mode != Mode.higherLower ||
                !a.done ||
                !recent(s.created) ||
                !a.ids.contains(id)) {
              continue;
            }
            final i = a.ids.indexOf(id);
            points[a.rounds] = max(points[a.rounds] ?? 0, a.scores[i]);
            streak = max(streak, a.bestStreaks[i]);
            correct += a.scores[i];
            attempts += a.attempts[i];
          }
        }
        final records = rows
            .where((r) => mode != Mode.clock.label || r.label == 'Ziel')
            .map((r) => r.value);
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            DropdownButtonFormField<String>(
              initialValue: id,
              isExpanded: true,
              items: [
                for (final p in widget.people)
                  DropdownMenuItem(value: p.id, child: Text(p.name)),
              ],
              onChanged: (v) => setState(() => id = v!),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: mode,
              isExpanded: true,
              items: [
                for (final m in ['X01', ...Mode.values.map((m) => m.label)])
                  DropdownMenuItem(value: m, child: Text(m)),
              ],
              onChanged: (v) => setState(() => mode = v!),
            ),
            Wrap(
              spacing: 6,
              children: [
                for (final n in [7, 30, 90, 0])
                  ChoiceChip(
                    showCheckmark: false,
                    label: Text(n == 0 ? 'Alle' : '$n T'),
                    selected: n == days,
                    onSelected: (_) => setState(() => days = n),
                  ),
              ],
            ),
            if (rows.isEmpty)
              const Text('Keine abgeschlossenen Spiele im Zeitraum.'),
            for (final e in byRounds.entries)
              Text(
                '${e.key} Runden · Rekord ${e.value}',
                style: const TextStyle(color: mint),
              ),
            for (final e in points.entries)
              Text(
                '${e.key} Wertungen · Rekord ${e.value} Punkte',
                style: const TextStyle(color: mint),
              ),
            if (attempts > 0)
              Text(
                'Beste Serie $streak · Trefferquote ${(100 * correct / attempts).round()} %',
                style: const TextStyle(color: gold, fontSize: 19),
              ),
            if (total['matches']! > 0 || total['darts']! > 0) ...[
              summary(total),
              Text('Höchstes Finish  $best    ·    Sets  $sets'),
            ],
            if (records.isNotEmpty && mode != Mode.higherLower.label)
              Text(
                'Bestleistung · ${records.reduce(mode == Mode.clock.label ? min : max).toStringAsFixed(1)}',
                style: const TextStyle(color: gold, fontSize: 19),
              ),
            if (shots.isNotEmpty)
              OutlinedButton.icon(
                icon: const Icon(Icons.blur_on),
                label: const Text('Trefferanalyse öffnen'),
                onPressed: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => AnalysisPage(
                      darts: shots,
                      names: [widget.people.firstWhere((p) => p.id == id).name],
                      matches: played,
                    ),
                  ),
                ),
              ),
            for (final r in rows)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${r.date.substring(0, 10)}  ·  ${r.label}'),
                subtitle: LinearProgressIndicator(
                  value: r.value / peak,
                  color: mint,
                  minHeight: 7,
                  borderRadius: BorderRadius.circular(4),
                ),
                trailing: Text(r.value.toStringAsFixed(1)),
              ),
          ],
        );
      },
    ),
  );
}
