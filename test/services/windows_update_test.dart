import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/app_release_checker.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/windows_update.dart';

/// 不做任何事的 [Process] 替身。
class _FakeProcess extends Fake implements Process {}

void main() {
  late Directory dir;
  final body = List<int>.generate(307200, (i) => i % 251);
  final bodyDigest = sha256.convert(body).toString();

  setUp(() => dir = Directory.systemTemp.createTempSync('windows_update_'));
  tearDown(() => dir.deleteSync(recursive: true));

  /// 建立指向測試網址的安裝檔資產。
  InstallerAsset asset({String? digest, String scheme = 'https'}) =>
      InstallerAsset(
        name: 'Setup-1.2.0.exe',
        url: Uri.parse('$scheme://example.com/Setup-1.2.0.exe'),
        size: body.length,
        sha256: digest,
      );

  /// 以 64 KB 分段串流 [bytes] 的 client；[contentLength] 為 null 代表不給長度。
  MockClient streamingClient(
    List<int> bytes, {
    int? contentLength,
    int status = 200,
    bool failMidway = false,
  }) => MockClient.streaming((request, _) async {
    Stream<List<int>> chunks() async* {
      for (var i = 0; i < bytes.length; i += 65536) {
        if (failMidway && i > 0) throw http.ClientException('connection reset');
        yield bytes.sublist(i, (i + 65536).clamp(0, bytes.length));
      }
    }

    return http.StreamedResponse(
      chunks(),
      status,
      contentLength: contentLength,
    );
  });

  /// [dir] 內的檔名清單。
  List<String> files() => dir
      .listSync()
      .map((e) => e.path.split(Platform.pathSeparator).last)
      .toList();

  test(
    'downloads to .part, verifies sha256, renames and reports progress',
    () async {
      final progress = <({int bytes, int total})>[];
      final file = await downloadInstaller(
        client: streamingClient(body, contentLength: body.length),
        asset: asset(digest: bodyDigest),
        dir: dir,
        onProgress: progress.add,
      );
      expect(file.path, endsWith('Setup-1.2.0.exe'));
      expect(file.readAsBytesSync(), body);
      expect(progress.last, (bytes: 307200, total: 307200));
      expect(files(), ['Setup-1.2.0.exe']);
    },
  );

  test(
    'digest mismatch deletes the partial file and throws InstallerDigestMismatch',
    () async {
      await expectLater(
        downloadInstaller(
          client: streamingClient(body, contentLength: body.length),
          asset: asset(digest: 'a' * 64),
          dir: dir,
          onProgress: (_) {},
        ),
        throwsA(isA<InstallerDigestMismatch>()),
      );
      expect(files(), isEmpty);
    },
  );

  test(
    'stream error mid-way deletes the partial file and throws InstallerDownloadNetwork',
    () async {
      await expectLater(
        downloadInstaller(
          client: streamingClient(body, failMidway: true),
          asset: asset(digest: bodyDigest),
          dir: dir,
          onProgress: (_) {},
        ),
        throwsA(isA<InstallerDownloadNetwork>()),
      );
      expect(files(), isEmpty);
    },
  );

  test(
    'stalled stream times out, deletes the partial file and throws InstallerDownloadNetwork',
    () async {
      final stalled = StreamController<List<int>>();
      addTearDown(stalled.close);
      stalled.add([1, 2, 3]);
      await expectLater(
        downloadInstaller(
          client: MockClient.streaming(
            (_, _) async => http.StreamedResponse(stalled.stream, 200),
          ),
          asset: asset(digest: bodyDigest),
          dir: dir,
          onProgress: (_) {},
          inactivityTimeout: const Duration(milliseconds: 50),
        ),
        throwsA(isA<InstallerDownloadNetwork>()),
      );
      expect(files(), isEmpty);
    },
  );

  test(
    'non-200 throws InstallerDownloadHttp(status) and leaves no file',
    () async {
      await expectLater(
        downloadInstaller(
          client: streamingClient([1, 2, 3], status: 404),
          asset: asset(digest: bodyDigest),
          dir: dir,
          onProgress: (_) {},
        ),
        throwsA(
          isA<InstallerDownloadHttp>().having((e) => e.status, 'status', 404),
        ),
      );
      expect(files(), isEmpty);
    },
  );

  test(
    'missing digest throws InstallerDigestMissing without any request',
    () async {
      var requests = 0;
      await expectLater(
        downloadInstaller(
          client: MockClient((_) async {
            requests++;
            return http.Response('', 200);
          }),
          asset: asset(),
          dir: dir,
          onProgress: (_) {},
        ),
        throwsA(isA<InstallerDigestMissing>()),
      );
      expect(requests, 0);
    },
  );

  test(
    'non-https url throws InstallerDownloadInsecureUrl without any request',
    () async {
      var requests = 0;
      await expectLater(
        downloadInstaller(
          client: MockClient((_) async {
            requests++;
            return http.Response('', 200);
          }),
          asset: asset(digest: bodyDigest, scheme: 'http'),
          dir: dir,
          onProgress: (_) {},
        ),
        throwsA(isA<InstallerDownloadInsecureUrl>()),
      );
      expect(requests, 0);
      expect(files(), isEmpty);
    },
  );

  test('unknown content length reports total 0', () async {
    final progress = <({int bytes, int total})>[];
    await downloadInstaller(
      client: streamingClient(body),
      asset: asset(digest: bodyDigest),
      dir: dir,
      onProgress: progress.add,
    );
    expect(progress, isNotEmpty);
    expect(progress.every((p) => p.total == 0), isTrue);
    expect(progress.last.bytes, body.length);
  });

  test('installerMatches is false for a tampered or missing file', () async {
    final file = File('${dir.path}${Platform.pathSeparator}Setup.exe')
      ..writeAsBytesSync(body);
    expect(await installerMatches(file, bodyDigest), isTrue);
    file.writeAsBytesSync([0], mode: FileMode.append);
    expect(await installerMatches(file, bodyDigest), isFalse);
    file.deleteSync();
    expect(await installerMatches(file, bodyDigest), isFalse);
  });

  test('launcher script quotes paths with spaces, CJK and apostrophes', () {
    final script = buildLauncherScript(
      installerPath:
          r"C:\Users\O'Brien 王\AppData\Local\tw.reh\x\update\Setup-1.2.0.exe",
      logPath: r"C:\Users\O'Brien 王\AppData\Local\tw.reh\x\update\install.log",
      appExePath: r"C:\Program Files\App’s\app.exe",
    );
    expect(script, contains(r"-FilePath 'C:\Users\O''Brien 王\"));
    expect(script, contains(r"""'/LOG="C:\Users\O''Brien 王\"""));
    expect(script, contains("'/NORESTARTAPPLICATIONS'"));
    expect(script, contains("'/NOCANCEL'"));
    expect(script, isNot(contains('/LANG')));
    // 智慧引號在 PowerShell 也是單引號分隔符，同樣要成對。
    expect(script, contains(r"-FilePath 'C:\Program Files\App’’s\app.exe'"));
  });

  test(
    'startLauncher runs hidden powershell through detached cmd with the encoded script',
    () async {
      late String executable;
      late List<String> arguments;
      late ProcessStartMode startMode;
      await startLauncher(
        'SCRIPT',
        start: (exe, args, {mode = ProcessStartMode.normal}) async {
          executable = exe;
          arguments = args;
          startMode = mode;
          return _FakeProcess();
        },
      );
      expect(executable, 'cmd.exe');
      expect(startMode, ProcessStartMode.detached);
      expect(
        arguments,
        containsAllInOrder([
          '/c',
          'powershell.exe',
          '-WindowStyle',
          'Hidden',
          '-EncodedCommand',
        ]),
      );
      final bytes = base64.decode(arguments.last);
      expect(
        String.fromCharCodes(Uint8List.fromList(bytes).buffer.asUint16List()),
        'SCRIPT',
      );
    },
  );
}
