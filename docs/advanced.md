# 疑難排解與維護

首次安裝請看 [專案首頁](../README.md)。

## 安裝或開啟失敗

- **macOS 擋下首次開啟**。若已確認下載來源與 SHA-256，先嘗試開啟 App。看到「未打開」時選「完成」，前往「系統設定 → 隱私權與安全性」，找到「瑪奇 Mobile 啟動」並選「強制打開」。系統可能會再次詢問是否打開，並要求管理員驗證。之後由 App 自動更新的版本不會再出現這個提示。[Apple 支援](https://support.apple.com/zh-tw/102445)
- **直接在 DMG 視窗裡開啟**。App 會詢問是否安裝到「應用程式」並自動重新開啟；也可以自己拖到「應用程式」後再開啟。
- **網路相容設定的管理員驗證取消了或失敗**。重新開啟「瑪奇 Mobile 啟動」會再詢問一次。若驗證成功但仍提示未生效，請重新開機後再開啟。
- **找不到容器**。請先在 CrossOver 給台灣版 Nexon Launcher 建立專用的 Windows 10 64 位元容器。容器放在外接磁碟時，先掛載磁碟，並依 macOS 提示允許存取卸除式卷宗。
- **App 圖示是空白的**。官方圖示會在第一次開啟時從台灣 App Store 下載並套用；當時沒有網路的話，下次開啟會再試。[台灣 App Store](https://apps.apple.com/tw/app/id6759030432)
- **自動更新失敗**。可以先用目前版本繼續遊玩，或從 [GitHub Releases](https://github.com/kimi7011/mabinogi-mobile-macos/releases/latest) 下載新版 DMG，拖到「應用程式」取代舊版。App 放在無法寫入的資料夾時無法自動更新。

## Nexon Launcher 開啟後是透明視窗

從 CrossOver 的 Nexon 捷徑開啟時，可能先看到「Loading Nexon Launcher」，接著視窗變透明。舊視窗還在時，Nexon 會把第二次啟動交給同一個程序，這時再點一次也可能仍然透明。

1. 等官方安裝或更新完成，開啟個人「應用程式」裡的「瑪奇 Mobile 啟動」，選取同一個容器。若工具辨識出舊的 Nexon 視窗，依提示正常重新開啟。若仍在下載或更新，請選「稍後」。
2. 若沒有出現重開提示，或舊視窗沒有回應，待下載與更新結束後，在 CrossOver 選取**瑪奇專用容器**，使用「Quit All Applications」。若仍無回應，確認該容器內的工作都已結束，再使用「Force Quit」。然後從「瑪奇 Mobile 啟動」開啟。[CrossOver 使用者指南](https://support.codeweavers.com/user-guides/crossover-mac-user-guide)
3. 若仍然透明，請附上 macOS 版本、Mac 型號、CrossOver 版本，以及從哪個入口開啟。截圖請遮蔽登入資訊。

## 登入、更新與圖形

- 首次開啟可能會詢問是否由此 App 處理 Nexon 登入連結。若 Nexon 或 Facebook 要求額外驗證，切回原本的 Nexon 視窗完成。
- 遊戲更新卡住時，在原容器中完全關閉遊戲與 Nexon Launcher，再從官方 Nexon Launcher 完成更新。
- 從「瑪奇 Mobile 啟動」進入台服後，遊戲結束時會自動關閉已辨識的 Nexon Launcher。這項清理適用於瑪奇專用容器，會先正常要求退出，再處理仍卡住的視窗。
- 此工具會在相容的 Apple 晶片 Mac 和 CrossOver 上，為選定的瑪奇容器套用 DXMT。請使用專用容器，因為容器內其他 Windows 程式也會使用該圖形設定。[CodeWeavers 圖形設定](https://support.codeweavers.com/miscellanous/advanced-settings-in-crossover-mac-26)
- 要重新選擇容器，先關閉遊戲與 Nexon，再執行 `open -n "/Applications/瑪奇 Mobile 啟動.app" --args --choose-bottle`。
- **其他玩家很久才出現**。先確認網路相容設定已升級到同時調大 TCP 接收緩衝區：`sysctl -n net.inet.tcp.recvspace` 應顯示 `1300000`。若仍是 `131072`，重新開啟「瑪奇 Mobile 啟動」並完成管理員驗證。Wi‑Fi 可暫時關閉 AirDrop／Handoff／AirPlay 接收器，或改用有線網路再比較。
- **商城課金按「繼續購買」後全白**。結帳會從 `tw.nexon.com/checkout` 轉到 MyCard（`mycard520.com.tw`），但 Wine 的 crypt32 無法建出 MyCard 的 TWCA 憑證鏈，CEF 回報 `ERR_CERT_AUTHORITY_INVALID`，頁面沒有載入所以全白（與 DXMT 無關，維持 **`CX_GRAPHICS_BACKEND=dxmt`** 即可）。啟動器的 `cefhelper` wrapper 會加上 `--ignore-certificate-errors-spki-list`，只放行 TWCA SSL Certification Authority／TWCA CYBER Root CA G3 兩把 CA 公鑰；另會補齊 `Vuplex WebView.exe`、`WineBrowser`→macOS `open`。若 TWCA 日後換發中繼憑證導致再次全白，需更新 `cefhelper-wrapper.c` 裡的 SPKI 雜湊。
- **其他玩家仍很慢才出現／幾乎不顯示**。啟動器會把遊戲 `boot.config` 的 `max-chunks-per-shader` 從官方手機向預設 `2` 調高（依記憶體；16GB 約為 `16`），並加上 `job-worker-count`／`gpu-skinning`，加速著色器與角色模型載入。請完全退出遊戲後用「瑪奇 Mobile 啟動」重開。仍可確認 TCP：`sysctl -n net.inet.tcp.sendspace net.inet.tcp.recvspace` 應為 `1300000`。遊戲內「其他玩家顯示」請勿開到最低；圖形設定裡 `OtherPlayerDensity` 建議維持較高。
- **寬闊地圖上其他玩家只剩名字、很久或完全不出現人物**。根因是 Wine 的 `K32GetProcessMemoryInfo` 不填 `PROCESS_MEMORY_COUNTERS_EX.PrivateUsage`，Unity 的「System Used Memory」讀到堆疊殘值，遊戲誤判記憶體壓力為 Severe／Critical（PC 門檻約為系統記憶體減 400MB），便停止把周圍玩家升級為完整模型（Windows／VM 正常）。啟動器會在容器與 CrossOver 的 Wine `x86_64-windows` 修補 `kernelbase.dll`，讓 `cb>=0x50` 時把 `WorkingSetSize` 寫入 `PrivateUsage`（原檔另存 `kernelbase.mabinogi-original.dll`）；只比對已知 CrossOver 版本的位元組，不符就略過，不修改遊戲檔案。CrossOver 升級後重開啟動器會再套用；若新版 CrossOver 不再吻合，需更新 `NexonBridge.swift` 的 `BottleProcessMemory` 樣式。
- **主畫面綠框宣傳（如「挑戰全新的深淵」）空白**。兩層原因：（1）`VideoClips/Trailers@zh/*.mp4.downloading` 下載中斷時遊戲不播放；（2）在 DXMT 下 Unity VideoPlayer 的 Media Foundation 影格無法分享（`GetSharedHandle` 為空）會整格透明。啟動器會續傳卡住的預告片，並把已驗證的 `mfplat`／`mfreadwrite` 裝進容器 **與 CrossOver 的 Wine `x86_64-windows`**（遊戲實際從此載入；原檔另存 `*.mabinogi-original.dll`），並在 `cxbottle.conf` 寫入 `WINEDLLOVERRIDES=mfplat,mfreadwrite=n`。請在 CrossOver 對該容器按「結束所有應用程式」後，再用「瑪奇 Mobile 啟動」重開。CrossOver 升級可能還原 Wine DLL，重開啟動器會再套用。

## 移除、備份與管理

- **移除**。打開 DMG，連按兩下「解除安裝.command」：它會還原網路相容設定與原本的 Nexon 登入連結處理程式，並把 App 移到垃圾桶。CrossOver 容器、Nexon 登入資料和遊戲檔案會保留。
- App 會設定全機的 TCP 收送緩衝區，處理某些 CrossOver 環境的 Nexon 下載驗證問題，並降低其他玩家與場景同步偏慢的情況。這項設定以開機項目維持，需要一次 Mac 管理員驗證。[Wine 網路說明](https://github.com/zeromq/libzmq/blob/master/INSTALL)
- 自動更新時，舊版 App 會暫存在同一資料夾的隱藏資料夾 `.mabinogi-update.*`，下次開啟時自動清除。
- ZIP 版與 Homebrew 已停止更新，請改用 DMG（見[專案首頁](../README.md#從-zip-或-homebrew-版改用-dmg)）。

## 開發

在裝有 Apple Command Line Tools 的 Mac 上執行：

```sh
bash build.sh
python3 test.py 'dist/瑪奇 Mobile 啟動.app'
```

本機建置可設定 `MABINOGI_ICON_PATH` 指定 `.icns` 圖示。建置發行版（設定 `MABINOGI_DMG_PATH`）時若未指定，會自動下載台灣 App Store 目前的瑪奇 Mobile 圖示，內建到 App 並設為 DMG 卷宗圖示。回報問題時請附 macOS 和 CrossOver 版本，以及出錯的步驟。請遮蔽帳號和登入資訊。

### 發布新版本

1. 把 `Info.plist` 的 `CFBundleShortVersionString` 改成新版本（例如 `0.1.30`），`CFBundleVersion` 加一。
2. 建置 App 與 DMG（`Support/` 內的 DLL 不在 git 中，需在已有這些檔案的 Mac 上建置）：

   ```sh
   out="$(mktemp -d)"; MABINOGI_DMG_PATH="$out/release" bash build.sh "$out"
   ```

3. 在 GitHub 建立 Release，標籤必須是 `v` 加上同一個版本號（例如 `v0.1.30`），不要勾選 pre-release。上傳 `MabinogiMobileMac.dmg` 與 `SHA256SUMS.txt` 兩個檔案，檔名不可更改。Release 說明會顯示在使用者的更新視窗。
4. 發布後，已安裝的使用者下次開啟 App（最多每小時檢查一次）就會看到更新提示。
