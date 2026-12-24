import 'x01.dart';

/// Implement only with the approved offline recordings. Missing clips are silent.
abstract interface class VoicePack {
  Future<void> play(String clip);
  bool has(String clip);
}

class Announcements {
  final VoicePack? pack;
  bool enabled = false;
  Announcements([this.pack]);
  Future<void> afterDart(Game game) async {
    final voice = pack;
    if (!enabled ||
        voice == null ||
        game.visit.isNotEmpty ||
        game.visits.isEmpty) {
      return;
    }
    final v = game.visits.last;
    final clip = v.bust
        ? 'bust'
        : v.checkout
        ? 'checkout'
        : 'score/${v.score}';
    if (voice.has(clip)) await voice.play(clip);
  }
}

final announcements = Announcements();
