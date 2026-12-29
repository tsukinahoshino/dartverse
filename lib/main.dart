import 'arena.dart';
import 'play.dart';
import 'social.dart';
import 'options.dart';
import 'trends.dart';
import 'profile.dart';

import 'package:material_ui/material_ui.dart';

import 'palette.dart';

import 'package:sqflite/sqflite.dart';

import 'store.dart' as local;
import 'setup.dart';
import 'score.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final db = await local.Store.open(databaseFactory, 'dartverse.db');
    defaults.value = await db.pref('defaults');
    runApp(Dartverse(db));
  } catch (_) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text(
              'Lokale Datenbank nicht verfügbar. Bitte App neu starten.',
            ),
          ),
        ),
      ),
    );
  }
}

class Dartverse extends StatelessWidget {
  final local.Store store;
  const Dartverse(this.store, {super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: defaults,
    builder: (context, prefs, child) => MaterialApp(
      builder: (ctx, page) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(
          textScaler: prefs["large"] == true
              ? const TextScaler.linear(1.13)
              : MediaQuery.textScalerOf(ctx),
        ),
        child: page!,
      ),
      title: 'Dartverse',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme:
            ColorScheme.fromSeed(
              seedColor: mint,
              brightness: Brightness.dark,
            ).copyWith(
              primary: mint,
              onPrimary: const Color(0xff062820),
              surface: panel,
            ),
        scaffoldBackgroundColor: prefs["contrast"] == true
            ? Colors.black
            : const Color(0xff081221),
        appBarTheme: const AppBarTheme(backgroundColor: Color(0xff081221)),
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
        ),
      ),
      home: Home(store),
    ),
  );
}

class Home extends StatefulWidget {
  final local.Store store;
  const Home(this.store, {super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  List<local.Profile>? people;
  List<local.Match> games = [];
  bool failed = false;
  local.Store get store => widget.store;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final profiles = await store.profiles();
      final matches = await store.games();
      if (mounted) {
        setState(() {
          people = profiles;
          games = matches;
          failed = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => failed = true);
      }
    }
  }

  Future<void> open(Widget page) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => page),
    );
    await load();
  }

  Future<void> edit([local.Profile? p]) async {
    if (await showDialog<bool>(
          context: context,
          builder: (_) => Editor(store, p),
        ) ==
        true) {
      await load();
    }
  }

  void profiles(bool stats) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: FractionallySizedBox(
          heightFactor: .82,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                stats ? 'Statistiken' : 'Lokale Profile',
                style: Theme.of(ctx).textTheme.headlineSmall,
              ),
              for (final p in people!)
                if (stats)
                  ExpansionTile(
                    title: Text(p.name),
                    children: [
                      FutureBuilder(
                        future: store.stats(p.id),
                        builder: (_, s) => s.hasData
                            ? summary(s.data!)
                            : Text(s.hasError ? 'Lesefehler' : '…'),
                      ),
                    ],
                  )
                else
                  ListTile(
                    leading: avatar(p),
                    title: Text(p.name),
                    subtitle: FutureBuilder(
                      future: store.pref(p.id),
                      builder: (_, snapshot) {
                        final weight = snapshot.data?['grams'];
                        return Text(
                          'Seit ${p.created.substring(0, 10)}${weight == null ? "" : " · $weight g"}',
                        );
                      },
                    ),
                    trailing: const Icon(Icons.edit_outlined),
                    onTap: () {
                      Navigator.pop(ctx);
                      edit(p);
                    },
                  ),
              if (!stats)
                FilledButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    edit();
                  },
                  child: const Text('Spieler hinzufügen'),
                ),
              if (stats) ...[
                const ListTile(
                  title: Text('Matchverlauf', style: TextStyle(color: gold)),
                ),
                if (games.every((m) => m.game.winner == null))
                  const Text('Noch keine abgeschlossenen Matches.'),
                for (final m in games)
                  if (m.game.winner != null)
                    ListTile(
                      title: Text(
                        '${m.game.rules.start} · ${names(m).join(" / ")}',
                      ),
                      subtitle: Text(
                        '${m.created.substring(0, 10)} · Sieg für ${names(m)[m.game.winner!]}',
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        open(Score(store, m, names(m), archive: true));
                      },
                    ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<String> names(local.Match m) => [
    for (final id in m.game.rules.ids)
      people!.firstWhere((p) => p.id == id).name,
  ];
  @override
  Widget build(BuildContext context) {
    final list = people;
    if (failed) {
      return Scaffold(
        body: Center(
          child: FilledButton(
            onPressed: load,
            child: const Text('Lesefehler · Erneut versuchen'),
          ),
        ),
      );
    }
    if (list == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (list.isEmpty) {
      return Scaffold(
        body: Center(child: Editor(store, null, done: load)),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            ExcludeSemantics(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.asset(
                  'assets/branding/app-icon-1024.png',
                  width: 36,
                  height: 36,
                  cacheWidth: 108,
                  fit: BoxFit.cover,
                ),
              ),
            ),
            const SizedBox(width: 10),
            const Flexible(
              child: Text(
                'DARTVERSE',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(letterSpacing: 3, fontWeight: FontWeight.w900),
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 18),
            child: avatar(list.first),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 580),
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              Text(
                'Hallo, ${list.first.name}',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 20),
              Container(
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xff265884), panel],
                  ),
                  borderRadius: BorderRadius.circular(26),
                ),
                padding: const EdgeInsets.all(22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'X01   /   LOKAL',
                      style: TextStyle(
                        color: gold,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 2,
                      ),
                    ),
                    Text(
                      games.any((m) => m.game.winner != null)
                          ? 'Deine Form'
                          : 'Game on.',
                      style: TextStyle(
                        fontSize: 36,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    if (games.any((m) => m.game.winner != null))
                      FormStrip(games, list.first.id),
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      onPressed: () async {
                        final match = await Navigator.push<local.Match>(
                          context,
                          MaterialPageRoute(builder: (_) => Setup(store, list)),
                        );
                        await load();
                        if (mounted && match != null) {
                          await open(Score(store, match, names(match)));
                        }
                      },
                      icon: const Icon(Icons.add),
                      label: const Text('Neues Match'),
                    ),
                  ],
                ),
              ),
              for (final m in games)
                if (m.game.winner == null)
                  ListTile(
                    title: Text(
                      '${m.game.rules.start} · ${names(m).join(" / ")}',
                    ),
                    subtitle: Text(
                      'Fortsetzen · ${names(m)[m.game.turn]} am Wurf\n${m.game.current.left} Rest · ${m.game.visit.length}/3 Darts · ${m.created.substring(0, 10)}',
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    tileColor: panel,
                    trailing: const Icon(Icons.play_arrow, color: mint),
                    onTap: () => open(Score(store, m, names(m))),
                  ),
              const SizedBox(height: 16),
              for (final (title, icon) in [
                ('Weitere Spiele', Icons.sports_score),
                ('Statistiken', Icons.bar_chart),
                ('Entwicklung', Icons.insights),
                ('Profil', Icons.person_outline),
                ('Training', Icons.track_changes),
                ('Gegen Computer', Icons.memory),
                ('Turniere', Icons.emoji_events_outlined),
                ('Freunde', Icons.people_outline),
                ('Einstellungen', Icons.settings_outlined),
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    tileColor: panel,
                    leading: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xff203d5d),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(9),
                        child: Icon(
                          icon,
                          color: title == 'Turniere' ? gold : mint,
                        ),
                      ),
                    ),
                    title: Text(title),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      if (title == 'Profil' || title == 'Statistiken') {
                        profiles(title == 'Statistiken');
                        return;
                      }
                      open(switch (title) {
                        'Entwicklung' => Trends(store, list),
                        'Freunde' => Friends(store, list),
                        'Einstellungen' => Options(store, list),
                        'Training' => Lobby(
                          store,
                          list,
                          Mode.values.where((m) => m.training).toList(),
                        ),
                        'Turniere' => Lobby(store, list, const [
                          Mode.cup,
                          Mode.world,
                        ]),
                        'Gegen Computer' => Lobby(store, list, const [
                          Mode.bot,
                        ]),
                        _ => Lobby(store, list, const [
                          Mode.high,
                          Mode.cricket,
                          Mode.clock,
                          Mode.shanghai,
                          Mode.higherLower,
                        ]),
                      });
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class FormStrip extends StatelessWidget {
  final List<local.Match> games;
  final String id;
  const FormStrip(this.games, this.id, {super.key});
  @override
  Widget build(BuildContext context) {
    final recent = games
        .where((m) => m.game.winner != null && m.game.rules.ids.contains(id))
        .take(8)
        .toList()
        .reversed
        .toList();
    if (recent.isEmpty) return const Text('Noch keine eigenen X01-Ergebnisse');
    final points = [
      for (final m in recent) m.game.players[m.game.rules.ids.indexOf(id)].avg,
    ];
    final peak = points.fold<double>(1, (n, v) => n > v ? n : v);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Letzter Average  ·  ${points.last.toStringAsFixed(2)}',
          style: const TextStyle(color: mint, fontWeight: FontWeight.bold),
        ),
        SizedBox(
          height: 54,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final (i, v) in points.indexed)
                Expanded(
                  child: Tooltip(
                    message: 'Ø ${v.toStringAsFixed(2)}',
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      height: 5 + 41 * v / peak,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(5),
                        color: i == points.length - 1
                            ? mint
                            : const Color(0xff6ba5d6),
                      ),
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
