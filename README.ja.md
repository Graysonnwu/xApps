# xApps

[简体中文](README.md) · [English](README.en.md) · [繁體中文](README.zh-Hant.md) · **日本語**

自分用に作った、6つの小さなMacユーティリティです。常駐する部分はできるだけ小さく、ウインドウは使い終わると終了し、インターネットには接続しません。

> **個人用のプロジェクトです。** issueやPull Requestは歓迎しますが、返信、マージ、継続的なメンテナンスは保証できません。自由にフォークして、自分用に作り変えてください。

| アプリ | できること | 似たアプリ | ダウンロード |
| --- | --- | --- | --- |
| [xPaste](xPaste) | クリップボード履歴。テキスト、画像、ファイル、コードに対応し、検索とプレビューが可能 | Maccy | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xPaste.zip) |
| [xSnap](xSnap) | ウインドウの整列と、トラックパッドの3本指プレスによる中クリック | Magnet、MiddleClick | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xSnap.zip) |
| [xAwake](xAwake) | 電源接続中のスリープと自動ロックを防止。ディスプレイを閉じても動作を継続 | Amphetamine | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xAwake.zip) |
| [xGauge](xGauge) | メニューバーでCPU、メモリ、ディスク、ネットワーク、バッテリーを確認。モニタする項目と、表示する2つの値を選べます | Stats | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xGauge.zip) |
| [xMenu](xMenu) | Finderの右クリックメニュー。圧縮と展開、画像形式の変換、新規ファイル、移動、カット | FastZip | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xMenu.zip) |
| [xSpace](xSpace) | ディスクを何が使っているかを調べ、消しても問題のないキャッシュを消去 | DaisyDisk | [zip](https://github.com/Graysonnwu/xApps/releases/latest/download/xSpace.zip) |

| | | |
| --- | --- | --- |
| ![xPaste](docs/xPaste-en.jpg) | ![xSnap](docs/xSnap-en.jpg) | ![xAwake](docs/xAwake-en.jpg) |
| ![xGauge](docs/xGauge-en.jpg) | ![xMenu](docs/xMenu-en.jpg) | ![xSpace](docs/xSpace-en.jpg) |

## 必要なもの

- Appleシリコン搭載のMacとmacOS 26以降。普段はmacOS 27.3だけで使っており、それより前のバージョンでは実際に動かしていません。
- 画面は日本語、英語、簡体字中国語、繁体字中国語に対応し、システムの言語に合わせて切り替わります。各アプリのフォルダにある説明は、今のところ中国語だけです。

## インストール

上のzipをダウンロードして展開し、**アプリケーションフォルダに移してから開いてください**。

Appleの開発者証明書がないため、最初に開くときはmacOSに止められます。「システム設定 → プライバシーとセキュリティ」を開いて下にスクロールし、「このまま開く」をクリックしてください。不安な場合は、ここにあるコードから自分でビルドできます。

<details>
<summary><b>自分でビルドする</b></summary>

必要なのはCommand Line Tools（`xcode-select --install`）だけで、Xcodeは不要です。

```bash
git clone https://github.com/Graysonnwu/xApps.git
cd xApps/xGauge
scripts/build.sh
ditto build/xGauge.app /Applications/xGauge.app
open /Applications/xGauge.app
```

ほかのアプリも同じです。xMenuは先に`brew install sevenzip`を実行し、インストールには`scripts/install.sh`を使います。

</details>

## 権限

| アプリ | 必要なもの | 理由 |
| --- | --- | --- |
| xSnap | アクセシビリティ（macOS 27.3で名称変更） | ほかのウインドウの移動と、3本指プレスの中クリックへの変換 |
| xPaste | 同上（任意） | 「コピーしてそのままペースト」でのみ使用 |
| xMenu | 「ログイン項目と機能拡張」でFinder機能拡張をオンにする | 右クリックメニューの表示 |
| xSpace | フルディスクアクセス（任意） | macOSが保護しているフォルダのサイズを調べるため |
| xAwake、xGauge | なし |  |

自分でビルドすると、標準ではアドホック署名になります。ビルドし直すたびにmacOSが新しいアプリとみなすため、権限の許可もやり直しになります。避けるには、「キーチェーンアクセス → 証明書アシスタント → 証明書を作成」で、`xApps Local Signing`という名前の自己署名証明書（種類は「コード署名」）を作ってください。ビルドスクリプトが自動で使います。

## 使う前に

- **xAwake**をオンにすると、電源接続中はMacが自動でロックされません。ほかの人が触れる場所では、`⌃⌘Q`で手動でロックしてください。
- **xSpace**の「消去」は、ゴミ箱を通さずキャッシュを直接削除します。削除の対象は[Clean.swift](xSpace/Sources/Core/Clean.swift)にすべて書いてあります。
- **xPaste**の履歴はMac内に保存され、暗号化はされません。
- xSnap、xAwake、xGaugeはmacOSの非公開APIを使っているため、macOSの大型アップデート後に動かなくなることがあります。

## 文言と言語

ソースコードの文言は簡体字中国語で書き、`L("…")`で囲んでいます。ほかの言語は各アプリの`Resources/*.lproj/Localizable.strings`にあります。翻訳と確認はAIによるものなので、不自然な点があれば教えてください。

## ライセンス

コードの大半はClaudeが書き、私は要望を出し、試し、不具合を指摘しました。[MIT](LICENSE)ライセンスで公開しています。ダウンロード版のxMenuには[7-Zip](https://www.7-zip.org)のコマンドラインツールが含まれています。7-Zipには独自のライセンス（LGPLなど）があり、全文はアプリの中に入っています。
