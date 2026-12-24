import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import 'x01.dart';

String newId() {
  final rng = Random.secure();
  return List.generate(
    16,
    (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

typedef Profile = ({String id, String name, Uint8List? photo, String created});

class Match {
  final String id, created;
  final Game game;
  int _revision;
  Match(this.id, this.created, this.game, [this._revision = -1]);
  factory Match.start(Rules rules) =>
      Match(newId(), DateTime.now().toUtc().toIso8601String(), Game(rules));
  Match withGame(Game g) => Match(id, created, g, _revision);
}

class Store {
  final Database db;
  Store(this.db);
  static Future<Store> open(DatabaseFactory factory, String path) async {
    final db = await factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 2,
        onUpgrade: (db, old, _) async {
          if (old < 2) {
            await db.execute(
              'ALTER TABLE games ADD COLUMN revision INTEGER NOT NULL DEFAULT 0',
            );
          }
        },
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE profiles(id TEXT PRIMARY KEY,name TEXT NOT NULL,photo BLOB,created TEXT NOT NULL)',
          );
          await db.execute(
            'CREATE TABLE games(id TEXT PRIMARY KEY,created TEXT NOT NULL,rules TEXT NOT NULL,hits TEXT NOT NULL,winner TEXT REFERENCES profiles(id),revision INTEGER NOT NULL DEFAULT 0)',
          );
          await db.execute(
            'CREATE TABLE results(game TEXT REFERENCES games(id),player TEXT REFERENCES profiles(id),stats TEXT NOT NULL,PRIMARY KEY(game,player))',
          );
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
      for (final (i, stats) in results.indexed) {
        await tx.insert('results', {
          'game': m.id,
          'player': g.rules.ids[i],
          'stats': stats,
        });
      }
    });
    m._revision = revision + 1;
  }

  Future<List<Match>> games() async => [
    for (final row in await db.query('games', orderBy: 'rowid DESC'))
      Match(
        row['id'] as String,
        row['created'] as String,
        Game(
          Rules.read(jsonDecode(row['rules'] as String)),
          (jsonDecode(row['hits'] as String) as List).map(
            (h) => Hit(h[0], h[1]),
          ),
        ),
        row['revision'] as int,
      ),
  ];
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
