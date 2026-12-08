import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';

import 'package:wuthering_waves_convene_gacha_analyzer/l10n/generated/app_localizations.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/models/share_image_options.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/platform.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/theme/layout.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/theme/tokens.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/widgets/dialogs/app_dialog.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/widgets/dialogs/zoomable_image_overlay.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/widgets/share/share_image_preview.dart';

/// 分享圖流程的 logger（命名空間 share.image）。
final _log = Logger('share.image');

/// 依選項產生分享圖 PNG 的函式。
typedef ShareImageRenderer =
    Future<Uint8List> Function(ShareImageOptions options);

/// 使用者在設定視窗按下動作時的結果：目前預覽的 PNG、對應選項與動作。
typedef ShareImageSelection = ({
  Uint8List png,
  ShareImageOptions options,
  ShareImageAction action,
});

/// 測試用：放大檢視暫存檔的寫入目錄；null 時用系統暫存目錄。
@visibleForTesting
Directory? shareImagePreviewTempDirOverride;

/// 開啟分享圖設定視窗，以 [render] 即時產生預覽。回傳 null 表示使用者取消。
Future<ShareImageSelection?> showShareImageDialog(
  BuildContext context, {
  required Brightness initialBrightness,
  required ShareImageRenderer render,
  required String suggestedName,
}) {
  return showDialog<ShareImageSelection>(
    context: context,
    builder: (_) => _ShareImageDialog(
      initialBrightness: initialBrightness,
      render: render,
      suggestedName: suggestedName,
    ),
  );
}

/// 分享圖設定視窗的實作 widget。
class _ShareImageDialog extends ConsumerStatefulWidget {
  /// 建立設定視窗。
  const _ShareImageDialog({
    required this.initialBrightness,
    required this.render,
    required this.suggestedName,
  });

  /// 初始亮暗模式，通常取自目前 app 主題。
  final Brightness initialBrightness;

  /// 依選項產生 PNG。
  final ShareImageRenderer render;

  /// 放大檢視另存時的建議檔名。
  final String suggestedName;

  @override
  ConsumerState<_ShareImageDialog> createState() => _ShareImageDialogState();
}

/// State for [_ShareImageDialog]；管理選項、預覽暫存與渲染排程。
class _ShareImageDialogState extends ConsumerState<_ShareImageDialog> {
  /// 目前選擇的選項。
  late ShareImageOptions _options = ShareImageOptions(
    brightness: widget.initialBrightness,
  );

  /// 已產生過的選項組合與其 PNG。
  final _cache = <ShareImageOptions, Uint8List>{};

  /// 是否有渲染進行中（同一時間只跑一個）。
  bool _rendering = false;

  /// 產生失敗、等待使用者重試的選項。
  ShareImageOptions? _failed;

  /// 產生中佔位區塊的寬高比，沿用最近一張圖。
  double _aspectRatio = kShareCardDefaultAspectRatio;

  /// 本次開啟視窗的識別碼，用於放大檢視暫存檔名。
  final _sessionId = DateTime.now().microsecondsSinceEpoch;

  /// 本次開啟視窗寫出的放大檢視暫存檔，關閉時刪除。
  final _zoomFiles = <ShareImageOptions, File>{};

  /// 是否正在寫暫存檔或顯示放大檢視，避免連點重複開啟。
  bool _zooming = false;

  @override
  void initState() {
    super.initState();
    _ensureRendered();
  }

  @override
  void dispose() {
    for (final file in _zoomFiles.values) {
      file.delete().ignore();
    }
    super.dispose();
  }

  /// 目前選項沒有暫存、沒失敗且沒有渲染在跑時，開始產生目前選項；
  /// 結束後一律寫入暫存，若選項已改變再接著產生新的選項。
  void _ensureRendered() {
    if (_rendering || _cache.containsKey(_options) || _failed == _options) {
      return;
    }
    final target = _options;
    _rendering = true;
    widget
        .render(target)
        .then(
          (png) {
            _cache[target] = png;
            _aspectRatio = pngAspectRatio(png);
          },
          onError: (Object e, StackTrace st) {
            _log.warning(
              'preview render failed brightness=${target.brightness.name} '
              'showFullUid=${target.showFullUid}',
              e,
              st,
            );
            if (target == _options) _failed = target;
          },
        )
        .whenComplete(() {
          _rendering = false;
          // 已關閉、正在跑退場動畫時仍 mounted：不再重建成失敗狀態或排下一張。
          // 用 isActive 而非 isCurrent，放大檢視蓋在上面時仍要繼續產生。
          if (!mounted || !(ModalRoute.of(context)?.isActive ?? true)) return;
          setState(() {});
          _ensureRendered();
        });
  }

  /// 套用新選項並視需要產生預覽。
  void _setOptions(ShareImageOptions options) {
    if (_cache.containsKey(options)) {
      _log.info(
        'preview cache hit brightness=${options.brightness.name} '
        'showFullUid=${options.showFullUid}',
      );
    }
    setState(() {
      _options = options;
      _failed = null;
    });
    _ensureRendered();
  }

  /// 重新產生目前選項。
  void _retry() {
    setState(() => _failed = null);
    _ensureRendered();
  }

  /// 把目前預覽寫到暫存檔後開啟全螢幕放大檢視；寫檔失敗則略過。
  Future<void> _zoom() async {
    if (_zooming) return;
    final options = _options;
    final png = _cache[options];
    if (png == null) return;
    _zooming = true;
    try {
      var file = _zoomFiles[options];
      if (file == null) {
        final uid = options.showFullUid ? 'full' : 'masked';
        try {
          final dir =
              shareImagePreviewTempDirOverride ?? await getTemporaryDirectory();
          file = File(
            '${dir.path}${Platform.pathSeparator}share_preview_${_sessionId}_'
            '${options.brightness.name}_$uid.png',
          );
          // 寫入前先登記，寫到一半關閉視窗時 dispose 仍會嘗試刪除。
          _zoomFiles[options] = file;
          await file.writeAsBytes(png);
        } catch (e, st) {
          _zoomFiles.remove(options);
          _log.warning(
            'preview zoom temp file write failed '
            'brightness=${options.brightness.name} uid=$uid',
            e,
            st,
          );
          return;
        }
      }
      if (!mounted) {
        // 寫檔期間視窗已關閉：dispose 可能早於登記或寫入完成，這裡補刪。
        file.delete().ignore();
        return;
      }
      final mq = MediaQuery.of(context);
      await showZoomableImageOverlay(
        context,
        imageFile: file,
        suggestedFileName: widget.suggestedName,
        maxDecodeWidth: (mq.size.width * mq.devicePixelRatio * 2).round(),
        maxDecodeHeight: 8192,
      );
    } finally {
      _zooming = false;
    }
  }

  /// 以目前選項的預覽與 [action] 關閉視窗；目前選項尚無預覽時不動作。
  void _finish(ShareImageAction action) {
    final png = _cache[_options];
    if (png == null) return;
    _log.info(
      'share image action=${action.name} '
      'brightness=${_options.brightness.name} '
      'showFullUid=${_options.showFullUid}',
    );
    Navigator.of(context).pop((png: png, options: _options, action: action));
  }

  /// 帶儲存圖示的主要按鈕；空間不足時文字等比縮小以完整顯示。
  Widget _saveButton(AppLocalizations l, VoidCallback? onPressed) =>
      FilledButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.save_alt),
        label: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(l.actionSaveImage, maxLines: 1),
        ),
      );

  /// 底部按鈕列：手機（直橫向）用圖示鈕加「儲存」並省略取消，其餘用帶圖示的文字按鈕。
  List<Widget> _actions(
    AppLocalizations l, {
    required bool android,
    required bool ready,
  }) {
    VoidCallback? on(ShareImageAction action) =>
        ready ? () => _finish(action) : null;
    if (isCompactLayout(context)) {
      // 單一 Row 包住：OverflowBar 只有一個子項就不會改成直排；儲存鈕空間不夠時文字等比縮小。
      return [
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            IconButton(
              onPressed: on(ShareImageAction.copy),
              icon: const Icon(Icons.copy),
              tooltip: l.actionCopyImage,
            ),
            if (android)
              IconButton(
                onPressed: on(ShareImageAction.share),
                icon: const Icon(Icons.share),
                tooltip: l.actionShare,
              ),
            const SizedBox(width: AppSpacing.s),
            Flexible(child: _saveButton(l, on(ShareImageAction.save))),
          ],
        ),
      ];
    }
    return [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(l.actionCancel),
      ),
      TextButton.icon(
        onPressed: on(ShareImageAction.copy),
        icon: const Icon(Icons.copy),
        label: Text(l.actionCopyImage),
      ),
      if (android)
        TextButton.icon(
          onPressed: on(ShareImageAction.share),
          icon: const Icon(Icons.share),
          label: Text(l.actionShare),
        ),
      _saveButton(l, on(ShareImageAction.save)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final android = ref.watch(isAndroidProvider);
    final png = _cache[_options];
    final stacked =
        isCompactLayout(context) &&
        phoneOrientationOf(context) != PhoneOrientation.landscape;

    final preview = ShareImagePreview(
      png: png,
      failed: _failed == _options,
      aspectRatio: _aspectRatio,
      onRetry: _retry,
      onZoom: _zoom,
    );
    final settings = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(l.shareImageThemeLabel),
        const SizedBox(height: AppSpacing.s),
        SegmentedButton<Brightness>(
          segments: [
            ButtonSegment(
              value: Brightness.dark,
              label: Text(l.shareImageThemeDark),
            ),
            ButtonSegment(
              value: Brightness.light,
              label: Text(l.shareImageThemeLight),
            ),
          ],
          selected: {_options.brightness},
          onSelectionChanged: (s) => _setOptions(
            ShareImageOptions(
              brightness: s.first,
              showFullUid: _options.showFullUid,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.l),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _options.showFullUid,
          onChanged: (v) => _setOptions(
            ShareImageOptions(brightness: _options.brightness, showFullUid: v),
          ),
          title: Text(l.shareImageShowFullUid),
          subtitle: Text(l.shareImageShowFullUidHint),
        ),
      ],
    );

    return AppDialog(
      size: AppDialogSize.xl,
      title: Text(l.shareImageDialogTitle),
      // 撐滿 AppDialog 的最大高度，預覽框大小才不會隨狀態跳動。
      content: SizedBox(
        height: double.infinity,
        child: stacked
            ? LayoutBuilder(
                builder: (context, constraints) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: preview),
                    const SizedBox(height: AppSpacing.l),
                    // 電腦版最小視窗也會堆疊：設定區最多佔一半高度，超出時自己捲動。
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: constraints.maxHeight / 2,
                      ),
                      child: SingleChildScrollView(child: settings),
                    ),
                  ],
                ),
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: preview),
                  const SizedBox(width: AppSpacing.l),
                  SizedBox(
                    width: 280,
                    child: SingleChildScrollView(child: settings),
                  ),
                ],
              ),
      ),
      actions: _actions(l, android: android, ready: png != null),
    );
  }
}
