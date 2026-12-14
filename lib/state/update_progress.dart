import 'package:wuthering_waves_convene_gacha_analyzer/services/android/log_access_resolver.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/update_error.dart';

export 'package:wuthering_waves_convene_gacha_analyzer/state/update_error.dart';

/// 更新進度狀態：準備中、等待捕獲、拉取中、完成、失敗。
sealed class UpdateProgress {
  const UpdateProgress();
}

/// 準備階段（啟動更新、檢查快取 URL 前）。
class Preparing extends UpdateProgress {
  /// 建立 [Preparing]。
  const Preparing();
}

/// 等待 MITM 捕獲喚取憑證。
class WaitingForCapture extends UpdateProgress {
  /// 建立 [WaitingForCapture]；[isFallback] 表示 recordId 全池失效後的二次（fallback）捕獲。
  const WaitingForCapture({
    this.isFallback = false,
    this.checkingLogAccess = false,
    this.captureUnavailable = false,
    this.gameDirMissing = false,
    this.logAccessUnavailable,
    this.logConnectionLost = false,
    this.credentialReady = false,
    this.rootDenied = false,
    this.gamePackage,
    this.installedGames = const [],
  });

  /// Android 正在讀取的鳴潮版本（套件名稱），「開啟鳴潮」開的就是它；還沒決定時為 null。
  final String? gamePackage;

  /// Android 手機上裝的鳴潮版本；選版本畫面列出它們，超過一個時等待畫面提供「切換版本」。
  final List<String> installedGames;

  /// true 表示 recordId 全池失效後的二次捕獲（UI 顯示重新攔取提示）。
  final bool isFallback;

  /// Android 正在判斷能不能自動讀取遊戲記錄；判斷完成前不引導玩家開遊戲，免得進遊戲後才發現要回來設定。
  final bool checkingLogAccess;

  /// true 表示攔截程式沒能運作（例如 UAC 被拒），目前只靠遊戲 Client.log 偵測。
  final bool captureUnavailable;

  /// [captureUnavailable] 時是否也找不到遊戲資料夾（沒有 log 可讀，需請使用者選資料夾）。
  final bool gameDirMissing;

  /// Android 沒有自動讀取遊戲記錄的方式時的原因（畫面改為只提供手動輸入）；可以自動讀取時為 null。
  final LogAccessUnavailable? logAccessUnavailable;

  /// Android 等待中與無線偵錯的連線中斷、正在重試（不中斷等待，只顯示提示）。
  final bool logConnectionLost;

  /// Android 已取得喚取記錄網址，等玩家切回本 App 才開始抓資料（背景時網路會被系統擋）。
  final bool credentialReady;

  /// Android 沒有自動讀取方式時，裝置有 root 但本 App 沒拿到授權（提示到 root 工具允許）。
  final bool rootDenied;
}

/// 正在拉取指定卡池的完整歷史。
class FetchingBanner extends UpdateProgress {
  /// 建立 [FetchingBanner]。
  const FetchingBanner({
    required this.displayName,
    required this.poolIndex,
    required this.poolCount,
    required this.newRecordsSoFar,
  });

  /// 顯示用的卡池名稱 i18n key。
  final String displayName;

  /// 目前正在抓第幾個 cardPoolType（1-based，共 [poolCount] 個）。
  final int poolIndex;

  /// 本次更新需迭代的 cardPoolType 總數（固定 10）。
  final int poolCount;

  /// 到目前為止累積的新紀錄數。
  final int newRecordsSoFar;
}

/// 帳號批次匯入的結果摘要。
class ImportResult {
  /// 建立 [ImportResult]。
  const ImportResult({
    required this.successAccounts,
    required this.addedRecords,
    required this.duplicateRecords,
    required this.failedUids,
  });

  /// 成功匯入的帳號數。
  final int successAccounts;

  /// 合併後新增的紀錄數（備份中本機原本沒有的）。
  final int addedRecords;

  /// 合併時已存在而略過的紀錄數（備份中本機原本就有的）。
  final int duplicateRecords;

  /// 匯入失敗的 UID 列表。
  final List<String> failedUids;
}

/// 更新完成。
class UpdateCompleted extends UpdateProgress {
  /// 建立 [UpdateCompleted]。
  const UpdateCompleted({
    required this.totalNewRecords,
    required this.failedBanners,
    required this.updatedAt,
    required this.itemImagesDownloaded,
    this.importSummary,
    this.itemDetailsRefreshed,
    this.staleItemsPruned = 0,
    this.wirelessDebuggingLeftOn = false,
    this.fromRecordUpdate = false,
    this.retentionGapBanners = const [],
  });

  /// 本次更新新增的總紀錄數（update 流程用；import 流程為 0）。
  final int totalNewRecords;

  /// 拉取失敗的 banner 名稱 key 列表。
  final List<String> failedBanners;

  /// 更新完成時間（UTC）。
  final DateTime updatedAt;

  /// 本次補抓物品角色圖片成功寫入磁碟的 icon 張數。既有圖檔已存在不重抓的不算；
  /// 只計入本次新下載成功的張數。
  final int itemImagesDownloaded;

  /// 匯入流程的結果摘要；非 import 入口為 null。
  final ImportResult? importSummary;

  /// 「更新物品資料」流程專屬：本次成功重抓詳情的相異物品數。非 null 即代表此完成
  /// 來自更新物品資料流程，UI 據此切換到物品資料摘要；其他入口為 null。
  final int? itemDetailsRefreshed;

  /// 「更新物品資料」流程本次清理殘留語言的物品數；其他入口為 0。
  final int staleItemsPruned;

  /// Android 手動開關模式：照規則該關掉無線偵錯但沒有權限關，完成畫面提示玩家自行關閉。
  final bool wirelessDebuggingLeftOn;

  /// 是否來自「更新喚取紀錄」流程；匯入、更新物品資料、重抓圖片等流程為 false。
  final bool fromRecordUpdate;

  /// 超過官方保留期未更新、中間可能缺少紀錄的 banner 名稱 key 列表（見 `hasRetentionGap`）。
  final List<String> retentionGapBanners;
}

/// 更新失敗。
class UpdateFailed extends UpdateProgress {
  /// 建立 [UpdateFailed]，[error] 為對應的錯誤類型。
  const UpdateFailed(this.error);

  /// 更新失敗的錯誤類型。
  final UpdateError error;
}

/// 物品圖片補抓的子步驟。
enum ItemImagePhase {
  /// 查詢各物品在官方是否有圖、寫入 index（取得物品資料階段）。
  checking,

  /// 下載已確認有圖的 icon 檔（下載階段）。
  downloading,
}

/// 主資料抓取完成後，正在補齊各物品的角色圖片。
class FetchingItemImages extends UpdateProgress {
  /// 建立 [FetchingItemImages]。
  const FetchingItemImages({
    required this.phase,
    required this.doneCount,
    required this.totalCount,
  });

  /// 目前所在的子步驟。
  final ItemImagePhase phase;

  /// 目前已完成的工作項數。
  final int doneCount;

  /// 本次需補圖的總工作項數。
  final int totalCount;
}
