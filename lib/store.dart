import 'dart:convert';
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import 'x01.dart';
import 'arena.dart';

export 'x01.dart' show newId;

typedef Profile = ({String id, String name, Uint8List? photo, String created});

class Match {
  final String id, created;
  final Game game;
  int _revision;
  int get revision => _revision;
  Match(this.id, this.created, this.game, [this._revision = -1]);
  factory Match.start(Rules rules) =>
      Match(newId(), DateTime.now().toUtc().toIso8601String(), Game(rules));
  Match withGame(Game g) => Match(id, created, g, _revision);
}

/// Database rows for all darts with capture data. Player, leg and visit come
/// from the replayed rules, never from the caller.
List<Map<String, Object?>> throwRows(
  String match,
  List<String> ids,
  List<Hit> hits,
  List<Place> places,
) => [
  for (final (i, h) in hits.indexed)
    if (h.mark case final m?)
      {
        'id': m.id,
        'matchId': match,
        'seq': i,
        'playerId': ids[places[i].player],
        'legId': '$match:${places[i].leg}',
        'visitId': '$match:${places[i].leg}:${places[i].visit}',
        'dart': places[i].dart,
        'segment': h.segment,
        'multiplier': h.multiplier,
        'value': h.value,
        'x': m.x,
        'y': m.y,
        'source': m.source.name,
        'confidence': m.confidence,
        'thrownAt': m.at.toIso8601String(),
      },
];

/// Makes the stored darts of a match equal to [rows]. Undone darts disappear.
/// Call only inside the transaction that also writes the score.
Future<void> syncThrows(
  Transaction tx,
  String match,
  List<Map<String, Object?>> rows,
) async {
  final wanted = {for (final r in rows) r['seq']: r['id']};
  final kept = <Object?>{};
  for (final old in await tx.query(
    'throws',
    columns: ['seq', 'id'],
    where: 'matchId=?',
    whereArgs: [match],
  )) {
    if (wanted[old['seq']] == old['id']) {
      kept.add(old['id']);
    } else {
      await tx.delete('throws', where: 'id=?', whereArgs: [old['id']]);
    }
  }
  for (final r in rows) {
    if (!kept.contains(r['id'])) await tx.insert('throws', r);
  }
}

/// Capture data per match and position in its dart history.
Future<Map<String, Map<int, Mark>>> readMarks(DatabaseExecutor db) async {
  final result = <String, Map<int, Mark>>{};
  for (final r in await db.query('throws', orderBy: 'matchId, seq')) {
    (result[r['matchId'] as String] ??= {})[r['seq'] as int] = Mark.read([
      for (final k in ['id', 'source', 'x', 'y', 'confidence', 'thrownAt'])
        r[k],
    ]);
  }
  return result;
}

class Store {
  // matchId refers to games or sessions, both use random 128-bit IDs.
  static Future<void> _v4(DatabaseExecutor db) => db.execute('''
CREATE TABLE throws(
  id TEXT PRIMARY KEY,
  matchId TEXT NOT NULL,
  seq INTEGER NOT NULL CHECK(seq >= 0),
  playerId TEXT NOT NULL REFERENCES profiles(id),
  legId TEXT NOT NULL,
  visitId TEXT NOT NULL,
  dart INTEGER NOT NULL CHECK(dart BETWEEN 1 AND 3),
  segment INTEGER NOT NULL,
  multiplier INTEGER NOT NULL,
  value INTEGER NOT NULL CHECK(value = segment * multiplier),
  x REAL,
  y REAL,
  source TEXT NOT NULL CHECK(source IN ('camera', 'board', 'score')),
  confidence REAL CHECK(confidence BETWEEN 0 AND 1),
  thrownAt TEXT NOT NULL,
  UNIQUE(matchId, seq),
  UNIQUE(visitId, dart),
  CHECK((x IS NULL) = (y IS NULL)),
  CHECK(source <> 'score' OR x IS NULL),
  CHECK(source <> 'board' OR x IS NOT NULL),
  CHECK(source = 'camera' OR confidence IS NULL)
)''');

  static Future<void> _v3(DatabaseExecutor db) async {
    await db.execute(
      'CREATE TABLE sessions(id TEXT PRIMARY KEY, created TEXT NOT NULL, payload TEXT NOT NULL, revision INTEGER NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE preferences(id TEXT PRIMARY KEY, payload TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE friends(id TEXT PRIMARY KEY REFERENCES profiles(id), publicKey TEXT UNIQUE NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE signatures(game TEXT PRIMARY KEY REFERENCES games(id), payload TEXT NOT NULL)',
    );
  }

  final Database db;
  Store(this.db);
  static Future<Store> open(DatabaseFactory factory, String path) async {
    final db = await factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 4,
        onUpgrade: (db, old, _) async {
          if (old < 3) await _v3(db);
          if (old < 2) {
            await db.execute(
              'ALTER TABLE games ADD COLUMN revision INTEGER NOT NULL DEFAULT 0',
            );
          }
          // Older darts keep no row. Their source and time are unknown.
          if (old < 4) await _v4(db);
        },
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, _) async {
          await _v3(db);
          await db.execute(
            'CREATE TABLE profiles(id TEXT PRIMARY KEY,name TEXT NOT NULL,photo BLOB,created TEXT NOT NULL)',
          );
          await db.execute(
            'CREATE TABLE games(id TEXT PRIMARY KEY,created TEXT NOT NULL,rules TEXT NOT NULL,hits TEXT NOT NULL,winner TEXT REFERENCES profiles(id),revision INTEGER NOT NULL DEFAULT 0)',
          );
          await db.execute(
            'CREATE TABLE results(game TEXT REFERENCES games(id),player TEXT REFERENCES profiles(id),stats TEXT NOT NULL,PRIMARY KEY(game,player))',
          );
          await _v4(db);
        },
      ),
    );
    return Store(db);
  }

  Future<void> profile(String name, Uint8List? photo, [Profile? old]) async {
    if (name.trim().isEmpty) {
      throw ArgumentError('Name fehlt');
    }
    final values = {'name': name.trim(), 'photo': photo};
    if (old == null) {
      await db.insert('profiles', {
        ...values,
        'id': newId(),
        'created': DateTime.now().toUtc().toIso8601String(),
      });
    } else {
      await db.update('profiles', values, where: 'id=?', whereArgs: [old.id]);
    }
  }

  Future<List<Profile>> profiles() async => [
    for (final row in await db.query('profiles', orderBy: 'rowid'))
      (
        id: row['id'] as String,
        name: row['name'] as String,
        photo: row['photo'] as Uint8List?,
        created: row['created'] as String,
      ),
  ];
  Future<void> save(Match m) async {
    final revision = m._revision;
    final g = m.game;
    final data = {
      'revision': revision + 1,
      'created': m.created,
      'rules': jsonEncode(g.rules.json),
      'hits': jsonEncode(g.history.map((h) => h.json).toList()),
      'winner': g.winner == null ? null : g.rules.ids[g.winner!],
    };
    final results = [
      if (g.winner != null)
        for (final p in g.players) jsonEncode(p.totals),
    ];
    // Built before the first await, the caller may keep changing the game.
    final darts = throwRows(m.id, g.rules.ids, g.history, g.places);
    await db.transaction((tx) async {
      if (revision < 0) {
        final known = (await tx.query(
          'profiles',
          columns: ['id'],
        )).map((row) => row['id']).toSet();
        if (!known.containsAll(g.rules.ids)) {
          throw StateError('Unbekanntes Profil');
        }
        await tx.insert('games', {'id': m.id, ...data});
      } else if (await tx.update(
            'games',
            data,
            where: 'id=? AND revision=? AND rules=? AND created=?',
            whereArgs: [m.id, revision, data['rules'], m.created],
          ) !=
          1) {
        throw StateError('Spielstand hat sich geändert. Match erneut öffnen.');
      }
      await tx.delete('results', where: 'game=?', whereArgs: [m.id]);
      await tx.delete('signatures', where: 'game=?', whereArgs: [m.id]);
      for (final (i, stats) in results.indexed) {
        await tx.insert('results', {
          'game': m.id,
          'player': g.rules.ids[i],
          'stats': stats,
        });
      }
      await syncThrows(tx, m.id, darts);
    });
    m._revision = revision + 1;
  }

  Future<List<Match>> games() => db.transaction((tx) async {
    final marks = await readMarks(tx);
    return [
      for (final row in await tx.query('games', orderBy: 'rowid DESC'))
        Match(
          row['id'] as String,
          row['created'] as String,
          Game(
            Rules.read(jsonDecode(row['rules'] as String)),
            readHits(
              jsonDecode(row['hits'] as String),
              marks[row['id']] ?? const {},
            ),
          ),
          row['revision'] as int,
        ),
    ];
  });
  Future<Map<String, int>> stats(String id) async {
    final result = Player().totals;
    for (final row in await db.query(
      'results',
      where: 'player=?',
      whereArgs: [id],
    )) {
      final data = Map<String, int>.from(jsonDecode(row['stats'] as String));
      for (final k in data.keys) {
        result[k] = result[k]! + data[k]!;
      }
    }
    return result;
  }
}

class Session {
  final String id, created;
  final Arena arena;
  final int version;
  Session(this.id, this.created, this.arena, this.version);
  factory Session.start(Arena arena) =>
      Session(newId(), DateTime.now().toUtc().toIso8601String(), arena, -1);
  factory Session.row(
    Map<String, Object?> row, [
    Map<int, Mark> marks = const {},
  ]) => Session(
    row['id'] as String,
    row['created'] as String,
    Arena.read(jsonDecode(row['payload'] as String), marks),
    row['revision'] as int,
  );
}

extension LocalData on Store {
  Future<List<Session>> sessions() => db.transaction((tx) async {
    final marks = await readMarks(tx);
    return [
      for (final row in await tx.query('sessions', orderBy: 'created DESC'))
        Session.row(row, marks[row['id']] ?? const {}),
    ];
  });
  Future<Session> record(Session s, Arena next) async {
    final data = {
      'created': s.created,
      'payload': jsonEncode(next.json),
      'revision': s.version + 1,
    };
    final darts = throwRows(s.id, next.ids, next.hits, next.places);
    await db.transaction((tx) async {
      if (s.version < 0) {
        final ids = (await tx.query(
          'profiles',
          columns: ['id'],
        )).map((r) => r['id']).toSet();
        if (!ids.containsAll(next.ids.where((id) => !machine(id)))) {
          throw StateError('Profil fehlt');
        }
        await tx.insert('sessions', {'id': s.id, ...data});
      } else if (await tx.update(
            'sessions',
            data,
            where: 'id=? AND revision=?',
            whereArgs: [s.id, s.version],
          ) !=
          1) {
        throw StateError('Spiel erneut öffnen');
      }
      await syncThrows(tx, s.id, darts);
    });
    return Session(s.id, s.created, next, s.version + 1);
  }

  Future<Map<String, dynamic>> pref(String id) async {
    final rows = await db.query('preferences', where: 'id=?', whereArgs: [id]);
    if (rows.isEmpty) return {};
    return decodePreference(id, rows.single['payload'] as String);
  }

  Future<void> put(String id, Map<String, dynamic> data) async {
    await db.insert('preferences', {
      'id': id,
      'payload': jsonEncode(data),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}

Map<String, dynamic> decodePreference(String id, String payload) {
  final data = jsonDecode(payload) as Map<String, dynamic>;
  // Older imports accepted e.g. 501.0 for integer dropdowns.
  if (id == 'defaults') {
    for (final key in ['start', 'legs', 'sets']) {
      final value = data[key];
      if (value is double && value.isFinite && value == value.toInt()) {
        data[key] = value.toInt();
      }
    }
  }
  return data;
}
