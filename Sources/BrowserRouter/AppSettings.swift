import Foundation

/// アプリ自身の設定（振り分けのルールは設定ファイルに書く）。
final class AppSettings {
    private let defaults: UserDefaults

    private enum Key {
        static let customConfigPath = "customConfigPath"
        static let fallbackBrowser = "fallbackBrowserBundleId"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// 設定ファイルの場所を自分で決めるとき（空なら ~/.finicky.js などを探す）。
    var customConfigPath: String? {
        get {
            let value = defaults.string(forKey: Key.customConfigPath)
            return value?.isEmpty == true ? nil : value
        }
        set { defaults.set(newValue, forKey: Key.customConfigPath) }
    }

    /// 設定が読めないときに使うブラウザ（バンドル ID）。
    var fallbackBrowserBundleId: String {
        get { defaults.string(forKey: Key.fallbackBrowser) ?? "com.apple.Safari" }
        set { defaults.set(newValue, forKey: Key.fallbackBrowser) }
    }
}
