import Foundation

/// プロファイルの指定に対応しているブラウザの一覧。
public enum BrowserFamily: String, Sendable {
    case chromium
    case firefox
}

public struct KnownBrowser: Equatable, Sendable {
    public var bundleId: String
    public var appName: String
    public var family: BrowserFamily
    /// ~/Library/Application Support の下の、設定が入っているフォルダ。
    public var supportFolder: String
}

public enum BrowserCatalog {
    public static let browsers: [KnownBrowser] = [
        KnownBrowser(bundleId: "com.google.Chrome", appName: "Google Chrome", family: .chromium, supportFolder: "Google/Chrome"),
        KnownBrowser(bundleId: "com.google.Chrome.beta", appName: "Google Chrome Beta", family: .chromium, supportFolder: "Google/Chrome Beta"),
        KnownBrowser(bundleId: "com.google.Chrome.dev", appName: "Google Chrome Dev", family: .chromium, supportFolder: "Google/Chrome Dev"),
        KnownBrowser(bundleId: "com.google.Chrome.canary", appName: "Google Chrome Canary", family: .chromium, supportFolder: "Google/Chrome Canary"),
        KnownBrowser(bundleId: "org.chromium.Chromium", appName: "Chromium", family: .chromium, supportFolder: "Chromium"),
        KnownBrowser(bundleId: "com.brave.Browser", appName: "Brave Browser", family: .chromium, supportFolder: "BraveSoftware/Brave-Browser"),
        KnownBrowser(bundleId: "com.brave.Browser.beta", appName: "Brave Browser Beta", family: .chromium, supportFolder: "BraveSoftware/Brave-Browser-Beta"),
        KnownBrowser(bundleId: "com.brave.Browser.nightly", appName: "Brave Browser Nightly", family: .chromium, supportFolder: "BraveSoftware/Brave-Browser-Nightly"),
        KnownBrowser(bundleId: "com.microsoft.edgemac", appName: "Microsoft Edge", family: .chromium, supportFolder: "Microsoft Edge"),
        KnownBrowser(bundleId: "com.microsoft.edgemac.Beta", appName: "Microsoft Edge Beta", family: .chromium, supportFolder: "Microsoft Edge Beta"),
        KnownBrowser(bundleId: "com.microsoft.edgemac.Dev", appName: "Microsoft Edge Dev", family: .chromium, supportFolder: "Microsoft Edge Dev"),
        KnownBrowser(bundleId: "com.microsoft.edgemac.Canary", appName: "Microsoft Edge Canary", family: .chromium, supportFolder: "Microsoft Edge Canary"),
        KnownBrowser(bundleId: "com.vivaldi.Vivaldi", appName: "Vivaldi", family: .chromium, supportFolder: "Vivaldi"),
        KnownBrowser(bundleId: "com.operasoftware.Opera", appName: "Opera", family: .chromium, supportFolder: "com.operasoftware.Opera"),
        KnownBrowser(bundleId: "com.operasoftware.OperaGX", appName: "Opera GX", family: .chromium, supportFolder: "com.operasoftware.OperaGX"),
        KnownBrowser(bundleId: "net.imput.helium", appName: "Helium", family: .chromium, supportFolder: "net.imput.helium"),
        KnownBrowser(bundleId: "com.bookry.wavebox", appName: "Wavebox", family: .chromium, supportFolder: "WaveboxApp"),
        KnownBrowser(bundleId: "ai.perplexity.comet", appName: "Comet", family: .chromium, supportFolder: "Comet"),
        KnownBrowser(bundleId: "org.ecosia.browser", appName: "Ecosia Browser", family: .chromium, supportFolder: "EcosiaBrowser"),
        KnownBrowser(bundleId: "ru.yandex.desktop.yandex-browser", appName: "Yandex", family: .chromium, supportFolder: "Yandex/YandexBrowser"),
        KnownBrowser(bundleId: "org.mozilla.firefox", appName: "Firefox", family: .firefox, supportFolder: "Firefox"),
        KnownBrowser(bundleId: "org.mozilla.firefoxdeveloperedition", appName: "Firefox Developer Edition", family: .firefox, supportFolder: "Firefox"),
        KnownBrowser(bundleId: "org.mozilla.nightly", appName: "Firefox Nightly", family: .firefox, supportFolder: "Firefox"),
        KnownBrowser(bundleId: "app.zen-browser.zen", appName: "Zen", family: .firefox, supportFolder: "zen"),
    ]

    /// アプリ名・バンドル ID・アプリの場所のどれかで探す（大文字小文字は区別しない）。
    public static func find(_ identifier: String) -> KnownBrowser? {
        var key = identifier
        if key.hasSuffix(".app") {
            key = ((key as NSString).lastPathComponent as NSString).deletingPathExtension
        }
        let lowered = key.lowercased()
        return browsers.first { $0.bundleId.lowercased() == lowered || $0.appName.lowercased() == lowered }
    }
}

/// プロファイルの名前を、ブラウザに渡す起動オプションにする。
public struct ProfileResolver {
    /// ~/Library/Application Support
    public var applicationSupport: URL
    public var fileManager: FileManager

    public init(applicationSupport: URL, fileManager: FileManager = .default) {
        self.applicationSupport = applicationSupport
        self.fileManager = fileManager
    }

    public enum Resolution: Equatable {
        /// プロファイルの指定なし
        case notRequested
        /// ブラウザに渡すオプション
        case arguments([String])
        /// 見つからなかった（理由つき。プロファイルなしで開く）
        case failed(String)
    }

    public func resolve(_ target: BrowserTarget) -> Resolution {
        let profile = target.profile
        guard !profile.isEmpty, target.appType != .none else { return .notRequested }
        guard let browser = BrowserCatalog.find(target.name) else {
            return .failed("\(target.name) はプロファイルの指定に対応していないため、プロファイルなしで開きます")
        }
        let folder = applicationSupport.appendingPathComponent(browser.supportFolder)
        switch browser.family {
        case .chromium:
            let localState = folder.appendingPathComponent("Local State")
            if let directory = chromiumDirectory(localState: localState, profile: profile) {
                return .arguments(["--profile-directory=\(directory)"])
            }
            let names = chromiumProfileNames(localState: localState)
            return .failed("\(browser.appName) にプロファイル「\(profile)」が見つかりません（あるもの: \(names.isEmpty ? "なし" : names.joined(separator: "、"))）")
        case .firefox:
            let ini = folder.appendingPathComponent("profiles.ini")
            let names = firefoxProfileNames(profilesIni: ini)
            if names.contains(profile) {
                return .arguments(["-P", profile])
            }
            return .failed("\(browser.appName) にプロファイル「\(profile)」が見つかりません（あるもの: \(names.isEmpty ? "なし" : names.joined(separator: "、"))）")
        }
    }

    /// ブラウザにあるプロファイルの名前の一覧。
    public func profileNames(for identifier: String) -> [String] {
        guard let browser = BrowserCatalog.find(identifier) else { return [] }
        let folder = applicationSupport.appendingPathComponent(browser.supportFolder)
        switch browser.family {
        case .chromium:
            return chromiumProfileNames(localState: folder.appendingPathComponent("Local State"))
        case .firefox:
            return firefoxProfileNames(profilesIni: folder.appendingPathComponent("profiles.ini"))
        }
    }

    private func chromiumInfoCache(localState: URL) -> [String: [String: Any]] {
        guard let data = fileManager.contents(atPath: localState.path),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profile = json["profile"] as? [String: Any],
              let cache = profile["info_cache"] as? [String: Any]
        else { return [:] }
        var result: [String: [String: Any]] = [:]
        for (directory, info) in cache {
            if let info = info as? [String: Any] {
                result[directory] = info
            }
        }
        return result
    }

    /// 表示名（"仕事" など）か、フォルダ名（"Profile 1" など）からフォルダ名を探す。
    func chromiumDirectory(localState: URL, profile: String) -> String? {
        let cache = chromiumInfoCache(localState: localState)
        let byName = cache.filter { ($0.value["name"] as? String) == profile }.keys.sorted()
        if let directory = byName.first {
            return directory
        }
        if cache[profile] != nil {
            return profile
        }
        return nil
    }

    func chromiumProfileNames(localState: URL) -> [String] {
        chromiumInfoCache(localState: localState).values.compactMap { $0["name"] as? String }.sorted()
    }

    func firefoxProfileNames(profilesIni: URL) -> [String] {
        guard let data = fileManager.contents(atPath: profilesIni.path),
              let text = String(data: data, encoding: .utf8)
        else { return [] }
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("Name=") else { return nil }
            return String(trimmed.dropFirst("Name=".count))
        }
    }
}
