# brt — ブラウザ振り分け（BrowserRouter）

Finicky を置き換えるための、自作の macOS メニューバーアプリです。
リンクを開くと、URL や開いたアプリに応じて決めたブラウザ（とプロファイル）で開きます。
強い権限やどのサイトを見たかという情報を外のアプリに渡さずに済むよう、中身をすべて自分で読める形で作っています。

## 方針

- **外部と通信しない。** 通信に使う部品を入れていません。`scripts/check-no-network.sh` がビルドのたびに確かめます。
  設定を動かす JavaScriptCore にも通信の手段はありません（`fetch` などは存在しません）。
  Finicky の「更新の確認」「短縮 URL の展開」は通信が要るので入れていません。
- **外部ライブラリを使わない。** Apple の標準フレームワーク（AppKit・SwiftUI・JavaScriptCore）だけです。
- **設定は Finicky v4 と同じ書き方。** 今の `~/.finicky.js` や `~/.finicky.ts`（TypeScript）をそのまま読めます。
- **記録はこの Mac の中だけ。** 振り分けの記録は画面の中に覚えておくだけで、`options.logRequests: true` のときだけ
  `~/Library/Logs/BrowserRouter/requests.log` にも書きます（自分だけが読める設定）。

## 必要な権限

特別な許可は要りません。

| 権限 | 使う場面 | 許可しないと |
|---|---|---|
| アクセシビリティ（任意） | 設定で `opener.windowTitle`（手前のウィンドウの名前）を使うとき | `windowTitle` が空になるだけ。許可を求める画面は出しません |

入力監視・画面収録・フルディスクアクセスは使いません。修飾キーの状態は、URL を受け取った瞬間に一度だけ読みます。

## 使い始める

必要なもの: macOS 14 以降、Xcode（またはコマンドラインツール）の Swift 5.10 以降。

```bash
git clone https://github.com/naotama2002/brt.git
cd brt
swift test                          # 中核部分のテスト
INSTALL=1 ./scripts/build-app.sh    # ビルドして ~/Applications に入れて起動
```

1. メニューバーに分かれ道のアイコンが出ます。
2. 設定ファイル（`~/.finicky.ts`、`~/.finicky.js` など）があれば、そのまま読み込みます。なければメニューの「設定ファイルを作る」でひな形を作れます。
3. 自分でアプリを開くと、Finicky と同じくウィンドウが出て、ログが流れます（メニューの「ログを見る…」でも開けます）。
   「URL を試す」タブで、どの URL がどのブラウザで開くかを確かめられます。
4. Finicky を終了し、メニューの「既定のブラウザにする…」を選びます（macOS が確認するので「このアプリを使用」を選ぶ）。
   システム設定 > デスクトップと Dock > 「デフォルトの Web ブラウザ」で選んでも同じです。
5. 必要なら「ログイン時に起動」にチェックを入れます。

設定ファイルは保存すると自動で読み直します。読めなかったときは、直すまで前に読み込めた設定を使い、アイコンに ⚠︎ が出ます。
設定が一度も読めていないときは、メニューで選んだ「設定が読めないときに使うブラウザ」（最初は Safari）で開きます。

## 設定の書き方

Finicky v4 と同じです。例は [examples/finicky.js](examples/finicky.js)、できることの一覧は [docs/FEATURES.md](docs/FEATURES.md)。

```js
export default {
  defaultBrowser: "Safari",
  rewrite: [
    { match: "x.com/*", url: (url) => { url.host = "xcancel.com"; return url; } },
  ],
  handlers: [
    { match: "github.com/my-company/*", browser: "Google Chrome:仕事" },
    { match: (url, { opener }) => opener?.bundleId === "com.tinyspeck.slackmacgap", browser: "Firefox" },
    { match: () => finicky.getModifierKeys().option, browser: "Safari" },
  ],
};
```

探す場所（先に見つかったものを使う）: `~/.finicky.js` → `~/.finicky.ts` → `~/.config/finicky.js` → `~/.config/finicky.ts` → `~/.config/finicky/finicky.js` → `~/.config/finicky/finicky.ts`（Finicky と同じ順）。
画面の「設定ファイル」タブで別の場所も指定できます。

### Finicky と違うところ

- TypeScript は、型の部分を外してから動かします（型の検査はしません）。引数・戻り値・変数の型、`import type`、`type` / `interface`、`satisfies`、`as`、`!` に対応しています。
  `enum` や `namespace` など、実行時の意味を持つ書き方には対応していません（行番号つきのエラーになります）。
- 設定ファイルから別のファイルを `import` することはできません。
- `options.checkForUpdates` と `options.urlShorteners` は使いません（通信が要るため）。
- Chrome 拡張と、ルールを画面で編集する機能（Finicky 4.4 の試験中の機能）は入れていません。

## 作り直しても許可が消えないようにする（ウィンドウ名を使う人だけ）

アドホック署名では、作り直すたびに macOS が別のアプリと見なし、アクセシビリティの許可をやり直すことになります。
自己署名の証明書で署名すると、許可が引き継がれます。

1. キーチェーンアクセスを開き、メニューの「キーチェーンアクセス」→「証明書アシスタント」→「証明書を作成…」
2. 名前を `BrowserRouter Dev`、証明書のタイプを「コード署名」にして作成
3. `SIGN_IDENTITY="BrowserRouter Dev" INSTALL=1 ./scripts/build-app.sh`

## 構成

```
js/runtime.js              設定を動かす JavaScript（URL クラス・ワイルドカード・振り分け）。node でテスト
Sources/RouterCore/        画面を持たない中核（JavaScriptCore での実行、プロファイル、open の引数）。テスト対象
Sources/BrowserRouter/     メニューバーアプリ（AppKit / SwiftUI）
Tests/RouterCoreTests/     中核のテスト
scripts/                   ビルド・確認用のスクリプト
```

`js/runtime.js` を変えたら `./scripts/embed-runtime.sh` で `Sources/RouterCore/RuntimeScript.swift` を作り直します。

振り分けのルールの意味（ワイルドカードの扱い、書き換えの順番、ブラウザの指定のしかた）は
[Finicky](https://github.com/johnste/finicky)（MIT ライセンス）の v4 に合わせています。
