import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:wuthering_waves_convene_gacha_analyzer/l10n/generated/app_localizations.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/platform.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/play_update_download.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/update_download.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/windows_update.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/theme/tokens.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/widgets/snack_bar_action_content.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/widgets/update_download_progress.dart';

/// 新版下載中／已下載時，app shell 內容欄最底部的狀態列（Android 與 Windows 共用）。
///
/// 外觀沿用 SnackBar（反色背景），但佔版面高度、不疊在內容上；其他階段不佔任何高度。
class UpdateStatusBar extends ConsumerWidget {
  /// 建立 [UpdateStatusBar]。
  const UpdateStatusBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final android = ref.watch(isAndroidProvider);
    final phase = ref.watch(updateDownloadPhaseProvider);
    // 兩個 notifier 都在改變階段前設好 tag，跟著階段重建就會讀到對的版本。
    final tag = android
        ? ref.watch(playUpdateDownloadProvider.notifier).tag
        : ref.watch(windowsUpdateProvider.notifier).tag;
    final Widget? content = switch (phase) {
      UpdateDownloadPhase.downloading => Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.l,
          vertical: AppSpacing.m,
        ),
        child: UpdateDownloadProgressBar(
          message: tag == null
              ? l.updateDownloadingMessage
              : l.updateDownloadingVersionMessage(tag),
        ),
      ),
      UpdateDownloadPhase.downloaded => Padding(
        // 按鈕自帶內距，末端少留一點，跟 SnackBar 的動作按鈕位置一致。
        padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.l,
          AppSpacing.xs,
          AppSpacing.s,
          AppSpacing.xs,
        ),
        child: SnackBarActionContent(
          message: tag == null
              ? l.updateDownloadedMessage
              : l.updateDownloadedVersionMessage(tag),
          actionLabel: android
              ? l.updateRestartAction
              : l.updateInstallRestartAction,
          onPressed: () => android
              ? ref.read(playUpdateDownloadProvider.notifier).install()
              : ref.read(windowsUpdateProvider.notifier).install(),
        ),
      ),
      UpdateDownloadPhase.idle || UpdateDownloadPhase.failed => null,
    };
    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      alignment: Alignment.topCenter,
      child: content == null
          ? const SizedBox.shrink()
          : Semantics(
              container: true,
              liveRegion: true,
              child: Material(
                color: theme.colorScheme.inverseSurface,
                textStyle: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onInverseSurface,
                ),
                // 手機橫向沒有頁尾，要自己避開手勢列；有頁尾時 Scaffold 已拿掉內容區的底部安全區。
                child: SafeArea(top: false, child: content),
              ),
            ),
    );
  }
}
