# 繁體注音輸入元件

正式版使用 CodeWeavers 公開的 CrossOver 26.3.0 Wine 原始碼。兩份修正檔處理輸入焦點、組字完成、取消與 Enter 按鍵。Wine 依 LGPL 2.1 或更新版本提供，完整授權見 `wine/COPYING.LIB`。[CrossOver 原始碼](https://www.codeweavers.com/crossover/source)

從專案根目錄執行 `bash input/zhuyin/build.sh` 會下載並核對原始碼、套用修正，然後將 `imm32.dll` 放在 `Support/ime`。若已下載官方壓縮檔，可將 `CROSSOVER_SOURCE_ARCHIVE` 設成其完整路徑。

GitHub Release 內的 `Mabinogi-Wine-IME-source.tar.gz` 包含已套用修正的完整 Wine 原始碼。準備 Xcode Command Line Tools、Bison 3、Flex 和 MinGW-w64，解壓縮後可以直接建置。

```sh
cd wine
export PATH="$(brew --prefix bison)/bin:$PATH"
./configure --enable-archs=x86_64 --without-x --without-freetype --disable-tests
make -j6 dlls/imm32/x86_64-windows/imm32.dll
SOURCE_DATE_EPOCH=1796983498 x86_64-w64-mingw32-strip --strip-debug \
    -o ../imm32.dll dlls/imm32/x86_64-windows/imm32.dll
```

從專案發行時，可將 `IME_SOURCE_OUTPUT` 設成 `Mabinogi-Wine-IME-source.tar.gz` 的完整輸出路徑，再執行建置腳本，一併匯出對應原始碼。

### 測試組字與 Enter

在 CrossOver 26.3.0.39832 用啟動器開過遊戲後，將快取副本裡 `bin/wine` 的完整路徑傳給 `bash input/test-zhuyin.sh`。副本位於 `~/Library/Caches/io.github.kimi7011.mabinogi-mobile-macos/wine-ime/` 下。CrossOver 裝在其他位置時，可用 `CROSSOVER_APP` 指定 App 路徑。

腳本會分別建立兩個臨時容器，對照原版與修正版失去焦點後收到幾次組字結果，也會檢查「哈哈」這類正常疊字和 Enter 按鍵。若在另一台 Mac 編譯好 `check-ime.exe`，可以把它的路徑當作第二個參數傳入。
