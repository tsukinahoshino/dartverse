import 'package:material_ui/material_ui.dart';

import 'palette.dart';
import 'update.dart';

Future<void> installUpdate(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  String? message;
  try {
    if (!await updater.install()) {
      message = 'Installation für Dartverse erlauben, dann erneut tippen.';
    }
  } catch (_) {
    message = 'Installation konnte nicht gestartet werden.';
  }
  if (message != null) {
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }
}

/// Download progress and the install button on the start page.
class UpdateCard extends StatelessWidget {
  const UpdateCard({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updater,
    builder: (context, _) {
      final release = updater.release;
      if (release == null) return const SizedBox.shrink();
      final ready = updater.file != null;
      return Card(
        color: panel,
        margin: const EdgeInsets.only(bottom: 14),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                ready
                    ? 'Update ${release.version} ist bereit'
                    : updater.failed
                    ? 'Update ${release.version}: Download fehlgeschlagen'
                    : 'Update ${release.version} wird geladen …',
                style: const TextStyle(
                  color: mint,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 10),
              if (ready)
                FilledButton.icon(
                  onPressed: () => installUpdate(context),
                  icon: const Icon(Icons.system_update),
                  label: const Text('Installieren'),
                )
              else if (updater.failed)
                OutlinedButton(
                  onPressed: updater.check,
                  child: const Text('Erneut versuchen'),
                )
              else
                LinearProgressIndicator(value: updater.progress),
            ],
          ),
        ),
      );
    },
  );
}
