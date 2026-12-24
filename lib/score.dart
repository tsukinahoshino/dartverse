import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'palette.dart' show mint, gold, panel;
import 'store.dart' as local;
import 'x01.dart';
import 'arena.dart';
import 'announcements.dart';
import 'board.dart';
import 'social.dart';

Widget summary(Map<String, int> t) {
  String ratio(int multiplier, String n, String d) =>
      (multiplier * t[n]! / max(1, t[d]!)).toStringAsFixed(1);
  return Padding(
    padding: const EdgeInsets.all(14),
    child: Text(
      'Ø 3   ${ratio(3, "points", "darts")}     First 9   ${ratio(3, "nine", "nineDarts")}     Darts   ${t["darts"]}\nCheckout   ${t["wins"]}/${t["tries"]}  ·  ${ratio(100, "wins", "tries")}%\n100+   ${t["100"]}     140+   ${t["140"]}     180   ${t["180"]}\nLegs   ${t["wins"]}     Matches gewonnen   ${t["matches"]}',
      style: const TextStyle(height: 1.75),
    ),
  );
}

class Score extends StatefulWidget {
  final local.Store store;
  final local.Match match;
  final List<String> names;
  final bool archive;
  const Score(
    this.store,
    this.match,
    this.names, {
    this.archive = false,
    super.key,
  });
  @override
  State<Score> createState() => _ScoreState();
}

class _ScoreState extends State<Score> {
  late local.Match saved = widget.match;
  late Game g = Game(saved.game.rules, saved.game.history);
  final scroll = ScrollController();
  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  int mult = 1;
  bool busy = false;
  Future<void> play([Hit? hit]) async {
    if (busy) {
      return;
    }
    final old = g;
    final length = g.history.length;
    try {
      // A rejected dart must also release the input again.
      setState(() {
        busy = true;
        mult = 1;
        if (hit == null) {
          g = g.undo();
        } else {
          g.throwDart(hit.entered);
        }
      });
      final next = saved.withGame(g);
      await widget.store.save(next);
      saved = next;
      if (hit != null) {
        // Optional media failures must never roll back a committed score.
        await announcements.afterDart(g).catchError((Object _) {});
      }
      if (mounted &&
          scroll.hasClients &&
          (g.winner != null || old.winner != null)) {
        scroll.jumpTo(0);
      }
    } catch (error) {
      if (mounted) {
        g = Game(old.rules, old.history.take(length));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is StateError
                  ? error.message
                  : 'Speichern fehlgeschlagen · Eingabe zurückgenommen',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  Widget key(String label, Hit h) => Expanded(
    child: Padding(
      padding: const EdgeInsets.all(2),
      child: FilledButton.tonal(
        style: FilledButton.styleFrom(
          padding: EdgeInsets.zero,
          minimumSize: const Size(0, 48),
          backgroundColor: h.segment > 0 && h.segment <= 20 && mult > 1
              ? const Color(0xff235679)
              : panel,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        onPressed: () => play(h),
        child: Text(
          label,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final r = g.rules, p = g.current;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: ListenableBuilder(
            listenable: scroll,
            builder: (_, unused) {
              if (g.winner == null &&
                  scroll.hasClients &&
                  scroll.offset > 105) {
                return Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.names[g.turn],
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 16),
                          ),
                          if (g.notice.isNotEmpty)
                            Text(
                              g.notice.split('·').first,
                              style: const TextStyle(color: gold, fontSize: 13),
                            ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: FittedBox(
                        child: Text(
                          '${p.left}',
                          style: const TextStyle(
                            color: mint,
                            fontWeight: FontWeight.w900,
                            fontSize: 30,
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              }
              return FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('${r.start} · ${r.exit.name} out'),
              );
            },
          ),
          actions: [
            if (g.winner == null)
              IconButton(
                tooltip: 'Kamera-Scoring',
                icon: const Icon(Icons.camera_alt_outlined),
                onPressed: busy
                    ? null
                    : () async {
                        var revision = saved.revision;
                        final visits = g.visits.length;
                        await board(context, widget.store, (hit) async {
                          if (!mounted ||
                              busy ||
                              saved.revision != revision ||
                              g.visits.length != visits ||
                              g.winner != null) {
                            return Receipt.failed;
                          }
                          await play(hit);
                          if (saved.revision != revision + 1) {
                            return Receipt.failed;
                          }
                          revision = saved.revision;
                          return g.visits.length != visits
                              ? Receipt.end
                              : Receipt.next;
                        });
                      },
              ),
            IconButton(
              tooltip: 'Aufnahmen',
              icon: const Icon(Icons.history),
              onPressed: () {
                showModalBottomSheet<void>(
                  context: context,
                  builder: (_) => SafeArea(
                    child: ListView(
                      children: [
                        const ListTile(
                          title: Text('Aufnahmen · neueste zuerst'),
                        ),
                        if (g.visits.isEmpty)
                          const ListTile(
                            title: Text('Noch keine vollständige Aufnahme'),
                          ),
                        for (final v in g.visits.reversed)
                          ListTile(
                            title: Text(widget.names[v.player]),
                            subtitle: Text(
                              v.darts.map((d) => d.label).join('  ·  '),
                            ),
                            trailing: Text(
                              v.bust
                                  ? 'Bust · 0'
                                  : v.checkout
                                  ? 'Checkout · ${v.score}'
                                  : '${v.score}',
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
            if (!widget.archive)
              IconButton(
                tooltip: 'Undo',
                color: mint,
                onPressed: busy || g.history.isEmpty ? null : () => play(),
                icon: const Icon(Icons.undo),
              ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListView(
                controller: scroll,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                children: [
                  if (g.winner != null) ...[
                    TextButton.icon(
                      icon: const Icon(Icons.verified_outlined),
                      label: const Text('Lokal signieren'),
                      onPressed: busy
                          ? null
                          : () async {
                              String msg = 'Lokale Signatur gespeichert';
                              try {
                                await signResult(widget.store, saved);
                              } catch (_) {
                                msg = 'Signatur nicht verfügbar. Hauptprofil und Geräteschlüssel erforderlich.';
                              }
                              if (context.mounted) {
                                ScaffoldMessenger.of(context)
                                    .showSnackBar(SnackBar(content: Text(msg)));
                              }
                            },
                    ),
                    const Icon(Icons.emoji_events, color: gold, size: 60),
                    Text(
                      '${widget.names[g.winner!]} gewinnt',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    Text(
                      'Checkout · ${p.last} Punkte mit ${g.history.last.label}',
                      style: const TextStyle(
                        color: gold,
                        fontWeight: FontWeight.bold,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ] else ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(22),
                        gradient: const LinearGradient(
                          colors: [Color(0xff214b71), panel],
                        ),
                      ),
                      child: Column(
                        children: [
                          Text(
                            '${widget.names[g.turn]}   •   ${p.open ? "Am Wurf" : "${r.entry.name} in"}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: mint,
                              fontWeight: FontWeight.bold,
                              fontSize: 18,
                            ),
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '${p.left}',
                              style: const TextStyle(
                                fontSize: 76,
                                height: 1.1,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          Text(
                            'Ø ${p.avg.toStringAsFixed(2)}   ·   ${p.totals["darts"]} Darts   ·   Letzte ${p.last ?? "–"}',
                          ),
                          Text(
                            g.notice.isNotEmpty
                                ? '${g.notice} · ${widget.names[g.previous]}'
                                : g.visit.isEmpty
                                ? 'Dart 1 von 3'
                                : g.visit.map((h) => h.label).join('     '),
                            textAlign: TextAlign.center,
                            semanticsLabel: g.notice.isEmpty ? null : g.notice,
                            style: TextStyle(
                              color: g.notice.startsWith('Bust')
                                  ? const Color(0xffffae93)
                                  : gold,
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          if (route(g).isNotEmpty)
                            Text(
                              'Finish · ${route(g).map((h) => h.label).join(" → ")}',
                              style: const TextStyle(
                                color: mint,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    'In ${r.entry.name}  ·  Ziel ${r.legTarget} Legs / ${r.setTarget} Sets${r.grams == null ? "" : "  ·  ${r.grams} g"}',
                  ),
                  for (final (i, player) in g.players.indexed) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          if (i == g.turn)
                            Icon(
                              g.winner == null
                                  ? Icons.arrow_right
                                  : Icons.emoji_events,
                              color: g.winner == null ? mint : gold,
                              size: 20,
                            ),
                          Expanded(
                            child: Text(
                              widget.names[i],
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: i == g.turn ? mint : Colors.white,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          Flexible(
                            flex: 2,
                            child: Text(
                              '${player.legs} Legs   ${player.sets} Sets    ${player.left}',
                              textAlign: TextAlign.end,
                              style: TextStyle(
                                color: i == g.turn ? mint : Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (g.winner != null) summary(player.totals),
                  ],
                  if (g.winner != null)
                    FilledButton(
                      onPressed: busy ? null : () => Navigator.pop(context),
                      child: const Text('Zur Startseite'),
                    )
                  else
                    AbsorbPointer(
                      absorbing: busy,
                      child: Column(
                        children: [
                          Row(
                            children: [
                              for (var m = 1; m <= 3; m++)
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.all(2),
                                    child: ChoiceChip(
                                      showCheckmark: false,
                                      selectedColor: mint,
                                      labelStyle: TextStyle(
                                        color: mult == m
                                            ? Colors.black
                                            : Colors.white,
                                      ),
                                      label: Center(
                                        child: Text(
                                          ['', 'Single', 'Double', 'Triple'][m],
                                        ),
                                      ),
                                      selected: mult == m,
                                      onSelected: (_) =>
                                          setState(() => mult = m),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          for (var start = 1; start <= 20; start += 5)
                            Row(
                              children: [
                                for (var n = start; n < start + 5; n++)
                                  key('$n', Hit(n, mult)),
                              ],
                            ),
                          Row(
                            children: [
                              key('Miss', Hit(0)),
                              key('Bull 25', Hit(25)),
                              key('Bull 50', Hit(25, 2)),
                            ],
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
