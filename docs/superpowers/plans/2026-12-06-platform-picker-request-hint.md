# 匯入來源平台「許願」提示 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在「選擇匯入來源平台」對話框的平台清單下方加一行「沒有您想要的平台嗎？建立 Issue 告訴我們」，點連結以外部瀏覽器開 GitHub 新 Issue 頁；鳴潮版與原神版都做。

**Architecture:** 兩個專案的 `platform_picker_dialog.dart` 內容相同，只改這支 dialog：在 `ListView` 的平台列後面加 `Divider` 與一個 `Wrap` 提示列。開啟網址抽成共用的 `openNewIssuePage()`，設定頁既有的 `_reportIssue()` 改用它，避免兩份相同邏輯。

**Tech Stack:** Flutter（`fvm`）、`material_ui`、`url_launcher`、gen-l10n（31 個 ARB，範本為 `app_zh.arb`）。

**Spec:** 無獨立 spec 檔（依 CLAUDE.md「簡單改動免 spec」）；設計已在對話中由使用者核准，摘要如下：
- 方案 A：清單下方分隔線＋一行提示（`help_outline` 圖示＋提示文字＋可點的連結文字附 `open_in_new` 圖示），只有連結可點，窄螢幕自動換行。
- 連結：`AppRepo.newIssueUrl` = `$githubUrl/issues/new/choose`，外部瀏覽器開啟；失敗時 `Logger('ui.link').warning(...)`。
- 2 個新字串，31 語全翻，兩專案各做一次。
- 不做：Issue 範本、預填 Issue 標題、對話框其他行為變更。

## Global Constraints

- 兩個 repo：`E:\IdeaProjects\wuthering-waves-convene-gacha-analyzer`（鳴潮）與 `E:\IdeaProjects\genshin_impact_wish_gacha_analyzer`（原神）。各自從 `master` 開分支 `feat/platform-picker-request-hint`。**不 push。**
- 新字串 key：`platformPickerRequestHint`（提示）、`platformPickerRequestLink`（連結文字）。31 個 ARB 都要加，含 `"@key": {}`，放在 `platformPickerTitle` 之後。
- 固定文案：
  - `app_zh.arb`：`沒有您想要的平台嗎？`／`建立 Issue 告訴我們`
  - `app_zh_Hans.arb`：`没有您想要的平台吗？`／`创建 Issue 告诉我们`
  - `app_en.arb`：`Don't see the platform you want?`／`Open an issue to let us know`
  - `app_ja.arb`：`ご希望のプラットフォームがありませんか？`／`Issue を作成してお知らせください`
  - 其餘 27 語由實作者翻譯，保留「Issue」一詞不翻（GitHub 專有名詞），語氣與該 ARB 既有 `settingsLogsReport` 一致。
- 不要用 `openExternalUrl()`／`AppLink`：它先呼叫 `canLaunchUrl`，Android manifest 沒宣告 https `VIEW` 查詢，可能回 false 而不開；沿用設定頁 `_reportIssue()` 直接 `launchUrl` 的做法。
- 提交前：`fvm dart format lib/ test/`、`fvm flutter analyze`（`No issues found!`）、`fvm flutter test`（`All tests passed!`），先確認結束碼 0 再另步 commit。
- Commit message 英文 conventional commits，結尾 `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`。

## Review Focus

- 長語言（德文）在手機直向 360 寬：提示列要換行、不溢出 → Task 1 Step 1 的德文版面測試。
- 手機橫向（高度只剩 240 給 dialog）：提示列在 `ListView` 內可捲到、不報 overflow → Task 1 Step 1 的橫向測試。
- 點連結不能關掉 dialog、也不能回傳平台（使用者回來還要選）→ Task 1 Step 1 的點擊測試。
- `launchUrl` 回 false（沒有瀏覽器）時不丟例外、只記 warning → `openNewIssuePage()` 實作要求。
- 原神版網址必須是原神 repo（`AppRepo.repo` 不同），不能把鳴潮網址寫死進測試以外的程式碼 → Task 2 測試期望值。

---

### Task 1: 鳴潮版提示列

**Files:**
- Modify: `lib/data/app_repo.dart`（加常數）
- Modify: `lib/widgets/app_link.dart`（加 `openNewIssuePage()`）
- Modify: `lib/pages/settings_page.dart:1484, 1623-1629`（`_reportIssue` 改呼叫共用函式後刪除）
- Modify: `lib/widgets/dialogs/platform_picker_dialog.dart`
- Modify: `lib/l10n/app_*.arb` ×31
- Test: `test/widgets/dialogs/platform_picker_dialog_test.dart`

**Interfaces:**
- Produces: `AppRepo.newIssueUrl`（`static const String`，值 `'$githubUrl/issues/new/choose'`）；`Future<void> openNewIssuePage()` in `lib/widgets/app_link.dart`。

- [ ] **Step 1: 開分支並寫失敗測試**

`git switch -c feat/platform-picker-request-hint`。測試檔改動：
- `_open(tester, {Locale locale = const Locale('zh', 'Hant')})` 讓 locale 可換。
- 新增 `_setSurface(tester, Size size)`：設 `tester.view.physicalSize = size`、`devicePixelRatio = 1`，`addTearDown(tester.view.reset)`（同 `app_dialog_test.dart` 寫法）。
- 新測試：

```dart
testWidgets('request hint opens new issue page and keeps dialog open', (tester) async {
  final launcher = installFakeUrlLauncher();
  await _open(tester);
  expect(find.text('沒有您想要的平台嗎？'), findsOneWidget);

  await tester.tap(find.text('建立 Issue 告訴我們'));
  await tester.pumpAndSettle();

  expect(launcher.launched, [
    'https://github.com/GoneTone/wuthering-waves-convene-gacha-analyzer/issues/new/choose',
  ]);
  expect(find.text('選擇匯入來源平台'), findsOneWidget);
  expect(_completed, isFalse);
});

for (final (name, size, locale) in [
  ('phone portrait', const Size(360, 800), const Locale('zh', 'Hant')),
  ('phone portrait de', const Size(360, 800), const Locale('de')),
  ('phone landscape', const Size(800, 360), const Locale('zh', 'Hant')),
  ('desktop', const Size(1280, 800), const Locale('zh', 'Hant')),
]) {
  testWidgets('request hint fits without overflow: $name', (tester) async {
    _setSurface(tester, size);
    await _open(tester, locale: locale);
    final link = find.byIcon(Icons.open_in_new);
    await tester.ensureVisible(link);
    await tester.pumpAndSettle();
    expect(link, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
```

- [ ] **Step 2: 跑測試確認失敗**

Run: `fvm flutter test test/widgets/dialogs/platform_picker_dialog_test.dart`
Expected: 新測試 FAIL（找不到提示文字／`open_in_new` 圖示）；舊 3 個測試仍 PASS。

- [ ] **Step 3: 加字串與共用開啟函式**

- 31 個 ARB 加兩個 key（見 Global Constraints），跑 `fvm flutter gen-l10n`。
- `AppRepo.newIssueUrl`（附 dartdoc）。
- `openNewIssuePage()`：`launchUrl(Uri.parse(AppRepo.newIssueUrl), mode: LaunchMode.externalApplication)`，回 false 時 `Logger('ui.link').warning('openNewIssuePage: launchUrl returned false')`。dartdoc 註明刻意不走 `canLaunchUrl` 的原因（一行）。
- `settings_page.dart`：按鈕改 `onPressed: openNewIssuePage`，刪掉 `_reportIssue()`；移除因此不再使用的 import（analyze 會提示）。

- [ ] **Step 4: 實作提示列**

`platform_picker_dialog.dart` 的 `ListView.children` 在平台迴圈後加：
- `const Divider()`
- `Padding(EdgeInsets.symmetric(horizontal: 16, vertical: 4))` 包 `Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [...])`：
  - `Icon(Icons.help_outline, size: 18, color: colorScheme.onSurfaceVariant)`
  - `Text(l.platformPickerRequestHint, style: textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant))`
  - `TextButton.icon(onPressed: openNewIssuePage, icon: const Icon(Icons.open_in_new, size: 16), label: Text(l.platformPickerRequestLink))` — 用 `TextButton` 取得與 dialog 按鈕一致的色彩與 48dp 觸控面積。
- 點連結只開網址，不 `pop`。

- [ ] **Step 5: 跑測試確認通過**

Run: `fvm flutter test test/widgets/dialogs/platform_picker_dialog_test.dart`
Expected: 全部 PASS。

- [ ] **Step 6: 品質檢查並 commit**

依序 `fvm dart format lib/ test/`、`fvm flutter analyze`、`fvm flutter test`，三者結束碼皆 0 後：

```bash
git add lib test docs/superpowers/plans/2026-12-06-platform-picker-request-hint.md
git commit -m "feat(import): add request-a-platform hint to platform picker"
```

### Task 2: 原神版移植

**Files:**（路徑同 Task 1，repo 為 `E:\IdeaProjects\genshin_impact_wish_gacha_analyzer`；settings 的 `_reportIssue` 在 `lib/pages/settings_page.dart:1582` 附近）

**Interfaces:**
- Consumes: 同 Task 1 的名稱與簽名（`AppRepo.newIssueUrl`、`openNewIssuePage()`、兩個 ARB key），各自實作在原神 repo。

- [ ] **Step 1:** 開分支 `feat/platform-picker-request-hint`，照 Task 1 Step 1 加同樣的測試；點擊測試期望網址改為 `'https://github.com/GoneTone/genshin-impact-wish-gacha-analyzer/issues/new/choose'`（以該 repo `AppRepo.repo` 實際值為準），原神清單有兩個平台，其餘斷言不變。
- [ ] **Step 2:** 跑該測試檔，確認新測試 FAIL。
- [ ] **Step 3–4:** 照 Task 1 Step 3–4 實作；31 語文案沿用 Task 1 的翻譯（兩專案 ARB 語系相同）。
- [ ] **Step 5:** 跑該測試檔，全部 PASS。
- [ ] **Step 6:** format／analyze／test 結束碼 0 後 commit（同一則 message，不含 plan 檔）。

### Task 3: 實機外觀確認

- [ ] **Step 1:** 兩個專案各在 Windows 視窗（寬、窄）開「設定 → 從其他平台匯入」截圖，確認提示列外觀與預覽一致、點連結會開瀏覽器到 GitHub 新 Issue 頁。
- [ ] **Step 2:** Android 模擬器（直向、橫向）各看一次同一畫面，並點連結確認會開瀏覽器（驗證不走 `canLaunchUrl` 的決定）。
