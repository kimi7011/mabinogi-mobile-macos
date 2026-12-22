# 瑪奇 Mobile 台服 Mac 啟動器

用 CrossOver 在 Apple 晶片 Mac 玩台服。完成首次設定後，點「瑪奇 Mobile 啟動」就能開遊戲。圖形、課金網頁、技能示範與宣傳影片、角色載入與其他玩家顯示等相容設定，每次啟動都會自動套用。

**[下載最新版 DMG](https://github.com/kimi7011/mabinogi-mobile-macos/releases/latest/download/MabinogiMobileMac.dmg)**

## 第一次安裝

1. [下載並開啟 CrossOver](https://www.codeweavers.com/crossover/download-links)，選擇試用或啟用授權。建議使用 macOS 14 或更新版本。
2. [下載台灣版 Nexon Launcher](https://download.nxfs.nexon.com/download-launcher?file=NexonLauncherSetup_TW.exe)。在 CrossOver 選「安裝 → 安裝未列出的應用程式」，選取安裝檔，建立專用的 **Windows 10 64 位元容器**。等 Nexon Launcher 完成首次更新後關閉它，再做下一步。[CrossOver 圖文指南](https://support.codeweavers.com/getting-started/installing-an-unlisted-application)
   - **容器安裝到一半就卡住**。在 Dock 上對 Nexon Launcher 的圖示按右鍵，選「結束」，等 CrossOver 完成安裝即可。
   - 若更新完成後視窗仍是透明的，參考[關閉透明視窗的步驟](docs/advanced.md#nexon-launcher-開啟後是透明視窗)。
3. 打開下載的 DMG，把「瑪奇 Mobile 啟動」拖到「應用程式」，再從「應用程式」開啟。
4. macOS 若顯示「無法打開」或「無法驗證開發者」，按「完成」，到「系統設定 → 隱私權與安全性」，找到「瑪奇 Mobile 啟動」並選「強制打開」。這只需要做一次。[Apple 支援](https://support.apple.com/zh-tw/102445)
5. 第一次開啟時依畫面完成：輸入一次管理員密碼套用網路相容設定、選擇容器、允許處理 Nexon 登入連結，然後登入 Nexon 並下載遊戲。

## 第一次進入遊戲

第一次進入遊戲時要先建置繪圖引擎，載入時間會比平常長，請等它完成。

- **一開遊戲就閃退**。在 CrossOver 選取安裝瑪奇的容器，按「結束所有應用程式」，再從「瑪奇 Mobile 啟動」重新進入遊戲。
- **建置繪圖引擎時閃退**。先重開遊戲。若又閃退，回到 CrossOver 選取同一個容器，取消勾選「高解析度模式」，確認「圖形」已設為 **DXMT**，再重開遊戲。

之後直接開啟「應用程式」裡的 **「瑪奇 Mobile 啟動」**。Nexon 若要求重新登入或下載更新，依它的畫面完成即可。

如果只是要重開遊戲，退出瑪奇後讓 Nexon 繼續縮在 Dock 就好。再開「瑪奇 Mobile 啟動」時，就不用等 Nexon 重新載入。

[背景節能](docs/advanced.md#背景節能)預設開啟。在支援的 CrossOver 26.3.0.39832 和 DXMT 環境，切到其他 App 約 15 秒後，遊戲會降到約 30 FPS，切回遊戲即解除限制。全程 30 FPS 仍需自行開啟。

## 自動更新

每次開啟時（最多每小時一次）會檢查 GitHub 上的最新版本。有新版時，更新視窗會列出最近三個正式版的變更。按「立即更新」即可自動下載、核對 SHA-256、替換並重新開啟，也可以選「稍後」或「略過此版本」。CrossOver 容器、登入與設定都會保留。[完整版本更新紀錄](https://github.com/kimi7011/mabinogi-mobile-macos/releases)

## 常見問題

**重新登入 Mac 後出現 CrossOver 結束代碼 1**。若確認是上一個登入階段的 Wine 同步服務失效，啟動器會等舊程序退出後自動重試一次。[其他原因和手動處理方式](docs/advanced.md#重新登入-mac-後出現-crossover-結束代碼-1)

**Dock 圖示變大或多出 rpcss.exe**。請先更新「瑪奇 Mobile 啟動」。退出遊戲，等 Nexon 下載或更新完，在 CrossOver 選取瑪奇容器，按「結束所有應用程式」後重開啟動器。[為什麼換回舊版也一樣？](docs/advanced.md#dock-圖示異常)

**聊天欄按 Enter 沒反應，或注音選字後文字重複**。有玩家更新 CrossOver 後就恢復正常。遇到時先關閉遊戲與 Nexon Launcher，在 CrossOver 選單按「檢查更新」，更新後從「瑪奇 Mobile 啟動」重開原本的容器。[繁體注音與 Enter 說明](docs/advanced.md#繁體注音選字後聊天欄重複出現同一段文字)

[疑難排解與移除](docs/advanced.md) · [SHA-256](https://github.com/kimi7011/mabinogi-mobile-macos/releases/latest/download/SHA256SUMS.txt) · [回報問題](https://github.com/kimi7011/mabinogi-mobile-macos/issues)

## 從 ZIP 或 Homebrew 版改用 DMG

ZIP 安裝包與 Homebrew 已停止更新。關閉遊戲與 Nexon Launcher 後，照上面的第 3 步安裝 DMG 版。DMG 版第一次在「應用程式」開啟時，會把個人「應用程式」資料夾（`~/Applications`）裡的舊版移到垃圾桶，原本的容器、登入和網路設定都會沿用。Homebrew 使用者可再執行 `brew uninstall --cask kimi7011/mabinogi-mobile-macos/mabinogi-mobile-macos` 清除紀錄。

社群製作的啟動工具，採用 [MIT 授權](LICENSE)。
