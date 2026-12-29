import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The only address the app talks to. Nothing about the players is sent.
final latestRelease = Uri.parse(
  'https://api.github.com/repos/tsukinahoshino/dartverse/releases/latest',
);

typedef Release = ({
  int build,
  String version,
  Uri url,
  int size,
  String sha256,
});

/// The APK of a GitHub release, if it is newer than the [installed] build.
/// Releases are tagged like `v1.0.1+3`.
Release? newerRelease(Object? json, int installed) {
  if (json is! Map || json['draft'] == true || json['prerelease'] == true) {
    return null;
  }
  final tag = RegExp(r'^v?(\d+\.\d+\.\d+)\+(\d+)$')
      .firstMatch('${json['tag_name']}');
  if (tag == null || int.parse(tag[2]!) <= installed) return null;
  for (final a in json['assets'] as List? ?? const []) {
    final name = '${a['name']}';
    final url = Uri.tryParse('${a['browser_download_url']}');
    final digest = RegExp(r'^sha256:([0-9a-f]{64})$')
        .firstMatch('${a['digest']}');
    final size = a['size'];
    if (name.endsWith('.apk') &&
        !name.contains('UNSIGNED') &&
        url != null &&
        url.scheme == 'https' &&
        url.host == 'github.com' &&
        digest != null &&
        size is int &&
        size > 0 &&
        size < 300 * 1024 * 1024) {
      return (
        build: int.parse(tag[2]!),
        version: tag[1]!,
        url: url,
        size: size,
        sha256: digest[1]!,
      );
    }
  }
  return null;
}

/// The body of an HTTPS GET, or null if there is nothing at [url].
Future<Stream<List<int>>?> _get(Uri url) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final request = await client.getUrl(url);
    request.headers.set(HttpHeaders.userAgentHeader, 'Dartverse');
    final response = await request.close();
    if (response.redirects.any(
      (r) => r.location.hasScheme && r.location.scheme != 'https',
    )) {
      throw const HttpException('Unsichere Weiterleitung');
    }
    if (response.statusCode == 404) {
      client.close();
      return null;
    }
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode}');
    }
    return response.timeout(const Duration(seconds: 30));
  } catch (_) {
    client.close(force: true);
    rethrow;
  }
}

enum Outcome { current, ready, failed }

/// Looks for a newer APK, downloads it and hands it to the Android installer.
/// Android always asks the player before it installs.
class Updater extends ChangeNotifier {
  static const channel = MethodChannel('dartverse/update');
  final Future<Stream<List<int>>?> Function(Uri) get;
  Updater({this.get = _get});

  Release? release;

  /// The verified download, once it is complete.
  String? file;
  double progress = 0;
  bool failed = false;
  Future<Outcome>? _running;
  DateTime? _checked;

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// The check on start and on return to the app, at most every six hours.
  Future<void> auto() async {
    final last = _checked;
    if (!supported ||
        last != null &&
            DateTime.now().difference(last) < const Duration(hours: 6)) {
      return;
    }
    await check();
  }

  Future<Outcome> check() =>
      _running ??= _check().whenComplete(() => _running = null);

  Future<Outcome> _check() async {
    try {
      final info = (await channel.invokeMapMethod<String, Object?>('info'))!;
      final body = await get(latestRelease);
      final next = body == null
          ? null
          : newerRelease(
              jsonDecode(await utf8.decoder.bind(body).join()),
              info['build'] as int,
            );
      _checked = DateTime.now();
      final directory = Directory(info['dir'] as String);
      await directory.create(recursive: true);
      final target = File('${directory.path}/dartverse-${next?.build}.apk');
      // Old and half finished downloads are of no further use.
      await for (final old in directory.list()) {
        if (old.path != target.path) await old.delete(recursive: true);
      }
      release = next;
      file = null;
      failed = false;
      notifyListeners();
      if (next == null) return Outcome.current;
      if (!await target.exists() || !await _matches(target, next)) {
        await _download(next, target);
      }
      file = target.path;
      notifyListeners();
      return Outcome.ready;
    } catch (_) {
      failed = true;
      notifyListeners();
      return Outcome.failed;
    }
  }

  Future<bool> _matches(File f, Release r) async {
    if (await f.length() != r.size) return false;
    final sink = Sha256().newHashSink();
    await f.openRead().forEach(sink.add);
    sink.close();
    final hash = await sink.hash();
    return hash.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join() ==
        r.sha256;
  }

  Future<void> _download(Release r, File target) async {
    final part = File('${target.path}.part');
    final out = part.openWrite();
    var received = 0;
    progress = 0;
    try {
      final body = (await get(r.url))!;
      await for (final chunk in body) {
        received += chunk.length;
        if (received > r.size) throw const FormatException('Zu groß');
        out.add(chunk);
        if (received / r.size - progress >= .01) {
          progress = received / r.size;
          notifyListeners();
        }
      }
    } finally {
      await out.close();
    }
    if (!await _matches(part, r)) {
      await part.delete();
      throw const FormatException('Prüfsumme');
    }
    await part.rename(target.path);
  }

  /// False if Android first needs the permission to install from this app; its
  /// settings page is then open.
  Future<bool> install() async =>
      await channel.invokeMethod<bool>('install', file) ?? false;
}

final updater = Updater();
