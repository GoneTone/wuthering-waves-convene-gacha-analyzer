# 設定頁配對步驟沒連 Wi‑Fi 的提示 設計

## 為什麼

玩家回報卡在設定頁第 3 步。沒連 Wi‑Fi 時，系統不讓無線偵錯開關打開，但設定頁完全沒檢查 Wi‑Fi（`AdbPairingController.refresh()` 只看開發人員選項和通知權限）：按「前往無線偵錯」後畫面停在「等待你在通知輸入配對碼...」，通知停在「正在尋找配對服務」，玩家看不出原因。

更新路徑（`_tryWireless`）已經會回 `noWifi` 並顯示說明，只有設定頁漏掉。原神版有同樣的流程與同樣的漏洞，本專案完成後要同步實作。

## 目標／非目標

- 目標：沒連 Wi‑Fi 時，在第 3 步直接說明原因，並禁止進入無線偵錯。
- 目標：玩家在本頁直接下拉通知欄打開 Wi‑Fi（沒有離開 App）後，提示自動消失、按鈕恢復可按（不會自動幫玩家往下走，仍由玩家按按鈕）。
- 目標：有連 Wi‑Fi 時畫面完全不變。
- 非目標：提供「開啟 Wi‑Fi 設定」按鈕（需要新增 Kotlin 方法，效益低；使用者選擇方案 A）。
- 目標：更新路徑 `logUnavailableNoWifi` 的文字拿掉「回到本 App」（玩家可能停在原頁下拉通知欄開 Wi‑Fi，畫面一樣會自動繼續），並把「手動輸入網址」改成和按鈕一致的「手動輸入喚取記錄網址」（原神版為「祈願記錄網址」）：
  > 無線偵錯只能在連上 Wi‑Fi 時使用。連上 Wi‑Fi 後就會自動繼續，也可以改用手動輸入喚取記錄網址。

## 方案

| 方案 | 取捨 |
|---|---|
| **A. 說明文字＋禁用「前往無線偵錯」按鈕（採用）** | 只改 Dart；與更新路徑「只有文字、自動繼續」一致；按鈕保留但禁用，玩家知道下一步在哪，只是現在還不能按 |
| B. 說明＋「開啟 Wi‑Fi 設定」按鈕（`Settings.Panel.ACTION_WIFI`） | 要在兩個專案新增 Kotlin 方法並用 release 版實機驗證；多數人從通知欄就能開 Wi‑Fi |

## 設計（已與使用者確認畫面）

```
● 3. 配對
   1. 按下方按鈕，會跳到「無線偵錯」...（原本的步驟說明不變）
   ⚠ 無線偵錯只能在連上 Wi‑Fi 時使用。請先連上 Wi‑Fi，再按「前往無線偵錯」。
   [ 前往無線偵錯 ]（禁用）
```

- **狀態**：`AdbPairingState` 新增 `noWifi`。`refresh()` 在 `ready` 與 `waitingCode` 兩個階段（檢查完開發人員選項與通知權限之後）呼叫 `isWifiConnected()` 更新它。
- **等待中斷線**：在 `waitingCode` 時偵測到沒 Wi‑Fi，就停止配對服務並退回 `ready`，畫面顯示同一份提示；連回 Wi‑Fi 後玩家重新按「前往無線偵錯」。
- **畫面**（`log_access_setup_page.dart` 第 3 步）：`noWifi` 時，在步驟說明下方顯示警示色提示（樣式同三星提示），「前往無線偵錯」按鈕 `onPressed: null`，三星 Auto Blocker 提示隱藏（原因已確定是 Wi‑Fi）。
- **自動恢復**：沿用頁面既有的 `AppLifecycleListener(onResume: refresh)`。Flutter 在視窗失去焦點（下拉通知欄）時回報 `inactive`，收起後回到 `resumed`，會觸發 `refresh()`。已在模擬器（Android 15）確認「停在本頁、下拉通知欄開／關 Wi‑Fi、收起」兩個方向都會更新畫面；更新路徑的等待畫面同樣會自動繼續。
- **文字**：新增一條字串（例如 `setupNoWifi`），內容如上方畫面，31 種語言全翻；不沿用 `logUnavailableNoWifi`（它含「回到本 App」與「手動輸入網址」，在設定頁不適用）。
- **Log**：`capture.pairing` 記錄 `pairing blocked: no wifi phase=...`，以及等待中斷線時停止配對服務。
- **測試**：狀態測試鎖住 `refresh()` 在沒 Wi‑Fi 時設定 `noWifi`、等待中斷線會停服務並退回 `ready`；版面測試鎖住提示出現、按鈕禁用、三星提示隱藏，連上後恢復原狀。

## 原神版同步

原神版（`genshin_impact_wish_gacha_analyzer`）的 `adb_pairing.dart`、`log_access_setup_page.dart` 與字串都和本專案相同，照本設計原樣實作，字串一樣 31 語全翻，同樣要實機確認自動恢復。

## 留給實作者

- 新字串 key 的命名與各語言的 Wi‑Fi 寫法（沿用各語言 `logUnavailableNoWifi` 的用詞）。
- 提示放在說明與按鈕之間的間距，比照三星提示。
