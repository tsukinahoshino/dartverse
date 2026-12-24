import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import 'store.dart' as local;

Widget avatar(local.Profile p) => CircleAvatar(
  backgroundImage: p.photo == null ? null : MemoryImage(p.photo!),
  child: p.photo == null ? const Icon(Icons.person) : null,
);

class Editor extends StatefulWidget {
  final local.Store store;
  final local.Profile? old;
  final VoidCallback? done;
  const Editor(this.store, this.old, {this.done, super.key});
  @override
  State<Editor> createState() => _EditorState();
}

class _EditorState extends State<Editor> {
  late String name = widget.old?.name ?? '';
  late Uint8List? photo = widget.old?.photo;
  String error = '';
  bool busy = false;
  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(
      widget.done == null ? 'Spielerprofil' : 'Willkommen bei Dartverse',
    ),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        CircleAvatar(
          radius: 32,
          backgroundImage: photo == null ? null : MemoryImage(photo!),
          child: photo == null ? const Icon(Icons.person) : null,
        ),
        TextButton(
          onPressed: () async {
            try {
              final file = await ImagePicker().pickImage(
                source: ImageSource.gallery,
                maxWidth: 384,
                maxHeight: 384,
                imageQuality: 80,
                requestFullMetadata: false,
              );
              if (file != null) {
                final bytes = await file.readAsBytes();
                if (mounted) {
                  setState(() => photo = bytes);
                }
              }
            } catch (_) {
              if (mounted) {
                setState(() => error = 'Bild nicht verfügbar');
              }
            }
          },
          child: const Text('Foto auswählen'),
        ),
        if (photo != null)
          TextButton(
            onPressed: () => setState(() => photo = null),
            child: const Text('Foto entfernen'),
          ),
        TextFormField(
          initialValue: name,
          maxLength: 32,
          decoration: const InputDecoration(labelText: 'Spielername'),
          onChanged: (v) => name = v,
        ),
        if (error.isNotEmpty) Text(error),
      ],
    ),
    actions: [
      FilledButton(
        onPressed: busy
            ? null
            : () async {
                if (busy) {
                  return;
                }
                if (name.trim().isEmpty) {
                  setState(() => error = 'Bitte Namen eingeben');
                  return;
                }
                setState(() => busy = true);
                try {
                  await widget.store.profile(name, photo, widget.old);
                  if (!context.mounted) {
                    return;
                  }
                  if (widget.done != null) {
                    widget.done!();
                  } else {
                    Navigator.pop(context, true);
                  }
                } catch (_) {
                  if (mounted) {
                    setState(() {
                      busy = false;
                      error = 'Speichern fehlgeschlagen';
                    });
                  }
                }
              },
        child: const Text('Speichern'),
      ),
    ],
  );
}
