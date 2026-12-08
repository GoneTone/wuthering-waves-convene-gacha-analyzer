import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/l10n/generated/app_localizations.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/models/gacha_record.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/file_access.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/item_image_index.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/localization_metadata.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/platform.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/theme/app_theme.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/widgets/share/share_image_helper.dart';

import '../../helpers/native_ad_fakes.dart' show EmptyItemImageIndex;

/// 記錄目前開著幾個 dialog（[PopupRoute]）與曾開過的最大數量的 observer。
class _DialogCounter extends NavigatorObserver {
  /// 目前開著的 dialog 數。
  int open = 0;

  /// 曾同時開著的最大 dialog 數。
  int maxOpen = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute) {
      open++;
      if (open > maxOpen) maxOpen = open;
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute) open--;
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute) open--;
  }
}

/// 以真實 event loop 推進非同步工作（icon 解碼、離屏渲染），直到 [done] 成立。
Future<void> _pumpUntil(WidgetTester t, bool Function() done) async {
  for (var i = 0; i < 500 && !done(); i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await t.pump();
  }
  expect(done(), isTrue);
}

void main() {
  late AppLocalizations l;
  late _DialogCounter dialogs;

  /// [generateAndShareImage] 是否已結束。
  late bool flowDone;

  /// [buildCard] 被呼叫的次數（等於實際渲染次數）。
  late int renders;

  setUp(() async {
    l = await AppLocalizations.delegate.load(const Locale('zh'));
    dialogs = _DialogCounter();
    flowDone = false;
    renders = 0;
  });

  tearDown(() {
    shareImagePreloadOverride = null;
    resetFileAccessSeams();
  });

  /// 掛上觸發 [generateAndShareImage] 的按鈕並按下，等開場動畫跑完
  /// （渲染尚未完成，不可 pumpAndSettle）。
  Future<void> open(WidgetTester t) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          isAndroidProvider.overrideWithValue(false),
          itemImageIndexProvider.overrideWith(EmptyItemImageIndex.new),
          itemImageCacheDirProvider.overrideWithValue(Directory.systemTemp),
        ],
        child: MaterialApp(
          theme: buildDarkTheme(),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          navigatorObservers: [dialogs],
          home: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => generateAndShareImage(
                context: ctx,
                l: AppLocalizations.of(ctx)!,
                suggestedName: 'card.png',
                recordsForPreload: const <GachaRecord>[],
                buildCard: (icon, options) {
                  // 渲染時圖片若已被釋放即為 use-after-dispose。
                  expect(icon.debugDisposed, isFalse);
                  renders++;
                  return const SizedBox(height: 10);
                },
              ).then((_) => flowDone = true),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('go'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
  }

  /// 目前選項的預覽是否已產生（複製按鈕可按）。
  bool previewReady(WidgetTester t) =>
      t
          .widget<TextButton>(
            find.widgetWithText(TextButton, l.actionCopyImage),
          )
          .onPressed !=
      null;

  /// 按取消關閉視窗並等流程結束。
  Future<void> cancelAndFinish(WidgetTester t) async {
    await t.tap(find.text(l.actionCancel));
    await _pumpUntil(t, () => flowDone);
  }

  testWidgets('preloads once across multiple renders', (t) async {
    var preloads = 0;
    shareImagePreloadOverride = (_) async {
      preloads++;
      return <int, ui.Image>{};
    };
    await open(t);
    await _pumpUntil(t, () => previewReady(t));

    await t.tap(find.text(l.shareImageThemeLight));
    await t.pump();
    await _pumpUntil(t, () => renders == 2 && previewReady(t));

    expect(preloads, 1);
    await cancelAndFinish(t);
  });

  testWidgets('preload failure can be retried', (t) async {
    var preloads = 0;
    shareImagePreloadOverride = (_) async {
      preloads++;
      if (preloads == 1) throw StateError('boom');
      return <int, ui.Image>{};
    };
    await open(t);
    await _pumpUntil(t, () => find.text(l.actionRetry).evaluate().isNotEmpty);

    await t.tap(find.text(l.actionRetry));
    await t.pump();
    await _pumpUntil(t, () => previewReady(t));

    expect(preloads, 2);
    expect(renders, 1);
    await cancelAndFinish(t);
  });

  testWidgets('closing mid-render disposes after render completes', (t) async {
    final image = await t.runAsync(() => createTestImage(width: 1, height: 1));
    final preload = Completer<Map<int, ui.Image>>();
    var preloads = 0;
    shareImagePreloadOverride = (_) {
      preloads++;
      return preload.future;
    };
    await open(t);
    await _pumpUntil(t, () => preloads == 1);

    // 渲染中改選項再取消：關閉動畫期間 dialog 仍 mounted，不可再開新渲染。
    await t.tap(find.text(l.shareImageThemeLight));
    await t.pump();
    await t.tap(find.text(l.actionCancel));
    await t.pump();

    expect(flowDone, isFalse);
    expect(image!.debugDisposed, isFalse);

    preload.complete({1: image});
    await _pumpUntil(t, () => flowDone);
    await t.pumpAndSettle();

    expect(renders, 1);
    expect(preloads, 1);
    expect(image.debugDisposed, isTrue);
  });

  testWidgets('action delivers preview png without re-rendering', (t) async {
    shareImagePreloadOverride = (_) async => <int, ui.Image>{};
    Uint8List? copied;
    pngClipboardWriter = (png) async {
      copied = png;
      return true;
    };
    await open(t);
    await _pumpUntil(t, () => previewReady(t));

    await t.tap(find.text(l.actionCopyImage));
    await _pumpUntil(
      t,
      () => find.text(l.shareImageCopiedOnly).evaluate().isNotEmpty,
    );

    expect(renders, 1);
    expect(copied, isNotNull);
    // PNG 檔頭。
    expect(copied!.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
    // 只開過分享圖視窗，與它關閉後的結果視窗，沒有額外的進度視窗。
    expect(dialogs.maxOpen, 1);

    await t.pumpAndSettle();
    await t.tap(find.text(l.actionClose));
    await _pumpUntil(t, () => flowDone);
  });
}
