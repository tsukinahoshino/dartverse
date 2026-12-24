import 'dart:math';
import 'dart:isolate';

import 'package:material_ui/material_ui.dart';

import 'arena.dart';
import 'palette.dart';
import 'store.dart' hide Match;
import 'x01.dart';
import 'board.dart';

String display(List<Profile> people, String id) =>
    machine(id) ? botName(id) : people.firstWhere((p) => p.id == id).name;

class Lobby extends StatefulWidget {
  final Store store;
  final List<Profile> people;
  final List<Mode> modes;
  const Lobby(this.store, this.people, this.modes, {super.key});
  @override
  State<Lobby> createState() => _LobbyState();
}

class _LobbyState extends State<Lobby> {
  late Mode mode = widget.modes.first;
  late final chosen = <String>{widget.people.first.id};
  int rounds = 10,
      size = 8,
      skill = 2,
      ring = 1,
      legs = 1,
      sets = 1,
      start = 501;
  bool bull = false, busy = false;
  late Future<List<Session>> games = widget.store.sessions();
  Future<void> play(Session s) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => Play(widget.store, s, widget.people),
      ),
    );
    if (mounted) setState(() => games = widget.store.sessions());
  }

  Future<void> create() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final ids = chosen.toList();
      if (ids.isEmpty ||
          mode == Mode.bot && ids.length != 1 ||
          mode.duel && ids.length > size ||
          mode == Mode.cricket && ids.length < 2) {
        throw ArgumentError();
      }
      if (mode.duel) {
        final rng = Random();
        final count = mode == Mode.bot ? 2 : size;
        while (ids.length < count) {
          final level = mode == Mode.world
              ? min(5, skill + rng.nextInt(3))
              : skill;
          ids.add('cpu:$level:${ids.length + 1}');
        }
        if (mode != Mode.bot) ids.shuffle(rng);
      }
      final a = Arena(
        mode,
        ids,
        rounds: rounds,
        bull: bull,
        ring: ring,
        legs: legs,
        sets: sets,
        start: start,
      );
      final ready = mode.duel ? await simulate(a) : a;
      final saved = await widget.store.record(Session.start(ready), ready);
      if (mounted) await play(saved);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is ArgumentError
                  ? 'Spieleranzahl prüfen. Cricket ab zwei, Bot-Duell mit einer Person.'
                  : 'Speichern fehlgeschlagen',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget select(
    String title,
    int v,
    List<int> values,
    ValueChanged<int> update, {
    List<String>? labels,
  }) => DropdownButtonFormField<int>(
    key: ValueKey('$title$v'),
    initialValue: v,
    isExpanded: true,
    decoration: InputDecoration(labelText: title),
    items: [
      for (final n in values)
        DropdownMenuItem(
          value: n,
          child: Text(labels?[n] ?? (n == 0 ? 'Offen' : '$n')),
        ),
    ],
    onChanged: (n) => setState(() => update(n!)),
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(mode.label)),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        FutureBuilder(
          future: games,
          builder: (_, snap) {
            if (snap.hasError) return const Text('Spielstände nicht lesbar');
            final list = (snap.data ?? []).where(
              (s) => widget.modes.contains(s.arena.mode),
            );
            return Column(
              children: [
                for (final s in list.where((s) => !s.arena.done))
                  ListTile(
                    leading: const Icon(Icons.play_circle, color: mint),
                    title: Text('${s.arena.mode.label} fortsetzen'),
                    subtitle: Text(
                      '${display(widget.people, s.arena.ids[s.arena.turn])} · ${s.hitsLabel}',
                    ),
                    onTap: () => play(s),
                  ),
                if (list.any((s) => s.arena.done))
                  ExpansionTile(
                    title: const Text('Verlauf'),
                    children: [
                      for (final s in list.where((s) => s.arena.done))
                        ListTile(
                          title: Text(s.arena.mode.label),
                          subtitle: Text(s.hitsLabel),
                          onTap: () => play(s),
                        ),
                    ],
                  ),
              ],
            );
          },
        ),
        if (widget.modes.length > 1)
          Wrap(
            spacing: 6,
            children: [
              for (final m in widget.modes)
                ChoiceChip(
                  label: Text(m.label),
                  selected: mode == m,
                  onSelected: (_) => setState(() {
                    mode = m;
                    rounds = 10;
                  }),
                ),
            ],
          ),
        const Divider(height: 30),
        const Text(
          'Teilnehmer',
          style: TextStyle(color: mint, fontWeight: FontWeight.bold),
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final p in widget.people)
              FilterChip(
                label: Text(p.name),
                selected: chosen.contains(p.id),
                onSelected: (on) => setState(() {
                  if (on) {
                    chosen.add(p.id);
                  } else {
                    chosen.remove(p.id);
                  }
                }),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (mode.duel) ...[
          if (mode != Mode.bot) ...[
            const Text(
              'Freie Plätze werden mit Bots besetzt. Die Paarungen werden ausgelost.',
            ),
            if (mode == Mode.world)
              const Text(
                'WM · Längere Matches mit steigenden Leg- und Setzielen.',
              ),
            select('Feldgröße', size, [8, 16, 32, 64], (v) => size = v),
          ],
          select(
            'Bot-Stärke',
            skill,
            [0, 1, 2, 3, 4, 5],
            (v) => skill = v,
            labels: levels,
          ),
          select('Single In · Double Out', start, [
            301,
            501,
            701,
          ], (v) => start = v),
          select('Legs pro Set · First to', legs, [
            1,
            2,
            3,
            4,
            5,
            6,
            7,
          ], (v) => legs = v),
          select('Sets · First to', sets, [1, 2, 3, 4, 5], (v) => sets = v),
        ] else if (mode == Mode.clock) ...[
          select(
            'Treffer',
            ring,
            [1, 2, 3],
            (v) => ring = v,
            labels: ['', 'Single', 'Double', 'Triple'],
          ),
          SwitchListTile(
            title: const Text('Bull zum Abschluss'),
            value: bull,
            onChanged: (v) => setState(() => bull = v),
          ),
        ] else if (mode != Mode.cricket)
          select('Runden', rounds, [
            if (mode == Mode.high || mode == Mode.free) 0,
            for (var i = 1; i <= 20; i++) i,
            if (mode != Mode.shanghai) ...[25, 30, 50, 100],
          ], (v) => rounds = v),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: busy ? null : create,
          child: const Text('Starten'),
        ),
      ],
    ),
  );
}

extension on Session {
  String get hitsLabel =>
      '${created.substring(0, 10)} · ${arena.hits.length} Darts';
}

class Play extends StatefulWidget {
  final Store store;
  final Session session;
  final List<Profile> people;
  const Play(this.store, this.session, this.people, {super.key});
  @override
  State<Play> createState() => _PlayState();
}

class _PlayState extends State<Play> {
  late Session s = widget.session;
  int mult = 1;
  bool busy = false;
  String name(String id) => display(widget.people, id);
  Future<void> change({Hit? h, bool stop = false}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      Arena? next;
      if (h == null && !stop) {
        next = s.arena.undo();
        if (next == null) return;
      } else {
        next = Arena.read(s.arena.json);
        if (stop) {
          next.stop();
        } else {
          next.hit(h!);
          if (next.mode.duel && !next.done && machine(next.ids[next.turn])) {
            next = await simulate(next);
          }
        }
      }
      s = await widget.store.record(s, next);
      mult = 1;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Nicht gespeichert. Spiel erneut öffnen.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget button(String text, Hit h) => Expanded(
    child: Padding(
      padding: const EdgeInsets.all(2),
      child: FilledButton.tonal(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 48),
          padding: EdgeInsets.zero,
        ),
        onPressed: () => change(h: h),
        child: Text(text),
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final a = s.arena, m = a.mode, g = a.game;
    final hint = switch (m) {
      Mode.cricket => 'Schließe 15–20 und Bull',
      Mode.high || Mode.free => 'Punkte sammeln',
      Mode.finish => 'Double Out · ${a.target} Rest',
      Mode.clock =>
        a.target == 25 ? 'Bull' : '${['', 'S', 'D', 'T'][a.ring]}${a.target}',
      Mode.singles || Mode.doubles || Mode.triples =>
        'Ziel ${['S', 'D', 'T'][m.index - Mode.singles.index]}${a.target}',
      Mode.shanghai => 'Ziel ${a.target} · S + D + T',
      Mode.bull => 'Bull oder Bullseye',
      _ => g == null ? '' : route(g).map((h) => h.label).join(' → '),
    };
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: FittedBox(fit: BoxFit.scaleDown, child: Text(m.label)),
          actions: [
            if (!a.done)
              IconButton(
                icon: const Icon(Icons.camera_alt_outlined),
                onPressed: busy
                    ? null
                    : () async {
                        var revision = s.version;
                        final visits = a.game?.visits.length;
                        await board(context, widget.store, (hit) async {
                          if (!mounted ||
                              busy ||
                              s.version != revision ||
                              s.arena.done) {
                            return Receipt.failed;
                          }
                          await change(h: hit);
                          if (s.version != revision + 1) return Receipt.failed;
                          revision = s.version;
                          final next = s.arena;
                          final end =
                              next.done ||
                              (next.game == null
                                  ? next.slot == 0
                                  : next.results.length != a.results.length ||
                                        next.game!.visits.length != visits);
                          return end ? Receipt.end : Receipt.next;
                        });
                      },
              ),
            if (!widget.session.arena.done)
              IconButton(
                tooltip: 'Undo',
                onPressed: busy || !a.canUndo ? null : () => change(),
                icon: const Icon(Icons.undo),
              ),
          ],
        ),
        body: AbsorbPointer(
          absorbing: busy,
          child: ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Card(
                color: panel,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    children: [
                      if (a.done) ...[
                        const Icon(Icons.emoji_events, color: gold, size: 46),
                        Text(
                          a.winners.map(name).join(' · '),
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        Text(a.notice.isEmpty ? 'Abgeschlossen' : a.notice),
                      ] else ...[
                        Text(
                          name(a.ids[a.turn]),
                          style: const TextStyle(
                            color: mint,
                            fontSize: 19,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          '${g?.current.left ?? a.scores[a.turn]}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 52,
                          ),
                        ),
                        Text(
                          hint,
                          style: const TextStyle(color: gold, fontSize: 18),
                        ),
                        Text(
                          g == null
                              ? 'Runde ${a.round} · Dart ${a.slot + 1}'
                              : 'First to ${g.rules.legTarget} Legs · ${g.rules.setTarget} Sets',
                        ),
                        if (a.notice.isNotEmpty)
                          Text(a.notice, style: const TextStyle(color: gold)),
                        if (a.hits.isNotEmpty)
                          Text(
                            'Zuletzt  ${a.hits.reversed.take(3).toList().reversed.map((h) => h.label).join("  ")}',
                          ),
                      ],
                    ],
                  ),
                ),
              ),
              if (g != null)
                for (final (i, p) in g.players.indexed)
                  Text(
                    '${name(g.rules.ids[i])} · ${p.left} Rest · ${p.legs} L / ${p.sets} S · Ø ${p.avg.toStringAsFixed(1)}',
                  ),
              if (m == Mode.cricket)
                for (final (i, id) in a.ids.indexed)
                  ListTile(
                    title: Text('${name(id)} · ${a.scores[i]} Punkte'),
                    subtitle: Wrap(
                      spacing: 10,
                      children: [
                        for (final n in [20, 19, 18, 17, 16, 15, 25])
                          Text(
                            '$n ${['–', '/', '×', '⊗'][a.marks[i][n] ?? 0]}',
                            style: TextStyle(
                              color: a.marks[i][n] == 3 ? mint : Colors.white,
                            ),
                          ),
                      ],
                    ),
                  ),
              if (!a.done) ...[
                Row(
                  children: [
                    for (var i = 1; i <= 3; i++)
                      Expanded(
                        child: ChoiceChip(
                          label: Text(['', 'Single', 'Double', 'Triple'][i]),
                          showCheckmark: false,
                          selected: mult == i,
                          onSelected: (_) => setState(() => mult = i),
                        ),
                      ),
                  ],
                ),
                for (var k = 1; k <= 20; k += 5)
                  Row(
                    children: [
                      for (int j = k; j < k + 5; j++)
                        button('$j', Hit(j, mult)),
                    ],
                  ),
                Row(
                  children: [
                    button('Miss', Hit(0)),
                    button('Bull 25', Hit(25)),
                    button('Bull 50', Hit(25, 2)),
                  ],
                ),
                if (a.endless && a.rounds == 0)
                  TextButton(
                    onPressed: a.turn == 0 && a.slot == 0 && a.hits.isNotEmpty
                        ? () => change(stop: true)
                        : null,
                    child: const Text('Nach voller Runde beenden'),
                  ),
              ],
              if (g == null)
                for (final (i, id) in a.ids.indexed)
                  ListTile(
                    title: Text(name(id)),
                    subtitle: Text(
                      '${a.darts[i]} Darts · ${m.training && m != Mode.free ? "Treffer" : "Punkte"} ${a.scores[i]}',
                    ),
                  ),
              if (m.duel) ...[
                const Divider(),
                Text(
                  m == Mode.bot ? 'Ergebnis' : 'Turnierbaum · Paarungen',
                  style: const TextStyle(color: gold),
                ),
                for (final (i, match) in a.results.indexed) ...[
                  if (i == 0 ||
                      ((a.ids.length - i) & (a.ids.length - i - 1)) == 0)
                    Text(
                      a.ids.length - i == 2
                          ? 'Finale'
                          : a.ids.length - i == 4
                          ? 'Halbfinale'
                          : 'Runde der ${a.ids.length - i}',
                      style: const TextStyle(color: mint),
                    ),
                  ListTile(
                    title: Text(match.rules.ids.map(name).join(' / ')),
                    subtitle: Text(
                      'Sieg · ${name(match.rules.ids[match.winner!])} · ${match.players.map((p) => p.sets).join(" – ")}',
                    ),
                  ),
                ],
                if (!a.done)
                  for (var j = 0; j + 1 < a.bracket.length; j += 2)
                    Text('${name(a.bracket[j])} / ${name(a.bracket[j + 1])}'),
              ],
              if (a.done)
                FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Fertig'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// Keep knock-out rounds between computer players off the UI isolate.
Future<Arena> simulate(Arena a) => Isolate.run(() {
  a.auto(Random());
  return a;
});
