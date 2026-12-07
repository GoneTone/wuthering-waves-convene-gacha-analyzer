; scripts/build_installer/installer.iss
;
; Wuthering Waves Convene Gacha Analyzer — Inno Setup 安裝檔
;
; 編譯方式：
;   ISCC.exe /DMyAppVersion=1.0.0 scripts\build_installer\installer.iss
;
; AppId 為本產品專屬的固定 GUID，任何情況下不得變更（會破壞升級路徑）；與前身版本不同 GUID 以避免被當成升級而覆蓋安裝。

#define MyAppId       "{27F3CD23-7E15-4570-8EBB-79D2801C9C85}"
#define MyAppName     "Wuthering Waves Convene Gacha Analyzer"
#define MyAppExeName  "wuthering_waves_convene_gacha_analyzer.exe"
#define MyAppPublisher "GoneTone"
#define MyAppURL      "https://github.com/GoneTone"

; MyAppVersion 透過 ISCC /DMyAppVersion=... 從外面傳入
#ifndef MyAppVersion
  #define MyAppVersion "0.0.0"
#endif

; 檔案版本資源只接受純數字（n.n.n.n），預覽版（例如 1.9.0-rc.22）要去掉 -rc.N；
; 完整版本字串放在文字版本欄位，安裝程式與控制台顯示的仍是 MyAppVersion。
#if Pos("-", MyAppVersion) > 0
  #define MyAppNumericVersion Copy(MyAppVersion, 1, Pos("-", MyAppVersion) - 1)
#else
  #define MyAppNumericVersion MyAppVersion
#endif

[Setup]
AppId={{#MyAppId}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
VersionInfoVersion={#MyAppNumericVersion}
VersionInfoProductVersion={#MyAppNumericVersion}
VersionInfoTextVersion={#MyAppVersion}
VersionInfoProductTextVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppCopyright=Copyright (C) 2020-{#GetDateTimeString('yyyy','','')} {#MyAppPublisher}
DefaultDirName={commonpf}\Wuthering_Waves_Convene_Gacha_Analyzer
DefaultGroupName={#MyAppName}
DisableDirPage=no
PrivilegesRequired=admin
; 安裝程式本身為 64 位元，ArchitecturesAllowed／ArchitecturesInstallIn64BitMode 因此預設為
; x64compatible：32 位元 Windows 一開始就被擋下，ARM64 仍可透過 x64 模擬安裝。
SetupArchitecture=x64
; 升級覆蓋前透過 Restart Manager 偵測並關閉執行中的主程式（GUI exe / dll）。
; 注意：這只能關 user-mode 行程，管不到 kernel 驅動服務；WinDivert 驅動的卸載另在
; [Code] PrepareToInstall 處理（見該段註解）。
CloseApplications=yes
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
UninstallDisplayName={#MyAppName}
Compression=lzma2/ultra
SolidCompression=yes
WizardStyle=windows11 dynamic
OutputDir=..\..\build\installer
OutputBaseFilename=Wuthering_Waves_Convene_Gacha_Analyzer-Setup-{#MyAppVersion}

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "arabic"; MessagesFile: "compiler:Languages\Arabic.isl"
Name: "armenian"; MessagesFile: "compiler:Languages\Armenian.isl"
Name: "brazilianportuguese"; MessagesFile: "compiler:Languages\BrazilianPortuguese.isl"
Name: "bulgarian"; MessagesFile: "compiler:Languages\Bulgarian.isl"
Name: "catalan"; MessagesFile: "compiler:Languages\Catalan.isl"
Name: "corsican"; MessagesFile: "compiler:Languages\Corsican.isl"
Name: "czech"; MessagesFile: "compiler:Languages\Czech.isl"
Name: "danish"; MessagesFile: "compiler:Languages\Danish.isl"
Name: "dutch"; MessagesFile: "compiler:Languages\Dutch.isl"
Name: "finnish"; MessagesFile: "compiler:Languages\Finnish.isl"
Name: "french"; MessagesFile: "compiler:Languages\French.isl"
Name: "german"; MessagesFile: "compiler:Languages\German.isl"
Name: "hebrew"; MessagesFile: "compiler:Languages\Hebrew.isl"
Name: "hungarian"; MessagesFile: "compiler:Languages\Hungarian.isl"
Name: "icelandic"; MessagesFile: "compiler:Languages\Icelandic.isl"
Name: "italian"; MessagesFile: "compiler:Languages\Italian.isl"
Name: "japanese"; MessagesFile: "compiler:Languages\Japanese.isl"
Name: "korean"; MessagesFile: "compiler:Languages\Korean.isl"
Name: "lithuanian"; MessagesFile: "compiler:Languages\Lithuanian.isl"
Name: "norwegian"; MessagesFile: "compiler:Languages\Norwegian.isl"
Name: "polish"; MessagesFile: "compiler:Languages\Polish.isl"
Name: "portuguese"; MessagesFile: "compiler:Languages\Portuguese.isl"
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "slovak"; MessagesFile: "compiler:Languages\Slovak.isl"
Name: "slovenian"; MessagesFile: "compiler:Languages\Slovenian.isl"
Name: "spanish"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "swedish"; MessagesFile: "compiler:Languages\Swedish.isl"
Name: "tamil"; MessagesFile: "compiler:Languages\Tamil.isl"
Name: "thai"; MessagesFile: "compiler:Languages\Thai.isl"
Name: "turkish"; MessagesFile: "compiler:Languages\Turkish.isl"
Name: "ukrainian"; MessagesFile: "compiler:Languages\Ukrainian.isl"
Name: "simpchinese"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"
Name: "tradchinese"; MessagesFile: "compiler:Languages\ChineseTraditional.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: checkedonce

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; \
    Flags: recursesubdirs createallsubdirs ignoreversion
; WebView2 Evergreen Bootstrapper（喚取立繪功能所需）。由 build_release.ps1 於建置時
; 下載到本目錄；缺檔時整段以 #if 略過，不影響手動編譯。僅在系統無 WebView2 Runtime
; 時才解壓並於 [Run] 靜默安裝。
#if FileExists(AddBackslash(SourcePath) + "MicrosoftEdgeWebview2Setup.exe")
Source: "MicrosoftEdgeWebview2Setup.exe"; DestDir: "{tmp}"; \
    Flags: deleteafterinstall; Check: WebView2NotInstalled
#endif

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{group}\{cm:UninstallProgram,{#MyAppName}}"; Filename: "{uninstallexe}"
Name: "{commondesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
#if FileExists(AddBackslash(SourcePath) + "MicrosoftEdgeWebview2Setup.exe")
; 系統缺 WebView2 Runtime 時靜默安裝（等它裝完再繼續），保證喚取立繪功能可用。
Filename: "{tmp}\MicrosoftEdgeWebview2Setup.exe"; Parameters: "/silent /install"; \
    StatusMsg: "{cm:InstallingWebView2}"; Check: WebView2NotInstalled; \
    Flags: waituntilterminated
#endif
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#MyAppName}}"; \
    Flags: nowait postinstall skipifsilent

[CustomMessages]
InstallingWebView2=Installing Microsoft Edge WebView2 Runtime...
tradchinese.InstallingWebView2=正在安裝 Microsoft Edge WebView2 執行階段...
simpchinese.InstallingWebView2=正在安装 Microsoft Edge WebView2 运行时...
; Inno 7 自繪提示框（深色模式、windows11 樣式）不會替無法換行的長字串換行；超出寬度時路徑被截斷、
; 其後的行也會整段消失。因此路徑拆成 %1（資料夾名）與 %2（%APPDATA%\tw.reh\）兩行短字串；
; 資料夾名放前面，避免使用者誤以為整個 tw.reh（兩個 App 共用）都會被刪。
UninstallRemoveDataBody=Also remove user data?%n%nThis will permanently delete the contents of the folder:%n%1%n(in %2)%n%nincluding banner records, settings, caches and logs. This cannot be undone.
tradchinese.UninstallRemoveDataBody=是否要同時移除使用者資料？%n%n將永久刪除以下資料夾的所有內容：%n%1%n（位於 %2 內）%n%n包含卡池記錄、設定、快取與 log。此操作無法復原。
simpchinese.UninstallRemoveDataBody=是否要同时移除用户数据？%n%n将永久删除以下文件夹的所有内容：%n%1%n（位于 %2 内）%n%n包含卡池记录、设定、缓存与 log。此操作无法复原。

[Code]
var
  // 解除安裝期間記錄使用者是否選擇連同移除 %APPDATA% 內的使用者資料。
  // usUninstall 階段由 MsgBox 設定，usPostUninstall 階段讀取以決定是否 DelTree。
  // Inno Setup 啟動 uninstaller process 時 Pascal Boolean 預設為 False，符合「預設不刪」語意。
  ShouldRemoveUserData: Boolean;

// 偵測系統是否已安裝 WebView2 Evergreen Runtime（per-machine x64 或 per-user）。
// 回傳 True＝未安裝，供 [Files]/[Run] 的 Check 決定是否解壓並靜默安裝隨附 Bootstrapper。
// 以巢狀 if 判斷（不依賴布林短路）；GUID 為 WebView2 Runtime 的 EdgeUpdate client id。
function WebView2NotInstalled: Boolean;
var
  pv: String;
begin
  Result := True;
  if RegQueryStringValue(HKLM,
      'SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}',
      'pv', pv) then
    if (pv <> '') and (pv <> '0.0.0.0') then
      Result := False;
  if Result then
    if RegQueryStringValue(HKCU,
        'SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}',
        'pv', pv) then
      if (pv <> '') and (pv <> '0.0.0.0') then
        Result := False;
end;

// 釋放 WinDivert64.sys 的核心驅動鎖：先結束殘留的提權 helper（capture_helper.exe，
// 仍持有 WinDivert handle 時驅動不會卸載），再停止並移除 WinDivert 驅動服務。
// 否則升級覆蓋時 .sys 仍被 kernel 載入而鎖住，DeleteFile 會以代碼 5（存取被拒）失敗。
// sc/taskkill 的退出碼一律忽略：服務不存在、helper 未在跑都屬正常狀況。
procedure ReleaseWinDivertLock;
var
  ResultCode: Integer;
begin
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM capture_helper.exe', '',
    SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Exec(ExpandConstant('{sys}\sc.exe'), 'stop WinDivert', '',
    SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Exec(ExpandConstant('{sys}\sc.exe'), 'delete WinDivert', '',
    SW_HIDE, ewWaitUntilTerminated, ResultCode);
  // 驅動卸載與檔案解鎖在 sc 回傳後可能略有延遲，短暫等待再放行檔案複製。
  Sleep(500);
end;

// 檔案複製前的最後鉤子：覆蓋 {app} 前先卸載 WinDivert 驅動、結束 helper，
// 避免 WinDivert64.sys 被鎖。回傳空字串＝成功放行安裝。
function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  ReleaseWinDivertLock;
  Result := '';
end;

// 移除 App 產生的根憑證與其私鑰資料夾。不論使用者是否選擇刪除資料都執行：
// 私鑰留在磁碟上、憑證又仍被信任，等於留下一張可偽造任何網站身分的憑證。
// 憑證名稱與資料夾路徑須與 rust/src/ca.rs 的 EXPECTED_CN、ca_dir() 一致。
// 刪除「目前使用者」根憑證存放區時 Windows 會跳出確認視窗；退出碼一律忽略（憑證不存在、使用者按「否」皆屬正常）。
// 不可用 SW_HIDE：那個確認視窗是 certutil 第一個顯示的視窗，會套用啟動時的隱藏設定，
// 使用者看不到、解除安裝就會一直等。先刪憑證再刪私鑰，即使使用者拒絕刪憑證，私鑰也已不在。
procedure RemoveCaArtifacts;
var
  ResultCode: Integer;
  CaParentDir: String;
begin
  Exec(ExpandConstant('{sys}\certutil.exe'),
    '-user -delstore Root "Wuthering Waves Convene Gacha Analyzer Root CA"', '',
    SW_SHOWNORMAL, ewWaitUntilTerminated, ResultCode);
  Log('uninstall: certutil -delstore Root exit code ' + IntToStr(ResultCode));
  CaParentDir := ExpandConstant('{userappdata}\wuthering_waves_convene_gacha_analyzer');
  if not DelTree(CaParentDir + '\ca', True, True, True) then
    Log('uninstall: DelTree failed for ' + CaParentDir + '\ca');
  // 上層資料夾只放 ca；空了才移除，RemoveDir 遇到非空資料夾會直接失敗。
  RemoveDir(CaParentDir);
end;

// 解除安裝流程：usUninstall 階段詢問使用者是否同時移除使用者資料，
// usPostUninstall 階段依旗標執行 DelTree（主程式檔已被卸載，避免 file lock）。
// silent 模式（/VERYSILENT、/SILENT）須再加 /SUPPRESSMSGBOXES，MsgBox 才會自動回傳預設按鈕值 = IDNO，
// 結果與「預設不勾」一致；沒加的話提示框仍會跳出來等使用者回答。
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  UserDataDir: String;
begin
  UserDataDir := ExpandConstant('{userappdata}\tw.reh\wuthering_waves_convene_gacha_analyzer');
  case CurUninstallStep of
    usUninstall:
      begin
        // 移除程式檔前先卸載 WinDivert 驅動，否則 WinDivert64.sys 被鎖會刪不掉。
        ReleaseWinDivertLock;
        ShouldRemoveUserData :=
          MsgBox(
            FmtMessage(CustomMessage('UninstallRemoveDataBody'), ['wuthering_waves_convene_gacha_analyzer',
              '%APPDATA%\tw.reh\']),
            mbConfirmation,
            MB_YESNO or MB_DEFBUTTON2
          ) = IDYES;
      end;
    usPostUninstall:
      begin
        RemoveCaArtifacts;
        if ShouldRemoveUserData then
        begin
          if not DelTree(UserDataDir, True, True, True) then
            Log('uninstall: DelTree failed for ' + UserDataDir);
        end;
      end;
  end;
end;
