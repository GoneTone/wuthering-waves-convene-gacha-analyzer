# 三星「自動封鎖程式」無線偵錯提示 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 三星裝置在無線偵錯開不起來的四個畫面，看到「到設定關閉自動封鎖程式」的提示；非三星裝置畫面不變。

**Architecture:** Kotlin `LogAccessChannel` 回傳 `Build.MANUFACTURER`，Dart 端由 `wirelessBlockerVendorProvider` 讀一次並對照成 `WirelessBlockerVendor?`。設定頁與更新等待畫面 watch 這個 provider，是三星時在既有內容中多插一行警示色文字。

**Tech Stack:** Flutter（`fvm`）、Riverpod 3、Kotlin MethodChannel、ARB（31 語）。

**Spec:** `docs/superpowers/specs/2026-12-05-samsung-auto-blocker-hint-design.md`

## Global Constraints

- 只有 `Build.MANUFACTURER` 不分大小寫、去掉前後空白後等於 `samsung` 時才顯示；其他廠牌、空字串、平台錯誤都不顯示。
- 設定頁提示（zh）：`三星裝置：如果「無線偵錯」的開關是灰色、按了沒反應，請到「設定」→「安全性與隱私權」→「自動封鎖程式」把它關閉。`
- 更新畫面提示（zh）：`三星裝置如果無法開啟無線偵錯，請到「設定」→「安全性與隱私權」→「自動封鎖程式」把它關閉。`
- `setupStepPairBody` 第 2 點的開關名稱改成「無線偵錯」（zh：`2. 打開「無線偵錯」，點「使用配對碼配對裝置」`），31 語同步。
- 新字串與改動字串 31 語全翻，「自動封鎖程式」與選單路徑用各語言三星官方名稱；省略號用 ASCII `...`；CJK 用全形標點。
- log 訊息用英文，Logger 沿用 `capture.android`。
- 所有宣告要有一行 `///` dartdoc（中文全形）；不寫重述性的 `//` 註解。
- 不動既有的小米、OPPO／realme、vivo 提示。
- 每次 commit 前：`fvm dart format lib/ test/`、`fvm flutter analyze`（`No issues found!`）、`fvm flutter test`（`All tests passed!`），結束碼要另外確認，不要接在管線後面。不要 push。

## Review Focus

1. 玩家按下「前往無線偵錯」後切回 App，設定頁已經在 `waitingCode` 狀態，這時提示也要在 → Task 3 測試。
2. `Build.MANUFACTURER` 是 `Samsung`、`SAMSUNG`、或前後有空白 → 仍判斷為三星 → Task 1 測試。
3. 非 Android（Windows 沒有 plugin）或 channel 出錯 → 回傳空字串、不顯示、不丟例外 → Task 1 測試。
4. 三星遇到其他原因（`noWifi`、`notPaired`）→ 不顯示 → Task 4 測試。
5. 三星手機橫向（873×393）遇到 `networkNotAllowed` 這種最長的說明，加上提示後「手動輸入喚取記錄網址」仍不用捲動就看得到 → Task 4 測試。**這個測試如果失敗，停下來回報使用者決定版面，不要自行縮字或改結構。**

---

### Task 1: 讀取廠牌並對照成已知會擋無線偵錯的廠牌

**Files:**
- Modify: `android/app/src/main/kotlin/tw/reh/wuwa/gacha/LogAccessChannel.kt`（`"sdkInt"` 分支旁）
- Modify: `lib/services/android/log_access_platform.dart`（`sdkInt()` 旁）
- Create: `lib/services/android/wireless_blocker_vendor.dart`
- Test: `test/services/android/log_access_platform_test.dart`
- Create test: `test/services/android/wireless_blocker_vendor_test.dart`

**Interfaces:**
- Produces:
  - `Future<String> LogAccessPlatform.manufacturer()`：channel 方法名 `"manufacturer"`，fallback `''`。
  - `enum WirelessBlockerVendor { samsung }`（dartdoc：已知會擋住無線偵錯的廠牌安全功能）。
  - `WirelessBlockerVendor? wirelessBlockerVendorOf(String manufacturer)`
  - `final wirelessBlockerVendorProvider = FutureProvider<WirelessBlockerVendor?>(...)`：讀 `ref.read(logAccessPlatformProvider).manufacturer()`、對照；結果不是 `null` 時 `Logger('capture.android').info('wireless blocker vendor=${vendor.name} manufacturer=$raw')`。

- [ ] **Step 1: 寫失敗的測試**

`wireless_blocker_vendor_test.dart`：
- `'samsung in any case or padding maps to samsung'`：`for (final m in ['samsung', 'Samsung', 'SAMSUNG', ' samsung '])` → `expect(wirelessBlockerVendorOf(m), WirelessBlockerVendor.samsung)`。
- `'other or empty manufacturers map to null'`：`for (final m in ['Google', 'Xiaomi', 'OPPO', ''])` → `isNull`。
- `'provider reads the manufacturer from the platform'`：`ProviderContainer(overrides: [logAccessPlatformProvider.overrideWithValue(_Platform('samsung'))])`，`await container.read(wirelessBlockerVendorProvider.future)` → `WirelessBlockerVendor.samsung`（`_Platform extends LogAccessPlatform` 覆寫 `manufacturer()`）。

`log_access_platform_test.dart` 加：
- `'manufacturer maps the platform value'`：`respond((_) => 'samsung')` → `expect(await LogAccessPlatform().manufacturer(), 'samsung')`，`calls.single.method == 'manufacturer'`。
- 在既有「無 plugin／錯誤回保守值」的測試（約第 86–88 行附近）加 `expect(await p.manufacturer(), '')`。

- [ ] **Step 2: 執行，確認失敗**

Run: `fvm flutter test test/services/android/wireless_blocker_vendor_test.dart test/services/android/log_access_platform_test.dart`
Expected: 編譯失敗（`manufacturer`／`wirelessBlockerVendorOf` 未定義）。

- [ ] **Step 3: 實作**

- Kotlin：`"manufacturer" -> result.success(Build.MANUFACTURER)`。
- Dart：`manufacturer()` 用既有的 `_call('manufacturer', '')`。
- `wirelessBlockerVendorOf`：`manufacturer.trim().toLowerCase() == 'samsung'` 回 `samsung`，否則 `null`（之後加品牌就在這裡加分支）。

- [ ] **Step 4: 執行，確認通過**

Run: 同 Step 2。Expected: 全部 PASS。

- [ ] **Step 5: Commit**

```bash
git add android/app/src/main/kotlin/tw/reh/wuwa/gacha/LogAccessChannel.kt lib/services/android/log_access_platform.dart lib/services/android/wireless_blocker_vendor.dart test/services/android/
git commit -m "feat(android): detect vendors whose security features block wireless debugging"
```

---

### Task 2: 字串（31 語）

**Files:**
- Modify: `lib/l10n/app_*.arb`（31 個檔）

**Interfaces:**
- Produces: `AppLocalizations.setupSamsungAutoBlockerHint`、`AppLocalizations.logSamsungAutoBlockerHint`；`setupStepPairBody` 內容更新。

- [ ] **Step 1: 加入新鍵**

- `setupSamsungAutoBlockerHint` 放在 `setupStepPairBody` 的 `@` 區塊後；`@` description：`Shown under pairing step 3 only on Samsung devices: Auto Blocker greys out the Wireless debugging switch. Use Samsung's official names for the Settings path in this language.`
- `logUnavailable...` 附近（`logRootDeniedHint` 後）加 `logSamsungAutoBlockerHint`；description：`Extra hint on Samsung devices when the app cannot turn on wireless debugging during an update (Auto Blocker may block it). Use Samsung's official names for the Settings path.`
- zh 值見 Global Constraints；`zh_Hans`、`ja`、`ko`、`en` 等依各語言三星官方名稱（en：Settings → Security and privacy → Auto Blocker）。查不到某語言的官方名稱時，在回報中列出該語言與採用的譯名。

- [ ] **Step 2: 改 `setupStepPairBody` 第 2 點**

31 語把「Use wireless debugging／使用無線偵錯功能／ワイヤレスデバッグを使用／무선 디버깅 사용…」改成該語言「無線偵錯」本身的名稱（與第 1、3 點的頁面名稱一致），其餘不動、保留換行。

- [ ] **Step 3: 產生並檢查**

Run: `fvm flutter gen-l10n`，再 `git diff --stat lib/l10n` 確認 31 個檔都有改、每檔 +2 鍵（含 `@`）＋1 行修改。
Run: `fvm flutter test test/l10n` → `All tests passed!`

- [ ] **Step 4: Commit**

```bash
git add lib/l10n/
git commit -m "feat(l10n): add Samsung Auto Blocker hints and unify the wireless debugging switch name"
```

---

### Task 3: 設定頁第 3 步顯示提示

**Files:**
- Modify: `lib/pages/log_access_setup_page.dart`（`_steps` 的配對步驟）
- Test: `test/pages/log_access_setup_page_test.dart`

**Interfaces:**
- Consumes: `wirelessBlockerVendorProvider`、`WirelessBlockerVendor`（Task 1）；`l.setupSamsungAutoBlockerHint`（Task 2）。

- [ ] **Step 1: 寫失敗的測試**

`pump` 加可選參數 `WirelessBlockerVendor? vendor`，以 `wirelessBlockerVendorProvider.overrideWith((ref) async => vendor)` 注入。
- `'samsung sees the auto blocker hint while ready and waiting'`：`vendor: samsung`、`PairingPhase.ready` → `find.text(l.setupSamsungAutoBlockerHint)` 一個；`ctl.go(PairingPhase.waitingCode)` 後 `pump` → 仍一個。
- `'other vendors do not see the auto blocker hint'`：`vendor: null`、`ready` → `findsNothing`。
- `'auto blocker hint is hidden while pairing'`：`vendor: samsung`、`PairingPhase.pairing` → `findsNothing`。

- [ ] **Step 2: 執行，確認失敗**

Run: `fvm flutter test test/pages/log_access_setup_page_test.dart` Expected: 新測試 FAIL。

- [ ] **Step 3: 實作**

`_steps` 讀 `ref.watch(wirelessBlockerVendorProvider).value`；`waiting` 分支的說明與 `ready` 分支的 `setupStepPairBody` 之後，`vendor == WirelessBlockerVendor.samsung` 時插入 `Text(l.setupSamsungAutoBlockerHint, style: warning)` 與 `SizedBox(height: AppSpacing.s)`，位置在按鈕之前（畫面已和使用者確認，見 spec）。`pairing` 分支不加。

- [ ] **Step 4: 執行，確認通過**

Run: 同 Step 2。Expected: 全部 PASS（既有測試不受影響：未 override 時 `manufacturer()` 走 fallback `''`）。

- [ ] **Step 5: Commit**

```bash
git add lib/pages/log_access_setup_page.dart test/pages/log_access_setup_page_test.dart
git commit -m "feat(setup): show the Samsung Auto Blocker hint on the pairing step"
```

---

### Task 4: 更新等待畫面顯示提示

**Files:**
- Modify: `lib/widgets/android_log_wait_body.dart`（`if (reason != null)` 區塊，`p.rootDenied` 提示之前）
- Test: `test/widgets/android_log_wait_test.dart`

**Interfaces:**
- Consumes: `wirelessBlockerVendorProvider`、`WirelessBlockerVendor`（Task 1）；`l.logSamsungAutoBlockerHint`（Task 2）。

- [ ] **Step 1: 寫失敗的測試**

`pump` 加可選參數 `WirelessBlockerVendor? vendor`，同 Task 3 注入。
- `for reason in [wirelessDebuggingOff, networkNotAllowed, adbConnectFailed]`：`'samsung sees the auto blocker hint on ${reason.name}'` → `find.text(l.logSamsungAutoBlockerHint)` 一個。
- `for reason in [noWifi, notPaired]`：`'samsung does not see the auto blocker hint on ${reason.name}'` → `findsNothing`。
- `'other vendors do not see the auto blocker hint'`：`vendor: null`、`networkNotAllowed` → `findsNothing`。
- 既有橫向測試（約第 409 行）旁加：`for reason in [wirelessDebuggingOff, networkNotAllowed, adbConnectFailed]`，`'samsung ${reason.name} fits a landscape phone without overflow'`：873×393、dpr 1、`vendor: samsung` → `takeException()` 為 null，且 `find.text(l.progressManualInputLink).hitTestable()` 一個。

- [ ] **Step 2: 執行，確認失敗**

Run: `fvm flutter test test/widgets/android_log_wait_test.dart` Expected: 新的顯示測試 FAIL。

- [ ] **Step 3: 實作**

`build` 讀 `ref.watch(wirelessBlockerVendorProvider).value`；原因屬於上述三種且是三星時，在原因文字後插入 `SizedBox(height: AppSpacing.s)` ＋ `Text(l.logSamsungAutoBlockerHint, textAlign: TextAlign.center, style: warning)`，樣式同 `logRootDeniedHint`。

- [ ] **Step 4: 執行，確認通過**

Run: 同 Step 2。Expected: 全部 PASS。若橫向測試的 `hitTestable` 失敗，停下回報（Review Focus 第 5 點）。

- [ ] **Step 5: Commit**

```bash
git add lib/widgets/android_log_wait_body.dart test/widgets/android_log_wait_test.dart
git commit -m "feat(update): show the Samsung Auto Blocker hint when wireless debugging cannot be enabled"
```

---

### Task 5: 全面驗證

- [ ] **Step 1:** `fvm dart format lib/ test/` → 0 changed（有改就併進對應 commit）。
- [ ] **Step 2:** `fvm flutter analyze` → `No issues found!`。
- [ ] **Step 3:** `fvm flutter test` → `All tests passed!`。
- [ ] **Step 4:** 改到 Kotlin，依 CLAUDE.md 用 release 版在模擬器（`emulator-5554`）實跑：開「讀取遊戲 log 檔」設定頁到第 3 步，確認不顯示三星提示、匯出的 log 沒有 `wireless blocker vendor` 這行、也沒有 `manufacturer unavailable` 警告（模擬器廠牌是 Google，證明 channel 有通）。
- [ ] **Step 5:** 回報：各語言的三星官方譯名是否查證、哪些沒查到；三星實機未驗證。
