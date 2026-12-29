# BrowserRouter 開発メモ（Claude 向け）

自作の macOS ブラウザ振り分けアプリ。Finicky の代わり。Linear の TSU-167。

## 守ること
- 外部と通信するコードを入れない（URLSession、Network、WebKit など）。`./scripts/check-no-network.sh` が通ること。
- 外部パッケージを足さない（Package.swift に dependencies を書かない）。
- 設定ファイルは Finicky v4 と同じ書き方を保つ（今の ~/.finicky.js がそのまま動くこと）。
- 画面の文言は日本語。

## コマンド
- JavaScript のテスト: `node --test js/runtime.test.mjs`
- 埋め込みの作り直し: `./scripts/embed-runtime.sh`（`js/runtime.js` を変えたら必ず）
- テスト: `swift test`
- ビルド: `swift build -c release`
- アプリにする: `./scripts/build-app.sh`（`INSTALL=1` で ~/Applications に入れて起動、`SIGN_IDENTITY` で署名を指定）

## 構成
- `js/runtime.js`: JavaScriptCore で動かす部分。URL / URLSearchParams の実装（JSC にないため）、TypeScript の型外し（同じ長さの空白に置き換える。node の stripTypeScriptTypes と同じ結果になることをテストで確かめる）、ワイルドカード、rewrite / handlers の評価、finicky.* 関数。
- `Sources/RouterCore`: AppKit を使わない中核。`RouterEngine`（JSC）、`ConfigLocator`、`ProfileResolver`、`LaunchPlanner`。変更したらテストを足す。
- `Sources/BrowserRouter`: メニューバーアプリ。`AppDelegate` が URL の受け取り（kAEGetURL）と振り分け、`Launcher` が /usr/bin/open で起動。
