import Foundation
import JavaScriptCore

/// 設定ファイルを読めなかったときのエラー。
public struct ConfigLoadError: Error, LocalizedError, Equatable {
    public var messages: [String]

    public init(_ messages: [String]) {
        self.messages = messages
    }

    public init(_ message: String) {
        self.messages = [message]
    }

    public var errorDescription: String? {
        messages.joined(separator: "\n")
    }
}

/// 振り分けの途中で、既定のブラウザも決められなかったときのエラー。
public struct RouteError: Error, LocalizedError, Equatable {
    public var message: String

    public var errorDescription: String? { message }
}

/// 設定ファイル（Finicky v4 と同じ書き方の JavaScript）を JavaScriptCore で動かし、URL を振り分ける。
///
/// JavaScriptCore には通信やファイル読み書きの機能がないので、設定の中身が外に何かを送ることはない。
/// メインスレッドからだけ使う。
public final class RouterEngine {
    public let host: RouterHost
    /// 設定の console.log などと、読み込みの注意を受け取る。
    public var onLog: ((LogEntry) -> Void)?

    public private(set) var options = ConfigOptions.defaults
    public private(set) var summary: ConfigSummary?
    public private(set) var warnings: [String] = []

    private var context: JSContext?
    private var lastException: String?
    /// 行番号を出すのは、設定ファイルの中で起きたエラーだけ（内部のスクリプトの行番号は役に立たない）。
    private var currentFileName: String?

    public var isLoaded: Bool { context != nil }

    public init(host: RouterHost) {
        self.host = host
    }

    /// 設定ファイルの中身を読み込む。fileName が .ts なら TypeScript の型を外してから動かす。
    /// 失敗したら、前に読み込んだ設定はそのまま残る。
    public func load(source: String, fileName: String = "finicky.js") throws {
        let previousFileName = currentFileName
        currentFileName = (fileName as NSString).lastPathComponent
        let context: JSContext
        do {
            context = try makeContext()
        } catch {
            currentFileName = previousFileName
            throw error
        }
        let router = context.objectForKeyedSubscript("__router")!
        var succeeded = false
        defer {
            if !succeeded { currentFileName = previousFileName }
        }

        lastException = nil
        let isTypeScript = ["ts", "mts", "cts"].contains((fileName as NSString).pathExtension.lowercased())
        let prepared = router.invokeMethod("prepareSource", withArguments: [source, isTypeScript])
        if let exception = takeException() {
            throw ConfigLoadError("\(fileName): \(exception)")
        }
        guard let preparedSource = prepared?.toString() else {
            throw ConfigLoadError("設定ファイルを読む準備ができませんでした")
        }

        context.evaluateScript("var __module = { exports: {} }; var __finickyExports = {};")
        context.evaluateScript(preparedSource, withSourceURL: URL(fileURLWithPath: fileName))
        if let exception = takeException() {
            throw ConfigLoadError("\(fileName): \(exception)")
        }

        let exports = context.objectForKeyedSubscript("__finickyExports") as Any
        let module = context.objectForKeyedSubscript("__module") as Any
        let checked = router.invokeMethod("useConfig", withArguments: [exports, module])
        if let exception = takeException() {
            throw ConfigLoadError(exception)
        }

        struct Validation: Decodable {
            var problems: [String]
            var warnings: [String]
        }
        let validation = try decode(Validation.self, from: checked)
        if !validation.problems.isEmpty {
            throw ConfigLoadError(validation.problems)
        }

        let options = try decode(ConfigOptions.self, from: router.invokeMethod("options", withArguments: []))
        let summary = try decode(ConfigSummary.self, from: router.invokeMethod("summary", withArguments: []))

        succeeded = true
        self.context = context
        self.options = options
        self.summary = summary
        self.warnings = validation.warnings
    }

    /// 読み込んだ設定を捨てる。
    public func unload() {
        context = nil
        summary = nil
        warnings = []
        options = .defaults
    }

    /// URL を振り分ける。
    public func route(url: String, opener: OpenerInfo?) throws -> RouteOutcome {
        guard let context else {
            throw RouteError(message: "設定が読み込まれていません")
        }
        let router = context.objectForKeyedSubscript("__router")!

        var openerJSON: Any = NSNull()
        if let opener, let data = try? JSONEncoder().encode(opener), let text = String(data: data, encoding: .utf8) {
            openerJSON = text
        }

        lastException = nil
        let value = router.invokeMethod("route", withArguments: [url, openerJSON])
        if let exception = takeException() {
            throw RouteError(message: exception)
        }
        do {
            return try decode(RouteOutcome.self, from: value)
        } catch {
            throw RouteError(message: "振り分けの結果を読めませんでした")
        }
    }

    // MARK: - JavaScriptCore の準備

    private func makeContext() throws -> JSContext {
        guard let context = JSContext() else {
            throw ConfigLoadError("JavaScript を動かす準備ができませんでした")
        }
        context.name = "ブラウザ振り分けの設定"
        context.exceptionHandler = { [weak self] _, exception in
            self?.lastException = Self.describe(exception, configFileName: self?.currentFileName)
        }

        installNative(in: context)

        lastException = nil
        context.evaluateScript(RuntimeScript.source, withSourceURL: URL(fileURLWithPath: "runtime.js"))
        if let exception = takeException() {
            throw ConfigLoadError("内部のスクリプトでエラー: \(exception)")
        }
        return context
    }

    private func installNative(in context: JSContext) {
        let native = JSValue(newObjectIn: context)!

        let log: @convention(block) (String, String) -> Void = { [weak self] level, message in
            self?.emit(LogLevel(rawValue: level) ?? .info, message)
        }
        let modifierKeys: @convention(block) () -> NSDictionary = { [weak self] in
            let keys = self?.host.modifierKeys() ?? ModifierKeys()
            return [
                "shift": keys.shift,
                "option": keys.option,
                "command": keys.command,
                "control": keys.control,
                "capsLock": keys.capsLock,
                "fn": keys.fn,
            ] as NSDictionary
        }
        let isAppRunning: @convention(block) (String) -> Bool = { [weak self] identifier in
            self?.host.isAppRunning(identifier) ?? false
        }
        let systemInfo: @convention(block) () -> NSDictionary = { [weak self] in
            let info = self?.host.systemInfo() ?? SystemInfo(localizedName: "", name: "")
            return ["localizedName": info.localizedName, "name": info.name] as NSDictionary
        }
        let powerInfo: @convention(block) () -> NSDictionary = { [weak self] in
            let info = self?.host.powerInfo() ?? PowerInfo(isCharging: false, isConnected: false, percentage: nil)
            return [
                "isCharging": info.isCharging,
                "isConnected": info.isConnected,
                "percentage": info.percentage ?? -1,
            ] as NSDictionary
        }

        native.setObject(unsafeBitCast(log, to: AnyObject.self), forKeyedSubscript: "log" as NSString)
        native.setObject(unsafeBitCast(modifierKeys, to: AnyObject.self), forKeyedSubscript: "modifierKeys" as NSString)
        native.setObject(unsafeBitCast(isAppRunning, to: AnyObject.self), forKeyedSubscript: "isAppRunning" as NSString)
        native.setObject(unsafeBitCast(systemInfo, to: AnyObject.self), forKeyedSubscript: "systemInfo" as NSString)
        native.setObject(unsafeBitCast(powerInfo, to: AnyObject.self), forKeyedSubscript: "powerInfo" as NSString)
        context.setObject(native, forKeyedSubscript: "__native" as NSString)
    }

    private func emit(_ level: LogLevel, _ message: String) {
        onLog?(LogEntry(level: level, message: message))
    }

    private func takeException() -> String? {
        defer { lastException = nil }
        return lastException
    }

    private static func describe(_ exception: JSValue?, configFileName: String?) -> String {
        guard let exception else { return "不明なエラー" }
        var message = exception.toString() ?? "不明なエラー"
        if exception.isObject, let inner = exception.objectForKeyedSubscript("message"), inner.isString {
            message = inner.toString()
            if let name = exception.objectForKeyedSubscript("name"), name.isString,
               let nameText = name.toString(), nameText != "Error" {
                message = "\(nameText): \(message)"
            }
        }
        var source = ""
        if let url = exception.objectForKeyedSubscript("sourceURL"), url.isString, let text = url.toString() {
            source = (text as NSString).lastPathComponent
        }
        if let configFileName, source == configFileName,
           let line = exception.objectForKeyedSubscript("line"), line.isNumber {
            message = "\(line.toInt32()) 行目: \(message)"
        }
        return message
    }

    private func decode<T: Decodable>(_ type: T.Type, from value: JSValue?) throws -> T {
        guard let value, value.isString, let text = value.toString(), let data = text.data(using: .utf8) else {
            throw ConfigLoadError("内部の結果を読めませんでした")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
