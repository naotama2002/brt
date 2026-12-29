import Foundation
import RouterCore

/// 1回の振り分けの記録。
struct RouteRecord: Identifiable, Equatable {
    let id = UUID()
    let date: Date
    let openerName: String?
    let originalURL: String
    let finalURL: String
    let browser: String
    let rule: String
    let problem: String?
    /// rewrite で URL を書き換えたか（末尾の / を足しただけ、などは含まない）。
    let rewritten: Bool
}

/// 最近の振り分けと、設定の console.log などを覚えておく。
/// options.logRequests が true のときは、振り分けをファイルにも書く（この Mac の中だけ）。
final class ActivityLog: ObservableObject {
    @Published private(set) var records: [RouteRecord] = []
    @Published private(set) var messages: [LogEntry] = []

    var writesRequestsToFile = false

    private let maxRecords = 200
    private let maxMessages = 2_000

    static var logDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/BrowserRouter", isDirectory: true)
    }

    static var requestLogFile: URL {
        logDirectory.appendingPathComponent("requests.log")
    }

    func add(_ record: RouteRecord) {
        records.insert(record, at: 0)
        if records.count > maxRecords {
            records.removeLast(records.count - maxRecords)
        }
        if writesRequestsToFile {
            appendToFile(record)
        }
        var text = "開く: \(record.finalURL) → \(record.browser)（\(record.rule)"
        if let opener = record.openerName, !opener.isEmpty {
            text += "、送り元 \(opener)"
        }
        text += "）"
        if record.rewritten {
            text += "　元の URL: \(record.originalURL)"
        }
        add(LogEntry(date: record.date, level: .info, message: text))
    }

    /// ログは古い順に並べる（画面では下が新しい）。
    func add(_ entry: LogEntry) {
        messages.append(entry)
        if messages.count > maxMessages {
            messages.removeFirst(messages.count - maxMessages)
        }
    }

    func note(_ level: LogLevel, _ message: String) {
        add(LogEntry(level: level, message: message))
    }

    func clear() {
        records.removeAll()
        messages.removeAll()
    }

    private static let fileDateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private func appendToFile(_ record: RouteRecord) {
        let fileManager = FileManager.default
        let directory = Self.logDirectory
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var line = "\(Self.fileDateFormatter.string(from: record.date))\t\(record.openerName ?? "-")\t\(record.originalURL)\t\(record.finalURL)\t\(record.browser)\t\(record.rule)"
            if let problem = record.problem {
                line += "\t\(problem.replacingOccurrences(of: "\n", with: " "))"
            }
            line += "\n"
            let file = Self.requestLogFile
            if !fileManager.fileExists(atPath: file.path) {
                fileManager.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(line.utf8))
        } catch {
            note(.warning, "振り分けの記録をファイルに書けませんでした: \(error.localizedDescription)")
        }
    }
}
