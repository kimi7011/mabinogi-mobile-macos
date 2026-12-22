# 繁體注音、Dock 與影片相容元件

使用 CodeWeavers 公開的 CrossOver 26.3.0 Wine 原始碼。注音修正處理輸入焦點、組字完成、取消與 Enter 按鍵。Dock 修正在 Nexon 主視窗縮小前收起程式圖示，由 macOS 保留可還原的視窗縮圖，並避免 `rpcss.exe` 取得獨立圖示。啟動器會從已安裝的 CrossOver 補齊本機副本需要的圓角遮罩。Wine 依 LGPL 2.1 或更新版本提供，完整授權見 `wine/COPYING.LIB`。[CrossOver 原始碼](https://www.codeweavers.com/crossover/source)

還原視窗時，台服遊戲原本的外框尺寸若與 macOS 內容區和目前的視窗邊框吻合，會沿用這個尺寸，避免每次從 Dock 還原都少一截。這項修正隨 `winemac.so` 一起建置，只作用於台服主程式的 Unity 一般視窗。

背景節能也使用 `winemac.so`。`crossover-26.3-frames.patch` 在 `WineMetalLayer` 取得下一幀前，檢查啟動器是否持有這個遊戲程序專屬的 `.reduced` 排他鎖。檔名與 `GameSchedulingLocks` 共用 PID 和程序啟動時間。持鎖時，僅讓要求畫面的執行緒等到距離上一幀約 1/30 秒。釋放鎖後，下一次檢查即恢復正常。殘留檔案及操作工具的共用鎖都不會觸發限幀。

影片解碼器可能同時列出多種可用格式。影片修正讓 Wine 等格式確認後才讀取影格資訊，避免觸發 `gst_video_info_from_caps` 的檢查。只會在 CrossOver 26.3.0.39832 且原始元件校驗值相符時，替換啟動器本機副本裡的 `winegstreamer.so`。

從專案根目錄執行 `bash input/zhuyin/build.sh` 會下載並核對原始碼、套用修正，然後將 `imm32.dll`、`winemac.so` 和 `winegstreamer.so` 放在 `Support/ime`。若已下載官方壓縮檔，可將 `CROSSOVER_SOURCE_ARCHIVE` 設成其完整路徑。

GitHub Release 內的 `Mabinogi-Wine-IME-source.tar.gz` 包含已套用修正的完整 Wine 原始碼。準備 Xcode Command Line Tools、Bison 3、Flex、MinGW-w64 和 zstd，以 Bash 執行以下步驟。隨附的 `gstreamer-sdk.sh` 從 conda-forge 下載並核對 macOS x86_64 的 GStreamer 1.24.4 與 GLib 2.78.4 開發檔案，僅用於編譯和連結。執行時使用 CrossOver 隨附的函式庫。

```sh
src="$(cd wine && pwd)"
mkdir tools mac
cd tools
export PATH="$(brew --prefix bison)/bin:$PATH"
"$src/configure" --enable-archs=x86_64 --without-x --without-freetype --disable-tests
make -j6 dlls/imm32/x86_64-windows/imm32.dll
SOURCE_DATE_EPOCH=1796983498 x86_64-w64-mingw32-strip --strip-debug \
    -o ../imm32.dll dlls/imm32/x86_64-windows/imm32.dll
cd ../mac
source ../gstreamer-sdk.sh
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
ac_cv_lib_soname_MoltenVK=libMoltenVK.dylib \
CC="$(xcrun -f clang) -arch x86_64 -mmacosx-version-min=12.0" \
CXX="$(xcrun -f clang++) -arch x86_64 -mmacosx-version-min=12.0" \
    "$src/configure" --build="$(uname -m)-apple-darwin" --host=x86_64-apple-darwin \
    --with-wine-tools="$(cd ../tools && pwd)" --enable-archs=x86_64 --without-x --without-freetype --disable-tests --with-gstreamer
make -j6 dlls/winemac.drv/winemac.so dlls/winegstreamer/winegstreamer.so
cp dlls/winemac.drv/winemac.so dlls/winegstreamer/winegstreamer.so ../
codesign --force --sign - --timestamp=none ../winemac.so
codesign --force --sign - --timestamp=none ../winegstreamer.so
```

從專案發行時，可將 `IME_SOURCE_OUTPUT` 設成 `Mabinogi-Wine-IME-source.tar.gz` 的完整輸出路徑，再執行建置腳本，一併匯出對應原始碼。

### 測試組字與 Enter

在 CrossOver 26.3.0.39832 用啟動器開過遊戲後，將快取副本裡 `bin/wine` 的完整路徑傳給 `bash input/test-zhuyin.sh`。副本位於 `~/Library/Caches/io.github.kimi7011.mabinogi-mobile-macos/wine-ime/` 下。CrossOver 裝在其他位置時，可用 `CROSSOVER_APP` 指定 App 路徑。

腳本會分別建立兩個臨時容器，對照原版與修正版失去焦點後收到幾次組字結果，也會檢查「哈哈」這類正常疊字和 Enter 按鍵。若在另一台 Mac 編譯好 `check-ime.exe`，可以把它的路徑當作第二個參數傳入。
