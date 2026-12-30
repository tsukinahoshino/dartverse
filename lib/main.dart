import 'arena.dart';
import 'play.dart';
import 'social.dart';
import 'options.dart';
import 'trends.dart';
import 'profile.dart';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'palette.dart';

import 'package:sqflite/sqflite.dart';

import 'store.dart' as local;
import 'setup.dart';
import 'score.dart';
import 'update.dart';
import 'update_card.dart';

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
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xff081221),
          // The system bars stay dark when the phone itself is in light mode.
          systemOverlayStyle: SystemUiOverlayStyle(
            statusBarBrightness: Brightness.dark,
            statusBarIconBrightness: Brightness.light,
            systemNavigationBarColor: Color(0xff081221),
            systemNavigationBarIconBrightness: Brightness.light,
            systemNavigationBarContrastEnforced: false,
          ),
        ),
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
  // Bottom bar: 0 online, 1 start, 2 statistics.
  int tab = 1;
  local.Store get store => widget.store;
  late final AppLifecycleListener lifecycle;
  bool announced = false;

  @override
  void initState() {
    super.initState();
    load();
    updater.addListener(announce);
    lifecycle = AppLifecycleListener(onResume: checkForUpdate);
    checkForUpdate();
  }

  @override
  void dispose() {
    updater.removeListener(announce);
    lifecycle.dispose();
    super.dispose();
  }

  void checkForUpdate() {
    if (defaults.value['updates'] != false) updater.auto();
  }

  /// Points to a finished download once, but never over a running game.
  void announce() {
    final release = updater.release;
    if (announced ||
        updater.file == null ||
        release == null ||
        !mounted ||
        people?.isNotEmpty != true ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    announced = true;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Update ${release.version}'),
        content: const Text(
          'Die neue Version ist heruntergeladen. Deine Daten bleiben erhalten.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Später'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              installUpdate(context);
            },
            child: const Text('Installieren'),
          ),
        ],
      ),
    );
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

  void profiles() {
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
                'Lokale Profile',
                style: Theme.of(ctx).textTheme.headlineSmall,
              ),
              for (final p in people!)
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
              FilledButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  edit();
                },
                child: const Text('Spieler hinzufügen'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> newMatch() async {
    final match = await Navigator.push<local.Match>(
      context,
      MaterialPageRoute(builder: (_) => Setup(store, people!)),
    );
    await load();
    if (mounted && match != null) {
      await open(Score(store, match, names(match)));
    }
  }

  void select(String title) {
    switch (title) {
      case 'Startseite':
        setState(() => tab = 1);
      case 'Online':
        setState(() => tab = 0);
      case 'Statistiken':
        setState(() => tab = 2);
      case 'Neues Match':
        newMatch();
      case 'Profil':
        profiles();
      default:
        final list = people!;
        open(switch (title) {
          'Entwicklung' => Trends(store, list),
          'Freunde' => Friends(store, list),
          'Einstellungen' => Options(store, list),
          'Training' => Lobby(
            store,
            list,
            Mode.values.where((m) => m.training).toList(),
          ),
          'Turniere' => Lobby(store, list, const [Mode.cup, Mode.world]),
          'Gegen Computer' => Lobby(store, list, const [Mode.bot]),
          _ => Lobby(store, list, const [
            Mode.high,
            Mode.cricket,
            Mode.clock,
            Mode.shanghai,
            Mode.higherLower,
          ]),
        });
    }
  }

  List<String> names(local.Match m) => [
    for (final id in m.game.rules.ids)
      people!.firstWhere((p) => p.id == id).name,
  ];

  Widget sideMenu() => Drawer(
    child: Builder(
      builder: (ctx) => ListView(
        padding:
            const EdgeInsets.all(12) +
            EdgeInsets.only(
              top: MediaQuery.paddingOf(ctx).top,
              bottom: MediaQuery.paddingOf(ctx).bottom,
            ),
        children: [
          ListTile(
            contentPadding: const EdgeInsets.all(8),
            leading: avatar(people!.first),
            title: Text(
              people!.first.name,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
            ),
            onTap: () {
              Navigator.pop(ctx);
              profiles();
            },
          ),
          const SizedBox(height: 8),
          for (final (title, icon) in const [
            ('Startseite', Icons.home_outlined),
            ('Neues Match', Icons.add_circle_outline),
            ('Weitere Spiele', Icons.sports_score),
            ('Training', Icons.track_changes),
            ('Gegen Computer', Icons.memory),
            ('Turniere', Icons.emoji_events_outlined),
            ('Online', Icons.public),
            ('Freunde', Icons.people_outline),
            ('Statistiken', Icons.bar_chart),
            ('Entwicklung', Icons.insights),
            ('Profil', Icons.person_outline),
            ('Einstellungen', Icons.settings_outlined),
          ])
            menuEntry(ctx, title, icon),
        ],
      ),
    ),
  );

  Widget menuEntry(BuildContext ctx, String title, IconData icon) {
    final here = title == const ['Online', 'Startseite', 'Statistiken'][tab];
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: panel,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: here ? mint : Colors.transparent,
                width: 4,
              ),
            ),
          ),
          child: ListTile(
            selected: here,
            leading: Icon(icon),
            title: Text(
              title,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                letterSpacing: .5,
              ),
            ),
            onTap: () {
              Navigator.pop(ctx);
              select(title);
            },
          ),
        ),
      ),
    );
  }

  /// A large coloured card, two per row where the text still fits.
  Widget tiles(List<(String, String, IconData, Color)> cards) => LayoutBuilder(
    builder: (context, box) {
      final two =
          cards.length > 1 &&
          box.maxWidth >= 340 &&
          MediaQuery.textScalerOf(context).scale(10) <= 12;
      return Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final (title, text, icon, color) in cards)
            SizedBox(
              width: two ? (box.maxWidth - 10) / 2 : box.maxWidth,
              child: Material(
                color: color,
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => select(title),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(icon, size: 34, color: Colors.white),
                        const SizedBox(height: 14),
                        Text(
                          title,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(text, style: const TextStyle(color: Colors.white)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );

  List<Widget> onlineTab() => [
    Card(
      color: panel,
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          children: [
            const Icon(Icons.public, size: 48, color: mint),
            const SizedBox(height: 12),
            Text(
              'Online spielen',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            const Text(
              'Noch nicht verfügbar. Dartverse speichert alles auf deinem Gerät, ohne Konto.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    ),
    const SizedBox(height: 10),
    tiles(const [
      (
        'Freunde',
        'Freundescodes zeigen und scannen.',
        Icons.people_outline,
        Color(0xff2463a8),
      ),
    ]),
  ];

  List<Widget> statsTab() => [
    tiles(const [
      (
        'Entwicklung',
        'Verlauf, Rekorde und Trefferbilder.',
        Icons.insights,
        Color(0xff1f7a68),
      ),
    ]),
    const SizedBox(height: 16),
    for (final p in people!)
      ExpansionTile(
        key: PageStorageKey(p.id),
        leading: avatar(p),
        title: Text(p.name),
        children: [
          FutureBuilder(
            future: store.stats(p.id),
            builder: (_, s) => s.hasData
                ? summary(s.data!)
                : Text(s.hasError ? 'Lesefehler' : '…'),
          ),
        ],
      ),
    const ListTile(
      title: Text('Matchverlauf', style: TextStyle(color: gold)),
    ),
    if (games.every((m) => m.game.winner == null))
      const Text('Noch keine abgeschlossenen Matches.'),
    for (final m in games)
      if (m.game.winner != null)
        ListTile(
          title: Text('${m.game.rules.start} · ${names(m).join(" / ")}'),
          subtitle: Text(
            m.game.rules.solo
                ? '${m.created.substring(0, 10)} · Solo · ${m.game.history.length} Darts'
                : '${m.created.substring(0, 10)} · Sieg für ${names(m)[m.game.winner!]}',
          ),
          onTap: () => open(Score(store, m, names(m), archive: true)),
        ),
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
    final page = Scaffold(
      drawer: sideMenu(),
      bottomNavigationBar: NavigationBar(
        backgroundColor: panel,
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.public), label: 'Online'),
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            label: 'Start',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart),
            label: 'Statistik',
          ),
        ],
      ),
      appBar: AppBar(
        leading: Builder(
          builder: (ctx) => IconButton(
            tooltip: 'Menü',
            icon: const Icon(Icons.menu),
            onPressed: () => Scaffold.of(ctx).openDrawer(),
          ),
        ),
        titleSpacing: 0,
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
            Flexible(
              child: Text(
                const ['ONLINE', 'DARTVERSE', 'STATISTIK'][tab],
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  letterSpacing: 3,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: IconButton(
              tooltip: 'Profil',
              icon: avatar(list.first),
              onPressed: profiles,
            ),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 580),
          child: ListView(
            key: PageStorageKey(tab),
            padding: const EdgeInsets.all(18),
            children: [
              if (tab == 0) ...onlineTab(),
              if (tab == 2) ...statsTab(),
              if (tab == 1) ...[
                const UpdateCard(),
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
                        onPressed: newMatch,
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
                tiles(const [
                  (
                    'Weitere Spiele',
                    'Cricket, Higher or Lower und mehr.',
                    Icons.sports_score,
                    Color(0xffb8472a),
                  ),
                  (
                    'Training',
                    'Singles, Doubles, Checkouts.',
                    Icons.track_changes,
                    Color(0xff1f7a68),
                  ),
                  (
                    'Gegen Computer',
                    'Sechs Spielstärken.',
                    Icons.memory,
                    Color(0xff6b52b8),
                  ),
                  (
                    'Turniere',
                    'K.-o. und WM.',
                    Icons.emoji_events_outlined,
                    Color(0xff94600f),
                  ),
                ]),
              ],
            ],
          ),
        ),
      ),
    );
    return PopScope(
      canPop: tab == 1,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => tab = 1);
      },
      child: page,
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
