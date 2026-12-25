# xApps

**简体中文** · [English](README.en.md) · [繁體中文](README.zh-Hant.md) · [日本語](README.ja.md)

六个自己写给自己用的 Mac 小工具。常驻的部分尽量小，窗口用完就退，不联网。

> **这是自用项目。** 欢迎提 issue 和 Pull Request，但不保证会回复、合并或长期维护。也可以直接拿去改成你自己的。

| 小工具 | 做什么 | 类似 | 下载 |
| --- | --- | --- | --- |
| [xPaste](xPaste) | 剪贴板历史：文字、图片、文件、代码，能搜索和预览 | Maccy | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xPaste.zip) |
| [xSnap](xSnap) | 窗口吸附，加上触控板三指按下当鼠标中键 | Magnet、MiddleClick | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xSnap.zip) |
| [xAwake](xAwake) | 插着电时不睡眠、不自动锁屏，合上盖子照常运行 | Amphetamine | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xAwake.zip) |
| [xGauge](xGauge) | 菜单栏看 CPU、内存、硬盘、网络和电池，看哪些、写哪两项自己选 | Stats | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xGauge.zip) |
| [xMenu](xMenu) | 访达右键：压缩解压、转图片格式、新建文件、移动剪切 | FastZip、超级右键 | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xMenu.zip) |
| [xSpace](xSpace) | 看硬盘被什么占了，清掉能放心清的缓存 | DaisyDisk | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xSpace.zip) |

| | | |
| --- | --- | --- |
| ![xPaste](docs/xPaste-zh.jpg) | ![xSnap](docs/xSnap-zh.jpg) | ![xAwake](docs/xAwake-zh.jpg) |
| ![xGauge](docs/xGauge-zh.jpg) | ![xMenu](docs/xMenu-zh.jpg) | ![xSpace](docs/xSpace-zh.jpg) |

## 需要什么

- Apple 芯片的 Mac，macOS 26 或更高。平时只在 macOS 27.3 上用，更早的系统没有实际跑过。
- 界面有简体中文、繁体中文、英文和日文，跟着系统语言走。每个小工具各自的说明目前只有简体中文。

## 安装

下载上面的 zip，解压后**先拖进“应用程序”再打开**。

我没有 Apple 开发者证书，所以第一次打开会被系统拦住：到“系统设置 → 隐私与安全”，往下翻，点“仍要打开”。不放心就自己构建，代码都在这里。

<details>
<summary><b>自己构建</b></summary>

只要 Command Line Tools（`xcode-select --install`），不需要 Xcode。

```bash
git clone https://github.com/Graysonnwu/xApps.git
cd xApps/xGauge
scripts/build.sh
ditto build/xGauge.app /Applications/xGauge.app
open /Applications/xGauge.app
```

其他几个一样。xMenu 要先 `brew install sevenzip`，装的时候用 `scripts/install.sh`。

</details>

## 权限

| 小工具 | 要什么 | 为什么 |
| --- | --- | --- |
| xSnap | 辅助功能（macOS 27.3 起叫“系统与 App 保护覆盖”） | 移动别的窗口、把三指按下变成中键 |
| xPaste | 同上，可以不给 | 只有“复制并直接粘贴”要用 |
| xMenu | 在“登录项与扩展”里打开访达扩展 | 显示右键菜单 |
| xSpace | 完全磁盘访问权限，可以不给 | 看到系统保护的文件夹有多大 |
| xAwake、xGauge | 不用 |  |

自己构建时默认是临时签名，每次重新构建，系统都会当成新程序，权限要重给。想避免的话，用“钥匙串访问 → 证书助理 → 创建证书”建一张名叫 `xApps Local Signing`、类型为“代码签名”的自签名证书，构建脚本会自动用它。

## 用之前要知道

- **xAwake** 打开后，插着电时电脑不会自动锁屏。放在别人碰得到的地方，记得按 `⌃⌘Q` 手动锁屏。
- **xSpace** 的“清理”会直接删掉缓存，不进废纸篓。能删什么都写死在 [Clean.swift](xSpace/Sources/Core/Clean.swift) 里。
- **xPaste** 的历史存在本机，没有加密。
- xSnap、xAwake 和 xGauge 用到了 macOS 没公开的接口，系统大更新后可能失效。

## 改文字、加语言

源码里直接写简体中文，用 `L("…")` 包住；其他语言在各自的 `Resources/*.lproj/Localizable.strings`。译文由 AI 翻译和复核，读着别扭的地方欢迎指出来。

## 许可

代码主要由 Claude 编写，我提需求、试用、挑毛病。以 [MIT](LICENSE) 许可发布。下载版的 xMenu 带着 [7-Zip](https://www.7-zip.org) 的命令行程序，它有自己的许可（LGPL 等），文本在 App 里面。
