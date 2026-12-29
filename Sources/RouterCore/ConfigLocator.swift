import Foundation

/// 設定ファイルの場所を探す。Finicky v4 と同じ場所を、同じ順で見る。
public enum ConfigLocator {
    /// 探す場所（先にあるものを使う）。
    public static func candidates(home: URL, customPath: String? = nil) -> [URL] {
        if let customPath, !customPath.trimmingCharacters(in: .whitespaces).isEmpty {
            return [URL(fileURLWithPath: expandTilde(customPath, home: home))]
        }
        return [
            ".finicky.js",
            ".finicky.ts",
            ".config/finicky.js",
            ".config/finicky.ts",
            ".config/finicky/finicky.js",
            ".config/finicky/finicky.ts",
        ].map { home.appendingPathComponent($0) }
    }

    /// 最初に見つかった設定ファイル（シンボリックリンクは実体の場所にする）。
    public static func find(home: URL, customPath: String? = nil, fileManager: FileManager = .default) -> URL? {
        for candidate in candidates(home: home, customPath: customPath) {
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: candidate.path, isDirectory: &isDirectory), !isDirectory.boolValue {
                return candidate.resolvingSymlinksInPath()
            }
        }
        return nil
    }

    /// 見張るフォルダ（設定ファイルが新しく作られたことに気づくため）。
    public static func watchedDirectories(home: URL, customPath: String? = nil) -> [URL] {
        var seen = Set<String>()
        var result: [URL] = []
        for candidate in candidates(home: home, customPath: customPath) {
            let directory = candidate.deletingLastPathComponent()
            if seen.insert(directory.path).inserted {
                result.append(directory)
            }
        }
        return result
    }

    public static func expandTilde(_ path: String, home: URL) -> String {
        if path == "~" { return home.path }
        if path.hasPrefix("~/") { return home.path + String(path.dropFirst(1)) }
        return path
    }
}
