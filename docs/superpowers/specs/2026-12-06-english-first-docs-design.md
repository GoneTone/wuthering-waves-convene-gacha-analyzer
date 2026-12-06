# 對外文件改為英文在前（短設計）

## 目的

讓專案對外的預設語言改為英文：GitHub 首頁 README、Release 頁 footer、更新內容技能的輸出，一律英文在前、繁體中文在後。翻譯仍以繁體中文為來源。原神姐妹專案同步處理，內容對稱。

## 範圍

1. **README**
   - `git mv README.md README_ZH-HANT.md`，再 `git mv README_EN.md README.md`（保留歷史；不留 `README_EN.md` 轉址空殼）。
   - 四份 README 的語言列統一為 `English | 繁體中文 | 简体中文 | 日本語`，連結改指向新檔名。
   - 軟體名稱標題（「鳴潮喚取卡池分析 Wuthering Waves Convene Gacha Analyzer」／「原神祈願卡池分析 Genshin Impact Wish Gacha Analyzer」）維持繁中在前。
2. **`.github/release-footer.md`**：所有中英並列內容改為英文在前，包含 H2 標題（如 `## Download 下載`）、CAUTION 段落、商標小字、翻譯邀請、「其他遊戲版本」清單的遊戲名稱（如 `Genshin Impact 原神`、`Wuthering Waves 鳴潮`）、防毒說明。
3. **`.claude/skills/writing-release-notes/SKILL.md`**
   - description、結構範本、Gold Standard 範例、Common Mistakes、紅旗自檢全部改為 `## What's New` 在上、`## 此版本重點` 在下；Google Play 兩個 code block 改為 en-US 在前。
   - 「取得素材」的 diff 指令改為 `README.md README_ZH-HANT.md`。
   - 寫稿步驟仍先寫繁中、再重寫英文；只有輸出順序反過來。
   - 第三方站名維持「原文 英譯」並列。
   - 新增一條使用者偏好紀錄（2026-12-06，兩邊同步）：英文在前。

## 不做

- 程式碼：介面找不到使用者語言時回英文已於 `cde6409` 完成（兩專案皆有），Android 預設 `values/` 與安裝程式預設語言也已是英文。
- 已發出的 GitHub Release、`docs/superpowers/` 內的舊規格與計畫。
- Play Console 預設商店語言等 repo 外設定。

## 做法

只有一種合理做法：`git mv` 改名＋手動改連結與順序。不留 `README_EN.md` 空殼，因為使用者要求移除，且 repo 內（含 `private/`、`.github/`）查無連結指向它；外部若有舊連結會 404，已知悉並接受。

## 驗收

- 兩專案 `git grep README_EN` 只剩 `docs/superpowers/` 的歷史文件。
- 四份 README 語言列順序一致、連結皆可解析到存在的檔案。
- footer 與技能內所有中英並列處皆英文在前，軟體名稱例外。
