import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'dartboard.dart';
import 'palette.dart';
import 'tally.dart';
import 'vision.dart' show classify;
import 'x01.dart';

// Brightness rises along the scale, so it reads without telling colours apart.
const _scale = [
  Color(0xff3b0f70),
  Color(0xff8c2981),
  Color(0xffde4968),
  Color(0xfffe9f6d),
  Color(0xfffcfdbf),
];

/// Colour for [t] from 0 (few) to 1 (most).
Color heatColor(double t) {
  final s = t.clamp(0.0, 1.0) * (_scale.length - 1);
  final i = min(s.floor(), _scale.length - 2);
  return Color.lerp(_scale[i], _scale[i + 1], s - i)!;
}

/// Gouraud shaded grid in face millimetres. [full] is the value shown brightest.
ui.Vertices? heatMesh(Density d, double full) {
  if (d.peak == 0 || full <= 0) return null;
  const n = Density.side;
  final positions = Float32List(n * n * 2);
  final colors = Int32List(n * n);
  for (var y = 0; y < n; y++) {
    for (var x = 0; x < n; x++) {
      final i = y * n + x, t = d.values[i] / full;
      positions[2 * i] = Density.coordinate(x) * 170;
      positions[2 * i + 1] = Density.coordinate(y) * 170;
      // Fades in from nothing, so an empty board stays dark.
      final alpha = min(1.0, t / .12) * (.6 + .3 * min(1.0, t));
      colors[i] = heatColor(t).withValues(alpha: alpha).toARGB32();
    }
  }
  final indices = <int>[];
  for (var y = 0; y < n - 1; y++) {
    for (var x = 0; x < n - 1; x++) {
      final i = y * n + x;
      final cell = [i, i + 1, i + n, i + n + 1];
      if (cell.every((c) => d.values[c] / full < .005)) continue;
      indices.addAll([i, i + 1, i + n, i + 1, i + n + 1, i + n]);
    }
  }
  if (indices.isEmpty) return null;
  return ui.Vertices.raw(
    ui.VertexMode.triangles,
    positions,
    colors: colors,
    indices: Uint16List.fromList(indices),
  );
}

String _source(HitSource? s) => switch (s) {
  HitSource.camera => 'Kamera',
  HitSource.board => 'am Board gewählt',
  HitSource.score => 'Tastenfeld',
  null => 'ohne Angabe',
};

String _percent(double v) => '${v.round()}%';

/// Where the darts of finished matches landed. Never build this for a match
/// that is still running.
class Analysis extends StatefulWidget {
  final List<Throw> darts;

  /// Player names by [Throw.player].
  final List<String> names;

  /// Match names by [Throw.match], needed for more than one match.
  final List<String> matches;
  final int? player;

  /// Own page instead of a part of the result view.
  final bool full;
  const Analysis({
    required this.darts,
    required this.names,
    this.matches = const [],
    this.player,
    this.full = false,
    super.key,
  });
  @override
  State<Analysis> createState() => _AnalysisState();
}

class _AnalysisState extends State<Analysis> {
  late int? player = widget.player;
  int? match, leg;
  bool fields = false, dots = true, compare = false;
  Throw? picked;
  Hit? field;

  List<int> get players =>
      {for (final d in widget.darts) d.player}.toList()..sort();

  List<Throw> get scope => [
    for (final d in widget.darts)
      if ((match == null || d.match == match) && (leg == null || d.leg == leg))
        d,
  ];

  void change(VoidCallback update) => setState(() {
    update();
    picked = null;
    field = null;
  });

  @override
  void didUpdateWidget(Analysis oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.darts.length != widget.darts.length) {
      match = leg = null;
      picked = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = players, inScope = scope;
    final comparing = compare && all.length > 1;
    // More boards than this do not fit side by side in a readable size.
    final shown = comparing
        ? (([...all]..sort(
                (a, b) => inScope
                    .where((d) => d.player == b)
                    .length
                    .compareTo(inScope.where((d) => d.player == a).length),
              ))
              .take(4)
              .toList()
            ..sort())
        : <int>[];
    final selection = [
      for (final d in inScope)
        if (comparing
            ? shown.contains(d.player)
            : player == null || d.player == player)
          d,
    ];
    final located = selection.where((d) => spot(d.hit) != null).length;
    // Without any position only the field counts can be drawn.
    final showFields = fields || located == 0;
    final outside = selection.where((d) {
      final at = spot(d.hit);
      return at != null && at.distance > Density.extent;
    }).length;
    final legs = {
      for (final d in widget.darts)
        if (match == null || d.match == match) d.leg,
    }.toList()..sort();

    if (widget.darts.isEmpty) return const Text('Keine Darts vorhanden.');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Trefferanalyse',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            if (!widget.full)
              IconButton(
                tooltip: 'Vollbild',
                icon: const Icon(Icons.open_in_full),
                onPressed: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => AnalysisPage(
                      darts: widget.darts,
                      names: widget.names,
                      matches: widget.matches,
                      player: player,
                    ),
                  ),
                ),
              ),
          ],
        ),
        if (all.length > 1 && !comparing)
          if (all.length <= 5)
            Wrap(
              spacing: 6,
              children: [
                for (final p in [null, ...all])
                  ChoiceChip(
                    showCheckmark: false,
                    avatar: p == null
                        ? null
                        : CircleAvatar(backgroundColor: playerColor(p)),
                    label: Text(
                      p == null ? 'Alle' : widget.names[p],
                      overflow: TextOverflow.ellipsis,
                    ),
                    selected: player == p,
                    onSelected: (_) => change(() => player = p),
                  ),
              ],
            )
          else
            DropdownButton<int?>(
              isExpanded: true,
              value: player,
              items: [
                const DropdownMenuItem(child: Text('Alle Spieler')),
                for (final p in all)
                  DropdownMenuItem(value: p, child: Text(widget.names[p])),
              ],
              onChanged: (v) => change(() => player = v),
            ),
        if (widget.matches.length > 1)
          DropdownButton<int?>(
            isExpanded: true,
            value: match,
            items: [
              const DropdownMenuItem(child: Text('Alle Matches')),
              for (final (i, name) in widget.matches.indexed)
                DropdownMenuItem(
                  value: i,
                  child: Text(name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (v) => change(() {
              match = v;
              leg = null;
            }),
          ),
        if ((widget.matches.length <= 1 || match != null) && legs.length > 1)
          DropdownButton<int?>(
            isExpanded: true,
            value: leg,
            items: [
              const DropdownMenuItem(child: Text('Gesamtes Match')),
              for (final l in legs)
                DropdownMenuItem(value: l, child: Text('Leg $l')),
            ],
            onChanged: (v) => change(() => leg = v),
          ),
        Wrap(
          spacing: 6,
          children: [
            ChoiceChip(
              showCheckmark: false,
              label: const Text('Dichte'),
              selected: !showFields,
              onSelected: located == 0
                  ? null
                  : (_) => change(() => fields = false),
            ),
            ChoiceChip(
              showCheckmark: false,
              label: const Text('Felder'),
              selected: showFields,
              onSelected: (_) => change(() => fields = true),
            ),
            FilterChip(
              label: const Text('Einzeltreffer'),
              selected: dots && located > 0,
              onSelected: located == 0 ? null : (v) => change(() => dots = v),
            ),
            if (all.length > 1)
              FilterChip(
                label: const Text('Vergleich'),
                selected: compare,
                onSelected: (v) => change(() => compare = v),
              ),
          ],
        ),
        if (located == 0)
          _note(
            'Keine Positionsdaten für diese Auswahl. Gezeigt wird nur, wie oft welches Feld getroffen wurde.',
          )
        else if (located < selection.length)
          _note(
            '${selection.length - located} von ${selection.length} Darts haben keine Position. Sie zählen nur in der Feldstatistik, nicht in Dichte, Einzeltreffern und Hotspots.',
          ),
        if (outside > 0)
          _note('$outside Darts lagen weiter außen, als das Bild reicht.'),
        if (comparing) ...[
          _boards(selection, shown, showFields),
          if (all.length > 4)
            _note('Verglichen werden die vier Personen mit den meisten Darts.'),
        ] else
          SizedBox(
            height: _size(context),
            child: _board(selection, showFields, null),
          ),
        _legend(selection, shown, showFields, comparing),
        if (picked case final d?)
          _note(
            '${widget.names[d.player]} · ${d.hit.label} · Leg ${d.leg} · Dart ${d.dart} · ${_source(d.hit.mark?.source)}',
            gold,
          )
        else if (field case final h?)
          _note(
            'Feld ${h.label}: ${Breakdown([for (final d in selection) d.hit]).fields[(h.segment, h.multiplier)] ?? 0} Darts in der Auswahl',
            gold,
          ),
        const SizedBox(height: 10),
        if (comparing)
          _table(selection, shown)
        else
          ..._summary([for (final d in selection) d.hit]),
      ],
    );
  }

  double _size(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final width = min(screen.width, 560.0) - 24;
    return max(
      200,
      widget.full
          ? min(width, screen.height * .62)
          : min(width, screen.height * .5),
    );
  }

  Widget _note(String text, [Color color = Colors.white70]) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Text(text, style: TextStyle(fontSize: 12.5, color: color)),
  );

  /// One board per compared player with the same scale: share of own darts.
  Widget _boards(List<Throw> selection, List<int> shown, bool showFields) {
    final own = {
      for (final p in shown)
        p: [
          for (final d in selection)
            if (d.player == p) d,
        ],
    };
    var share = 0.0;
    for (final darts in own.values) {
      if (darts.isEmpty) continue;
      if (showFields) {
        final top = Breakdown([for (final d in darts) d.hit]).top(1);
        share = max(share, top.single.$2 / darts.length);
      } else {
        final density = Density([for (final d in darts) ?spot(d.hit)]);
        share = max(share, density.peak / darts.length);
      }
    }
    return LayoutBuilder(
      builder: (context, box) {
        final columns = box.maxWidth >= 330 ? 2 : 1;
        final width = box.maxWidth / columns;
        return Wrap(
          children: [
            for (final p in shown)
              SizedBox(
                width: width,
                child: Column(
                  children: [
                    Text(
                      '${widget.names[p]} · ${own[p]!.length} Darts',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: playerColor(p)),
                    ),
                    SizedBox(
                      height: width,
                      child: _board(
                        own[p]!,
                        showFields,
                        share * own[p]!.length,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _board(List<Throw> darts, bool showFields, double? full) => _HeatBoard(
    darts: darts,
    fields: showFields,
    dots: dots,
    full: full,
    selected: picked,
    onTap: (at, tolerance) => setState(() {
      Throw? near;
      var best = tolerance;
      if (dots) {
        for (final d in darts) {
          final p = spot(d.hit);
          if (p != null && (p - at).distance <= best) {
            best = (p - at).distance;
            near = d;
          }
        }
      }
      picked = near;
      field = near == null && at.distance <= rim ? classify(at * 170) : null;
    }),
  );

  Widget _legend(
    List<Throw> selection,
    List<int> shown,
    bool showFields,
    bool comparing,
  ) {
    final String note;
    if (comparing) {
      note =
          'Gemeinsame Skala: Anteil an den eigenen Darts, hell ist häufiger.';
    } else if (showFields) {
      final top = Breakdown([for (final d in selection) d.hit]).top(1);
      note = top.isEmpty
          ? 'Keine Darts in dieser Auswahl.'
          : 'Farbe je Feld. Hellstes Feld: ${top.single.$1.label} mit ${top.single.$2} Darts.';
    } else {
      final peak = Density([for (final d in selection) ?spot(d.hit)]).peak;
      note =
          'Farbe = Darts im Umkreis von etwa 1 cm. Hellste Stelle: rund ${max(1, peak.round())}.';
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Row(
          children: [
            const Text('wenige  ', style: TextStyle(fontSize: 12)),
            Expanded(
              child: Container(
                height: 10,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(5),
                  gradient: const LinearGradient(colors: _scale),
                ),
              ),
            ),
            const Text('  viele', style: TextStyle(fontSize: 12)),
          ],
        ),
        _note(note),
      ],
    );
  }

  List<Widget> _summary(List<Hit> hits) {
    final b = Breakdown(hits);
    final spots = hotspots(hits);
    Widget row(String name, int count) => _bar(name, count, b.darts);
    return [
      Text(
        '${b.darts} Darts · ${b.located} mit Position · Ø ${(b.points / max(1, b.darts)).toStringAsFixed(1).replaceAll('.', ',')} Punkte je Dart',
        style: const TextStyle(fontWeight: FontWeight.bold, color: mint),
      ),
      const SizedBox(height: 8),
      row('Singles', b.singles),
      row('Doubles', b.doubles),
      row('Triples', b.triples),
      row('Bull 25', b.bull),
      row('Bullseye', b.bullseye),
      row('Miss', b.miss),
      const SizedBox(height: 8),
      const Text('Häufigste Felder', style: TextStyle(color: gold)),
      for (final (h, count) in b.top(5)) row(h.label, count),
      if (b.located > 0) ...[
        const SizedBox(height: 8),
        const Text('Hotspots', style: TextStyle(color: gold)),
        if (spots.isEmpty) const Text('Noch keine Häufung erkennbar.'),
        for (final (i, s) in spots.indexed)
          Text(
            '${i + 1}. um ${s.field.label} · ${s.darts} Darts auf engem Raum',
          ),
      ],
    ];
  }

  Widget _bar(String name, int count, int total) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        SizedBox(width: 72, child: Text(name)),
        Expanded(
          child: LinearProgressIndicator(
            value: count / max(1, total),
            minHeight: 7,
            color: mint,
            backgroundColor: Colors.white10,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        SizedBox(
          width: 86,
          child: Text(
            '$count · ${_percent(100 * count / max(1, total))}',
            textAlign: TextAlign.end,
          ),
        ),
      ],
    ),
  );

  Widget _table(List<Throw> selection, List<int> shown) {
    final list = [
      for (final p in shown)
        Breakdown([
          for (final d in selection)
            if (d.player == p) d.hit,
        ]),
    ];
    Widget cell(String text, [Color? color]) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
      child: Text(
        text,
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: color, fontSize: 13),
      ),
    );
    TableRow row(String name, String Function(Breakdown) value) =>
        TableRow(children: [cell(name), for (final b in list) cell(value(b))]);
    String share(Breakdown b, int count) => _percent(b.share(count));
    return Table(
      columnWidths: const {0: FlexColumnWidth(1.3)},
      defaultColumnWidth: const FlexColumnWidth(),
      children: [
        TableRow(
          children: [
            cell(''),
            for (final p in shown) cell(widget.names[p], playerColor(p)),
          ],
        ),
        row('Darts', (b) => '${b.darts}'),
        row('mit Position', (b) => '${b.located}'),
        row(
          'Ø je Dart',
          (b) => (b.points / max(1, b.darts))
              .toStringAsFixed(1)
              .replaceAll('.', ','),
        ),
        row('Singles', (b) => share(b, b.singles)),
        row('Doubles', (b) => share(b, b.doubles)),
        row('Triples', (b) => share(b, b.triples)),
        row('Bull', (b) => share(b, b.bull + b.bullseye)),
        row('Miss', (b) => share(b, b.miss)),
        row('Top-Feld', (b) {
          final top = b.top(1);
          return top.isEmpty ? '–' : top.single.$1.label;
        }),
      ],
    );
  }
}

/// A zoomable flat board with one of the layers and the single darts.
class _HeatBoard extends StatefulWidget {
  final List<Throw> darts;
  final bool fields, dots;

  /// Value that gets the brightest colour, null for the own maximum.
  final double? full;
  final Throw? selected;
  final void Function(Offset at, double tolerance) onTap;
  const _HeatBoard({
    required this.darts,
    required this.fields,
    required this.dots,
    required this.full,
    required this.selected,
    required this.onTap,
  });
  @override
  State<_HeatBoard> createState() => _HeatBoardState();
}

class _HeatBoardState extends State<_HeatBoard> {
  ui.Vertices? mesh;
  Map<(int, int), Color> shade = const {};

  @override
  void initState() {
    super.initState();
    _rebuild();
  }

  @override
  void didUpdateWidget(_HeatBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    var same =
        oldWidget.fields == widget.fields &&
        oldWidget.full == widget.full &&
        oldWidget.darts.length == widget.darts.length;
    for (var i = 0; same && i < widget.darts.length; i++) {
      same = identical(oldWidget.darts[i].hit, widget.darts[i].hit);
    }
    if (!same) _rebuild();
  }

  void _rebuild() {
    mesh?.dispose();
    mesh = null;
    shade = const {};
    if (widget.fields) {
      final b = Breakdown([for (final d in widget.darts) d.hit]);
      final full = widget.full ?? b.fields.values.fold<int>(0, max).toDouble();
      if (full <= 0) return;
      shade = {
        for (final e in b.fields.entries)
          // The surround is large, a few misses must not drown the fields.
          e.key: heatColor(e.value / full)
              .withValues(alpha: e.key.$1 == 0 ? .4 : .9),
      };
    } else {
      final density = Density([for (final d in widget.darts) ?spot(d.hit)]);
      mesh = heatMesh(density, widget.full ?? max(1, density.peak));
    }
  }

  @override
  void dispose() {
    mesh?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Dartboard(
    use: BoardUse.map,
    label: 'Trefferverteilung mit ${widget.darts.length} Darts',
    heat: mesh,
    shade: shade,
    lit: [if (widget.selected case final d?) d.hit],
    dots: [
      if (widget.dots)
        for (final d in widget.darts)
          if (spot(d.hit) case final at?)
            (
              at: at,
              color: identical(d.hit, widget.selected?.hit)
                  ? Colors.white
                  : playerColor(d.player),
            ),
    ],
    onTap: (at, tolerance, _) => widget.onTap(at, tolerance),
  );
}

class AnalysisPage extends StatelessWidget {
  final List<Throw> darts;
  final List<String> names, matches;
  final int? player;
  const AnalysisPage({
    required this.darts,
    required this.names,
    this.matches = const [],
    this.player,
    super.key,
  });
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Trefferanalyse')),
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Analysis(
              darts: darts,
              names: names,
              matches: matches,
              player: player,
              full: true,
            ),
          ),
        ),
      ),
    ),
  );
}
