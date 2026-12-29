# できること（Finicky v4 との対応）

Finicky v4（4.2 の安定版と、4.3・4.4 の試験版）の機能を一通り入れています。

## 受け取るもの

| 機能 | 対応 | メモ |
|---|---|---|
| http / https のリンク | ○ | 既定のブラウザにして使う |
| HTML ファイル（.html / .xhtml） | ○ | file:// の URL として振り分ける |
| Handoff で渡された Web ページ | ○ | |
| 送り元のアプリ（opener の name / bundleId / path） | ○ | |
| 手前のウィンドウの名前（opener.windowTitle） | ○ | アクセシビリティを許可しているときだけ |

## 設定ファイル

| 機能 | 対応 | メモ |
|---|---|---|
| `~/.finicky.js` / `.ts`、`~/.config/finicky.js` / `.ts`、`~/.config/finicky/finicky.js` / `.ts` | ○ | 同じ順で探す。場所の指定もできる |
| `export default { ... }` | ○ | |
| `module.exports = { ... }`（古い書き方） | ○ | 注意を出す |
| `import type ...`、JSDoc の型 | ○ | 読み飛ばす |
| TypeScript（`.ts`） | ○ | 型を外して動かす（型の検査はしない）。`enum` / `namespace` は未対応 |
| 別ファイルの `import` | × | |
| 保存したら自動で読み直す | ○ | 読めなければ前の設定を使い続ける |
| 間違いの知らせ | ○ | 日本語で、どこが違うか（`handlers[2].browser` など）と行番号 |

## ルール

| 機能 | 対応 |
|---|---|
| `defaultBrowser` | ○ |
| `handlers`（上から順に最初に当てはまったもの） | ○ |
| `rewrite`（当てはまるものを順にすべて） | ○ |
| match: ワイルドカード（`*`、`\*`、プロトコルの省略） | ○（Finicky と同じ規則） |
| match: 正規表現 | ○ |
| match: 関数 `(url, { opener }) => boolean` | ○ |
| match: 配列（どれかに当てはまれば） | ○ |
| browser: アプリ名 / バンドル ID / アプリの場所（`~` 可） | ○（自動で見分ける） |
| browser: `"Google Chrome:プロファイル名"` | ○ |
| browser: `{ name, appType, profile, openInBackground, args }` | ○（appType を省くとアプリ名として扱う。Finicky と同じ） |
| browser: 関数で返す | ○ |
| browser: `null`（何も開かない） | ○ |
| rewrite の url: 文字列 / URL / 関数 / 古いオブジェクト形式 | ○ |
| 関数の中の `url`（URL と同じ使い方、`searchParams` も） | ○ |
| 古い書き方の `url.url` / `url.urlString` / `url.opener` | ○（注意を出す） |

## プロファイル

| ブラウザ | 対応 |
|---|---|
| Chrome（Beta / Dev / Canary）、Chromium、Brave、Edge、Vivaldi、Opera、Helium、Wavebox、Comet、Ecosia、Yandex | ○ 表示名でもフォルダ名でも |
| Firefox（Developer Edition / Nightly）、Zen | ○ |
| Safari | × macOS が外から指定させない |

## finicky.* 関数

| 関数 | 対応 |
|---|---|
| `finicky.matchHostnames()` | ○ |
| `finicky.getModifierKeys()` | ○ |
| `finicky.isAppRunning()` | ○ |
| `finicky.getSystemInfo()` | ○ |
| `finicky.getPowerInfo()` | ○ |
| `finicky.matchDomains()`（古い） | ○（注意を出す） |
| `console.log / warn / error` | ○ ウィンドウの「ログ」に流れる |

## options

| 項目 | 対応 |
|---|---|
| `hideIcon` | ○ |
| `keepRunning` | ○（既定は true） |
| `logRequests` | ○ `~/Library/Logs/BrowserRouter/requests.log` |
| `checkForUpdates` | × 通信が要るため使わない |
| `urlShorteners`（短縮 URL の展開） | × 通信が要るため使わない |

## 画面

| 機能 | 対応 |
|---|---|
| メニューバーのアイコン（エラーのときは ⚠︎） | ○ |
| 設定ファイルを開く・Finder で表示・読み直す | ○ |
| URL を試す（送り元・修飾キー・ウィンドウ名を指定できる） | ○ |
| 設定ファイルの中身の表示 | ○ |
| ログをウィンドウで流して見る（絞り込み・詳しいログ・コピー） | ○ 自分でアプリを開くと出る |
| 既定のブラウザにする | ○ |
| ログイン時に起動 | ○ |
| 設定が読めないときに使うブラウザ | ○（このアプリ独自） |
| ルールを画面で編集（Finicky 4.4 の試験中の機能） | × |
| Chrome 拡張 | × |
