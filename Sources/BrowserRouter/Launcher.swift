import AppKit
import RouterCore

/// /usr/bin/open でブラウザを開く（シェルを通さないので、URL の中身がコマンドとして動くことはない）。
enum Launcher {
    static func run(arguments: [String], completion: @escaping (String?) -> Void) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = arguments
        let errorPipe = Pipe()
        process.standardError = errorPipe
        process.standardOutput = FileHandle.nullDevice
        process.terminationHandler = { finished in
            let data = errorPipe.fileHandleForReading.readDataToEndOfFile()
            let message = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let status = finished.terminationStatus
            DispatchQueue.main.async {
                if status == 0 {
                    completion(nil)
                } else {
                    completion(message.isEmpty ? "ブラウザを開けませんでした（open の終了コード \(status)）" : message)
                }
            }
        }
        do {
            try process.run()
        } catch {
            completion("ブラウザを開けませんでした: \(error.localizedDescription)")
        }
    }

    /// 振り分け先がこのアプリ自身になっていないか（なっていると同じ URL を受け取り続ける）。
    static func pointsToSelf(_ target: BrowserTarget) -> Bool {
        let bundle = Bundle.main
        let name = target.name
        switch target.appType {
        case .none:
            return false
        case .bundleId:
            return name.caseInsensitiveCompare(bundle.bundleIdentifier ?? "") == .orderedSame
        case .path:
            let path = ConfigLocator.expandTilde(name, home: FileManager.default.homeDirectoryForCurrentUser)
            return URL(fileURLWithPath: path).standardizedFileURL == bundle.bundleURL.standardizedFileURL
        case .appName:
            let names = [
                bundle.object(forInfoDictionaryKey: "CFBundleName") as? String,
                bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
                bundle.bundleIdentifier,
            ].compactMap { $0 }
            return names.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
        }
    }
}
