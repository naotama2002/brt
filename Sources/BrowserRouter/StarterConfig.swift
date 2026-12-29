import Foundation

/// 設定ファイルがないときに作るひな形（Finicky v4 と同じ書き方）。
enum StarterConfig {
    static func text(fallbackBundleId: String) -> String {
        """
        // ブラウザ振り分けの設定（Finicky v4 と同じ書き方です）
        // 保存すると自動で読み直します。メニューの「URL を試す…」で動きを確かめられます。
        export default {
          // どのルールにも当てはまらないときのブラウザ
          defaultBrowser: "\(fallbackBundleId)",

          // 開く前に URL を書き換える（上から順にすべて試す）
          rewrite: [
            // 例: 追跡用のパラメーター（utm_ で始まるもの）を消す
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

          // どのブラウザで開くか（上から順に見て、最初に当てはまったものを使う）
          handlers: [
            // 例: 仕事のサービスは Chrome の「仕事」プロファイルで
            // { match: ["*.atlassian.net/*", "github.com/my-company/*"], browser: "Google Chrome:仕事" },

            // 例: Slack から開いたリンクは Firefox で
            // { match: (url, { opener }) => opener?.bundleId === "com.tinyspeck.slackmacgap", browser: "Firefox" },

            // 例: ⌥ を押しながら開いたら Safari で
            // { match: () => finicky.getModifierKeys().option, browser: "Safari" },
          ],
        };

        """
    }
}
