# xApps

[简体中文](README.md) · [English](README.en.md) · **繁體中文** · [日本語](README.ja.md)

六個寫給自己用的 Mac 小工具。常駐的部分盡量小，視窗用完就結束，不連網。

> **這是自用專案。** 歡迎提出 issue 和 Pull Request，但不保證會回覆、合併或長期維護。也可以直接拿去改成你自己的。

| 小工具 | 做什麼 | 類似 | 下載 |
| --- | --- | --- | --- |
| [xPaste](xPaste) | 剪貼板歷史記錄：文字、圖片、檔案、程式碼，可搜尋和預覽 | Maccy | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xPaste.zip) |
| [xSnap](xSnap) | 視窗吸附，加上觸控式軌跡板三指按下當滑鼠中鍵 | Magnet、MiddleClick | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xSnap.zip) |
| [xAwake](xAwake) | 接上電源時不進入睡眠、不自動鎖定螢幕，闔上螢幕照常執行 | Amphetamine | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xAwake.zip) |
| [xGauge](xGauge) | 在選單列看 CPU、記憶體、硬碟、網路和電池，看哪些、寫哪兩項自己選 | Stats | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xGauge.zip) |
| [xMenu](xMenu) | Finder 右鍵選單：壓縮與解壓縮、轉換圖片格式、新增檔案、移動、剪下 | FastZip | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xMenu.zip) |
| [xSpace](xSpace) | 看硬碟被什麼佔用，清掉可以放心清的快取 | DaisyDisk | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xSpace.zip) |

| | | |
| --- | --- | --- |
| ![xPaste](docs/xPaste-zh.jpg) | ![xSnap](docs/xSnap-zh.jpg) | ![xAwake](docs/xAwake-zh.jpg) |
| ![xGauge](docs/xGauge-zh.jpg) | ![xMenu](docs/xMenu-zh.jpg) | ![xSpace](docs/xSpace-zh.jpg) |

## 系統需求

- Apple 晶片的 Mac，macOS 26 或以上版本。平常只在 macOS 27.3 上使用，更早的版本沒有實際執行過。
- 介面有繁體中文、簡體中文、英文和日文，會依系統語言切換。各個小工具各自的說明目前只有簡體中文。

## 安裝

下載上面的 zip，解壓縮後**先拖進「應用程式」再打開**。

我沒有 Apple 的開發者憑證，所以第一次打開會被系統擋下：前往「系統設定 → 隱私權與安全性」，往下捲動，按「強制打開」。不放心的話就自己建置，程式碼都在這裡。

<details>
<summary><b>自己建置</b></summary>

只需要 Command Line Tools（`xcode-select --install`），不需要 Xcode。

```bash
git clone https://github.com/Graysonnwu/xApps.git
cd xApps/xGauge
scripts/build.sh
ditto build/xGauge.app /Applications/xGauge.app
open /Applications/xGauge.app
```

其他幾個一樣。xMenu 要先執行 `brew install sevenzip`，並用 `scripts/install.sh` 安裝。

</details>

## 權限

| 小工具 | 需要什麼 | 為什麼 |
| --- | --- | --- |
| xSnap | 輔助使用（macOS 27.3 起已改名） | 移動其他視窗、把三指按下變成中鍵 |
| xPaste | 同上，可以不給 | 只有「拷貝並直接貼上」會用到 |
| xMenu | 在「登入項目與延伸功能」中開啟 Finder 延伸功能 | 顯示右鍵選單 |
| xSpace | 完全取用磁碟，可以不給 | 計算受系統保護的檔案夾有多大 |
| xAwake、xGauge | 不需要 |  |

自己建置時預設是臨時簽署，每次重新建置，系統都會當成新的程式，權限要重新給。想避免的話，用「鑰匙圈存取 → 憑證輔助程式 → 製作憑證」建立一張名為 `xApps Local Signing`、類型為「程式碼簽署」的自簽憑證，建置指令碼會自動使用它。

## 使用前要知道

- **xAwake** 開啟後，接上電源時電腦不會自動鎖定螢幕。放在別人碰得到的地方，記得按 `⌃⌘Q` 手動鎖定。
- **xSpace** 的「清理」會直接刪除快取，不會丟到垃圾桶。能刪什麼都寫在 [Clean.swift](xSpace/Sources/Core/Clean.swift) 裡。
- **xPaste** 的歷史記錄存在本機，沒有加密。
- xSnap、xAwake 和 xGauge 用到 macOS 未公開的 API，系統大更新後可能失效。

## 修改文字、新增語言

原始碼裡直接寫簡體中文，用 `L("…")` 包住；其他語言在各自的 `Resources/*.lproj/Localizable.strings`。翻譯由 AI 完成並複核，讀起來不順的地方歡迎指正。

## 授權

程式碼主要由 Claude 撰寫，我提需求、試用、挑毛病。以 [MIT](LICENSE) 授權釋出。下載版的 xMenu 內含 [7-Zip](https://www.7-zip.org) 的命令列程式，它有自己的授權（LGPL 等），全文在 App 裡面。
