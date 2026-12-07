import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:wuthering_waves_convene_gacha_analyzer/services/play_update.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/play_update_download.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/platform.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/update_download_phase.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/windows_update.dart';

export 'package:wuthering_waves_convene_gacha_analyzer/state/update_download_phase.dart';

/// 目前平台的新版下載狀態：Android 為 Play 彈性更新，其他平台為 Windows 安裝檔。
final updateDownloadPhaseProvider = Provider<UpdateDownloadPhase>(
  (ref) => ref.watch(isAndroidProvider)
      ? ref.watch(playUpdateDownloadProvider)
      : ref.watch(windowsUpdateProvider),
);

/// 目前平台的新版下載進度；沒有進行中的下載時為 null。
final updateDownloadProgressProvider = Provider<UpdateDownloadProgress?>(
  (ref) => ref.watch(isAndroidProvider)
      ? ref.watch(playDownloadProgressProvider).value
      : ref.watch(windowsUpdateProgressProvider),
);
