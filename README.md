# ドコデヒラク

リンクをクリックするたびに、どこで開くかを選べるmacOSアプリです。
Google Chrome™の各プロファイル、Chromeのシークレットウィンドウ、Safariから選べます。

![リンクをクリックすると、開くプロファイルの一覧が出る](images/promo.png)

## 必要なもの

- macOS 14以降のMac（AppleシリコンまたはIntel）
- Google Chrome
- ビルドにはXcodeまたはCommand Line Tools（`xcode-select --install`）

動作を確認したのは、MacBook Pro（Apple M5）、macOS 26.7、Google Chrome 159、Safari 27.0です。
ほかのバージョンのmacOSと、Intelの実機では未確認です。

## インストール

```bash
./build.sh
```

使っているMacに合わせて、Appleシリコン用かIntel用かを自動で選びます。自分で指定することもできます。

```bash
./build.sh silicon   # Appleシリコン用
./build.sh intel     # Intel用
```

`~/Applications` に「ドコデヒラク」が入ります。開いて「既定のブラウザに設定」を押すと使えます。
更新するときは、アプリを終了してからもう一度 `./build.sh` を実行します。

配布用のzip（両方のMacに対応したアプリ、説明書、ライセンス、画面の見本）は、次のコマンドで作れます。

```bash
./make-zip.sh
```

## 使い方

- ほかのアプリでリンクをクリックすると、マウスの近くに一覧が出ます。
- クリック、数字キー（10番目は0）、↑↓とReturnで選びます。Escで取り消します。
- 一覧右下の歯車ボタンか、アプリをもう一度開くと設定画面が出ます。

設定画面でできること:

- 一覧に出す項目のオンオフと、ドラッグでの並べ替え
- ログイン時の自動起動（ウィンドウは出ません）
- メニューバーのアイコン表示（最初はオフ。アイコンから設定を開く・終了ができます）
- 既定のブラウザをChromeに戻す

シークレットウィンドウは、一覧で一番上にあるChromeプロファイルのものが開きます。

| 一覧 | 設定画面 |
|---|---|
| ![一覧](images/picker.png) | ![設定画面](images/settings.png) |

画像の名前やアイコンはダミーです。

## 仕組み

既定のブラウザとしてURLを受け取り、選んだプロファイルを `--profile-directory` で指定してChromeに渡します。

- Chromeが起動しているときは、Chromeが二重起動を防ぐために持っているソケット（`SingletonSocket`）へ引数を直接送ります。新しいプロセスを起動しないので、すぐに開きます。
- Chromeが起動していないときや、送れなかったときは、Chromeを起動して引数を渡します。
- プロファイルの一覧は、Chromeの `Local State` を表示のたびに読み取ります。

クリックしたリンクやプロファイルの情報を、外部に送ることはありません。

| ファイル | 内容 |
|---|---|
| `main.swift` | アプリ本体 |
| `Info.plist` | アプリの情報、http/httpsの受け取り設定 |
| `build.sh` | ビルドとインストール |
| `make-zip.sh` | 配布用のzipを作る |
| `dist/README.txt` | zipに入れる説明書 |
| `images/` | 画面の見本 |

## ライセンス

Copyright (C) 2026 紅羽そよ

[GNU General Public License バージョン3](LICENSE)、またはそれ以降のバージョンで公開しています。
自由に使用、改変、再配布できます。改変したものを配布するときは、同じライセンスでソースコードも公開してください。無保証です。

「ドコデヒラク」という名前と紹介画像は、このアプリを示すためのものです。改変したものを配布するときは、別の名前にしてください。

## 商標について

個人が作ったアプリです。GoogleやAppleの公式アプリではなく、両社の承認や提携を受けたものでもありません。
Google ChromeはGoogle LLCの商標です。Safari、Mac、macOSはApple Inc.の商標です。

## お問い合わせ

不具合や質問は、X（旧Twitter）の [@AkabaSoyo](https://x.com/AkabaSoyo) までお知らせください。
