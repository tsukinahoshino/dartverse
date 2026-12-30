import 'options.dart';

import 'package:material_ui/material_ui.dart';

import 'profile.dart' show Editor;
import 'store.dart' as local;
import 'x01.dart';

class Setup extends StatefulWidget {
  final local.Store store;
  final List<local.Profile> people;
  const Setup(this.store, this.people, {super.key});
  @override
  State<Setup> createState() => _SetupState();
}

class _SetupState extends State<Setup> {
  late List<local.Profile> people = widget.people;
  late final ids = people.take(2).map((p) => p.id).toList();
  int preset = 501;
  String custom = '', weight = '', legs = '1', sets = '1', error = '';
  bool bestLegs = false, bestSets = false, rotate = true, busy = false;
  Entry entry = Entry.single;
  Exit exit = Exit.double;
  @override
  void initState() {
    super.initState();
    final d = defaults.value;
    preset = d['start'] ?? 501;
    legs = (d['legs'] ?? 1).toString();
    sets = (d['sets'] ?? 1).toString();
    entry = Entry.values[d['entry'] ?? 0];
    exit = Exit.values[d['exit'] ?? 1];
  }

  Widget choice<T>(
    String title,
    T selected,
    Map<T, String> values,
    ValueChanged<T> change,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title),
      Wrap(
        spacing: 6,
        children: [
          for (final v in values.entries)
            ChoiceChip(
              label: Text(v.value),
              showCheckmark: false,
              selected: selected == v.key,
              onSelected: (_) => setState(() => change(v.key)),
            ),
        ],
      ),
    ],
  );
  Widget number(String label, String initial, ValueChanged<String> change) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: TextFormField(
          initialValue: initial,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: label),
          onChanged: change,
        ),
      );
  Widget series(
    String label,
    bool best,
    ValueChanged<bool> mode,
    String value,
    ValueChanged<String> change,
  ) => Row(
    children: [
      Expanded(
        child: choice(label, best, {false: 'First to', true: 'Best of'}, mode),
      ),
      SizedBox(width: 90, child: number(label, value, change)),
    ],
  );
  Future<void> start() async {
    if (busy) {
      return;
    }
    try {
      final rules = Rules(
        ids,
        start: preset == 0 ? int.parse(custom) : preset,
        entry: entry,
        exit: exit,
        grams: weight.trim().isEmpty
            ? null
            : double.parse(weight.replaceAll(',', '.')),
        rotate: rotate,
        legs: int.parse(legs),
        sets: int.parse(sets),
        bestLegs: bestLegs,
        bestSets: bestSets,
      );
      final match = local.Match.start(rules);
      setState(() => busy = true);
      await widget.store.save(match);
      if (mounted) {
        Navigator.pop(context, match);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e is ArgumentError || e is FormatException
              ? 'Mindestens ein Spieler, spielbarer Score und positive Zahlen erforderlich. Best of muss ungerade sein.'
              : 'Speichern fehlgeschlagen';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Neues Match')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Spieler · allein oder mehrere, Auswahl bestimmt Reihenfolge',
        ),
        for (final p in people)
          CheckboxListTile(
            value: ids.contains(p.id),
            title: Text(p.name),
            secondary: Text(
              ids.contains(p.id) ? '${ids.indexOf(p.id) + 1}' : '–',
            ),
            onChanged: (v) => setState(() {
              if (v!) {
                ids.add(p.id);
              } else {
                ids.remove(p.id);
              }
            }),
          ),
        TextButton.icon(
          icon: const Icon(Icons.person_add_alt),
          label: const Text('Spieler hinzufügen'),
          onPressed: () async {
            if (await showDialog<bool>(
                  context: context,
                  builder: (_) => Editor(widget.store, null),
                ) ==
                true) {
              final list = await widget.store.profiles();
              if (mounted) {
                setState(() {
                  people = list;
                  ids.add(list.last.id);
                });
              }
            }
          },
        ),
        SwitchListTile(
          title: const Text('Anwurf pro Leg wechseln'),
          value: rotate,
          onChanged: (v) => setState(() => rotate = v),
        ),
        choice('Startscore', preset, {
          301: '301',
          501: '501',
          701: '701',
          0: 'Eigener',
        }, (v) => preset = v),
        if (preset == 0) number('Eigener Score', custom, (v) => custom = v),
        choice('In', entry, {
          Entry.single: 'Single',
          Entry.double: 'Double',
          Entry.triple: 'Triple',
        }, (v) => entry = v),
        choice('Out', exit, {
          Exit.single: 'Single',
          Exit.double: 'Double',
          Exit.master: 'Master',
        }, (v) => exit = v),
        series('Legs', bestLegs, (v) => bestLegs = v, legs, (v) => legs = v),
        series('Sets', bestSets, (v) => bestSets = v, sets, (v) => sets = v),
        const SizedBox(height: 16),
        number('Dartgewicht in g (optional)', weight, (v) => weight = v),
        if (error.isNotEmpty)
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: busy ? null : start,
          child: const Text('Match starten'),
        ),
      ],
    ),
  );
}
