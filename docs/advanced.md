# 疑難排解與維護

首次安裝請看 [專案首頁](../README.md)。

## 安裝或開啟失敗

- **第一次安裝 Nexon Launcher 時，CrossOver 的進度卡在一半**。在 Dock 上對 Nexon Launcher 的圖示按右鍵，選「結束」，等 CrossOver 完成容器安裝即可。
- **macOS 擋下首次開啟**。若已確認下載來源與 SHA-256，先嘗試開啟 App。看到「未打開」時選「完成」，前往「系統設定 → 隱私權與安全性」，找到「瑪奇 Mobile 啟動」並選「強制打開」。系統可能會再次詢問是否打開，並要求管理員驗證。之後由 App 自動更新的版本不會再出現這個提示。[Apple 支援](https://support.apple.com/zh-tw/102445)
- **直接在 DMG 視窗裡開啟**。App 會詢問是否安裝到「應用程式」並自動重新開啟；也可以自己拖到「應用程式」後再開啟。
- **網路相容設定的管理員驗證取消了或失敗**。重新開啟「瑪奇 Mobile 啟動」會再詢問一次。若驗證成功但仍提示未生效，請重新開機後再開啟。
- **找不到容器**。請先在 CrossOver 給台灣版 Nexon Launcher 建立專用的 Windows 10 64 位元容器。容器放在外接磁碟時，先掛載磁碟，並依 macOS 提示允許存取卸除式卷宗。
- **App 圖示是空白的**。官方圖示會在第一次開啟時從台灣 App Store 下載並套用；當時沒有網路的話，下次開啟會再試。[台灣 App Store](https://apps.apple.com/tw/app/id6759030432)
- **自動更新失敗**。可以先用目前版本繼續遊玩，或從 [GitHub Releases](https://github.com/kimi7011/mabinogi-mobile-macos/releases/latest) 下載新版 DMG，拖到「應用程式」取代舊版。App 放在無法寫入的資料夾時無法自動更新。

## 按了啟動後沒有視窗

如果按了啟動，遊戲和 Nexon 視窗都沒出現，先等約一分鐘。啟動器會檢查瑪奇專用容器裡是否只剩卡住的啟動程序，確認後會請該容器正常結束，等程序退出再自動開啟遊戲一次。若容器沒有回應，啟動器會提示你檢查。已縮小到 Dock 的 Nexon 視窗、正在進行的登入與更新都會保留。

## Nexon Launcher 開啟後是透明視窗

從 CrossOver 的 Nexon 捷徑開啟時，可能先看到「Loading Nexon Launcher」，接著視窗變透明。舊視窗還在時，Nexon 會把第二次啟動交給同一個程序，這時再點一次也可能仍然透明。

1. 等官方安裝或更新完成，開啟個人「應用程式」裡的「瑪奇 Mobile 啟動」，選取同一個容器。若工具辨識出舊的 Nexon 視窗，依提示正常重新開啟。若仍在下載或更新，請選「稍後」。
2. 若沒有出現重開提示，或舊視窗沒有回應，待下載與更新結束後，在 CrossOver 選取**瑪奇專用容器**，使用「Quit All Applications」。若仍無回應，確認該容器內的工作都已結束，再使用「Force Quit」。然後從「瑪奇 Mobile 啟動」開啟。[CrossOver 使用者指南](https://support.codeweavers.com/user-guides/crossover-mac-user-guide)
3. 若仍然透明，請附上 macOS 版本、Mac 型號、CrossOver 版本，以及從哪個入口開啟。截圖請遮蔽登入資訊。

## 登入、更新與圖形

- **第一次進遊戲載入很久或閃退**。第一次建置繪圖引擎會花比較長的時間。若遊戲閃退，請依[第一次進入遊戲](../README.md#第一次進入遊戲)的步驟處理。
- 首次開啟可能會詢問是否由此 App 處理 Nexon 登入連結。若 Nexon 或 Facebook 要求額外驗證，切回原本的 Nexon 視窗完成。
- 遊戲更新卡住時，在原容器中完全關閉遊戲與 Nexon Launcher，再從官方 Nexon Launcher 完成更新。
- 在 CrossOver 26.3.0.39832，Nexon Launcher 縮小時，Dock 左側的 Nexon 程式圖示會收起，右側保留原本的視窗縮圖。點縮圖就能還原 Nexon 視窗。退出遊戲後會保留 Nexon，下次可以沿用登入狀態。若 Mac 已設定把視窗縮小到應用程式圖示，或正在使用幕前調度，則沿用系統設定。換上新版後若還看到兩個圖示，先退出遊戲，在 Dock 對 Nexon 按右鍵選「結束」，再從「瑪奇 Mobile 啟動」重開一次。
- 此工具會在相容的 Apple 晶片 Mac 和 CrossOver 上，為選定的瑪奇容器套用 DXMT。請使用專用容器，因為容器內其他 Windows 程式也會使用該圖形設定。[CodeWeavers 圖形設定](https://support.codeweavers.com/miscellanous/advanced-settings-in-crossover-mac-26)
- 要重新選擇容器，先關閉遊戲與 Nexon，再執行 `open -n "/Applications/瑪奇 Mobile 啟動.app" --args --choose-bottle`。
- **其他玩家很久才出現**。先確認網路相容設定已升級到同時調大 TCP 接收緩衝區：`sysctl -n net.inet.tcp.recvspace` 應顯示 `1300000`。若仍是 `131072`，重新開啟「瑪奇 Mobile 啟動」並完成管理員驗證。Wi‑Fi 可暫時關閉 AirDrop／Handoff／AirPlay 接收器，或改用有線網路再比較。
- **商城課金按「繼續購買」後全白**。結帳會從 `tw.nexon.com/checkout` 轉到 MyCard（`mycard520.com.tw`），但 Wine 的 crypt32 無法建出 MyCard 的 TWCA 憑證鏈，CEF 回報 `ERR_CERT_AUTHORITY_INVALID`，頁面沒有載入所以全白（與 DXMT 無關，維持 **`CX_GRAPHICS_BACKEND=dxmt`** 即可）。啟動器的 `cefhelper` wrapper 會加上 `--ignore-certificate-errors-spki-list`，只放行 TWCA SSL Certification Authority／TWCA CYBER Root CA G3 兩把 CA 公鑰；另會補齊 `Vuplex WebView.exe`、`WineBrowser`→macOS `open`。若 TWCA 日後換發中繼憑證導致再次全白，需更新 `cefhelper-wrapper.c` 裡的 SPKI 雜湊。
- **其他玩家仍很慢才出現／幾乎不顯示**。啟動器會把遊戲 `boot.config` 的 `max-chunks-per-shader` 從官方手機向預設 `2` 調高（依記憶體；16GB 約為 `16`），並加上 `job-worker-count`／`gpu-skinning`，加速著色器與角色模型載入。請完全退出遊戲後用「瑪奇 Mobile 啟動」重開。仍可確認 TCP：`sysctl -n net.inet.tcp.sendspace net.inet.tcp.recvspace` 應為 `1300000`。遊戲內「其他玩家顯示」請勿開到最低；圖形設定裡 `OtherPlayerDensity` 建議維持較高。
- **寬闊地圖上其他玩家只剩名字、很久或完全不出現人物**。根因是 Wine 的 `K32GetProcessMemoryInfo` 不填 `PROCESS_MEMORY_COUNTERS_EX.PrivateUsage`，Unity 的「System Used Memory」讀到堆疊殘值，遊戲誤判記憶體壓力為 Severe／Critical（PC 門檻約為系統記憶體減 400MB），便停止把周圍玩家升級為完整模型（Windows／VM 正常）。啟動器會在容器與 CrossOver 的 Wine `x86_64-windows` 修補 `kernelbase.dll`，讓 `cb>=0x50` 時把 `WorkingSetSize` 寫入 `PrivateUsage`（原檔另存 `kernelbase.mabinogi-original.dll`）；只比對已知 CrossOver 版本的位元組，不符就略過，不修改遊戲檔案。CrossOver 升級後重開啟動器會再套用；若新版 CrossOver 不再吻合，需更新 `NexonBridge.swift` 的 `BottleProcessMemory` 樣式。
- **按 C 開啟「戰鬥技能」後，示範影片歪斜或出現綠線**。請完全退出遊戲與 Nexon Launcher，再用更新後的「瑪奇 Mobile 啟動」開啟原容器。不用刪除影片或重裝遊戲。若仍有異常，請附技能名稱、macOS 和 CrossOver 版本，以及遮蔽個人資料的截圖。
- **主畫面綠框宣傳空白**。啟動器會嘗試續傳中斷的預告片，並讓 Unity 在 DXMT 下取得可分享的影片影格。若舊程序尚未結束，請在 CrossOver 對該容器選「結束所有應用程式」，再用啟動器重開。

### 繁體注音選字後，聊天欄重複出現同一段文字

有玩家回報，更新 CrossOver 後，聊天欄選字重複和 Enter 沒反應就一起恢復正常。請先關閉遊戲與 Nexon Launcher，在「CrossOver → 檢查更新（Check for Updates）」完成更新，再從「瑪奇 Mobile 啟動」開啟原本的容器。[CrossOver 更新說明](https://support.codeweavers.com/user-guides/crossover-mac-user-guide)

如果仍使用 CrossOver 26.3.0.39832，macOS 內建「注音」選好「你好」後切到桌面再回遊戲，有時會變成「你好你好你好」。啟動器從 v0.1.34 起針對這個版本修正了重複組字。

候選字視窗還開著時，按 Enter 會先選字。字下方還有底線時，再按一次確認組字。等底線消失後按 Enter，才會送出聊天訊息。

這項修正適用於 **CrossOver 26.3.0.39832**。第一次開啟時，啟動器會在使用者的快取裡準備台服使用的 Wine 副本，之後會沿用。其他 CrossOver 版本會使用原本的輸入元件。如需比較更新前後的情況，關閉遊戲與 Nexon 後執行 `open -n "/Applications/瑪奇 Mobile 啟動.app" --args --no-zhuyin`，即可在這次啟動使用原本的元件。

若更新後仍會重複，請附上 macOS 版本、Mac 型號與晶片、更新前後的 CrossOver 完整版本號、啟動器版本、輸入法全名，以及從打字到發生重複的按鍵順序。例如打了哪個詞、用數字鍵或 Enter 選字、有沒有切到其他視窗，以及最後聊天欄出現幾份。截圖請遮蔽角色與帳號資訊。

### 打字後按 Enter 沒反應，切到桌面再回來才正常

先依上方步驟更新 CrossOver，並確認選字和組字都已完成。如果在 **CrossOver 26.3.0.39832** 還需要切到桌面才能送出，請從「瑪奇 Mobile 啟動」重開原容器。這個版本的台服遊戲主視窗仍在前景、卻持續失去 Windows 鍵盤焦點時，啟動器附帶的 `MabinogiFocus.exe` 會在原容器內嘗試恢復焦點。已經被忽略的按鍵不會重送，請稍等約一秒再按 Enter。其他 CrossOver 版本會使用自己的鍵盤焦點處理。

修復程式只處理遊戲主視窗沒有焦點的情況，不會切換輸入法、讀取打字內容或模擬按鍵。它會隨遊戲結束。如果仍能打字、只有 Enter 沒反應，請回報使用的輸入法、切到 ABC 後是否仍會發生，以及是無法確認選字還是無法送出訊息。如需暫停修復以便比對，完全退出後執行 `open -n "/Applications/瑪奇 Mobile 啟動.app" --args --no-focus-recovery`，只影響這次啟動。

### 影片相容設定

CrossOver 26.3 讀取部分 466×310 技能影片時，NV12 亮度資料每列包含 2 個填補位元組。影片處理器以 466 位元組讀取 468 位元組的資料列，畫面就會逐列錯位。自 v0.1.32 起，若來源提供相同尺寸、相同幀率且每列緊密排列的 YUY2 格式，啟動器隨附的 Media Foundation 讀取器會優先使用它。其餘影片保留原本的格式選擇順序。

影片修正只在選定容器的 `windows/system32` 安裝 `mfplat.dll` 和 `mfreadwrite.dll`，保留首次備份 `*.mabinogi-original.dll`，並在 `cxbottle.conf` 設定 `WINEDLLOVERRIDES=mfplat,mfreadwrite=n`。舊版已寫入 CrossOver 共用目錄的影片 DLL 會留在原處，新版從容器載入。

## 移除、備份與管理

- **移除**。打開 DMG，連按兩下「解除安裝.command」：它會還原網路相容設定與原本的 Nexon 登入連結處理程式，並把 App 移到垃圾桶。CrossOver 容器、Nexon 登入資料和遊戲檔案會保留。
- App 會設定全機的 TCP 收送緩衝區，處理某些 CrossOver 環境的 Nexon 下載驗證問題，並降低其他玩家與場景同步偏慢的情況。這項設定以開機項目維持，需要一次 Mac 管理員驗證。[Wine 網路說明](https://github.com/zeromq/libzmq/blob/master/INSTALL)
- 自動更新時，舊版 App 會暫存在同一資料夾的隱藏資料夾 `.mabinogi-update.*`，下次開啟時自動清除。
- ZIP 版與 Homebrew 已停止更新，請改用 DMG（見[專案首頁](../README.md#從-zip-或-homebrew-版改用-dmg)）。

## 開發

建置需要 Apple Command Line Tools、MinGW-w64 和 Bison 3 以上。使用 Homebrew 時，可執行 `brew install mingw-w64 bison`。首次建置會下載並核對 [Wine 11.0](https://github.com/wine-mirror/wine/tree/wine-11.0) 和 [Furkan Doğan 的共享材質修正](https://github.com/FurkanDGN/wine-mfplat-shared-textures/tree/abb03c69f917fed9df342c9bd9f73cf53e9027b0)，套用本專案的 [NV12 修正](../media/mfreadwrite-padded-nv12.patch)。[建置腳本](../media/build.sh) 會在 `Support/media/` 快取結果，原始碼版本、補丁或檔案校驗值變動時會重新建置。

```sh
bash build.sh
python3 test.py 'dist/瑪奇 Mobile 啟動.app'
```

安裝 CrossOver 後，可執行 `bash input/test-focus.sh 'dist/瑪奇 Mobile 啟動.app'`。測試使用獨立的臨時容器和 Win32 測試視窗，驗證停用輸入框後 Enter 變成系統按鍵、切換視窗後恢復，以及修復程式在不切換視窗時的效果。這項測試不需登入遊戲，也無法涵蓋所有輸入法的選字行為。

聊天輸入元件會從 CodeWeavers 公開的 CrossOver 26.3.0 原始碼建置。原始碼來源、重建方式和臨時容器的組字測試請見[繁體注音輸入元件](../input/zhuyin/BUILDING.md)。

若已安裝 CrossOver 和支援 libx264 的 FFmpeg，可執行 `bash media/test-video.sh 'dist/瑪奇 Mobile 啟動.app'`。測試會建立臨時容器，用 466×310、1280×852 和 480×270 三種無聲黑白條紋影片，逐列檢查影格位置及 DXGI 共享控制代碼。測試不需登入遊戲。

本機建置可設定 `MABINOGI_ICON_PATH` 指定 `.icns` 圖示。建置發行版（設定 `MABINOGI_DMG_PATH`）時若未指定，會自動下載台灣 App Store 目前的瑪奇 Mobile 圖示，內建到 App 並設為 DMG 卷宗圖示。回報問題時請附 macOS 和 CrossOver 版本，以及出錯的步驟。請遮蔽帳號和登入資訊。

### 發布新版本

1. 把 `Info.plist` 的 `CFBundleShortVersionString` 改成新版本（例如 `0.1.30`），`CFBundleVersion` 加一。
2. 建置 App 與 DMG。首次建置需連線取得上述原始碼。

   ```sh
   out="$(mktemp -d)"; MABINOGI_DMG_PATH="$out/release" bash build.sh "$out"
   ```

3. 在 GitHub 建立 Release，標籤必須是 `v` 加上同一個版本號（例如 `v0.1.34`），不要勾選 pre-release。上傳安裝用的 `MabinogiMobileMac.dmg` 與 `SHA256SUMS.txt`，檔名不可更改。另附本版輸入元件的 `Mabinogi-Wine-IME-source.tar.gz`。Release 說明會顯示在使用者的更新視窗。

   說明先寫這一版改了什麼，再依新到舊列出前兩個正式版各自的變更，每段標上版本號。最後另起一行貼上完整網址 `https://github.com/kimi7011/mabinogi-mobile-macos/releases`，舊版啟動器也能顯示，方便使用者查更早的版本。

4. 發布後，已安裝的使用者下次開啟 App（最多每小時檢查一次）就會看到更新提示。
