# 對外文件改為英文在前 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 鳴潮與原神兩專案的 README、Release footer、更新內容技能改為英文在前。

**Architecture:** 純文件變更：`git mv` 調換 README 檔名、改語言列連結；footer 與技能內中英區塊對調順序。兩專案各一個分支、各一個 commit。

**Tech Stack:** Markdown、git。

**Spec:** `docs/superpowers/specs/2026-12-06-english-first-docs-design.md`

## Global Constraints

- 語言列一律為 `English | 繁體中文 | 简体中文 | 日本語`（目前所在語言不加連結）。
- 軟體名稱維持繁中在前：「鳴潮喚取卡池分析 Wuthering Waves Convene Gacha Analyzer」「原神祈願卡池分析 Genshin Impact Wish Gacha Analyzer」。
- 其餘中英並列（含遊戲名稱）一律英文在前，例如 `## Download 下載`、`Genshin Impact 原神`、`Wuthering Waves 鳴潮`。
- 不留 `README_EN.md`；不改程式碼、已發 Release、`docs/superpowers/` 舊文件。
- Commit message 英文 conventional commits，結尾附 `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`；不 push。
- commit 前依 CLAUDE.md 跑 `fvm dart format lib/ test/`、`fvm flutter analyze`、`fvm flutter test`，分別確認結束碼為 0（不要用管線接 tail）。

## Review Focus

- README 內相對連結（`docs/images/...`）：檔案仍在根目錄，路徑不變；確認沒有誤改。
- 語言列：四份 README 都要更新，`README_ZH-HANS.md`、`README_JA-JP.md` 容易漏。
- footer 的 `{{INSTALLER_URL}}` 佔位字串與徽章 HTML 不可變動（`release.yml` 依賴它）。
- 技能 Gold Standard 範例對調後，「注意這份範例做對的事」與紅旗檢查表的文字要跟著改（「繁中在上」等字眼）。
- 原神版與鳴潮版技能在第三方站名等處本來就不同，不能整份複製覆蓋。

---

### Task 1: 鳴潮 README 調換與語言列

**Files:**
- Rename: `README.md` → `README_ZH-HANT.md`；`README_EN.md` → `README.md`
- Modify: 四份 README 第 5 行語言列

- [ ] **Step 1:** `git mv README.md README_ZH-HANT.md && git mv README_EN.md README.md`
- [ ] **Step 2:** 四份語言列改為：
  - `README.md`：`English | [繁體中文](README_ZH-HANT.md) | [简体中文](README_ZH-HANS.md) | [日本語](README_JA-JP.md)`
  - `README_ZH-HANT.md`：`[English](README.md) | 繁體中文 | [简体中文](README_ZH-HANS.md) | [日本語](README_JA-JP.md)`
  - `README_ZH-HANS.md`：`[English](README.md) | [繁體中文](README_ZH-HANT.md) | 简体中文 | [日本語](README_JA-JP.md)`
  - `README_JA-JP.md`：`[English](README.md) | [繁體中文](README_ZH-HANT.md) | [简体中文](README_ZH-HANS.md) | 日本語`
- [ ] **Step 3: 驗證** `git grep -n README_EN -- . ':!docs/superpowers'` 只剩 SKILL.md（Task 3 處理）；`grep -n "^\[\?English\|^English" README*.md` 四行皆以 English 開頭。

### Task 2: 鳴潮 release-footer 英文在前

**Files:** Modify: `.github/release-footer.md`

- [ ] **Step 1:** 標題改 `## Download 下載`、`## Contribute Translation 貢獻翻譯`、`## Versions for Other Games 支援其他遊戲的版本`、`## Notice 注意`。
- [ ] **Step 2:** CAUTION 內英文段落移到中文段落前；商標小字改為英文句在前；翻譯邀請英文行在前；清單改 `- Genshin Impact 原神：<...>`、`- More games may be supported in the future... 未來可能新增支援更多遊戲...`；防毒說明英文粗斜體段在前。
- [ ] **Step 3: 驗證** `git diff .github/release-footer.md` 只有順序變動，徽章行與 `{{INSTALLER_URL}}` 未改。

### Task 3: 鳴潮更新內容技能英文在前

**Files:** Modify: `.claude/skills/writing-release-notes/SKILL.md`

- [ ] **Step 1:** description 改為 `bilingual (en on top, zh-Hant on bottom)` 與 `(en-US + zh-TW, ...)`。
- [ ] **Step 2:** 在 2026-12-06 偏好區新增一條：「**英文在前**：GitHub 版 `## What's New` 在上、`## 此版本重點` 在下；Google Play 版也是英文 code block 在前。寫稿仍先寫繁中、再重寫英文，只有輸出順序反過來。」
- [ ] **Step 3:** 風格摘要、結構範本、Gold Standard 範例（整個英文區塊移到繁中區塊前）、「注意這份範例做對的事」、Common Mistakes、Google Play 範例（英文 block 在前）、草稿流程第 5–6 步、紅旗自檢，所有「繁中在上、英文在下」語意改為「英文在上、繁中在下」。
- [ ] **Step 4:** 取得素材的 diff 行改為 `git diff <prev-tag>..HEAD -- README.md README_ZH-HANT.md`。
- [ ] **Step 5: 驗證** `grep -n "繁中在上\|zh-Hant on top\|README_EN" .claude/skills/writing-release-notes/SKILL.md` 無輸出。
- [ ] **Step 6: Commit**（含 spec 與 plan）：跑 Global Constraints 的三項檢查後，
  `git add -A && git commit -m "docs: put English first in README, release footer and release-notes skill"`

### Task 4: 原神版同步

**Files:** `E:\IdeaProjects\genshin_impact_wish_gacha_analyzer` 的同名四份 README、`.github/release-footer.md`、`.claude/skills/writing-release-notes/SKILL.md`

- [ ] **Step 1:** 在原神 repo `git switch -c docs/english-first-docs`。
- [ ] **Step 2:** 依 Task 1–3 的步驟逐項套用（手動修改，不複製鳴潮檔案）；footer 清單為 `- Wuthering Waves 鳴潮：<...>`；技能 Step 2 的偏好條目註明「鳴潮姐妹專案同步」。
- [ ] **Step 3:** 跑 Task 1–3 的驗證指令，全部通過。
- [ ] **Step 4: Commit**：跑三項檢查後，用與 Task 3 相同的 commit message 提交。
