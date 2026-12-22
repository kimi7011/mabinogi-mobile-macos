# 疑難排解與維護

第一次安裝或進遊戲時閃退，請先看[安裝與第一次進入遊戲](../README.md#第一次安裝)。

## 按了啟動後沒有視窗

先等約一分鐘。瑪奇專用容器裡如果只剩卡住的啟動程序，啟動器會自動重試一次。若 Dock 上有 Nexon 的視窗縮圖，點一下就能還原，看看是否需要登入或更新。

如果還是打不開，請依序做一次以下步驟。

1. 先退出遊戲，等 Nexon 下載或更新完成。
2. 在 CrossOver 選取**安裝瑪奇的容器**，按「結束所有應用程式」。這會一起關閉該容器內的程式。
3. 從「應用程式」裡的「瑪奇 Mobile 啟動」重新開啟。

## 重新登入 Mac 後出現 CrossOver 結束代碼 1

Mac 桌面意外結束後，上一個登入階段的 Wine 可能仍在背景執行，新的 Nexon 卻已無法連上原本的同步服務（MSync）。遇到這種情況，從「瑪奇 Mobile 啟動」開啟遊戲時，啟動器會核對錯誤訊息和容器。確認是瑪奇專用容器、只剩上次登入的已知背景程序時，會關閉該容器的舊 Wine 服務，等程序退出後自動重試一次。

升級啟動器後，即使新版已建立不同的 Wine 副本，仍會核對持有容器鎖的舊版副本。只有在啟動器的快取內，且 Wine 啟動程式、載入器和服務執行檔都與目前的 CrossOver 相符時，才會接受這份舊副本。

代碼 1 也可能有其他原因。若仍有遊戲視窗、正在更新，或無法確認舊程序的身分，啟動器會保留現況。請先確認外接磁碟已掛載且允許存取，再依[上面的步驟](#按了啟動後沒有視窗)重開該容器。無須刪除容器或重裝遊戲。

## Nexon Launcher 開啟後是透明視窗

先用「瑪奇 Mobile 啟動」開啟原本的容器，依提示重新開啟 Nexon。若正在下載或更新，選「稍後」。還是透明的話，照[上面的步驟](#按了啟動後沒有視窗)完整重開一次。

## Dock 圖示異常

瑪奇圖示變大或多出 `rpcss.exe`，建議先更新啟動器，再照[上面的步驟](#按了啟動後沒有視窗)完整重開一次。v0.1.35 和 v0.1.36 都可能缺少圖示的圓角遮罩，退回前一版也可能一樣。只換掉 App，原本縮在 Dock 的 Nexon 也還在執行。

在 CrossOver 26.3.0.39832，Nexon 縮小後會保留可點開的視窗縮圖。若開了「幕前調度」或把視窗縮到應用程式圖示，則依 Mac 的設定顯示。

## 繁體注音選字後，聊天欄重複出現同一段文字

**選字重複或按 Enter 沒反應，請先更新 CrossOver。** 有玩家更新後這兩個問題就一起解決了。關閉遊戲和 Nexon，在「CrossOver → 檢查更新」完成更新，再從「瑪奇 Mobile 啟動」開啟。

- 候選字還在時，Enter 會先選字。文字下方有底線時，再按一次確認組字。底線消失後按 Enter 才會送出。
- 若要切到桌面再回來才能送出，先等一秒再按 Enter。啟動器在 CrossOver 26.3.0.39832 會嘗試恢復鍵盤焦點。

## 安裝、更新與遊戲畫面

| 遇到的狀況 | 可以先這樣做 |
| --- | --- |
| 容器安裝卡在一半 | 在 Dock 對 Nexon 按右鍵選「結束」，等 CrossOver 完成安裝。 |
| macOS 顯示無法打開 | 確認下載來源後按「完成」，到「系統設定 → 隱私權與安全性」選「強制打開」。[Apple 說明](https://support.apple.com/zh-tw/102445) |
| 找不到容器 | 確認台灣版 Nexon 已裝在 Windows 10 64 位元容器。遊戲在外接磁碟時，先接好磁碟並允許存取。 |
| 網路設定未生效 | 重開啟動器並完成管理員驗證。仍有提示時，重新開機再試。 |
| 登入後沒反應 | 切回 Nexon 視窗，確認是否還要驗證帳號或允許開啟登入連結。 |
| 遊戲更新卡住 | 關閉遊戲與 Nexon，從原容器開啟 Nexon Launcher 完成更新。 |
| 啟動器更新失敗 | [下載最新 DMG](https://github.com/kimi7011/mabinogi-mobile-macos/releases/latest)，把 App 拖到「應用程式」取代舊版。 |
| 舊版提示無法複製 `kernelbase.dll` 到 `x86_64-windows` | 更新啟動器至 v0.1.39 或更新版本，完整退出遊戲和 Nexon 後再從啟動器開啟。無須更改 CrossOver.app 的權限。 |
| 其他玩家只剩名字或很慢才出現 | 確認遊戲裡的「其他玩家顯示」沒有調到最低，再從啟動器重開遊戲。 |
| 商城白畫面、技能影片歪斜或宣傳影片空白 | 確認圖形設為 **DXMT**，用最新版啟動器[完整重開一次](#按了啟動後沒有視窗)。 |

## 背景節能

從 v0.1.40 起，背景節能預設開啟，已手動關閉的設定會保留。在支援的 CrossOver 26.3.0.39832 和 DXMT 環境，當所選容器只有一個台服遊戲程序，切到其他 App 約 15 秒後，啟動器會把背景畫面限制在約 30 FPS。只調整遊戲索取下一幀的時間，保留音訊和整個遊戲的正常排程。切回遊戲或啟動器退出時會解除背景限制。若另行啟用了[全程 30 FPS 選項](#掛機記憶體和發熱)，前景仍會沿用該設定。首次套用新版圖形元件時，請先正常退出遊戲和 Nexon Launcher，再從啟動器開啟。

若縮到 Dock 後 macOS 仍把遊戲視為前景，只有在啟動器已具輔助使用權限，且能確認主視窗已最小化時才會降載。啟動器不會為此要求授權。支援協調排程的工具可在操作同一個遊戲時暫停背景節能。工具結束後會重新計時。

若無法使用專用的圖形元件，啟動器會保留原有節能方式。只有在背景連續 15 秒沒有音訊輸出且平均使用至少 150% CPU 時，才降低遊戲的排程優先權。此時讀取檔案和新連線可能變慢。啟動器約每秒向 Core Audio 查詢遊戲程序是否正在輸出音訊，不錄音。遊戲開始輸出音訊或系統無法提供狀態時，會在下一次檢查恢復正常排程。遊戲靜音後仍可能維持音訊串流，此時也會暫停降載。

要暫停背景節能，先正常退出遊戲和 Nexon，再在「終端機」執行需要的那一行。

```sh
# 只在這次開啟時暫停
open -n "/Applications/瑪奇 Mobile 啟動.app" --args -ReduceBackgroundGameLoad NO
# 從下次啟動起持續關閉
defaults write io.github.kimi7011.mabinogi-mobile-macos ReduceBackgroundGameLoad -bool false
# 清除手動選項，回到預設開啟
defaults delete io.github.kimi7011.mabinogi-mobile-macos ReduceBackgroundGameLoad
```

## 掛機、記憶體和發熱

掛機時可先把遊戲縮到 Dock。單純切到其他 App，遊戲視窗仍可能持續顯示。若「活動監視器 → 記憶體」的壓力持續偏高，請正常退出遊戲。縮小視窗未必會釋放先前累積的用量。

遊戲主視窗顯示在螢幕上時，啟動器約每分鐘在本機讀取一次 WindowServer 的 `top MEM`。若用量達 4 GiB，最近約 5 分鐘增加至少 1 GiB，且中段前後各增加至少 128 MiB，這次遊戲會提醒一次。視窗離開螢幕、程序更換或取樣中斷會重新計算。這是整個桌面的數值，其他 App 也會影響結果。提醒不會自動縮小視窗或退出遊戲，也不會儲存、上傳讀值。

若在前景也想降低負載，可以選擇全程限制為 30 FPS，動作可能較不流暢。先正常退出遊戲，等下載完成後結束 Nexon Launcher，再執行下方指令。設定只針對該次 Nexon 啟動的台服瑪奇，沿用已在執行的 Nexon 時，會沿用它啟動時的設定。要回到原本的幀率，請退出兩者後照平常方式開啟。

```sh
open -n "/Applications/瑪奇 Mobile 啟動.app" --args -LimitGameTo30FPS YES
```

此選項預設關閉，需要支援 `d3d11.preferredMaxFrameRate` 的 DXMT。若已在環境或容器自訂 `DXMT_CONFIG`、`DXMT_CONFIG_FILE`，或遊戲目錄有 `dxmt.conf`，會保留原設定。實際幀率視場景和顯示器而定。若這次不需要 WindowServer 提醒，可在啟動時加入 `--args -DisableWindowServerWarning YES`。

## 回報問題

[開新 issue](https://github.com/kimi7011/mabinogi-mobile-macos/issues/new) 時，請附上 Mac 型號與晶片、macOS、CrossOver 完整版本號、啟動器版本，以及操作到哪一步出問題。截圖請遮住帳號與角色資料。

- **啟動慢或 Dock 圖示異常**，請記錄從按下啟動到 Nexon 和遊戲畫面各等了多久，並把滑鼠移到圖示上，截下顯示的名稱。
- **聊天打字異常**，請附上輸入法、打了哪些字、如何選字、切到 ABC 後 Enter 能否送出。

## 移除、備份與管理

打開 DMG，連按兩下「解除安裝.command」。它會把 App 移到垃圾桶，還原網路設定和原本的 Nexon 登入連結處理程式。容器、登入資料和遊戲檔案都會保留。[舊版 ZIP 或 Homebrew 轉用 DMG](../README.md#從-zip-或-homebrew-版改用-dmg)

<details>
<summary>重新選擇容器、暫停輸入修正及檢查設定</summary>

先退出遊戲和 Nexon，在「終端機」執行需要的那一行。

```sh
# 重新選擇容器
open -n "/Applications/瑪奇 Mobile 啟動.app" --args --choose-bottle
# 這次使用 CrossOver 原本的注音處理
open -n "/Applications/瑪奇 Mobile 啟動.app" --args --no-zhuyin
# 這次暫停 Enter 焦點修正
open -n "/Applications/瑪奇 Mobile 啟動.app" --args --no-focus-recovery
```

啟動器會透過開機項目設定全機的 TCP 收送緩衝區。執行 `sysctl -n net.inet.tcp.sendspace net.inet.tcp.recvspace` 可以確認數值，預設各為 `1300000`。

DXMT 會套用到整個容器。影片元件在容器的 `windows/system32`，首次備份為 `*.mabinogi-original.dll`。啟動器也會調整遊戲的 `boot.config` 和網頁相容元件。

其他玩家顯示修正只會寫入所選容器及啟動器專用的 Wine 副本。容器的 `windows/system32` 首次套用時會保留 `kernelbase.mabinogi-original.dll`。啟動器從 CrossOver.app 讀取相容的 Wine 元件，在 `~/Library/Caches/io.github.kimi7011.mabinogi-mobile-macos/wine-ime/` 建立副本，檢查 `kernelbase.dll` 後才啟用。副本損壞時會重新建立。舊版曾在 CrossOver.app 內留下的檔案會維持原樣。

</details>

## 開發

建置需要 Apple Command Line Tools、MinGW-w64、Bison 3 以上和 zstd。使用 Homebrew 時，可執行 `brew install mingw-w64 bison zstd`。首次建置會下載並核對 [Wine 11.0](https://github.com/wine-mirror/wine/tree/wine-11.0) 和 [Furkan Doğan 的共享材質修正](https://github.com/FurkanDGN/wine-mfplat-shared-textures/tree/abb03c69f917fed9df342c9bd9f73cf53e9027b0)，套用本專案的 [NV12 修正](../media/mfreadwrite-padded-nv12.patch)。[建置腳本](../media/build.sh) 會在 `Support/media/` 快取結果，原始碼版本、補丁或檔案校驗值變動時會重新建置。

```sh
bash build.sh
python3 test.py 'dist/瑪奇 Mobile 啟動.app'
```

安裝 CrossOver 後，可執行 `bash input/test-focus.sh 'dist/瑪奇 Mobile 啟動.app'`。測試使用獨立的臨時容器和 Win32 測試視窗，驗證停用輸入框後 Enter 變成系統按鍵、切換視窗後恢復，以及修復程式在不切換視窗時的效果。這項測試不需登入遊戲，也無法涵蓋所有輸入法的選字行為。

執行 `bash input/test-restore.sh 'dist/瑪奇 Mobile 啟動.app'` 可測試從 Dock 還原後的視窗尺寸。測試需要輔助使用權限，會在臨時容器中開啟測試視窗，比對連續還原、調整大小後再還原，以及其他程式的對照結果。

[注音、Dock 與影片相容元件](../input/zhuyin/BUILDING.md) 使用 CodeWeavers 公開的 CrossOver 26.3.0 原始碼建置。

若已安裝 CrossOver 和支援 libx264 的 FFmpeg，可執行 `bash media/test-video.sh 'dist/瑪奇 Mobile 啟動.app'`。測試使用臨時容器和五種尺寸的黑白條紋影片，檢查影格位置、DXGI 共享材質和 GStreamer 錯誤，不需登入遊戲。

本機建置可設定 `MABINOGI_ICON_PATH` 指定 `.icns` 圖示。建置發行版（設定 `MABINOGI_DMG_PATH`）時若未指定，會自動下載台灣 App Store 目前的瑪奇 Mobile 圖示，內建到 App 並設為 DMG 卷宗圖示。回報問題時請附 macOS 和 CrossOver 版本，以及出錯的步驟。請遮蔽帳號和登入資訊。

### 發布新版本

1. 把 `Info.plist` 的 `CFBundleShortVersionString` 改成新版本，`CFBundleVersion` 加一。
2. 建置 App 與 DMG。首次建置需連線取得上述原始碼。

   ```sh
   out="$(mktemp -d)"
   mkdir -p "$out/release"
   IME_SOURCE_OUTPUT="$out/release/Mabinogi-Wine-IME-source.tar.gz" \
       MABINOGI_DMG_PATH="$out/release" bash build.sh "$out"
   (cd "$out/release" && shasum -a 256 MabinogiMobileMac.dmg Mabinogi-Wine-IME-source.tar.gz > SHA256SUMS.txt)
   ```

3. 在 GitHub 建立 Release，標籤必須是 `v` 加上同一個版本號（例如 `v0.1.34`），不要勾選 pre-release。上傳安裝用的 `MabinogiMobileMac.dmg` 與 `SHA256SUMS.txt`，檔名不可更改。另附本版 Wine 相容元件的 `Mabinogi-Wine-IME-source.tar.gz`。Release 說明會顯示在使用者的更新視窗。

   說明先寫這一版改了什麼，再依新到舊列出前兩個正式版各自的變更，每段標上版本號。最後另起一行貼上完整網址 `https://github.com/kimi7011/mabinogi-mobile-macos/releases`，舊版啟動器也能顯示，方便使用者查更早的版本。

4. 發布後，已安裝的使用者下次開啟 App（最多每小時檢查一次）就會看到更新提示。
