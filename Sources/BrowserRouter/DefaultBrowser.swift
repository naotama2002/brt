import AppKit

/// 既定のブラウザまわり。
enum DefaultBrowser {
    private static let probeURL = URL(string: "https://example.com/")!

    static var isThisAppDefault: Bool {
        guard let handler = NSWorkspace.shared.urlForApplication(toOpen: probeURL) else { return false }
        if handler.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL {
            return true
        }
        return Bundle(url: handler)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    /// http と https の既定をこのアプリにする。macOS が確認の画面を出す。
    static func makeThisAppDefault(completion: @escaping (String?) -> Void) {
        let app = Bundle.main.bundleURL
        NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: "http") { error in
            if let error {
                DispatchQueue.main.async { completion(error.localizedDescription) }
                return
            }
            NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: "https") { error in
                DispatchQueue.main.async { completion(error?.localizedDescription) }
            }
        }
    }

    struct InstalledBrowser: Hashable {
        var name: String
        var bundleId: String
    }

    /// URL を開けるアプリ（このアプリを除く）。
    static func installedBrowsers() -> [InstalledBrowser] {
        var seen = Set<String>()
        var result: [InstalledBrowser] = []
        for url in NSWorkspace.shared.urlsForApplications(toOpen: probeURL) {
            guard let bundleId = Bundle(url: url)?.bundleIdentifier,
                  bundleId != Bundle.main.bundleIdentifier,
                  seen.insert(bundleId).inserted
            else { continue }
            let name = (FileManager.default.displayName(atPath: url.path) as NSString).deletingPathExtension
            result.append(InstalledBrowser(name: name, bundleId: bundleId))
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
