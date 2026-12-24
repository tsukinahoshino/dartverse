import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'store.dart' as local;
import 'palette.dart';

abstract interface class ResultRelay {
  Future<void> sendVerified(String signedResult);
}

final algorithm = Ed25519();
final _loadingKeys = <String, Future<SimpleKeyPair>>{};
Future<SimpleKeyPair> deviceKey(String id) => _loadingKeys.putIfAbsent(
  id,
  () => _loadKey(id).whenComplete(() {
    _loadingKeys.remove(id);
  }),
);

Future<SimpleKeyPair> _loadKey(String id) async {
  const storage = FlutterSecureStorage();
  final label = 'dv-sign-v1-$id';
  final saved = await storage.read(key: label);
  if (saved != null) return algorithm.newKeyPairFromSeed(base64Decode(saved));
  final key = await algorithm.newKeyPair();
  await storage.write(
    key: label,
    value: base64Encode(await key.extractPrivateKeyBytes()),
  );
  return key;
}

Future<String> signData(SimpleKeyPair key, Map<String, dynamic> data) async {
  final raw = jsonEncode(data);
  final signature = await algorithm.sign(utf8.encode(raw), keyPair: key);
  return jsonEncode({
    'data': raw,
    'key': base64Encode((signature.publicKey as SimplePublicKey).bytes),
    'sig': base64Encode(signature.bytes),
  });
}

Future<({String key, Map<String, dynamic> data})> verifyData(String raw) async {
  final j = jsonDecode(raw);
  final key = SimplePublicKey(
    base64Decode(j['key']),
    type: KeyPairType.ed25519,
  );
  if (!await algorithm.verify(
    utf8.encode(j['data']),
    signature: Signature(base64Decode(j['sig']), publicKey: key),
  )) {
    throw const FormatException('Signatur');
  }
  return (
    key: base64Encode(key.bytes),
    data: jsonDecode(j['data']) as Map<String, dynamic>,
  );
}

Future<String> friendId(String publicKey) async => base64UrlEncode(
  (await Sha256().hash(base64Decode(publicKey))).bytes.take(12).toList(),
);
Future<void> signResult(local.Store store, local.Match match) async {
  final g = match.game;
  if (g.winner == null) return;
  final owner = (await store.profiles()).first;
  if (!g.rules.ids.contains(owner.id)) throw StateError('Hauptprofil fehlt');
  final key = await deviceKey(owner.id);
  final hits = [for (final h in g.history) h.json];
  final winner = g.rules.ids[g.winner!];
  final payload = await signData(key, {
    'type': 'dartverse/result/1',
    'id': match.id,
    'owner': owner.id,
    'rules': g.rules.json,
    'hits': hits,
    'winner': winner,
  });
  await store.db.transaction((tx) async {
    final rows = await tx.query(
      'games',
      where: 'id=? AND revision=? AND winner IS NOT NULL',
      whereArgs: [match.id, match.revision],
    );
    if (rows.isEmpty ||
        rows.single['winner'] != winner ||
        rows.single['rules'] != jsonEncode(g.rules.json) ||
        rows.single['hits'] != jsonEncode(hits)) {
      throw StateError('Veraltet');
    }
    await tx.delete('signatures', where: 'game=?', whereArgs: [match.id]);
    await tx.insert('signatures', {'game': match.id, 'payload': payload});
  });
}

class Friends extends StatefulWidget {
  final local.Store store;
  final List<local.Profile> people;
  const Friends(this.store, this.people, {super.key});
  @override
  State<Friends> createState() => _FriendsState();
}

class _FriendsState extends State<Friends> {
  late final me = widget.people.first;
  late Future<Widget> view = load();
  Future<void> scan(String own) async {
    bool read = false;
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          appBar: AppBar(title: const Text('Freundescode scannen')),
          body: MobileScanner(
            onDetect: (capture) {
              final value = capture.barcodes.firstOrNull?.rawValue;
              if (!read &&
                  value != null &&
                  ctx.mounted &&
                  ModalRoute.of(ctx)?.isCurrent == true) {
                read = true;
                Navigator.pop(ctx, value);
              }
            },
          ),
        ),
      ),
    );
    if (code == null) return;
    try {
      final parsed = await verifyData(code);
      final name = parsed.data['name'] as String;
      if (parsed.data['type'] != 'dartverse/friend/1' ||
          name.trim().isEmpty ||
          name.length > 256 ||
          parsed.key == own) {
        throw const FormatException();
      }
      final fingerprint = await friendId(parsed.key);
      if (!mounted) return;
      if (await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(name),
              content: Text('ID persönlich abgleichen\n$fingerprint'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Abbrechen'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Hinzufügen'),
                ),
              ],
            ),
          ) !=
          true) {
        return;
      }
      await widget.store.db.transaction((tx) async {
        final id = local.newId();
        await tx.insert('profiles', {
          'id': id,
          'name': name,
          'created': DateTime.now().toUtc().toIso8601String(),
        });
        await tx.insert('friends', {'id': id, 'publicKey': parsed.key});
      });
      if (mounted) setState(() => view = load());
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Ungültiger, eigener oder bereits bekannter Code'),
          ),
        );
      }
    }
  }

  Future<Widget> load() async {
    final key = await deviceKey(me.id);
    final public = base64Encode((await key.extractPublicKey()).bytes);
    final qr = await signData(key, {
      'type': 'dartverse/friend/1',
      'name': me.name,
    });
    final rows = await widget.store.db.rawQuery(
      'SELECT profiles.id, name, publicKey FROM friends JOIN profiles ON profiles.id=friends.id',
    );
    final games = await widget.store.games();
    final ranking =
        <({String name, String id, int wins, int played, double avg})>[];
    for (final row in [
      {'id': me.id, 'name': me.name},
      ...rows,
    ]) {
      final id = row['id'] as String;
      final shared = games.where(
        (g) =>
            g.game.winner != null &&
            g.game.rules.ids.contains(me.id) &&
            g.game.rules.ids.contains(id) &&
            rows.any((r) => g.game.rules.ids.contains(r['id'])),
      );
      int pts = 0, darts = 0, wins = 0;
      for (final m in shared) {
        final p = m.game.players[m.game.rules.ids.indexOf(id)];
        pts += p.totals['points']!;
        darts += p.totals['darts']!;
        wins += p.totals['matches']!;
      }
      ranking.add((
        id: id,
        name: row['name'] as String,
        wins: wins,
        played: shared.length,
        avg: darts == 0 ? 0 : 3 * pts / darts,
      ));
    }
    ranking.sort((a, b) => b.wins.compareTo(a.wins));
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Center(
          child: QrImageView(
            data: qr,
            size: 248,
            backgroundColor: Colors.white,
            padding: const EdgeInsets.all(16),
          ),
        ),
        Center(child: SelectableText('${me.name} · ${await friendId(public)}')),
        FilledButton.icon(
          icon: const Icon(Icons.qr_code_scanner),
          onPressed: () => scan(public),
          label: const Text('Freund hinzufügen'),
        ),
        const Text(
          'Lokale Rangliste · gemeinsame X01-Matches',
          style: TextStyle(color: mint),
        ),
        for (final r in ranking)
          ExpansionTile(
            title: Text(r.name),
            subtitle: Text(
              '${r.wins} Siege / ${r.played} · Ø ${r.avg.toStringAsFixed(1)}',
            ),
            children: [
              for (final g in games)
                if (g.game.winner != null &&
                    g.game.rules.ids.contains(me.id) &&
                    g.game.rules.ids.contains(r.id) &&
                    rows.any((row) => g.game.rules.ids.contains(row['id'])))
                  ListTile(
                    title: Text(
                      '${g.created.substring(0, 10)} · ${g.game.rules.start}',
                    ),
                    subtitle: Text(
                      g.game.rules.ids[g.game.winner!] == r.id
                          ? 'Gewonnen'
                          : 'Verloren',
                    ),
                  ),
              if (r.id != me.id)
                TextButton(
                  onPressed: () async {
                    await widget.store.db.delete(
                      'friends',
                      where: 'id=?',
                      whereArgs: [r.id],
                    );
                    if (mounted) setState(() => view = load());
                  },
                  child: const Text('Verknüpfung lösen · Profil behalten'),
                ),
            ],
          ),
        const Text('Nur auf diesem Gerät. Keine Online-Synchronisierung.'),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Freunde')),
    body: FutureBuilder(
      future: view,
      builder: (_, s) =>
          s.data ??
          Center(
            child: s.hasError
                ? const Text('Sichere Identität nicht verfügbar')
                : const CircularProgressIndicator(),
          ),
    ),
  );
}
