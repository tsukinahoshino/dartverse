import 'package:material_ui/material_ui.dart';
import 'package:file_picker/file_picker.dart';

import 'store.dart' as local;
import 'backup.dart';
import 'x01.dart';
import 'palette.dart';
import 'announcements.dart';
import 'update.dart';
import 'update_card.dart';

final defaults = ValueNotifier<Map<String, dynamic>>({});

class Options extends StatefulWidget {
  final local.Store store;
  final List<local.Profile> people;
  const Options(this.store, this.people, {super.key});
  @override
  State<Options> createState() => _OptionsState();
}

class _OptionsState extends State<Options> {
  late final values = <String, dynamic>{
    'start': 501,
    'entry': 0,
    'exit': 1,
    'legs': 1,
    'sets': 1,
    'contrast': false,
    'large': false,
    'updates': true,
    ...defaults.value,
  };
  bool busy = false;
  Future<void> action(Future<String> Function() task) async {
    if (busy) return;
    setState(() => busy = true);
    String msg;
    try {
      msg = await task();
    } catch (_) {
      msg = 'Vorgang fehlgeschlagen. Daten und Berechtigungen prüfen.';
    }
    if (mounted) {
      setState(() => busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Widget choice(
    String key,
    String label,
    List<int> items, [
    List<String>? names,
  ]) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: DropdownButtonFormField<int>(
      initialValue: values[key],
      decoration: InputDecoration(labelText: label),
      items: [
        for (final v in items)
          DropdownMenuItem(value: v, child: Text(names?[v] ?? '$v')),
      ],
      onChanged: (v) => values[key] = v,
    ),
  );
  Future<void> weight(local.Profile p) async {
    final data = await widget.store.pref(p.id);
    var grams = data['grams']?.toString() ?? '';
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(p.name),
        content: TextFormField(
          initialValue: grams,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Dartgewicht in g'),
          onChanged: (v) => grams = v,
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Speichern'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await action(() async {
        final n = grams.trim().isEmpty
            ? null
            : double.parse(grams.replaceAll(',', '.'));
        if (n != null && (!n.isFinite || n <= 0)) throw const FormatException();
        await widget.store.put(p.id, {'grams': n});
        return 'Gewicht gespeichert';
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Einstellungen')),
    body: AbsorbPointer(
      absorbing: busy,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('X01 · Standardregeln', style: TextStyle(color: mint)),
          choice('start', 'Startscore', [301, 501, 701]),
          choice(
            'entry',
            'In',
            [0, 1, 2],
            const ['Single', 'Double', 'Triple'],
          ),
          choice(
            'exit',
            'Out',
            [0, 1, 2],
            const ['Single', 'Double', 'Master'],
          ),
          choice('legs', 'Legs · First to', [1, 2, 3, 4, 5]),
          choice('sets', 'Sets · First to', [1, 2, 3, 4, 5]),
          for (final (id, title) in [
            ('contrast', 'Tiefschwarzer Hintergrund'),
            ('large', 'Größere Schrift'),
            if (Updater.supported) ('updates', 'Updates automatisch laden'),
          ])
            SwitchListTile(
              title: Text(title),
              value: values[id],
              onChanged: (v) => setState(() => values[id] = v),
            ),
          FilledButton(
            onPressed: () => action(() async {
              await widget.store.put('defaults', values);
              defaults.value = {...values};
              return 'Einstellungen gespeichert';
            }),
            child: const Text('Übernehmen'),
          ),
          SwitchListTile(
            value: announcements.enabled,
            onChanged: announcements.pack == null
                ? null
                : (v) => setState(() => announcements.enabled = v),
            title: const Text('Ansagen'),
            subtitle: announcements.pack == null
                ? const Text('Originalaufnahmen fehlen')
                : null,
          ),
          ExpansionTile(
            title: const Text('Dartgewicht pro Profil'),
            children: [
              for (final p in widget.people)
                ListTile(
                  title: Text(p.name),
                  trailing: const Icon(Icons.edit),
                  onTap: () => weight(p),
                ),
            ],
          ),
          if (Updater.supported)
            OutlinedButton(
              onPressed: () => action(() async {
                switch (await updater.check()) {
                  case Outcome.current:
                    return 'Du hast die neueste Version';
                  case Outcome.failed:
                    return 'Update-Suche fehlgeschlagen. Internet prüfen.';
                  case Outcome.ready:
                    if (mounted) await installUpdate(context);
                    return 'Update heruntergeladen';
                }
              }),
              child: const Text('Nach Updates suchen'),
            ),
          const Divider(),
          const Text(
            'Backup · unverschlüsselte JSON-Datei mit Profilen, Bildern und Spielständen. Privat aufbewahren. Schlüssel und Freundesverknüpfungen bleiben auf diesem Gerät.',
          ),
          OutlinedButton(
            onPressed: () => action(() async {
              final uri = await FilePicker.saveFile(
                fileName:
                    'dartverse-${DateTime.now().millisecondsSinceEpoch}.json',
                bytes: await widget.store.exportData(),
                mimeType: 'application/json',
              );
              return uri == null ? 'Abgebrochen' : 'Export gespeichert';
            }),
            child: const Text('Daten exportieren'),
          ),
          OutlinedButton(
            onPressed: () => action(() async {
              final list = await FilePicker.pickFiles();
              if (list.isEmpty) return 'Abgebrochen';
              await widget.store.restore(await list.single.readAsBytes());
              defaults.value = await widget.store.pref('defaults');
              return 'Import abgeschlossen · Zurück zur Startseite';
            }),
            child: const Text('Backup ergänzend importieren'),
          ),
          const ListTile(
            title: Text('Datenschutz'),
            subtitle: Text(
              'Lokale SQLite-Daten. Keine Registrierung, Analyse oder Serversynchronisierung. Kamera nur auf Anforderung. Unter Android fragt die Update-Suche bei GitHub nach der neuesten Version; GitHub sieht dabei deine IP-Adresse, Spieldaten werden nicht gesendet.',
            ),
          ),
          ListTile(
            title: const Text('Dartverse 1.0.2 · AGPL-3.0'),
            subtitle: const Text('github.com/tsukinahoshino/dartverse'),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'Dartverse',
              applicationVersion: '1.0.2',
            ),
          ),
        ],
      ),
    ),
  );
}
