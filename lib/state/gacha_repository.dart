import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

import 'package:wuthering_waves_convene_gacha_analyzer/models/alias_merge.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/data/gacha_types.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/log_sanitize.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/models/accounts_bundle.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/models/banner_storage.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/models/gacha_record.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/android/log_access_platform.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/android/log_access_resolver.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/cancellable_http_client.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/client_log_source.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/concurrent_pool.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/gacha_credential.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/item_image_index.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/item_type_kind.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/record_merge.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/uid_ordering.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/gacha_fetcher.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/gacha_storage.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/game_dir_locator.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/adb_pairing.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/client_log_watch.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/gacha_capture.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/services/gacha_language_converter.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/gacha_language_converter.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/item_image_index.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/app_foreground.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/platform.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/settings.dart';
import 'package:wuthering_waves_convene_gacha_analyzer/state/update_progress.dart';

export 'package:wuthering_waves_convene_gacha_analyzer/state/update_progress.dart';

/// 12 個卡池全部 `code==0` 且 `data` 全空（該帳號從未喚取）→ 轉成 [UpdateErrorNoRecords]。
class _NoRecordsException implements Exception {
  const _NoRecordsException();
}

/// recordId 疑似失效訊號，由 [_runUpdate] 接住後自動重攔一次；重攔後第二輪仍全失敗才轉成
/// [UpdateErrorGachaFailed]。兩個觸發來源：①第一輪首抓的角色活動（pool 0）失敗即早退
/// （recordId 為 12 池共用，pool 0 失敗 ≈ 全域失效）②第二輪跑滿 12 池且全部 `code != 0`。
class _AllPoolsFailedException implements Exception {
  /// 建立 [_AllPoolsFailedException]，[apiError] 為觸發訊號的失敗池 [GachaApiException]。
  const _AllPoolsFailedException(this.apiError);

  /// 觸發此訊號的失敗池資訊（早退時為 pool 0，全失敗時為最後一個失敗池；供 log 與錯誤文案）。
  final GachaApiException apiError;
}

/// 雲端同步請求匯入時，已有更新或匯入進行中而無法執行時拋出；呼叫端應稍後重試。
class CloudSyncBusyException implements Exception {
  /// 建立 [CloudSyncBusyException]。
  const CloudSyncBusyException();

  @override
  String toString() => 'CloudSyncBusyException';
}

/// 喚取資料整體狀態，包含帳號資料、更新進度與 bootstrap 旗標。
@immutable
class GachaState {
  /// 建立 [GachaState]。
  const GachaState({
    this.activeUid,
    this.byUid = const {},
    this.progress,
    this.isBootstrapping = true,
  });

  /// 目前作用中的帳號 UID；null 表示無帳號。
  final String? activeUid;

  /// UID → 該帳號存檔資料。
  final Map<String, BannerStorage> byUid;

  /// 目前更新進度；null 表示無進行中的更新。
  final UpdateProgress? progress;

  /// true 表示首次從本地存檔載入尚未完成。
  final bool isBootstrapping;

  /// 作用中帳號的存檔資料；無作用中帳號時為 null。
  BannerStorage? get activeData => activeUid == null ? null : byUid[activeUid];

  /// 所有已知 UID。
  Iterable<String> get knownUids => byUid.keys;

  /// 複製並選擇性覆蓋欄位；[clearActiveUid] / [clearProgress] 為 true 時強制清除對應欄位。
  GachaState copyWith({
    String? activeUid,
    bool clearActiveUid = false,
    Map<String, BannerStorage>? byUid,
    UpdateProgress? progress,
    bool clearProgress = false,
    bool? isBootstrapping,
  }) => GachaState(
    activeUid: clearActiveUid ? null : (activeUid ?? this.activeUid),
    byUid: byUid ?? this.byUid,
    progress: clearProgress ? null : (progress ?? this.progress),
    isBootstrapping: isBootstrapping ?? this.isBootstrapping,
  );
}

// ─── Providers ───

/// 必須在 main.dart 用 overrideWithValue 注入（baseDir 需要 async 取得）
final gachaStorageProvider = Provider<GachaStorage>((ref) {
  throw UnimplementedError('gachaStorageProvider must be overridden in main()');
});

/// [GachaCapture] 實作，預設為 [RustGachaCapture]。
final gachaCaptureProvider = Provider<GachaCapture>(
  (ref) => RustGachaCapture(),
);

/// [GachaFetcher] provider，負責從官方喚取 API 拉取喚取紀錄。
final gachaFetcherProvider = Provider<GachaFetcher>((ref) => GachaFetcher());

/// 每次 update 用一個獨立的 [CancellableHttpClient]（cancel 不會影響其他連線）。
final cancellableHttpClientFactoryProvider =
    Provider<CancellableHttpClientFactory>(
      (ref) => createIoCancellableHttpClient,
    );

/// [GachaRepository] 的 Riverpod provider。
final gachaRepositoryProvider = NotifierProvider<GachaRepository, GachaState>(
  GachaRepository.new,
);

// ─── Notifier ───

/// 喚取資料狀態管理，統一處理 bootstrap、更新、匯入與刪除。
class GachaRepository extends Notifier<GachaState> {
  static final _log = Logger('gacha.repo');

  /// Logger 實例（force-refetch 流程，獨立子樹以利日誌過濾）。
  static final _refetchLog = Logger('gacha.itemimage.refetch');

  /// 非破壞性「更新物品資料」流程 logger。
  static final _refreshDetailsLog = Logger('gacha.itemimage.refreshDetails');

  /// Logger 實例（匯入流程，獨立子樹以利日誌過濾）。
  static final _importLog = Logger('gacha.import');

  /// Logger 實例（雲端同步觸發的靜默補圖，對齊 cloudsync.* 樹）。
  static final _cloudSyncLog = Logger('cloudsync.sync');

  /// Client.log 憑證來源 logger（與監看器、locator 同一棵樹）。
  static final _clientLog = Logger('gacha.clientLog');

  /// Android 讀取遊戲記錄流程的 logger。
  static final _androidLog = Logger('capture.android');

  /// build() 內 `_bootstrapLoad()` 完成的 future，供測試 await。
  Completer<void>? _bootstrapCompleter;

  /// 等待初次 bootstrap 完成（load 既有 UID 與 settings）。
  Future<void> waitForBootstrap() =>
      _bootstrapCompleter?.future ?? Future.value();

  @override
  GachaState build() {
    _bootstrapLoad();
    return const GachaState();
  }

  /// 從本地存檔載入全部帳號資料，完成後設定 [GachaState.isBootstrapping] 為 false。
  Future<void> _bootstrapLoad() async {
    _bootstrapCompleter = Completer<void>();
    try {
      final storage = ref.read(gachaStorageProvider);
      final settingsNotifier = ref.read(settingsProvider.notifier);
      await settingsNotifier.waitForLoad();
      if (!ref.mounted) return;

      final uids = await storage.listKnownUids();
      if (!ref.mounted) return;

      final byUid = <String, BannerStorage>{};
      for (final uid in uids) {
        final data = await storage.load(uid);
        if (!ref.mounted) return;
        if (data != null) byUid[uid] = data;
      }

      if (byUid.isEmpty) {
        state = state.copyWith(byUid: byUid, isBootstrapping: false);
        return;
      }

      final settings = ref.read(settingsProvider);
      final ordered = mergeUidOrder(
        knownUids: byUid.keys,
        customOrder: settings.uidOrder,
        lastUpdatedOf: (u) => byUid[u]!.lastUpdated,
      );

      final saved = settings.lastActiveUid;
      final activeUid = (saved != null && byUid.containsKey(saved))
          ? saved
          : ordered.first;

      state = state.copyWith(
        byUid: byUid,
        activeUid: activeUid,
        isBootstrapping: false,
      );

      if (saved != activeUid) {
        await settingsNotifier.setLastActiveUid(activeUid);
        if (!ref.mounted) return;
      }

      // Bootstrap 自動播種：取既有帳號中 last_updated 最新者的語言
      // （落在 9 選項內才播；settings 已於上方 waitForLoad 就緒）。
      final seedLang = _latestLanguageOf(byUid.values);
      if (seedLang != null) {
        await settingsNotifier.seedDataLanguageIfUnset(seedLang);
        if (!ref.mounted) return;
      }
    } finally {
      _bootstrapCompleter?.complete();
    }
  }

  /// 切換作用中帳號並持久化 lastActiveUid。
  Future<void> setActiveUid(String uid) async {
    if (!state.byUid.containsKey(uid)) return;
    state = state.copyWith(activeUid: uid);
    await ref.read(settingsProvider.notifier).setLastActiveUid(uid);
  }

  /// 清除目前的更新進度狀態。
  void clearProgress() {
    state = state.copyWith(clearProgress: true);
    if (_imageFetchPending) {
      _cloudSyncLog.info('image fetch resumed: result dialog closed');
      unawaited(fetchItemImagesForCloudSync());
    }
  }

  /// 啟動喚取資料更新，優先使用快取 URL，無快取則等待取得憑證（電腦版攔截＋Client.log，Android 讀遊戲記錄）。
  ///
  /// [afterPairing] 為 true 表示剛完成無線偵錯配對、且開始設定前無線偵錯沒開：這次用完一律關閉（玩家照引導打開的也算 App 開的）。
  Future<void> update({bool afterPairing = false}) async {
    await _runUpdate(forceRecapture: false, afterPairing: afterPairing);
  }

  /// 使用者手動輸入的喚取記錄憑證（貼上網址或選 Client.log 檔案）。
  ///
  /// 正在等待取得憑證時直接完成這次等待（與 Client.log 命中同一條路，電腦版會照常收尾攔截）；
  /// 沒有進行中的更新時用它跑一次更新；正在抓資料時忽略，避免重入。
  Future<void> submitManualCredential(GachaCredential cred) async {
    final hit = _logHit;
    if (hit != null && !hit.isCompleted) {
      _clientLog.info('credential source=manual (completing wait)');
      _manualHit = true;
      hit.complete(cred);
      return;
    }
    if (_isUpdating) {
      _clientLog.info('manual credential ignored: update in progress');
      return;
    }
    _clientLog.info('credential source=manual (new update)');
    await _runUpdate(forceRecapture: false, manual: cred);
  }

  /// 實際執行更新流程；[forceRecapture] 為 true 時強制重新 MITM 捕獲，[manual] 非 null 時直接用它。
  Future<void> _runUpdate({
    required bool forceRecapture,
    GachaCredential? manual,
    bool afterPairing = false,
  }) async {
    if (_isUpdating) return; // 防止重入
    _isUpdating = true;
    final done = _updateDone = Completer<void>();
    _cancelTriggered = false;
    _afterPairing = afterPairing;
    _androidWaitRan = false;
    _wirelessLeftOn = false;
    _log.info('update start, forceRecapture=$forceRecapture');

    final cancellable = ref.read(cancellableHttpClientFactoryProvider)();
    _activeCancellable = cancellable;

    // 立刻 set Preparing → ref.listen 立刻觸發 dialog。
    state = state.copyWith(progress: const Preparing());

    try {
      final initialActiveUid = state.activeUid;
      final storage = ref.read(gachaStorageProvider);
      final fetcher = ref.read(gachaFetcherProvider);

      GachaCredential? cred = manual;

      if (cred == null && !forceRecapture && initialActiveUid != null) {
        final cachedJson = await storage.loadCapturedCredential(
          initialActiveUid,
        );
        if (!ref.mounted) return;
        if (cachedJson != null) {
          try {
            cred = GachaCredential.fromCapturedBody(cachedJson);
            _log.info(
              'using cached credential for playerId='
              '${sanitizeUid(initialActiveUid)}',
            );
          } catch (e, st) {
            _log.warning('cached credential malformed, recapturing', e, st);
          }
        }
      }

      cred ??= await _acquireCredential(isFallback: false);
      if (!ref.mounted) return;
      if (cred == null) {
        _log.info('update aborted (user cancelled capture)');
        state = state.copyWith(clearProgress: true);
        return;
      }

      try {
        await _fetchAllBanners(
          cred: cred,
          fetcher: fetcher,
          storage: storage,
          client: cancellable.client,
          abortOnFirstPoolFailure: true,
        );
      } on _AllPoolsFailedException catch (e) {
        // 第一輪 pool 0 失敗（≈ recordId 失效）：沿用既有 recordId 失效流程自動重攔一次。
        if (!ref.mounted) return;
        _log.warning(
          'first pool failed (code=${e.apiError.code}), falling back to recapture',
        );
        final newCred = await _acquireCredential(isFallback: true);
        if (!ref.mounted) return;
        if (newCred == null) {
          _log.info('recapture cancelled by user');
          state = state.copyWith(clearProgress: true);
          return;
        }
        try {
          await _fetchAllBanners(
            cred: newCred,
            fetcher: fetcher,
            storage: storage,
            client: cancellable.client,
            abortOnFirstPoolFailure: false,
          );
        } on _AllPoolsFailedException catch (e2) {
          // 重攔後仍全失敗才放棄；文案已改為不再要求重開頁（errorGachaFailed）。
          if (!ref.mounted) return;
          _log.warning(
            'still all-failing after recapture, code=${e2.apiError.code}',
          );
          state = state.copyWith(
            progress: UpdateFailed(
              UpdateErrorGachaFailed(e2.apiError.code, e2.apiError.message),
            ),
          );
        } on _NoRecordsException {
          if (!ref.mounted) return;
          state = state.copyWith(
            progress: const UpdateFailed(UpdateErrorNoRecords()),
          );
        } on http.ClientException catch (e2) {
          if (!ref.mounted) return;
          if (_cancelTriggered) {
            state = state.copyWith(clearProgress: true);
          } else {
            _log.warning(
              'http client error (post-recapture): ${e2.message}'
              '${e2.uri != null ? " uri=${sanitizeUrl(e2.uri!.toString())}" : ""}',
            );
            state = state.copyWith(progress: UpdateFailed(_friendlyError(e2)));
          }
        } catch (e2, st) {
          if (!ref.mounted) return;
          _log.severe('update unexpected error (post-recapture)', e2, st);
          state = state.copyWith(progress: UpdateFailed(_friendlyError(e2)));
        }
      } on _NoRecordsException {
        if (!ref.mounted) return;
        state = state.copyWith(
          progress: const UpdateFailed(UpdateErrorNoRecords()),
        );
      } on http.ClientException catch (e) {
        if (!ref.mounted) return;
        if (_cancelTriggered) {
          _log.info('update cancelled (http client closed)');
          state = state.copyWith(clearProgress: true);
        } else {
          _log.warning(
            'http client error: ${e.message}'
            '${e.uri != null ? " uri=${sanitizeUrl(e.uri!.toString())}" : ""}',
          );
          state = state.copyWith(progress: UpdateFailed(_friendlyError(e)));
        }
      } catch (e, st) {
        if (!ref.mounted) return;
        _log.severe('update unexpected error', e, st);
        state = state.copyWith(progress: UpdateFailed(_friendlyError(e)));
      }
    } catch (e, st) {
      // 攔截錯誤（例如 UAC 被拒）原本會逃出 update()、讓等待畫面卡住，在此轉成更新失敗。
      if (!ref.mounted) return;
      _log.severe('update failed while acquiring credential', e, st);
      state = state.copyWith(progress: UpdateFailed(_friendlyError(e)));
    } finally {
      await _disableWirelessIfPairingUnused();
      _activeCancellable?.client.close();
      _activeCancellable = null;
      _cancelTriggered = false;
      _isUpdating = false;
      done.complete();
    }
  }

  /// 啟動 MITM 捕獲會話並同時監看 Client.log，回傳先拿到的 [GachaCredential]；null 代表使用者取消。
  ///
  /// [isFallback] true 表示此為 recordId 全池失效後觸發的補救（fallback）捕獲。
  /// log 先拿到時會先停掉攔截並等它收尾（helper 停止、WinDivert 重導向還原）才回傳，
  /// 收尾錯誤只記 warning。log 勝出前攔截就失效（丟錯，或非使用者取消卻沒攔到）時，
  /// 改為只等 log 並在畫面提示；找不到遊戲資料夾時提示改成請使用者選資料夾，選好即接上監看。
  Future<GachaCredential?> _runMitm({required bool isFallback}) async {
    state = state.copyWith(progress: WaitingForCapture(isFallback: isFallback));
    final session = ref.read(gachaCaptureProvider).start();
    _activeCancel = session.cancel;
    _captureCancelRequested = false;
    final logHit = Completer<GachaCredential>();
    _logHit = logHit;
    _manualHit = false;
    final waitCancelled = Completer<void>();
    _waitCancelled = waitCancelled;
    _log.info('MITM ${isFallback ? "fallback" : "primary"} session started');
    final logStart = _startClientLogWatch();
    unawaited(logStart);
    GachaCredential? cred;
    try {
      // 攔截已自行結束（出錯或沒攔到）時為 true；此時 log 勝出不需再收尾攔截。
      var captureFinished = false;
      var fromLog = false;
      try {
        (cred, fromLog) = await Future.any([
          session.result.then((c) => (c, false)),
          logHit.future.then((c) => (c, true)),
        ]);
        captureFinished = !fromLog;
      } catch (e, st) {
        // 攔截出錯（例如 UAC 被拒）：改為只等 log（沒有 log 時提示使用者選資料夾）。
        if (!await _canWaitLogOnly(logStart)) rethrow;
        _clientLog.warning('capture failed', e, st);
        captureFinished = true;
        (cred, fromLog) = await _waitLogOnly(isFallback, logHit, waitCancelled);
      }
      if (!fromLog &&
          cred == null &&
          !_captureCancelRequested &&
          await _canWaitLogOnly(logStart)) {
        // helper 中途結束且沒攔到（不是使用者取消）：同樣改為只等 log。
        _clientLog.warning('capture ended without credential');
        (cred, fromLog) = await _waitLogOnly(isFallback, logHit, waitCancelled);
      }
      if (fromLog && captureFinished) {
        if (cred != null) _logCredentialSource();
      } else if (fromLog) {
        _logCredentialSource();
        // cancel() 丟錯也要等 result：它完成才代表 WinDivert 重導向已還原，之後才能拉取。
        for (final step in [session.cancel, () => session.result]) {
          try {
            await step();
          } catch (e, st) {
            _clientLog.warning('capture teardown error after log win', e, st);
          }
        }
      } else if (!fromLog) {
        _log.info('MITM session done, hasCredential=${cred != null}');
        if (cred != null) _clientLog.info('credential source=capture');
      }
    } finally {
      _logHit = null;
      _waitCancelled = null;
      _logWatchGeneration++;
      _activeCancel = null;
      await _stopClientLogWatch();
    }
    // 收尾（攔截 teardown、停監看）可能跨越事件迴圈，期間按下的取消仍要生效。
    if (cred != null && _captureCancelRequested) {
      _clientLog.info('user cancelled before fetch, discarding credential');
      return null;
    }
    return cred;
  }

  /// 依平台取得憑證：Android 讀遊戲記錄，其他平台走攔截與 Client.log 競速。null 代表使用者取消。
  Future<GachaCredential?> _acquireCredential({required bool isFallback}) =>
      ref.read(isAndroidProvider)
      ? _runAndroidWait(isFallback: isFallback)
      : _runMitm(isFallback: isFallback);

  /// 清掉記住的鳴潮版本、結束這次更新，等它真的結束後重新開始，讓玩家重新選版本。
  ///
  /// 取消後停輪詢、release 在背景做（連線中斷時要等逾時才停），重新開始的等待會先等它做完。
  Future<void> switchGameVersion() async {
    _androidLog.info('game switch requested');
    await ref.read(settingsProvider.notifier).setGamePackage(null);
    final running = _updateDone?.future;
    await cancelCapture();
    await running;
    if (ref.mounted) await update();
  }

  /// Android 裝了多個版本的鳴潮時，記下玩家選的 [package] 並重新判斷讀取方式。
  Future<void> selectGame(String package) async {
    _androidLog.info('game selected package=$package');
    await ref.read(settingsProvider.notifier).setGamePackage(package);
    await retryLogAccess();
  }

  /// Android 沒有自動讀取方式而等待時重新判斷（玩家打開了無線偵錯、授權了權限、切回 App 時呼叫）；其他時候為 no-op。
  Future<void> retryLogAccess() async {
    final retry = _logAccessRetry;
    if (retry == null || retry.isCompleted) return;
    _androidLog.info('log access retry requested');
    retry.complete();
  }

  /// [reason] 是否為找遊戲／選版本這一步（還沒試過任何讀取方式）。
  static bool _isGameStep(LogAccessUnavailable reason) =>
      reason == LogAccessUnavailable.gameNotInstalled ||
      reason == LogAccessUnavailable.chooseGame;

  /// Android 的等待流程：決定讀取方式、監看 Client.log，等命中、手動輸入或取消。null 代表使用者取消。
  ///
  /// 沒有自動讀取方式時改顯示原因並只等手動輸入，[retryLogAccess] 可以重新判斷。
  /// 結束時一律先停監看再 release（中斷連線、依規則關閉無線偵錯）；
  /// 沒拿到憑證（取消）時這段收尾改在背景做、接到 [_androidTeardown]，取消才不會卡在重連中的輪詢。
  Future<GachaCredential?> _runAndroidWait({required bool isFallback}) async {
    _androidWaitRan = true;
    _manualHit = false;
    state = state.copyWith(
      progress: WaitingForCapture(
        isFallback: isFallback,
        checkingLogAccess: true,
      ),
    );
    final logHit = Completer<GachaCredential>();
    _logHit = logHit;
    final cancelled = Completer<void>();
    _waitCancelled = cancelled;
    _captureCancelRequested = false;
    LogAccessReady? ready;
    Future<CaptureSession>? starting;
    CaptureSession? watch;
    var gotCred = false;
    // 最後一次判斷沒有讀取方式、又沒權限關掉無線偵錯；之後拿到讀取方式就交給 release 決定。
    var blockedLeftOn = false;
    StreamSubscription<bool>? healthSub;
    try {
      // 只有第一次判斷可以跳權限詢問；回到前景的自動重試只檢查，否則永久拒絕時會一直跳去設定頁。
      var requestPermissions = true;
      var forceDisableAfterUse = _afterPairing;
      // 判斷途中玩家取消或手動送出就不等了（root 授權視窗最多等 60 秒）。
      final stop = Future.any<Object?>([
        logHit.future,
        cancelled.future.then((_) => null),
      ]);
      final previous = _androidTeardown;
      if (previous != null) {
        _androidLog.info('waiting for the previous android teardown');
        await Future.any<Object?>([previous, stop]);
        if (_captureCancelRequested || !ref.mounted) return null;
        if (logHit.isCompleted) return await logHit.future;
      }
      while (true) {
        final resolving = ref
            .read(logAccessResolverProvider)
            .resolve(
              preferred: ref.read(settingsProvider).logAccessMethod,
              preferredGame: ref.read(settingsProvider).gamePackage,
              forceDisableAfterUse: forceDisableAfterUse,
              requestPermissions: requestPermissions,
              abort: stop,
            );
        final first = await Future.any<Object?>([resolving, stop]);
        if (first is! LogAccessOutcome) {
          _androidLog.info('log access resolve abandoned');
          // 晚到的結果也要 release，否則連線或打開的無線偵錯會留著。
          _queueAndroidTeardown(
            resolving.then((late) async {
              if (late is LogAccessReady) await late.release();
            }),
            'late log access release',
          );
          if (first is GachaCredential && !_captureCancelRequested) {
            return first;
          }
          return null;
        }
        final outcome = first;
        blockedLeftOn = outcome is LogAccessBlocked && outcome.wirelessLeftOn;
        // 找遊戲、選版本時還沒試過讀取方式，權限詢問要留給真正試的那一次。
        if (outcome is! LogAccessBlocked || !_isGameStep(outcome.reason)) {
          requestPermissions = false;
        }
        if (outcome is LogAccessReady) {
          ready = outcome;
          if (_captureCancelRequested || !ref.mounted) return null;
          state = state.copyWith(
            progress: WaitingForCapture(
              isFallback: isFallback,
              gamePackage: outcome.game,
              installedGames: outcome.games,
            ),
          );
          break;
        }
        if (_captureCancelRequested || !ref.mounted) return null;
        if (logHit.isCompleted) return await logHit.future;
        final blocked = outcome as LogAccessBlocked;
        // App 這次打開過無線偵錯，或請玩家自己打開；之後重試看到它開著，是系統（玩家按了允許）或玩家照引導開的，用完要關回去。
        if (blocked.enabledWireless ||
            blocked.reason == LogAccessUnavailable.wirelessDebuggingOff) {
          forceDisableAfterUse = true;
        }
        state = state.copyWith(
          progress: WaitingForCapture(
            isFallback: isFallback,
            logAccessUnavailable: blocked.reason,
            rootDenied: blocked.rootDenied,
            installedGames: blocked.games,
          ),
        );
        final retry = Completer<void>();
        _logAccessRetry = retry;
        final next = await Future.any<Object?>([
          logHit.future,
          cancelled.future.then((_) => null),
          retry.future.then((_) => retry),
        ]);
        _logAccessRetry = null;
        if (next is GachaCredential) return next;
        if (next == null || !ref.mounted) return null;
        state = state.copyWith(
          progress: WaitingForCapture(
            isFallback: isFallback,
            checkingLogAccess: true,
          ),
        );
      }
      await ref
          .read(settingsProvider.notifier)
          .setLogAccessMethod(ready.method);
      final game = ready.game;
      final games = ready.games;
      healthSub = ready.healthChanges.listen((healthy) {
        final p = state.progress;
        if (p is! WaitingForCapture || p.logConnectionLost == !healthy) return;
        _androidLog.info('log connection healthy=$healthy');
        state = state.copyWith(
          progress: WaitingForCapture(
            isFallback: p.isFallback,
            logConnectionLost: !healthy,
            gamePackage: game,
            installedGames: games,
          ),
        );
      });
      final start = ref.read(clientLogWatchProvider).start(ready.source);
      starting = start;
      // start 要先讀一次檔案長度當起點才回傳；連線卡住時這段期間的取消與手動輸入也要立刻生效。
      final session = await Future.any<Object?>([start, stop]);
      if (session is! CaptureSession) {
        _androidLog.info('client log watch start abandoned');
        if (session is GachaCredential && !_captureCancelRequested) {
          return session;
        }
        return null;
      }
      watch = session;
      _logSession = session;
      if (_captureCancelRequested || !ref.mounted) return null;
      unawaited(
        session.result.then((c) {
          if (c != null && !logHit.isCompleted) logHit.complete(c);
        }),
      );
      final cred = await Future.any<GachaCredential?>([
        logHit.future,
        cancelled.future.then((_) => null),
      ]);
      if (cred == null || _captureCancelRequested) return null;
      _logCredentialSource();
      final foreground = ref.read(appForegroundProvider);
      if (!foreground.isForeground) {
        _androidLog.info('credential ready, waiting for the app to return');
        state = state.copyWith(
          progress: WaitingForCapture(
            isFallback: isFallback,
            credentialReady: true,
            gamePackage: game,
            installedGames: games,
          ),
        );
        final resumed = await Future.any([
          foreground.untilForeground().then((_) => true),
          cancelled.future.then((_) => false),
        ]);
        if (!resumed || _captureCancelRequested || !ref.mounted) return null;
      }
      gotCred = true;
      return cred;
    } finally {
      _logHit = null;
      _waitCancelled = null;
      _logAccessRetry = null;
      await healthSub?.cancel();
      if (blockedLeftOn) _wirelessLeftOn = true;
      // 取消時 [cancelCapture] 已先拿走 session；這裡由 [_stopWatchThenRelease] 停 [starting] 的監看。
      if (identical(_logSession, watch)) _logSession = null;
      final r = ready;
      if (r != null) {
        final teardown = _stopWatchThenRelease(starting, r);
        if (gotCred) {
          if (await teardown) _wirelessLeftOn = true;
        } else {
          // 監看可能還在取起點或卡在重連中的輪詢：不讓取消卡在這裡，照樣先停監看再 release。
          _queueAndroidTeardown(
            teardown.then((leftOn) {
              if (leftOn) {
                _androidLog.info(
                  'wireless debugging left on after a cancelled wait',
                );
              }
            }),
            'android teardown',
          );
        }
      }
    }
  }

  /// 依 [_manualHit] 記下這次憑證的來源（手動輸入或 Client.log）。
  void _logCredentialSource() =>
      _clientLog.info('credential source=${_manualHit ? "manual" : "log"}');

  /// 等背景還在做的 Android 收尾（停監看、release）做完；沒有時立刻返回。
  ///
  /// 設定頁的設定與解除配對要先等它，否則晚到的 release 可能關掉剛為了配對打開的無線偵錯。
  Future<void> waitAndroidTeardown() async => _androidTeardown;

  /// 把背景收尾接到 [_androidTeardown] 後面（不取代還沒做完的前一段）；錯誤只記 warning，不讓下一次更新失敗。
  void _queueAndroidTeardown(Future<void> teardown, String what) {
    final chained = Future.wait<void>([
      ?_androidTeardown,
      teardown.catchError(
        (Object e, StackTrace st) => _androidLog.warning('$what failed', e, st),
      ),
    ]);
    _androidTeardown = chained;
    unawaited(
      chained.then((_) {
        if (identical(_androidTeardown, chained)) _androidTeardown = null;
      }),
    );
  }

  /// 剛配對完、這次卻沒跑 Android 等待（快取或手動憑證直接可用）時，關掉為了配對打開的無線偵錯；沒有權限關時讓完成畫面提示。
  ///
  /// 只做一次；有跑等待時改由無線偵錯的 release 依 [_afterPairing] 關閉，這裡不重複（等待改用 root 或手動輸入結束時不會關）。
  Future<void> _disableWirelessIfPairingUnused() async {
    if (!_afterPairing || _androidWaitRan || !ref.mounted) return;
    _afterPairing = false;
    final off = await ref
        .read(logAccessPlatformProvider)
        .setAdbWifiEnabled(false);
    _androidLog.info(
      'wireless debugging off after pairing without a wait ok=$off',
    );
    if (!off) _wirelessLeftOn = true;
  }

  /// 停掉 [starting] 的監看（還在啟動時等它回來，再等進行中的輪詢停下）再 release [ready]；回傳無線偵錯是否因沒有權限關而留著開。
  ///
  /// 進行中的輪詢停下前就 release，讀取失敗會觸發重連、把剛關掉的無線偵錯又打開。
  Future<bool> _stopWatchThenRelease(
    Future<CaptureSession>? starting,
    LogAccessReady ready,
  ) async {
    try {
      await (await starting)?.cancel();
    } catch (e, st) {
      _clientLog.warning('client log watch stop failed', e, st);
    }
    final leftOn = await ready.release();
    // 連上時可能順便補回授權，設定頁的配對狀態要重讀。
    if (ref.mounted) ref.invalidate(wirelessPairingStatusProvider);
    return leftOn;
  }

  /// 等 [logStart]（監看啟動流程）跑完後，判斷攔截失效時能否改為只等 Client.log。
  ///
  /// 沒有監看 session（找不到遊戲資料夾）也照樣等：畫面會提示使用者選資料夾，選好就能接上。
  Future<bool> _canWaitLogOnly(Future<void> logStart) async {
    await logStart;
    return ref.mounted && !_captureCancelRequested;
  }

  /// 攔截失效後只等 Client.log：把等待畫面切到提示狀態，回傳 log 命中的憑證，使用者取消時為 null。
  Future<(GachaCredential?, bool)> _waitLogOnly(
    bool isFallback,
    Completer<GachaCredential> logHit,
    Completer<void> cancelled,
  ) async {
    _clientLog.info(
      'waiting on client log only, gameDirMissing=${_logSession == null}',
    );
    state = state.copyWith(
      progress: WaitingForCapture(
        isFallback: isFallback,
        captureUnavailable: true,
        gameDirMissing: _logSession == null,
      ),
    );
    // 攔截已結束，取消只需結束這段等待。
    _activeCancel = null;
    final cred = await Future.any<GachaCredential?>([
      logHit.future,
      cancelled.future.then((_) => null),
    ]);
    return (cred, true);
  }

  /// 定位遊戲資料夾並啟動 Client.log 監看，命中時完成目前等待中的 [_logHit]。
  ///
  /// 只有最新一次呼叫的定位結果會生效；找不到資料夾時不監看。任何失敗只記 log，不影響更新。
  Future<void> _startClientLogWatch() async {
    final hit = _logHit;
    if (hit == null) return;
    final generation = ++_logWatchGeneration;
    try {
      final location = await ref
          .read(gameDirLocatorProvider)
          .locate(settingDir: ref.read(settingsProvider).gameDir);
      if (!ref.mounted ||
          generation != _logWatchGeneration ||
          hit.isCompleted) {
        return;
      }
      if (location == null) {
        _clientLog.warning('client log watch disabled: game dir not found');
        _syncLogOnlyNotice();
        return;
      }
      final watch = await ref
          .read(clientLogWatchProvider)
          .start(
            LocalFileLogSource(GameDirLocator.clientLogPath(location.path)),
          );
      // 取 baseline 期間可能已被取消、重啟或命中：這個 session 已過期就直接收掉。
      if (!ref.mounted ||
          generation != _logWatchGeneration ||
          hit.isCompleted) {
        unawaited(watch.cancel());
        return;
      }
      _logSession = watch;
      unawaited(
        watch.result.then((c) {
          if (c != null && !hit.isCompleted) hit.complete(c);
        }),
      );
      _syncLogOnlyNotice();
    } catch (e, st) {
      // FileSystemException 的字串會帶原始路徑，只記型別。
      _clientLog.warning('client log watch start failed', e, st);
    }
  }

  /// 只靠 log 等待時，依目前有沒有監看 session 切換「找不到遊戲資料夾」提示。
  void _syncLogOnlyNotice() {
    final p = state.progress;
    if (p is! WaitingForCapture || !p.captureUnavailable) return;
    final missing = _logSession == null;
    if (p.gameDirMissing == missing) return;
    state = state.copyWith(
      progress: WaitingForCapture(
        isFallback: p.isFallback,
        captureUnavailable: true,
        gameDirMissing: missing,
      ),
    );
  }

  /// 停掉目前的 Client.log 監看 session（若有）；失敗只記 log。
  Future<void> _stopClientLogWatch() async {
    final watch = _logSession;
    _logSession = null;
    try {
      await watch?.cancel();
    } catch (e, st) {
      _clientLog.warning('client log watch stop failed', e, st);
    }
  }

  /// 等待攔截期間停掉目前的 Client.log 監看，重新定位後再啟動（基準點從此刻重算）；其他時候為 no-op。
  Future<void> restartClientLogWatch() async {
    if (state.progress is! WaitingForCapture) return;
    _clientLog.info('client log watch restart requested');
    unawaited(_stopClientLogWatch());
    await _startClientLogWatch();
  }

  /// 依序拉取 12 個 cardPoolType 的整池紀錄（約 6 個月內），合併存檔。
  ///
  /// 逐池容錯：單池 `code!=0` 保留舊資料、記入 `failed` 後繼續（最終以
  /// `UpdateCompleted.failedBanners` 顯示部分失敗紅字）；**12 池全失敗** → 丟
  /// [_AllPoolsFailedException]（由 [_runUpdate] 自動重攔一次）；全部成功但每池皆空且
  /// 無既有資料 → 丟 [_NoRecordsException]。網路層 [http.ClientException] 不在此攔截。
  ///
  /// [abortOnFirstPoolFailure] 為 true（第一輪）時，首抓的角色活動（pool 0，`i == 0`）一
  /// 失敗就立刻丟 [_AllPoolsFailedException] 早退、不再續抓其餘 11 池（recordId 為 12 池共用，
  /// pool 0 失敗 ≈ 全域失效）；為 false（重攔後第二輪）時維持「跑滿全池、全失敗才判定」的容錯。
  Future<void> _fetchAllBanners({
    required GachaCredential cred,
    required GachaFetcher fetcher,
    required GachaStorage storage,
    required http.Client client,
    required bool abortOnFirstPoolFailure,
  }) async {
    final endpoint = Uri.parse(
      'https://gmserver-api.aki-game2.net/gacha/record/query',
    );
    final playerId = cred.playerId;

    final existing =
        state.byUid[playerId] ??
        BannerStorage(
          playerId: playerId,
          languageCode: cred.languageCode,
          lastUpdated: DateTime.utc(1970),
          banners: {for (final t in gachaTypes) t.key: <GachaRecord>[]},
        );

    final mergedBanners = <String, List<GachaRecord>>{};
    final failed = <String>[];
    final retentionGaps = <String>[];
    final fetchStartedAt = DateTime.now().toUtc();
    GachaApiException? lastApiError;
    var totalNew = 0;
    var anyNonEmpty = false;

    for (var i = 0; i < gachaTypes.length; i++) {
      final t = gachaTypes[i];
      if (i > 0) {
        await Future<void>.delayed(fetcher.rateLimit);
        if (!ref.mounted) return;
      }
      state = state.copyWith(
        progress: FetchingBanner(
          displayName: t.nameKey,
          poolIndex: i + 1,
          poolCount: gachaTypes.length,
          newRecordsSoFar: totalNew,
        ),
      );

      try {
        final result = await fetcher.fetchPool(
          endpoint: endpoint,
          cred: cred,
          cardPoolType: t.cardPoolType,
          client: client,
        );
        if (!ref.mounted) return;

        final existingForPool =
            existing.banners[t.key] ?? const <GachaRecord>[];
        final merged = mergeOrderedRecords(result.records, existingForPool);
        if (hasRetentionGap(
          fresh: result.records,
          existing: existingForPool,
          lastSynced: existing.lastUpdated,
          now: fetchStartedAt,
        )) {
          _log.warning(
            'pool ${t.key} retention gap: last sync ${existing.lastUpdated} '
            'older than ${kOfficialRecordRetention.inDays}d and no overlap '
            '(existingTop=${existingForPool.first.time} '
            'freshOldest=${result.records.last.time})',
          );
          retentionGaps.add(t.nameKey);
        }
        mergedBanners[t.key] = merged;
        if (merged.isNotEmpty) anyNonEmpty = true;
        totalNew += merged.length - existingForPool.length;
      } on GachaApiException catch (e) {
        // 第一輪：首抓的角色活動（pool 0）失敗 ≈ 12 池共用的 recordId 失效。不續抓其餘 11
        // 池，直接丟全池失效訊號交由 _runUpdate 自動重攔。
        if (abortOnFirstPoolFailure && i == 0) {
          _log.warning(
            'first pool ${t.key} failed code=${e.code} msg=${e.message}, '
            'aborting to recapture',
          );
          throw _AllPoolsFailedException(e);
        }
        // 單池 code!=0：保留舊資料、記入 failed，繼續抓其他池；全池皆失敗時於迴圈後
        // 轉成 _AllPoolsFailedException 觸發自動重攔。http.ClientException 不在此攔截，
        // 往上拋給 _runUpdate 當作網路層失敗。
        _log.warning('pool ${t.key} failed code=${e.code} msg=${e.message}');
        lastApiError = e;
        mergedBanners[t.key] = existing.banners[t.key] ?? const <GachaRecord>[];
        failed.add(t.nameKey);
      }
    }

    if (failed.length == gachaTypes.length) {
      _log.warning(
        'all ${gachaTypes.length} pools failed, code=${lastApiError!.code}',
      );
      throw _AllPoolsFailedException(lastApiError);
    }
    // 僅在「無任何池失敗」時才能斷定帳號從未喚取；有池失敗時失敗池可能其實有紀錄，
    // 不可誤判為 NoRecords，應走存檔＋部分失敗紅字。
    if (failed.isEmpty &&
        !anyNonEmpty &&
        existing.banners.values.every((l) => l.isEmpty)) {
      throw const _NoRecordsException();
    }

    final updatedAt = DateTime.now().toUtc();
    var newData = BannerStorage(
      playerId: playerId,
      languageCode: cred.languageCode,
      lastUpdated: updatedAt,
      banners: mergedBanners,
    );
    // 資料語言轉換（已設定時）：轉失敗回原樣，不中斷更新（D11）。
    newData = await _convertAccountToDataLanguage(newData);
    if (!ref.mounted) return;
    await storage.save(newData);
    if (!ref.mounted) return;
    await storage.saveCapturedCredential(playerId, cred.toJsonString());
    if (!ref.mounted) return;

    final newByUid = Map<String, BannerStorage>.from(state.byUid)
      ..[playerId] = newData;
    _log.info(
      'update completed: playerId=${sanitizeUid(playerId)} totalNew=$totalNew',
    );
    state = state.copyWith(byUid: newByUid, activeUid: playerId);
    if (!ref.mounted) return;
    await ref.read(settingsProvider.notifier).setLastActiveUid(playerId);
    if (!ref.mounted) return;
    // 首次更新自動播種資料語言（以本次擷取語言；落在 9 選項外則 no-op）。
    await ref
        .read(settingsProvider.notifier)
        .seedDataLanguageIfUnset(cred.languageCode);
    if (!ref.mounted) return;

    // 圖片補抓階段（best-effort，不影響 UpdateCompleted）。
    var itemImagesDownloaded = 0;
    try {
      itemImagesDownloaded = (await _fetchItemImages(client)).imagesDownloaded;
    } catch (e, st) {
      _log.warning('image stage threw (ignored)', e, st);
    }
    if (!ref.mounted) return;
    if (_cancelTriggered) {
      state = state.copyWith(clearProgress: true);
      return;
    }
    await _disableWirelessIfPairingUnused();
    if (!ref.mounted) return;
    state = state.copyWith(
      progress: UpdateCompleted(
        totalNewRecords: totalNew,
        failedBanners: failed,
        updatedAt: updatedAt,
        itemImagesDownloaded: itemImagesDownloaded,
        wirelessDebuggingLeftOn: _wirelessLeftOn,
        fromRecordUpdate: true,
        retentionGapBanners: retentionGaps,
      ),
    );
  }

  /// 本次更新是否剛完成配對、且設定前無線偵錯沒開（用完一律關閉無線偵錯）。
  bool _afterPairing = false;

  /// 本次更新讀完後無線偵錯是否因沒有權限而留著開（完成畫面要提示）。
  bool _wirelessLeftOn = false;

  /// 本次更新是否跑過 Android 等待（[_afterPairing] 已交給它處理）。
  bool _androidWaitRan = false;

  /// 沒拿到憑證的 Android 等待還在背景做的收尾（停監看、release）；下一次等待開始前先等它做完。
  ///
  /// root shell 與無線偵錯是共用的：下一次等待若搶先開始，晚到的 release 會關掉它剛拿到的 `su` 或剛打開的無線偵錯。
  Future<void>? _androidTeardown;

  /// Android 沒有自動讀取方式而等待時，[retryLogAccess] 會完成它以重新判斷。
  Completer<void>? _logAccessRetry;

  /// 防 re-entrancy 旗標，update 進行中為 true。
  bool _isUpdating = false;

  /// 雲端同步合併時結果視窗還開著而延後的補圖；視窗關閉（[clearProgress]）時補跑一次。
  bool _imageFetchPending = false;

  /// 最近一次 [_runUpdate] 結束時完成。
  Completer<void>? _updateDone;

  /// 使用者觸發取消時設為 true，避免將 ClientException 誤判為錯誤。
  bool _cancelTriggered = false;

  /// 目前 MITM 會話的取消函式。
  Future<void> Function()? _activeCancel;

  /// 本次等待攔截期間的 log 命中；不在等待時為 null。
  Completer<GachaCredential>? _logHit;

  /// 本次等待是否由 [submitManualCredential] 完成（記錄憑證來源用）。
  bool _manualHit = false;

  /// 目前的 Client.log 監看 session。
  CaptureSession? _logSession;

  /// 本次等待期間使用者按過取消（含 log 勝出後的攔截收尾、停監看期間）。
  bool _captureCancelRequested = false;

  /// 攔截失效、改為只等 Client.log 時，使用者按取消會完成它以結束等待。
  Completer<void>? _waitCancelled;

  /// Client.log 監看的啟動世代；只有最新世代的定位結果會啟動 session。
  int _logWatchGeneration = 0;

  /// 目前 HTTP 請求的可取消 client，取消後關閉所有連線。
  CancellableHttpClient? _activeCancellable;

  /// 取消 Preparing 階段的 HTTP 請求。
  void cancelPreparing() {
    _cancelTriggered = true;
    _activeCancellable?.cancel();
  }

  /// 取消正在進行的 MITM 捕獲會話與 Client.log 監看（含 log 勝出後的攔截收尾期間）。
  Future<void> cancelCapture() async {
    _captureCancelRequested = true;
    final waitCancelled = _waitCancelled;
    if (waitCancelled != null && !waitCancelled.isCompleted) {
      waitCancelled.complete();
    }
    unawaited(_stopClientLogWatch());
    final cancel = _activeCancel;
    if (cancel != null) {
      await cancel();
    }
  }

  /// 強制重新 MITM 捕獲並更新（忽略快取 URL）。
  Future<void> forceRecaptureAndUpdate() async {
    await _runUpdate(forceRecapture: true);
  }

  /// 強制重抓所有帳號物品的角色圖片。
  ///
  /// 流程：
  ///   1. 互斥檢查：`state.progress != null` 直接 no-op（UI 應已 disable 按鈕）。
  ///   2. emit `Preparing`、建 cancellable client。
  ///   3. `itemImageIndexProvider.notifier.resetAll()` 清 index + 刪 cache 目錄。
  ///   4. 呼叫 [_fetchItemImages] 跑單階段補圖管線。
  ///   5. 結束依取消狀態 emit `UpdateCompleted` 或清 progress。
  ///   6. 清檔失敗時 emit `UpdateFailed(UpdateErrorWipeItemImageCache)`。
  Future<void> forceRefetchAllItemImages() async {
    if (state.progress != null) {
      _refetchLog.info('skip: another progress in-flight');
      return;
    }
    if (_isUpdating) return;
    _isUpdating = true;
    _cancelTriggered = false;

    final totalUids = state.byUid.length;
    _refetchLog.info('start, totalUids=$totalUids');

    final cancellable = ref.read(cancellableHttpClientFactoryProvider)();
    _activeCancellable = cancellable;
    state = state.copyWith(progress: const Preparing());

    try {
      try {
        await ref.read(itemImageIndexProvider.notifier).resetAll();
        if (!ref.mounted) return;
        _refetchLog.info('wiped (index+cache cleared)');
      } catch (e, st) {
        _refetchLog.severe('wipeFailed', e, st);
        if (!ref.mounted) return;
        state = state.copyWith(
          progress: UpdateFailed(
            UpdateErrorWipeItemImageCache(sanitizeFsPath(e.toString())),
          ),
        );
        return;
      }

      var itemImagesDownloaded = 0;
      try {
        itemImagesDownloaded = (await _fetchItemImages(
          cancellable.client,
        )).imagesDownloaded;
      } catch (e, st) {
        _refetchLog.warning('item image stage threw (ignored)', e, st);
      }
      if (!ref.mounted) return;

      if (_cancelTriggered) {
        _refetchLog.warning('cancelled');
        state = state.copyWith(clearProgress: true);
        return;
      }

      _refetchLog.info('done');
      state = state.copyWith(
        progress: UpdateCompleted(
          totalNewRecords: 0,
          failedBanners: const [],
          updatedAt: DateTime.now().toUtc(),
          itemImagesDownloaded: itemImagesDownloaded,
        ),
      );
    } finally {
      _activeCancellable?.client.close();
      _activeCancellable = null;
      _cancelTriggered = false;
      _isUpdating = false;
    }
  }

  /// 非破壞性更新所有物品詳細資料：重抓 detail 偵測新增 skins／頁籤，保留已下載的圖、
  /// 新圖維持 lazy。與破壞性 [forceRefetchAllItemImages] 區隔——**不** `resetAll()`。
  ///
  /// 流程：互斥檢查 → emit `Preparing` → `_fetchItemImages(forceDetailRefetch: true,
  /// pruneStaleLangs: true)` → 依取消狀態 emit `UpdateCompleted`（帶 itemDetailsRefreshed／
  /// staleItemsPruned）或清 progress。
  Future<void> refreshAllItemDetails() async {
    if (state.progress != null) {
      _refreshDetailsLog.info('skip: another progress in-flight');
      return;
    }
    if (_isUpdating) return;
    _isUpdating = true;
    _cancelTriggered = false;

    final totalUids = state.byUid.length;
    _refreshDetailsLog.info('start, totalUids=$totalUids');

    final cancellable = ref.read(cancellableHttpClientFactoryProvider)();
    _activeCancellable = cancellable;
    state = state.copyWith(progress: const Preparing());

    try {
      var result = (
        imagesDownloaded: 0,
        itemsRefreshed: 0,
        staleItemsPruned: 0,
      );
      try {
        result = await _fetchItemImages(
          cancellable.client,
          forceDetailRefetch: true,
          pruneStaleLangs: true,
        );
      } catch (e, st) {
        _refreshDetailsLog.warning('item detail stage threw (ignored)', e, st);
      }
      if (!ref.mounted) return;

      if (_cancelTriggered) {
        _refreshDetailsLog.warning('cancelled');
        state = state.copyWith(clearProgress: true);
        return;
      }

      _refreshDetailsLog.info(
        'done refreshed=${result.itemsRefreshed} '
        'images=${result.imagesDownloaded} pruned=${result.staleItemsPruned}',
      );
      state = state.copyWith(
        progress: UpdateCompleted(
          totalNewRecords: 0,
          failedBanners: const [],
          updatedAt: DateTime.now().toUtc(),
          itemImagesDownloaded: result.imagesDownloaded,
          itemDetailsRefreshed: result.itemsRefreshed,
          staleItemsPruned: result.staleItemsPruned,
        ),
      );
    } finally {
      _activeCancellable?.client.close();
      _activeCancellable = null;
      _cancelTriggered = false;
      _isUpdating = false;
    }
  }

  /// 匯入帳號 bundle，並接續以增量方式補抓物品角色圖片。
  ///
  /// 流程：
  ///   1. 互斥檢查：`state.progress != null` 直接 no-op。
  ///   2. emit `Preparing`、建 cancellable client。
  ///   3. 跑 [_runImport] 寫入 storage 與更新 settings。
  ///   4. 跑 [_fetchItemImages] 單階段（best-effort，例外 warn-log）。
  ///   5. 結束一律 emit `UpdateCompleted(importSummary: ...)`，不論取消與否。
  ///      取消時 import 已寫入 storage 無法回滾，仍透過 dialog 告知使用者
  ///      「資料已匯入、圖片下載被略過」。
  Future<ImportResult> importAccountsAndFetchItemImages(
    String bundleJson,
  ) async {
    const emptyResult = ImportResult(
      successAccounts: 0,
      addedRecords: 0,
      duplicateRecords: 0,
      failedUids: [],
    );
    if (state.progress != null) {
      _importLog.info('skip: another progress in-flight');
      return emptyResult;
    }
    if (_isUpdating) {
      return emptyResult;
    }
    _isUpdating = true;
    _cancelTriggered = false;

    AccountsBundle bundle;
    try {
      final decoded = jsonDecode(bundleJson) as Map<String, dynamic>;
      bundle = AccountsBundle.fromJson(decoded);
    } catch (e, st) {
      _importLog.warning('bundle parse failed', e, st);
      _isUpdating = false;
      return emptyResult;
    }

    _importLog.info('start, accounts=${bundle.accounts.length}');

    final cancellable = ref.read(cancellableHttpClientFactoryProvider)();
    _activeCancellable = cancellable;
    state = state.copyWith(progress: const Preparing());

    try {
      final result = await _runImport(bundle);
      if (!ref.mounted) return result;
      _importLog.info(
        'import done: success=${result.successAccounts} '
        'failed=[${result.failedUids.map(sanitizeUid).join(",")}] '
        'added=${result.addedRecords} duplicate=${result.duplicateRecords}',
      );

      if (result.successAccounts == 0) {
        // 無帳號匯入成功（拒絕路徑），不觸發補圖。
        state = state.copyWith(
          progress: UpdateCompleted(
            totalNewRecords: 0,
            failedBanners: const [],
            updatedAt: DateTime.now().toUtc(),
            itemImagesDownloaded: 0,
            importSummary: result,
          ),
        );
        return result;
      }

      var itemImagesDownloaded = 0;
      try {
        itemImagesDownloaded = (await _fetchItemImages(
          cancellable.client,
        )).imagesDownloaded;
      } catch (e, st) {
        _importLog.warning('item image stage threw (ignored)', e, st);
      }
      if (!ref.mounted) return result;

      if (_cancelTriggered) {
        _importLog.info(
          'cancelled during item image fetch, still emitting completed',
        );
      }
      state = state.copyWith(
        progress: UpdateCompleted(
          totalNewRecords: 0,
          failedBanners: const [],
          updatedAt: DateTime.now().toUtc(),
          itemImagesDownloaded: itemImagesDownloaded,
          importSummary: result,
        ),
      );
      _importLog.info('done, images=$itemImagesDownloaded');
      return result;
    } finally {
      _activeCancellable?.client.close();
      _activeCancellable = null;
      _cancelTriggered = false;
      _isUpdating = false;
    }
  }

  /// 雲端同步專用的靜默匯入：純資料合併（寫入 storage＋整併偏好），
  /// 不啟動 progress UI、不抓物品圖片。
  ///
  /// bootstrap 未完成、已有更新或匯入進行中時拋 [CloudSyncBusyException]，由雲端同步層重排。
  /// 進度停在 [UpdateCompleted]／[UpdateFailed] 只是結果視窗還沒關，不算忙碌：
  /// 否則視窗開著期間同步會每輪重下載雲端檔再被擋下。
  Future<ImportResult> importBundleForCloudSync(AccountsBundle bundle) async {
    final progress = state.progress;
    final inFlight =
        progress != null &&
        progress is! UpdateCompleted &&
        progress is! UpdateFailed;
    if (state.isBootstrapping || inFlight || _isUpdating) {
      _importLog.info('cloud sync import rejected: busy');
      throw const CloudSyncBusyException();
    }
    _isUpdating = true;
    try {
      _importLog.info(
        'cloud sync import start, accounts=${bundle.accounts.length}',
      );
      return await _runImport(bundle);
    } finally {
      _isUpdating = false;
      if (_imageFetchPending && state.progress == null) {
        unawaited(fetchItemImagesForCloudSync());
      }
    }
  }

  /// 刪除目前作用中帳號的所有資料。
  Future<void> clearActive() async {
    final uid = state.activeUid;
    if (uid == null) return;
    await removeUid(uid);
  }

  /// 刪除所有帳號資料並重置設定。
  Future<void> clearAll() async {
    final storage = ref.read(gachaStorageProvider);
    await storage.clearAll();
    if (!ref.mounted) return;
    await ref.read(settingsProvider.notifier).clearAllUidPreferences();
    if (!ref.mounted) return;
    state = const GachaState(isBootstrapping: false);
    _log.info('cleared all gacha data');
  }

  /// 批次匯入 [AccountsBundle]，合併現有帳號資料與偏好設定。
  ///
  /// 純資料層操作，**不**啟動 progress 或物品圖片抓取。
  /// 對外入口請用 [importAccountsAndFetchItemImages]。
  Future<ImportResult> _runImport(AccountsBundle bundle) async {
    final storage = ref.read(gachaStorageProvider);
    final settingsNotifier = ref.read(settingsProvider.notifier);

    final newByUid = Map<String, BannerStorage>.from(state.byUid);
    final failed = <String>[];
    var addedRecords = 0;
    var duplicateRecords = 0;
    var successCount = 0;

    for (final account in bundle.accounts) {
      final incoming = account.data;
      try {
        final localBefore = newByUid[incoming.playerId];
        var toSave = localBefore == null
            ? incoming
            : localBefore.mergeWith(incoming);
        toSave = await _convertAccountToDataLanguage(toSave);
        // 合併後與本機完全相同（例如雲端同步重抓到同一份）就沿用原物件、不重寫檔案：
        // 寫檔的 JSON 編碼在主 isolate 實機量到數十毫秒。
        if (localBefore != null && toSave.sameContentAs(localBefore)) {
          toSave = localBefore;
        } else {
          await storage.save(toSave);
        }
        final added =
            toSave.allRecords.length - (localBefore?.allRecords.length ?? 0);
        addedRecords += added;
        duplicateRecords += incoming.allRecords.length - added;
        newByUid[incoming.playerId] = toSave;
        successCount++;
        if (!ref.mounted) {
          return ImportResult(
            successAccounts: successCount,
            addedRecords: addedRecords,
            duplicateRecords: duplicateRecords,
            failedUids: failed,
          );
        }
      } catch (_) {
        failed.add(incoming.playerId);
      }
    }

    final currentSettings = ref.read(settingsProvider);
    final mergedAliases = Map<String, String>.from(currentSettings.uidAliases);
    final mergedAliasTimes = Map<String, DateTime>.from(
      currentSettings.uidAliasUpdatedAt,
    );
    var aliasesTaken = 0;
    var aliasesCleared = 0;
    for (final account in bundle.accounts) {
      final uid = account.data.playerId;
      if (failed.contains(uid)) continue;
      final incomingAlias = account.alias?.trim();
      if (!incomingAliasWins(
        localAlias: mergedAliases[uid],
        localUpdatedAt: mergedAliasTimes[uid],
        incomingAlias: incomingAlias,
        incomingUpdatedAt: account.aliasUpdatedAt,
      )) {
        continue;
      }
      if (incomingAlias != null && incomingAlias.isNotEmpty) {
        if (mergedAliases[uid] != incomingAlias) aliasesTaken++;
        mergedAliases[uid] = incomingAlias;
      } else if (mergedAliases.remove(uid) != null) {
        aliasesCleared++;
      }
      if (account.aliasUpdatedAt case final t?) mergedAliasTimes[uid] = t;
    }
    if (aliasesTaken > 0 || aliasesCleared > 0) {
      _log.info('import aliases: taken=$aliasesTaken cleared=$aliasesCleared');
    }

    final localOrder = currentSettings.uidOrder;
    final localSet = localOrder.toSet();
    final appended = bundle.accounts
        .where((a) => !failed.contains(a.data.playerId))
        .map((a) => a.data.playerId)
        .where((uid) => !localSet.contains(uid))
        .toList(growable: false);
    final newOrder = [...localOrder, ...appended];

    final localActive = state.activeUid;
    final desiredActive = bundle.lastActiveUid;
    final newActive = (localActive != null && newByUid.containsKey(localActive))
        ? localActive
        : (desiredActive != null && newByUid.containsKey(desiredActive))
        ? desiredActive
        : (newByUid.isEmpty
              ? null
              : (newOrder.isEmpty ? newByUid.keys.first : newOrder.first));

    await settingsNotifier.applyImportedPreferences(
      aliases: mergedAliases,
      aliasUpdatedAt: mergedAliasTimes,
      uidOrder: newOrder,
      lastActiveUid: newActive,
    );
    if (!ref.mounted) {
      return ImportResult(
        successAccounts: successCount,
        addedRecords: addedRecords,
        duplicateRecords: duplicateRecords,
        failedUids: failed,
      );
    }

    // 首次匯入自動播種資料語言：取 bundle 中 last_updated 最新帳號的語言。
    final seedLang = _latestLanguageOf(bundle.accounts.map((a) => a.data));
    if (seedLang != null) {
      await settingsNotifier.seedDataLanguageIfUnset(seedLang);
      if (!ref.mounted) {
        return ImportResult(
          successAccounts: successCount,
          addedRecords: addedRecords,
          duplicateRecords: duplicateRecords,
          failedUids: failed,
        );
      }
    }

    // 沒有任何帳號換物件就保留原 Map：頁面與「本機資料變動」監聽都不必重跑。
    final byUidChanged =
        newByUid.length != state.byUid.length ||
        newByUid.entries.any((e) => !identical(state.byUid[e.key], e.value));
    state = state.copyWith(
      byUid: byUidChanged ? newByUid : null,
      activeUid: newActive,
      clearActiveUid: newActive == null,
    );

    _log.info(
      'import: success=$successCount '
      'failed=[${failed.map(sanitizeUid).join(",")}] '
      'added=$addedRecords duplicate=$duplicateRecords',
    );
    return ImportResult(
      successAccounts: successCount,
      addedRecords: addedRecords,
      duplicateRecords: duplicateRecords,
      failedUids: failed,
    );
  }

  /// 測試用：暴露 [_runImport] 給單元測試（驗證純 import 邏輯，
  /// 不必 mock 物品圖片 fetcher）。生產勿用。
  @visibleForTesting
  Future<ImportResult> debugImportOnly(AccountsBundle bundle) =>
      _runImport(bundle);

  /// 依 uidOrder 與最後更新時間挑選 fallback 作用中 UID。
  String? _pickFallbackActive(Map<String, BannerStorage> byUid) {
    if (byUid.isEmpty) return null;
    final order = ref.read(settingsProvider).uidOrder;
    return mergeUidOrder(
      knownUids: byUid.keys,
      customOrder: order,
      lastUpdatedOf: (u) => byUid[u]!.lastUpdated,
    ).first;
  }

  /// 刪除指定 UID 的帳號資料並更新設定。
  Future<void> removeUid(String uid) async {
    final storage = ref.read(gachaStorageProvider);
    final settingsNotifier = ref.read(settingsProvider.notifier);

    await storage.delete(uid);
    if (!ref.mounted) return;
    await settingsNotifier.removeUidFromSettings(uid);
    if (!ref.mounted) return;

    final newByUid = Map<String, BannerStorage>.from(state.byUid)..remove(uid);
    if (state.activeUid == uid) {
      final next = _pickFallbackActive(newByUid);
      state = next == null
          ? state.copyWith(byUid: newByUid, clearActiveUid: true)
          : state.copyWith(byUid: newByUid, activeUid: next);
      if (!ref.mounted) return;
      await settingsNotifier.setLastActiveUid(next);
    } else {
      state = state.copyWith(byUid: newByUid);
    }
    _log.info('cleared uid=${sanitizeUid(uid)}');
  }

  /// 回傳 [stores] 中 `lastUpdated` 最新者的帳號級語言；空集合回 null。
  String? _latestLanguageOf(Iterable<BannerStorage> stores) {
    BannerStorage? latest;
    for (final s in stores) {
      if (latest == null || s.lastUpdated.isAfter(latest.lastUpdated)) {
        latest = s;
      }
    }
    return latest?.languageCode;
  }

  /// 將所有已知帳號的資料統一成目前設定的資料語言，存檔並刷新 state 與圖片。
  ///
  /// 未設定資料語言時直接回零結果（呼叫端按鈕應已禁用）。逐帳號轉換，單一帳號
  /// 轉換失敗（吞例外）回原樣、不中斷其他帳號；最後 best-effort 補抓目標語言的
  /// icon／詳情（含 backfill 到的真實 id）。
  Future<LangConvertResult> unifyDataLanguage() async {
    final target = ref.read(dataLanguageProvider);
    if (target == null) return const LangConvertResult();

    // 立刻設 Preparing：讓 app_shell 的進度 dialog 即時彈出，覆蓋「轉換 + 補圖
    // catalog 抓取」這段在第一個 FetchingItemImages emit 之前的空窗（否則點按鈕後
    // 要等數秒 dialog 才出現）。結尾統一 clearProgress 收尾。
    state = state.copyWith(progress: const Preparing());

    final storage = ref.read(gachaStorageProvider);
    final converter = ref.read(gachaLanguageConverterProvider);
    var agg = const LangConvertResult();
    final newByUid = Map<String, BannerStorage>.from(state.byUid);
    for (final entry in state.byUid.entries) {
      agg = agg + const LangConvertResult(accounts: 1);
      try {
        final out = await converter.convert(entry.value, target);
        // 沒有任何紀錄需要轉換時不重寫檔案：寫檔的 JSON 編碼在主 isolate 實機量到數十毫秒。
        if (!out.data.sameContentAs(entry.value)) {
          await storage.save(out.data);
          newByUid[entry.key] = out.data;
        }
        agg = agg + out.result;
      } catch (e, st) {
        agg = agg + const LangConvertResult(failedAccounts: 1);
        Logger('wish.langconvert').warning(
          'unify skip playerId=${sanitizeUid(entry.key)} target=$target',
          e,
          st,
        );
      }
      if (!ref.mounted) return agg;
    }
    if (newByUid.entries.any((e) => !identical(state.byUid[e.key], e.value))) {
      state = state.copyWith(byUid: newByUid);
    }
    if (!ref.mounted) return agg;

    // best-effort 補抓目標語言 icon／詳情（backfill 的真實 id 也順帶補圖）。
    _cancelTriggered = false;
    final cancellable = ref.read(cancellableHttpClientFactoryProvider)();
    try {
      await _fetchItemImages(cancellable.client);
    } catch (e, st) {
      Logger('wish.langconvert').warning('unify image fetch failed', e, st);
    } finally {
      cancellable.client.close();
    }
    // 清掉 _fetchItemImages 期間 emit 的進度：unify 不是 update，沒有 UpdateCompleted
    // 終止狀態，若不清空 app_shell 監聽的 progress 會卡在非終止的 FetchingItemImages
    // （該 dialog 無關閉鈕、barrierDismissible:false），unify 結果改由設定頁的結果
    // dialog 回報。
    if (ref.mounted) state = state.copyWith(clearProgress: true);

    _log.info(
      'unifyDataLanguage target=$target total=${agg.total} '
      'converted=${agg.converted} backfilledId=${agg.backfilledId} '
      'unresolved=${agg.unresolved} '
      'accounts=${agg.accounts} failedAccounts=${agg.failedAccounts}',
    );
    return agg;
  }

  /// 若已設定資料語言，將 [data] 轉成該語言後回傳；未設定或轉換失敗則回原樣。
  ///
  /// 轉換失敗（如 catalog 補抓網路錯）不可中斷更新／匯入：吞例外、記 warning、
  /// 回傳未轉資料（D11）。
  Future<BannerStorage> _convertAccountToDataLanguage(
    BannerStorage data,
  ) async {
    final target = ref.read(dataLanguageProvider);
    if (target == null) return data;
    try {
      final converter = ref.read(gachaLanguageConverterProvider);
      final out = await converter.convert(data, target);
      return out.data;
    } catch (e, st) {
      Logger('wish.langconvert').warning(
        'convert failed for playerId=${sanitizeUid(data.playerId)} '
        'target=$target, keeping original data',
        e,
        st,
      );
      return data;
    }
  }

  /// 補齊所有帳號喚取記錄聯集物品的 icon 與 dialog 詳情（catalog + prefetch）。
  ///
  /// 流程：
  ///   1. 逐筆收集 `id → 出現過的擷取語言集合`（per-record lang）。
  ///   2. 工作閘：icon 未就緒、kind 未分類（含既有快取 icon 的升級回填）、某 lang
  ///      詳情未抓、或角色 hasLuckdraw 尚未評估（legacy backfill）→ 需處理。
  ///      全無 → early return（不打 catalog）。
  ///   3. 對每個出現過的語言抓三清單（角色／武器／道具），union 成歸屬表（kind + icon）；
  ///      icon 語言無關，union 容忍個別語系缺漏。kind 由 catalog 歸屬決定，不依
  ///      `resourceType` 語言對應表。
  ///   4. 分類 + icon 正負取：catalog 命中 → [mergeIcon] 正取（含 kind）加入
  ///      toDownload；既有 icon 但 kind==null → 只補 kind 不重下載；三清單皆無 →
  ///      負取（kind 維持 null）。
  ///   5. **取得物品資料階段**：並行逐 `(id, lang)` 預抓詳情（icon 正取、非道具、
  ///      該 lang 未抓或 luckdraw 尚未評估）寫 [mergeItemDetail]；對所有
  ///      `id × lang` 計數 emit `phase: checking`（含負取／道具）。
  ///   6. 角色 icon 升級為詳情提供的 256px HD 版。
  ///   7. **下載階段**：只下載 toDownload 的 icon（立繪走 dialog lazy）；emit
  ///      `phase: downloading`。toDownload 為空則直接 return。
  ///
  /// 每筆獨立 try/catch，單筆失敗不終止整段。取消（`_cancelTriggered` 或
  /// `!ref.mounted`）早退。回傳包含三個欄位的 record：`imagesDownloaded`（本次新下載
  /// 成功的 icon 張數）、`itemsRefreshed`（強制重抓詳情的相異物品數）、
  /// `staleItemsPruned`（清理殘留語言的物品數）。
  ///
  /// [forceDetailRefetch]：true 時即使詳情已存在也強制重抓，偵測新 skins 等變動。
  /// [pruneStaleLangs]：true 時在抓取前先清除不再被任何記錄使用的殘留語言詳情。
  Future<({int imagesDownloaded, int itemsRefreshed, int staleItemsPruned})>
  _fetchItemImages(
    http.Client client, {
    bool forceDetailRefetch = false,
    bool pruneStaleLangs = false,
  }) async {
    var downloaded = 0;
    var staleItemsPruned = 0;
    final refreshedIds = <int>{};
    ({int imagesDownloaded, int itemsRefreshed, int staleItemsPruned})
    result() => (
      imagesDownloaded: downloaded,
      itemsRefreshed: refreshedIds.length,
      staleItemsPruned: staleItemsPruned,
    );
    final fetcher = ref.read(itemImageFetcherProvider);
    final indexNotifier = ref.read(itemImageIndexProvider.notifier);
    final cacheDir = ref.read(itemImageCacheDirProvider);
    await indexNotifier.waitForLoad();

    // (1) 逐筆收集 id → 出現過的擷取語言集合（per-record lang）。
    final langsById = <int, Set<String>>{};
    for (final data in state.byUid.values) {
      for (final list in data.banners.values) {
        for (final r in list) {
          final lang = r.languageCode;
          if (lang.isEmpty) continue;
          langsById.putIfAbsent(r.resourceId, () => {}).add(lang);
        }
      }
    }
    if (langsById.isEmpty) return result();

    // 殘留語言清理：移除 index 中已不再被任何記錄使用的語言詳情（資料語言轉換後遺留）。
    // 必須在讀 idx0 快照前做，使後續階段看到清理後的 index。recordLangs 空時不清（防呆）。
    if (pruneStaleLangs) {
      final recordLangs = {for (final s in langsById.values) ...s};
      if (recordLangs.isNotEmpty) {
        staleItemsPruned = await indexNotifier.pruneLanguages(recordLangs);
      }
    }

    // (2) gate：icon 未就緒、kind 未分類（含既有快取 icon 的升級回填）、某 lang
    //     詳情未抓、或角色 hasLuckdraw 尚未評估（legacy backfill）→ 需處理。
    //     全無 → early return（不打 catalog）。
    final idx0 = ref.read(itemImageIndexProvider);
    bool needsWork(int id) {
      // 強制重抓：所有物品都重新處理（catalog 重跑→負取/新物品重試解析；正取→重抓
      // detail 偵測新 skins）。permanentNoImage 在本專案從不為 true，故不另設例外。
      if (forceDetailRefetch) return true;
      final existing = idx0.lookupImage(id);
      if (needsItemImageFetch(
        existing: existing,
        cacheDir: cacheDir,
        resourceId: id,
      )) {
        return true;
      }
      if (existing?.kind == null) return true;
      // 既有使用者升級 backfill：角色 kind 已知但 luckdraw 尚未評估（hasLuckdraw==null）
      // 時，即使詳情已抓也要重新處理一次以評估 hasLuckdraw（評估後為定值，之後不再重抓）。
      if (existing!.kind == kItemKindCharacter &&
          existing.hasLuckdraw == null) {
        return true;
      }
      if (existing.kind != kItemKindItem) {
        for (final lang in langsById[id]!) {
          if (!existing.detailByLang.containsKey(lang)) return true;
        }
      }
      return false;
    }

    final workIds = langsById.keys.where(needsWork).toSet();
    if (workIds.isEmpty) return result();

    bool isAborted() => !ref.mounted || _cancelTriggered;

    // (3) 抓 catalog：對每個出現過的語言抓三清單，union 成歸屬表（kind + icon）。
    //     icon／歸屬語言無關，union 容忍個別語系缺漏；首個命中語言為準。
    const allKinds = {kItemKindCharacter, kItemKindWeapon, kItemKindItem};
    final iconById = <int, String>{};
    final kindById = <int, String>{};
    final allLangs = {for (final id in workIds) ...langsById[id]!};
    for (final lang in allLangs) {
      if (isAborted()) return result();
      final catalog = await fetcher.fetchCatalog(
        lang: lang,
        kinds: allKinds,
        client: client,
      );
      for (final kind in allKinds) {
        final m = catalog.iconByKindId[kind];
        if (m == null) continue;
        m.forEach((id, url) {
          if (url.isEmpty) return;
          iconById.putIfAbsent(id, () => url);
          kindById.putIfAbsent(id, () => kind);
        });
      }
    }

    // (4) 分類 + icon 正負取。
    final toDownload = <(int id, String iconUrl)>[];
    final positiveIds = <int>{};
    final hdIconById = <int, String>{};
    for (final id in workIds) {
      if (isAborted()) return result();
      final existing = ref.read(itemImageIndexProvider).lookupImage(id);
      final iconNeeded = needsItemImageFetch(
        existing: existing,
        cacheDir: cacheDir,
        resourceId: id,
      );
      final catKind = kindById[id];
      final catIcon = iconById[id];
      if (catKind != null && catIcon != null) {
        positiveIds.add(id);
        if (iconNeeded) {
          await indexNotifier.mergeIcon(
            resourceId: id,
            iconUrl: catIcon,
            kind: catKind,
            noImage: false,
            permanentNoImage: false,
          );
          toDownload.add((id, catIcon));
        } else if (existing?.kind == null) {
          // 升級回填：icon 已快取但 kind 未分類 → 只補 kind、不重下載。
          await indexNotifier.mergeIcon(
            resourceId: id,
            iconUrl: existing!.iconUrl,
            kind: catKind,
            noImage: existing.noImage,
            permanentNoImage: existing.permanentNoImage,
          );
        }
      } else if (iconNeeded) {
        // 三清單皆無 → 負取（保留既有 kind=null；itemTypeKeyOf 退原始字串）。
        await indexNotifier.mergeIcon(
          resourceId: id,
          iconUrl: null,
          kind: null,
          noImage: true,
          permanentNoImage: false,
        );
      }
    }

    // (5) 取得物品資料階段：對「每個 (id, lang)」計 checking 進度（保留既有語意：
    //     total = 待查 id×lang 數，含負取／道具）。正取角色／武器且該 lang 詳情未抓
    //     （或 luckdraw 尚未評估）時抓詳情；其餘只計進度不抓。
    final checkWorklist = <(int id, String lang)>[
      for (final id in workIds)
        for (final lang in langsById[id]!) (id, lang),
    ];
    var checkedDone = 0;
    await runConcurrent<(int, String)>(
      items: checkWorklist,
      concurrency: fetcher.downloadConcurrency,
      shouldAbort: isAborted,
      worker: (item) async {
        final (id, lang) = item;
        final kind = kindById[id];
        try {
          if (kind != null &&
              kind != kItemKindItem &&
              positiveIds.contains(id)) {
            final existing = ref.read(itemImageIndexProvider).lookupImage(id);
            final detailAlready =
                existing?.detailByLang.containsKey(lang) ?? false;
            final luckdrawUnevaluated =
                kind == kItemKindCharacter && existing?.hasLuckdraw == null;
            if (forceDetailRefetch || !detailAlready || luckdrawUnevaluated) {
              final detail = await fetcher.fetchItemDetail(
                resourceId: id,
                kind: kind,
                lang: lang,
                client: client,
              );
              if (detail != null) {
                await indexNotifier.mergeItemDetail(
                  resourceId: id,
                  lang: lang,
                  detail: ItemDetailL10n(
                    intro: detail.intro,
                    elementName: detail.elementName,
                    weaponTypeName: detail.weaponTypeName,
                    skins: [
                      for (final s in detail.skins)
                        ItemSkin(
                          formationCard: s.formationCard,
                          name: s.name,
                          subDecName: s.subDecName,
                          bgDescription: s.bgDescription,
                        ),
                    ],
                  ),
                  hasLuckdraw: detail.hasLuckdraw,
                );
                refreshedIds.add(id);
                if (kind == kItemKindCharacter && detail.iconHd.isNotEmpty) {
                  hdIconById[id] = detail.iconHd;
                }
              }
            }
          }
        } catch (e, st) {
          _log.warning('item detail fetch failed id=$id lang=$lang', e, st);
        }
        if (!ref.mounted) return;
        checkedDone++;
        state = state.copyWith(
          progress: FetchingItemImages(
            phase: ItemImagePhase.checking,
            doneCount: checkedDone,
            totalCount: checkWorklist.length,
          ),
        );
      },
    );

    // (6) 角色 icon 升級為詳情提供的 256px HD 版。序列、在並行 5 之後 → 無 race。
    for (var i = 0; i < toDownload.length; i++) {
      final hd = hdIconById[toDownload[i].$1];
      if (hd == null) continue;
      await indexNotifier.mergeIcon(
        resourceId: toDownload[i].$1,
        iconUrl: hd,
        kind: kItemKindCharacter,
        noImage: false,
        permanentNoImage: false,
      );
      toDownload[i] = (toDownload[i].$1, hd);
    }

    // (7) 下載階段：只下載 icon（立繪走 dialog lazy）。
    if (toDownload.isEmpty || isAborted()) return result();
    var downloadedDone = 0;
    await runConcurrent<(int, String)>(
      items: toDownload,
      concurrency: fetcher.downloadConcurrency,
      shouldAbort: isAborted,
      worker: (item) async {
        final (id, iconUrl) = item;
        try {
          final iconBytes = await fetcher.downloadImage(iconUrl, client);
          if (iconBytes != null) {
            final file = itemIconCacheFile(
              baseDir: cacheDir,
              resourceId: id,
              url: iconUrl,
            );
            await writeImageFileAtomic(file, iconBytes);
            indexNotifier.bumpCacheRevision();
            downloaded++;
          }
        } catch (e, st) {
          _log.warning('item icon download failed id=$id', e, st);
        }
        if (!ref.mounted) return;
        downloadedDone++;
        state = state.copyWith(
          progress: FetchingItemImages(
            phase: ItemImagePhase.downloading,
            doneCount: downloadedDone,
            totalCount: toDownload.length,
          ),
        );
      },
    );
    return result();
  }

  /// 雲端同步合併出新紀錄後的補圖：補抓缺漏的物品圖示與詳情，走與
  /// 「更新物品資料」相同的 progress 呈現，結束顯示物品資料／補圖張數
  /// 摘要（不帶 importSummary，避免顯示成手動匯入的結果文案）。
  ///
  /// 刻意**不**先 emit `Preparing`：合併進來的物品若本機圖示／詳情皆已
  /// 齊全，整段沒有工作可做，不該彈任何視窗——有工作時 `_fetchItemImages`
  /// 會自行 emit 進度（對話框屆時才彈出）；結束時三個計數全零就靜默清掉
  /// progress，不顯示「更新完成」。
  ///
  /// best-effort：補圖失敗僅記 log，仍照常收尾；更新／匯入進行中或
  /// bootstrap 未完成時直接略過，缺圖留待下次「更新」自然補齊。
  Future<void> fetchItemImagesForCloudSync() async {
    final progress = state.progress;
    if (progress != null) {
      // 只是結果視窗還開著（合併可在此時進行）：等視窗關閉（[clearProgress]）再補。
      if ((progress is UpdateCompleted || progress is UpdateFailed) &&
          !_isUpdating &&
          !state.isBootstrapping) {
        _imageFetchPending = true;
        _cloudSyncLog.info('image fetch deferred: result dialog still open');
        return;
      }
    }
    if (state.isBootstrapping || progress != null || _isUpdating) {
      _cloudSyncLog.info(
        'image fetch skipped: progress=${progress?.runtimeType} '
        'updating=$_isUpdating bootstrapping=${state.isBootstrapping}',
      );
      return;
    }
    _imageFetchPending = false;
    _isUpdating = true;
    _cancelTriggered = false;
    final cancellable = ref.read(cancellableHttpClientFactoryProvider)();
    _activeCancellable = cancellable;
    var result = (imagesDownloaded: 0, itemsRefreshed: 0, staleItemsPruned: 0);
    try {
      try {
        result = await _fetchItemImages(cancellable.client);
      } catch (e, st) {
        _cloudSyncLog.warning('image fetch failed (ignored)', e, st);
      }
      if (!ref.mounted) return;
      final didWork =
          result.imagesDownloaded > 0 ||
          result.itemsRefreshed > 0 ||
          result.staleItemsPruned > 0;
      if (didWork) {
        state = state.copyWith(
          progress: UpdateCompleted(
            totalNewRecords: 0,
            failedBanners: const [],
            updatedAt: DateTime.now().toUtc(),
            itemImagesDownloaded: result.imagesDownloaded,
            itemDetailsRefreshed: result.itemsRefreshed,
            staleItemsPruned: result.staleItemsPruned,
          ),
        );
      } else {
        // 沒有實際成果：清掉過程中可能已 emit 的進度，讓對話框自動關閉。
        state = state.copyWith(clearProgress: true);
      }
      _cloudSyncLog.info(
        'image fetch done, items=${result.itemsRefreshed} '
        'images=${result.imagesDownloaded} dialog=${didWork ? 'shown' : 'suppressed'}',
      );
    } finally {
      _activeCancellable?.client.close();
      _activeCancellable = null;
      _cancelTriggered = false;
      _isUpdating = false;
    }
  }

  /// 測試用：略過 banner fetch 直接跑 item image 階段（用既有 state.byUid）。
  @visibleForTesting
  Future<void> debugRunItemImagesOnly({
    bool forceDetailRefetch = false,
    bool pruneStaleLangs = false,
  }) async {
    _cancelTriggered = false;
    final cancellable = ref.read(cancellableHttpClientFactoryProvider)();
    try {
      await _fetchItemImages(
        cancellable.client,
        forceDetailRefetch: forceDetailRefetch,
        pruneStaleLangs: pruneStaleLangs,
      );
    } finally {
      cancellable.client.close();
    }
  }

  /// 測試用：直接塞一筆帳號到 state.byUid（不走 bootstrap/storage）。生產勿用。
  @visibleForTesting
  void debugSeedAccount(BannerStorage data) {
    final next = Map<String, BannerStorage>.from(state.byUid)
      ..[data.playerId] = data;
    state = state.copyWith(byUid: next, activeUid: data.playerId);
  }

  /// 將各種 exception 轉換成對應的 [UpdateError] 子類，供 UI 顯示。
  UpdateError _friendlyError(Object e) => switch (e) {
    _NoRecordsException() => const UpdateErrorNoRecords(),
    GachaApiException(:final code, :final message) => UpdateErrorGachaFailed(
      code,
      message,
    ),
    http.ClientException() => const UpdateErrorNetwork(),
    _ => const UpdateErrorUnexpected(),
  };

  /// 強制覆寫 progress 狀態，僅供測試使用。
  @visibleForTesting
  void debugSetProgress(UpdateProgress p) {
    state = state.copyWith(progress: p);
  }
}
