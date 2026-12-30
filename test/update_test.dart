import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:dartverse/update.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> release({
  String tag = 'v1.0.2+4',
  String name = 'dartverse-1.0.2.apk',
  String url = 'https://github.com/x/y/releases/download/a.apk',
  String? digest,
  int size = 3,
}) => {
  'tag_name': tag,
  'assets': [
    {
      'name': name,
      'browser_download_url': url,
      'digest': digest ?? 'sha256:${'a' * 64}',
      'size': size,
    },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('only a newer, complete and signed release counts', () {
    expect(newerRelease(release(), 3)!.version, '1.0.2');
    expect(newerRelease(release(), 4), isNull);
    for (final bad in [
      release(tag: 'latest'),
      release(name: 'dartverse-UNSIGNED.apk'),
      release(name: 'notes.txt'),
      release(url: 'http://github.com/a.apk'),
      release(url: 'https://example.com/a.apk'),
      release(digest: 'null'),
      release(size: 0),
      {...release(), 'draft': true},
      {...release(), 'prerelease': true},
      <String, dynamic>{},
    ]) {
      expect(newerRelease(bad, 3), isNull, reason: '$bad');
    }
  });

  group('download', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('dv-up-');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            Updater.channel,
            (call) async => {'build': 3, 'dir': '${dir.path}/updates'},
          );
    });
    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(Updater.channel, null);
      await dir.delete(recursive: true);
    });

    Future<String> sha(List<int> bytes) async =>
        (await Sha256().hash(bytes)).bytes
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join();

    Updater updater(
      Map<String, dynamic>? json,
      List<int> apk, [
      List<Uri>? log,
    ]) => Updater(
      get: (url) async {
        log?.add(url);
        if (url == latestRelease) {
          return json == null
              ? null
              : Stream.value(utf8.encode(jsonEncode(json)));
        }
        return Stream.fromIterable([
          for (final b in apk) [b],
        ]);
      },
    );

    test('loads, verifies and keeps the file', () async {
      final json = release(digest: 'sha256:${await sha([1, 2, 3])}');
      final log = <Uri>[];
      final u = updater(json, [1, 2, 3], log);
      expect(await u.check(), Outcome.ready);
      expect(await File(u.file!).readAsBytes(), [1, 2, 3]);
      // A second check does not load the same file again.
      expect(await u.check(), Outcome.ready);
      expect(log, hasLength(3));
    });

    test('rejects a damaged or oversized download', () async {
      final json = release(digest: 'sha256:${await sha([1, 2, 3])}');
      for (final apk in [
        [1, 2, 4],
        [1, 2],
        [1, 2, 3, 4],
      ]) {
        final u = updater(json, apk);
        expect(await u.check(), Outcome.failed, reason: '$apk');
        expect(u.file, isNull);
        expect(
          File('${dir.path}/updates/dartverse-4.apk').existsSync(),
          isFalse,
        );
      }
    });

    test(
      'asks automatically once per interval, also after a restart',
      () async {
        final json = release(digest: 'sha256:${await sha([1, 2, 3])}');
        final log = <Uri>[];
        expect(
          await updater(json, [1, 2, 3], log).check(automatic: true),
          Outcome.ready,
        );
        expect(log, hasLength(2));
        // A new object stands for a restarted app: it still knows the download.
        final again = updater(json, [1, 2, 3], log);
        expect(await again.check(automatic: true), Outcome.ready);
        expect(await File(again.file!).readAsBytes(), [1, 2, 3]);
        expect(log, hasLength(2));
        // By hand it always asks.
        expect(await again.check(), Outcome.ready);
        expect(log, hasLength(3));
      },
    );

    test('a failed request counts as an attempt', () async {
      var requests = 0;
      Updater offline() => Updater(
        get: (url) async {
          requests++;
          throw const SocketException('offline');
        },
      );
      expect(await offline().check(automatic: true), Outcome.failed);
      expect(await offline().check(automatic: true), Outcome.current);
      expect(requests, 1);
      // Once the interval has passed, or the clock was set back, it asks again.
      final memory = File('${dir.path}/updates/checked.json');
      for (final shift in [
        -const Duration(hours: 7),
        const Duration(days: 1),
      ]) {
        await memory.writeAsString(
          jsonEncode({'at': DateTime.now().add(shift).millisecondsSinceEpoch}),
        );
        await offline().check(automatic: true);
      }
      expect(requests, 3);
    });

    test('a check by hand is not swallowed by an automatic one', () async {
      var requests = 0;
      final u = Updater(
        get: (url) async {
          requests++;
          return null;
        },
      );
      await u.check();
      final automatic = u.check(automatic: true);
      final manual = u.check();
      await Future.wait([automatic, manual]);
      expect(requests, 2);
    });

    test('a server that never answers does not block the updater', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final sockets = <Socket>[];
      server.listen((s) => sockets.add(s..listen((_) {})));
      addTearDown(() async {
        for (final s in sockets) {
          s.destroy();
        }
        await server.close();
      });
      // The test binding replaces HTTP by default.
      final mocked = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = mocked);
      final u = Updater(
        get: (_) => httpGet(
          Uri.parse('http://127.0.0.1:${server.port}/'),
          patience: const Duration(milliseconds: 300),
        ),
      );
      expect(await u.check(), Outcome.failed);
      expect(await u.check(), Outcome.failed);
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('no release means up to date and clears old downloads', () async {
      final old = File('${dir.path}/updates/dartverse-2.apk');
      await old.create(recursive: true);
      final u = updater(null, []);
      expect(await u.check(), Outcome.current);
      expect(u.release, isNull);
      expect(old.existsSync(), isFalse);
    });
  });
}
