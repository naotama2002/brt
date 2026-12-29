// ブラウザ振り分けの設定の例（Finicky v4 と同じ書き方）。~/.finicky.js に置きます。
export default {
  // どのルールにも当てはまらないときのブラウザ
  defaultBrowser: "Safari",

  options: {
    // メニューバーのアイコンを隠す（隠したあとは Finder からアプリをもう一度開くと画面が出ます）
    hideIcon: false,
    // 振り分けを ~/Library/Logs/BrowserRouter/requests.log に記録する（この Mac の中だけ）
    logRequests: false,
  },

  // 開く前に URL を書き換える。上から順に、当てはまるものをすべて使う
  rewrite: [
    // http を https にする
    { match: "http://*", url: (url) => { url.protocol = "https"; return url; } },
    // 追跡用のパラメーターを消す
    {
      match: (url) => [...url.searchParams.keys()].some((key) => key.startsWith("utm_")),
      url: (url) => {
        for (const key of [...url.searchParams.keys()]) {
          if (key.startsWith("utm_")) url.searchParams.delete(key);
        }
        return url;
      },
    },
  ],

  // どのブラウザで開くか。上から順に見て、最初に当てはまったものを使う
  handlers: [
    // ⌥ を押しながらクリックしたら Firefox
    { match: () => finicky.getModifierKeys().option, browser: "Firefox" },

    // 仕事のサービスは Chrome の「仕事」プロファイル
    {
      match: ["*.atlassian.net/*", "github.com/my-company/*", finicky.matchHostnames(["linear.app", /\.slack\.com$/])],
      browser: "Google Chrome:仕事",
    },

    // Slack から開いたリンクは、Chrome の仕事プロファイルを裏で開く
    {
      match: (url, { opener }) => opener?.bundleId === "com.tinyspeck.slackmacgap",
      browser: { name: "Google Chrome", profile: "仕事", openInBackground: true },
    },

    // Zoom の会議リンクはアプリで開く
    { match: /zoom\.us\/j\//, browser: "us.zoom.xos" },

    // 何も開かない
    { match: "*.tracking.example/*", browser: null },
  ],
};
