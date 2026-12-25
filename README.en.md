# xApps

[简体中文](README.md) · **English** · [繁體中文](README.zh-Hant.md) · [日本語](README.ja.md)

Six small Mac utilities I made for my own use. The parts that stay running are kept tiny, windows quit when you’re done, and none of them connect to the internet.

> **This is a personal project.** Issues and pull requests are welcome, but I can’t promise replies, merges or long-term maintenance. Feel free to fork it and make it your own.

| App | What it does | Similar to | Download |
| --- | --- | --- | --- |
| [xPaste](xPaste) | Clipboard history for text, images, files and code, with search and preview | Maccy | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xPaste.zip) |
| [xSnap](xSnap) | Window snapping, plus a three-finger trackpad press as a middle click | Magnet, MiddleClick | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xSnap.zip) |
| [xAwake](xAwake) | Keeps your Mac awake and prevents auto-lock while plugged in, even with the lid closed | Amphetamine | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xAwake.zip) |
| [xGauge](xGauge) | CPU, memory, disk, network and battery in the menu bar. Pick what to monitor and which two readings to show | Stats | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xGauge.zip) |
| [xMenu](xMenu) | Finder right-click menu: compress, extract, convert images, new file, move, cut | FastZip | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xMenu.zip) |
| [xSpace](xSpace) | Shows what fills your disk and cleans caches that are safe to remove | DaisyDisk | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xSpace.zip) |

| | | |
| --- | --- | --- |
| ![xPaste](docs/xPaste-en.jpg) | ![xSnap](docs/xSnap-en.jpg) | ![xAwake](docs/xAwake-en.jpg) |
| ![xGauge](docs/xGauge-en.jpg) | ![xMenu](docs/xMenu-en.jpg) | ![xSpace](docs/xSpace-en.jpg) |

## Requirements

- A Mac with Apple silicon and macOS 26 or later. I only use these on macOS 27.3 and haven’t run them on earlier versions.
- The interface is in English, Simplified Chinese, Traditional Chinese and Japanese, and follows your system language. The README inside each app’s folder is in Chinese only for now.

## Install

Download a zip above, unzip it, and **move the app to Applications before opening it**.

I don’t have an Apple developer certificate, so macOS will block the first launch. Go to “System Settings → Privacy & Security”, scroll down and click “Open Anyway”. If you’d rather not, build it yourself; all the code is here.

<details>
<summary><b>Build from source</b></summary>

You only need the Command Line Tools (`xcode-select --install`), not Xcode.

```bash
git clone https://github.com/Graysonnwu/xApps.git
cd xApps/xGauge
scripts/build.sh
ditto build/xGauge.app /Applications/xGauge.app
open /Applications/xGauge.app
```

The others work the same way. xMenu needs `brew install sevenzip` first and is installed with `scripts/install.sh`.

</details>

## Permissions

| App | Needs | Why |
| --- | --- | --- |
| xSnap | Accessibility (renamed in macOS 27.3) | To move other windows and turn a three-finger press into a middle click |
| xPaste | Same as above, optional | Only for “copy and paste directly” |
| xMenu | Its Finder extension turned on in “Login Items & Extensions” | To show the right-click menu |
| xSpace | Full Disk Access, optional | To measure folders macOS protects |
| xAwake, xGauge | Nothing |  |

Your own builds are ad-hoc signed by default, so macOS treats every rebuild as a new app and asks for permissions again. To avoid that, open Keychain Access, choose Certificate Assistant → Create a Certificate, and make a self-signed “Code Signing” certificate named `xApps Local Signing`. The build scripts pick it up automatically.

## Before you use them

- With **xAwake** on, your Mac won’t lock automatically while plugged in. If other people have access to it, lock it manually with `⌃⌘Q`.
- “Clean” in **xSpace** deletes caches right away instead of moving them to the Trash. The full list of what it may delete is in [Clean.swift](xSpace/Sources/Core/Clean.swift).
- **xPaste** keeps its history on your Mac, unencrypted.
- xSnap, xAwake and xGauge use private macOS APIs, so a major macOS update may break them.

## Wording and languages

Text in the source is written in Simplified Chinese and wrapped in `L("…")`. Other languages are in each app’s `Resources/*.lproj/Localizable.strings`. The translations were written and reviewed by AI, so please point out anything that reads oddly.

## License

Most of the code was written by Claude; I asked for features, used them and complained. Released under the [MIT](LICENSE) license. The xMenu download includes the [7-Zip](https://www.7-zip.org) command-line program, which has its own license (LGPL and others); the text is inside the app.
