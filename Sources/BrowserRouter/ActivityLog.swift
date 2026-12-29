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
}

/// 最近の振り分けと、設定の console.log などを覚えておく。
/// options.logRequests が true のときは、振り分けをファイルにも書く（この Mac の中だけ）。
final class ActivityLog: ObservableObject {
    @Published private(set) var records: [RouteRecord] = []
    @Published private(set) var messages: [LogEntry] = []

    var writesRequestsToFile = false

    private let maxRecords = 200
    private let maxMessages = 500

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
    }

    func add(_ entry: LogEntry) {
        messages.insert(entry, at: 0)
        if messages.count > maxMessages {
            messages.removeLast(messages.count - maxMessages)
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
