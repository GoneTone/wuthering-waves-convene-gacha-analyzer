import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wuthering_waves_convene_gacha_analyzer/l10n/generated/app_localizations.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/play_update.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/localization_metadata.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/platform.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/play_update_download.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/update_download.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/windows_update.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/theme/app_theme.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/widgets/update_status_bar.dart';

/// 可手動切換階段與 tag、記錄 install 呼叫的 Play 下載替身。
class _Play extends PlayUpdateDownloadNotifier {
  /// [tag] 回傳的值。
  String? fakeTag;

  /// install 被呼叫的次數。
  int installs = 0;

  /// 把階段設為 [phase]、tag 設為 [tag]。
  void set(UpdateDownloadPhase phase, [String? tag]) {
    fakeTag = tag;
    state = phase;
  }

  @override
  String? get tag => fakeTag;

  @override
  Future<void> install() async => installs++;
}

/// 可手動切換階段與 tag、記錄 install 呼叫的 Windows 下載替身。
class _Windows extends WindowsUpdateNotifier {
  /// [tag] 回傳的值。
  String? fakeTag;

  /// install 被呼叫的次數。
  int installs = 0;

  /// 把階段設為 [phase]、tag 設為 [tag]。
  void set(UpdateDownloadPhase phase, [String? tag]) {
    fakeTag = tag;
    state = phase;
  }

  @override
  String? get tag => fakeTag;

  @override
  Future<void> install() async => installs++;
}

void main() {
  late _Play play;
  late _Windows windows;
  late ProviderContainer container;

  /// 在 360 寬的頁面底部放 [UpdateStatusBar]；[android] 為 true 時模擬 Android。
  Future<AppLocalizations> pump(
    WidgetTester tester, {
    bool android = false,
  }) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    play = _Play();
    windows = _Windows();
    container = ProviderContainer(
      overrides: [
        isAndroidProvider.overrideWithValue(android),
        playUpdateDownloadProvider.overrideWith(() => play),
        windowsUpdateProvider.overrideWith(() => windows),
        playDownloadProgressProvider.overrideWith(
          (ref) => const Stream.empty(),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildDarkTheme(),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: const Scaffold(
            body: Column(
              children: [
                Expanded(child: SizedBox.expand()),
                UpdateStatusBar(),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return AppLocalizations.of(tester.element(find.byType(UpdateStatusBar)))!;
  }

  /// 狀態列目前的高度。
  double height(WidgetTester tester) =>
      tester.getSize(find.byType(UpdateStatusBar)).height;

  testWidgets('downloading shows the version and the progress', (tester) async {
    await pump(tester);
    container.read(windowsUpdateProgressProvider.notifier).set((
      bytes: 5 * 1024 * 1024,
      total: 11 * 1024 * 1024,
    ));
    windows.set(UpdateDownloadPhase.downloading, 'v1.11.0');
    await tester.pumpAndSettle();
    expect(find.text('正在下載新版本 v1.11.0...'), findsOneWidget);
    expect(find.text('45%'), findsOneWidget);
    expect(find.text('5.0 MB / 11.0 MB'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(height(tester), greaterThan(0));
  });

  testWidgets('windows: downloaded shows the version and Install and restart', (
    tester,
  ) async {
    final l = await pump(tester);
    windows.set(UpdateDownloadPhase.downloaded, 'v1.11.0');
    await tester.pumpAndSettle();
    expect(find.text('新版本 v1.11.0 已下載完成'), findsOneWidget);
    expect(find.text(l.updateRestartAction), findsNothing);
    await tester.tap(find.text(l.updateInstallRestartAction));
    expect(windows.installs, 1);
    expect(play.installs, 0);
  });

  testWidgets('android: downloaded shows the version and Restart', (
    tester,
  ) async {
    final l = await pump(tester, android: true);
    play.set(UpdateDownloadPhase.downloaded, 'v1.11.0');
    await tester.pumpAndSettle();
    expect(find.text('新版本 v1.11.0 已下載完成'), findsOneWidget);
    expect(find.text(l.updateInstallRestartAction), findsNothing);
    await tester.tap(find.text(l.updateRestartAction));
    expect(play.installs, 1);
    expect(windows.installs, 0);
  });

  testWidgets('an unknown tag falls back to the text without a version', (
    tester,
  ) async {
    final l = await pump(tester, android: true);
    play.set(UpdateDownloadPhase.downloading);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(l.updateDownloadingMessage), findsOneWidget);
    play.set(UpdateDownloadPhase.downloaded);
    await tester.pumpAndSettle();
    expect(find.text(l.updateDownloadedMessage), findsOneWidget);
  });

  for (final phase in [UpdateDownloadPhase.idle, UpdateDownloadPhase.failed]) {
    testWidgets('${phase.name} takes no height', (tester) async {
      await pump(tester);
      expect(height(tester), 0);
      windows.set(UpdateDownloadPhase.downloaded, 'v1.11.0');
      await tester.pumpAndSettle();
      expect(height(tester), greaterThan(0));
      windows.set(phase);
      await tester.pumpAndSettle();
      expect(height(tester), 0);
      expect(find.byType(TextButton), findsNothing);
    });
  }

  testWidgets('uses the snackbar colours and announces changes', (
    tester,
  ) async {
    await pump(tester);
    windows.set(UpdateDownloadPhase.downloaded, 'v1.11.0');
    await tester.pumpAndSettle();
    final scheme = Theme.of(
      tester.element(find.byType(UpdateStatusBar)),
    ).colorScheme;
    final material = tester.widget<Material>(
      find
          .descendant(
            of: find.byType(UpdateStatusBar),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(material.color, scheme.inverseSurface);
    final text = tester.widget<RichText>(
      find.descendant(
        of: find.text('新版本 v1.11.0 已下載完成'),
        matching: find.byType(RichText),
      ),
    );
    expect(text.text.style?.color, scheme.onInverseSurface);
    expect(
      find.descendant(
        of: find.byType(UpdateStatusBar),
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.liveRegion == true,
        ),
      ),
      findsOne,
    );
  });
}
