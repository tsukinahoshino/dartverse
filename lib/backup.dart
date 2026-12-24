import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'store.dart';
import 'arena.dart';
import 'vision.dart' show fits;
import 'x01.dart';

extension Backup on Store {
  Future<Uint8List> exportData() => db.transaction((tx) async {
    final users = await tx.query('profiles');
    final bytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'format': 'dartverse/1',
          'profiles': [
            for (final p in users)
              {
                ...p,
                'photo': p['photo'] == null
                    ? null
                    : base64Encode(p['photo'] as Uint8List),
              },
          ],
          'games': await tx.query('games'),
          'sessions': await tx.query('sessions'),
          // Player, leg and visit are derived again on import.
          'throws': {
            for (final MapEntry(:key, :value) in (await readMarks(tx)).entries)
              key: [
                for (final MapEntry(key: seq, value: mark) in value.entries)
                  [seq, ...mark.json],
              ],
          },
          'preferences': [
            for (final row in await tx.query('preferences'))
              if (!(row['id'] as String).startsWith('camera/'))
                {
                  ...row,
                  'payload': jsonEncode(
                    decodePreference(
                      row['id'] as String,
                      row['payload'] as String,
                    ),
                  ),
                },
          ],
        }),
      ),
    );
    if (bytes.length > 64000000) throw const FormatException('Datei zu groß');
    return bytes;
  });
  // Merge only new IDs. Identical existing records are safe to skip.
  Future<void> restore(Uint8List bytes) async {
    if (bytes.length > 64000000) throw const FormatException('Datei zu groß');
    final data = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    if (data['format'] != 'dartverse/1') throw const FormatException('Format');
    final users = <String>{};
    // Exports before SQLite v4 have no capture data.
    final marks = <String, Map<int, Mark>>{};
    final captured = data['throws'] as Map<String, dynamic>? ?? const {};
    for (final MapEntry(:key, :value) in captured.entries) {
      final darts = marks[key] = <int, Mark>{};
      for (final t in value as List) {
        final seq = t[0] as int;
        if (darts.containsKey(seq)) throw const FormatException('Treffer');
        darts[seq] = Mark.read(t.sublist(1));
      }
    }
    List<Hit> located(List<Hit> hits, Map<int, Mark> marks) {
      if (marks.keys.any((i) => i < 0 || i >= hits.length) ||
          !hits.every(fits)) {
        throw const FormatException('Trefferposition');
      }
      return hits;
    }

    String check(Map row) {
      final id = row['id'] as String;
      if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(id) ||
          (row['created'] as String).length < 10 ||
          DateTime.tryParse(row['created'] as String) == null) {
        throw const FormatException('ID oder Zeit');
      }
      return id;
    }

    await db.transaction((tx) async {
      // Existing capture data stays. It is only added where none is stored.
      Future<void> addThrows(
        String match,
        List<Map<String, Object?>> rows,
      ) async {
        if (rows.isEmpty) return;
        final found = await tx.query(
          'throws',
          where: 'matchId=?',
          whereArgs: [match],
          orderBy: 'seq',
        );
        if (found.isEmpty) {
          await syncThrows(tx, match, rows);
        } else if (jsonEncode(found) != jsonEncode(rows)) {
          throw const FormatException('Konflikt mit vorhandenen Treffern');
        }
      }

      Future<bool> insert(String table, Map<String, Object?> values) async {
        final found = await tx.query(
          table,
          where: 'id=?',
          whereArgs: [values['id']],
        );
        if (found.isEmpty) {
          await tx.insert(table, values);
          return true;
        }
        for (final k in values.keys) {
          if (k != 'revision' &&
              jsonEncode(values[k]) != jsonEncode(found.single[k])) {
            throw const FormatException('Konflikt mit vorhandenen Daten');
          }
        }
        return false;
      }

      for (final p in data['profiles'] as List) {
        final id = check(p);
        final name = p['name'] as String;
        if (!users.add(id) || name.trim().isEmpty || name.length > 256) {
          throw const FormatException('Profil');
        }
        final image = p['photo'] == null ? null : base64Decode(p['photo']);
        if (image != null && (image.length < 8 || image.length > 8000000)) {
          throw const FormatException('Bild');
        }
        if (image != null) {
          final codec = await ui.instantiateImageCodec(
            image,
            targetWidth: 384,
            allowUpscaling: false,
          );
          try {
            final frame = await codec.getNextFrame();
            frame.image.dispose();
          } finally {
            codec.dispose();
          }
        }
        await insert('profiles', {
          'id': id,
          'created': p['created'],
          'name': name,
          'photo': image,
        });
      }
      for (final row in data['games'] as List) {
        final id = check(row);
        final rules = Rules.read(jsonDecode(row['rules']));
        if (!users.containsAll(rules.ids)) {
          throw const FormatException('Spieler');
        }
        final known = marks.remove(id) ?? const <int, Mark>{};
        final g = Game(
          rules,
          located(readHits(jsonDecode(row['hits']), known), known),
        );
        final winner = g.winner == null ? null : rules.ids[g.winner!];
        if (winner != row['winner']) throw const FormatException('Sieger');
        final fresh = await insert('games', {
          'id': id,
          'created': row['created'],
          'hits': jsonEncode(g.history.map((h) => h.json).toList()),
          'rules': jsonEncode(rules.json),
          'winner': winner,
          'revision': 0,
        });
        if (fresh && winner != null) {
          for (final (i, p) in g.players.indexed) {
            await tx.insert('results', {
              'game': id,
              'player': rules.ids[i],
              'stats': jsonEncode(p.totals),
            });
          }
        }
        await addThrows(id, throwRows(id, rules.ids, g.history, g.places));
      }
      for (final row in data['sessions'] as List) {
        final id = check(row);
        final known = marks.remove(id) ?? const <int, Mark>{};
        final a = Arena.read(jsonDecode(row['payload']), known);
        located(a.hits, known);
        if (!users.containsAll(a.ids.where((id) => !machine(id))) ||
            a.ids.every(machine) ||
            !a.done && machine(a.ids[a.turn])) {
          throw const FormatException('Teilnehmer');
        }
        await insert('sessions', {
          'id': id,
          'created': row['created'],
          'payload': jsonEncode(a.json),
          'revision': 0,
        });
        await addThrows(id, throwRows(id, a.ids, a.hits, a.places));
      }
      if (marks.isNotEmpty) throw const FormatException('Treffer ohne Match');
      for (final pref in data['preferences'] as List) {
        final id = pref['id'] as String;
        final map = jsonDecode(pref['payload']) as Map<String, dynamic>;
        if (id == 'defaults') {
          if ([
                'start',
                'legs',
                'sets',
                'entry',
                'exit',
              ].any((k) => map[k] is! int) ||
              ![301, 501, 701].contains(map['start']) ||
              ![1, 2, 3, 4, 5].contains(map['legs']) ||
              ![1, 2, 3, 4, 5].contains(map['sets']) ||
              !Entry.values.asMap().containsKey(map['entry']) ||
              !Exit.values.asMap().containsKey(map['exit']) ||
              map['large'] is! bool ||
              map['contrast'] is! bool) {
            throw const FormatException('Einstellungen');
          }
        } else if (!users.contains(id) ||
            map['grams'] != null &&
                (map['grams'] is! num || map['grams'] <= 0)) {
          throw const FormatException('Gewicht');
        }
        if ((await tx.query(
          'preferences',
          where: 'id=?',
          whereArgs: [id],
        )).isEmpty) {
          await tx.insert('preferences', {
            'id': id,
            'payload': jsonEncode(map),
          });
        }
      }
    });
  }
}
