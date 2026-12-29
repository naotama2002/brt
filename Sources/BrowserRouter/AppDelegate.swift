import AppKit
import ApplicationServices
import Carbon
import Combine
import RouterCore

/// 読み込んだ設定ファイルの状態。
struct ConfigState: Equatable {
    var path: URL?
    var source: String = ""
    var summary: ConfigSummary?
    var warnings: [String] = []
    var error: String?
    var loadedAt: Date?
}

final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    let host = SystemHost()
    let settings = AppSettings()
    let activity = ActivityLog()
    private(set) lazy var engine: RouterEngine = {
        let engine = RouterEngine(host: host)
        engine.onLog = { [weak self] entry in
            self?.activity.add(entry)
        }
        return engine
    }()

    @Published private(set) var config = ConfigState()
    /// 最後にブラウザを開くのに失敗したときの理由（メニューバーのアイコンに出す）。
    private(set) var lastLaunchProblem: String?

    private var statusBar: StatusBarController?
    private var tester: TesterWindowController?
    private lazy var watcher = ConfigWatcher { [weak self] in
        self?.reloadConfig(onlyIfChanged: true)
    }

    private var didFinishLaunching = false
    private var receivedURLBeforeLaunch = false
    private var pendingRequests: [(url: String, opener: OpenerInfo?, background: Bool)] = []
    private var quitWorkItem: DispatchWorkItem?

    var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    var profileResolver: ProfileResolver {
        ProfileResolver(applicationSupport: home.appendingPathComponent("Library/Application Support", isDirectory: true))
    }

    // MARK: - 起動

    /// ログイン項目として起動したか（そのときはウィンドウを出さない）。
    private var launchedAsLoginItem = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        if let event = NSAppleEventManager.shared().currentAppleEvent,
           event.eventID == AEEventID(kAEOpenApplication),
           event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem) {
            launchedAsLoginItem = true
        }
        // 起動のきっかけになった URL も受け取れるよう、起動が終わる前に受け口を用意する
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURL(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        terminateOtherInstances()
        reloadConfig(onlyIfChanged: false)
        didFinishLaunching = true
        applyIconOption()

        let requests = pendingRequests
        pendingRequests.removeAll()
        for request in requests {
            handle(urlString: request.url, opener: request.opener, openInBackgroundByDefault: request.background)
        }

        // 自分で開いたとき（リンクを受け取るためでも、ログイン時でもないとき）は、Finicky と同じくウィンドウを出す
        if !receivedURLBeforeLaunch && !launchedAsLoginItem {
            showTester()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // アイコンを隠しているときも、Finder からもう一度開けば画面を出せるようにする
        showTester()
        return true
    }

    /// 同じアプリが2つ動いていたら、古いほうを終わらせる（メニューバーのアイコンが増えないように）。
    private func terminateOtherInstances() {
        guard let bundleId = Bundle.main.bundleIdentifier else { return }
        let me = ProcessInfo.processInfo.processIdentifier
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleId) where app.processIdentifier != me {
            app.terminate()
        }
    }

    // MARK: - URL を受け取る

    @objc func handleGetURL(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        guard let urlString = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue else { return }
        let pid = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value ?? 0
        let opener = Self.openerInfo(pid: pid)

        // このアプリが手前に来ていないなら、裏で開くのを既定にする（Finicky と同じ考え方）
        let keepRunning = engine.isLoaded ? engine.options.keepRunning : true
        let inFront = !keepRunning || NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier

        receive(urlString: urlString, opener: opener, openInBackgroundByDefault: !inFront)
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        for filename in filenames {
            receive(urlString: URL(fileURLWithPath: filename).absoluteString, opener: nil, openInBackgroundByDefault: false)
        }
        sender.reply(toOpenOrPrint: .success)
    }

    func application(_ application: NSApplication, willContinueUserActivityWithType userActivityType: String) -> Bool {
        userActivityType == NSUserActivityTypeBrowsingWeb
    }

    func application(
        _ application: NSApplication,
        continue userActivity: NSUserActivity,
        restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void
    ) -> Bool {
        guard userActivity.activityType == NSUserActivityTypeBrowsingWeb, let url = userActivity.webpageURL else {
            return false
        }
        receive(urlString: url.absoluteString, opener: nil, openInBackgroundByDefault: false)
        return true
    }

    private func receive(urlString: String, opener: OpenerInfo?, openInBackgroundByDefault: Bool) {
        if !didFinishLaunching {
            receivedURLBeforeLaunch = true
            pendingRequests.append((urlString, opener, openInBackgroundByDefault))
            return
        }
        handle(urlString: urlString, opener: opener, openInBackgroundByDefault: openInBackgroundByDefault)
    }

    static func openerInfo(pid: pid_t) -> OpenerInfo? {
        guard pid > 0, let app = NSRunningApplication(processIdentifier: pid) else { return nil }
        return OpenerInfo(
            name: app.localizedName ?? "",
            bundleId: app.bundleIdentifier ?? "",
            path: app.bundleURL?.path ?? "",
            windowTitle: focusedWindowTitle(pid: pid)
        )
    }

    /// 手前のウィンドウの名前。アクセシビリティの許可があるときだけ読む（許可を求める画面は出さない）。
    private static func focusedWindowTitle(pid: pid_t) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let application = AXUIElementCreateApplication(pid)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID()
        else { return nil }
        var title: CFTypeRef?
        let windowElement = unsafeBitCast(window, to: AXUIElement.self)
        guard AXUIElementCopyAttributeValue(windowElement, kAXTitleAttribute as CFString, &title) == .success else {
            return nil
        }
        return title as? String
    }

    // MARK: - 振り分けて開く

    func handle(urlString: String, opener: OpenerInfo?, openInBackgroundByDefault: Bool) {
        activity.note(.debug, "受け取りました: \(urlString)")
        if let opener {
            var detail = "送り元: \(opener.name)（\(opener.bundleId)）"
            if let title = opener.windowTitle {
                detail += " ウィンドウ「\(title)」"
            }
            activity.note(.debug, detail)
        }
        let keys = host.modifierKeys()
        let pressed = [(keys.shift, "⇧"), (keys.control, "⌃"), (keys.option, "⌥"), (keys.command, "⌘"), (keys.capsLock, "⇪"), (keys.fn, "fn")]
            .filter { $0.0 }.map { $0.1 }
        if !pressed.isEmpty {
            activity.note(.debug, "押していた修飾キー: \(pressed.joined())")
        }

        var target: BrowserTarget
        var finalURL = urlString
        var rule: String
        var problems: [String] = []
        var rewritten = false

        if engine.isLoaded {
            do {
                let outcome = try engine.route(url: urlString, opener: opener)
                target = outcome.browser
                finalURL = outcome.url
                rule = Self.ruleDescription(outcome)
                rewritten = !outcome.rewrites.isEmpty
                if let error = outcome.error {
                    problems.append("ルールでエラー: \(error)")
                }
            } catch {
                problems.append(error.localizedDescription)
                target = fallbackTarget
                rule = "予備のブラウザ"
            }
        } else {
            problems.append(config.error ?? "設定ファイルがありません")
            target = fallbackTarget
            rule = "予備のブラウザ"
        }

        if Launcher.pointsToSelf(target) {
            problems.append("振り分け先がこのアプリ自身になっていたため、予備のブラウザで開きました")
            target = fallbackTarget
            rule = "予備のブラウザ"
        }

        var profileArguments: [String]?
        switch profileResolver.resolve(target) {
        case .notRequested:
            break
        case .arguments(let arguments):
            profileArguments = arguments
        case .failed(let reason):
            problems.append(reason)
        }

        let record = RouteRecord(
            date: Date(),
            openerName: opener?.name,
            originalURL: urlString,
            finalURL: finalURL,
            browser: target.displayName,
            rule: rule,
            problem: problems.isEmpty ? nil : problems.joined(separator: "\n"),
            rewritten: rewritten
        )
        activity.add(record)
        for problem in problems {
            activity.note(.warning, problem)
        }

        guard let arguments = LaunchPlanner.openArguments(
            target: target,
            url: finalURL,
            profileArguments: profileArguments,
            openInBackgroundByDefault: openInBackgroundByDefault,
            home: home
        ) else {
            activity.note(.info, "設定に従い、何も開きませんでした: \(finalURL)")
            finishedHandling()
            return
        }

        activity.note(.debug, "実行: \(LaunchPlanner.commandLine(arguments))")
        Launcher.run(arguments: arguments) { [weak self] failure in
            guard let self else { return }
            self.lastLaunchProblem = failure
            if let failure {
                self.activity.note(.error, "\(target.displayName) を開けませんでした: \(failure)")
                self.openFallback(url: finalURL, after: target)
            }
            self.statusBar?.refresh()
            self.finishedHandling()
        }
    }

    /// 指定のブラウザが開けなかったとき、予備のブラウザで開き直す（URL を失わないように）。
    private func openFallback(url: String, after failed: BrowserTarget) {
        let fallback = fallbackTarget
        guard fallback != failed,
              let arguments = LaunchPlanner.openArguments(target: fallback, url: url, profileArguments: nil, openInBackgroundByDefault: false, home: home)
        else { return }
        Launcher.run(arguments: arguments) { [weak self] failure in
            if let failure {
                self?.activity.note(.error, "予備のブラウザも開けませんでした: \(failure)")
            }
        }
    }

    var fallbackTarget: BrowserTarget {
        BrowserTarget(name: settings.fallbackBrowserBundleId, appType: .bundleId)
    }

    static func ruleDescription(_ outcome: RouteOutcome) -> String {
        var parts: [String] = []
        if !outcome.rewrites.isEmpty {
            parts.append("書き換え " + outcome.rewrites.map { "rewrite[\($0)]" }.joined(separator: "・"))
        }
        if let index = outcome.handlerIndex {
            parts.append("handlers[\(index)]")
        } else {
            parts.append("defaultBrowser")
        }
        return parts.joined(separator: " → ")
    }

    /// keepRunning: false のとき、URL を受け取るために起動したなら、開き終わったら終了する。
    private func finishedHandling() {
        guard receivedURLBeforeLaunch, engine.isLoaded, !engine.options.keepRunning else { return }
        quitWorkItem?.cancel()
        let work = DispatchWorkItem {
            NSApp.terminate(nil)
        }
        quitWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    // MARK: - 設定ファイル

    func reloadConfig(onlyIfChanged: Bool) {
        let path = ConfigLocator.find(home: home, customPath: settings.customConfigPath)
        defer {
            watcher.watch(file: path, directories: ConfigLocator.watchedDirectories(home: home, customPath: settings.customConfigPath))
        }

        guard let path else {
            if onlyIfChanged, config.path == nil, config.error != nil { return }
            engine.unload()
            let places = ConfigLocator.candidates(home: home, customPath: settings.customConfigPath)
                .map { $0.path.replacingOccurrences(of: home.path, with: "~") }
            config = ConfigState(path: nil, error: "設定ファイルが見つかりません（探した場所: \(places.joined(separator: "、"))）")
            activity.note(.warning, config.error!)
            afterConfigChange()
            return
        }

        let source: String
        do {
            source = try String(contentsOf: path, encoding: .utf8)
        } catch {
            config = ConfigState(path: path, error: "設定ファイルを読めません: \(error.localizedDescription)")
            activity.note(.error, config.error!)
            afterConfigChange()
            return
        }

        if onlyIfChanged, path == config.path, source == config.source {
            return
        }

        do {
            try engine.load(source: source, fileName: path.lastPathComponent)
            config = ConfigState(
                path: path,
                source: source,
                summary: engine.summary,
                warnings: engine.warnings,
                error: nil,
                loadedAt: Date()
            )
            activity.writesRequestsToFile = engine.options.logRequests
            activity.note(.info, "設定を読み込みました: \(path.path.replacingOccurrences(of: home.path, with: "~"))")
        } catch {
            // 前の設定が読めていれば、それを使い続ける
            let keepsOld = engine.isLoaded
            config = ConfigState(
                path: path,
                source: source,
                summary: keepsOld ? config.summary : nil,
                warnings: [],
                error: error.localizedDescription + (keepsOld ? "\n（直すまで、前に読み込めた設定を使います）" : ""),
                loadedAt: config.loadedAt
            )
            activity.note(.error, "設定ファイルにエラー: \(error.localizedDescription)")
        }
        afterConfigChange()
    }

    private func afterConfigChange() {
        if didFinishLaunching {
            applyIconOption()
        }
        statusBar?.refresh()
        tester?.refresh()
    }

    private func applyIconOption() {
        let hide = engine.isLoaded && engine.options.hideIcon
        if hide {
            statusBar = nil
        } else if statusBar == nil {
            statusBar = StatusBarController(app: self)
        }
    }

    /// 設定ファイルがないときに、ひな形を作る。
    func createStarterConfig() {
        let file = home.appendingPathComponent(".finicky.js")
        guard !FileManager.default.fileExists(atPath: file.path) else {
            openConfigInEditor()
            return
        }
        do {
            try StarterConfig.text(fallbackBundleId: settings.fallbackBrowserBundleId)
                .write(to: file, atomically: true, encoding: .utf8)
            reloadConfig(onlyIfChanged: false)
            openConfigInEditor()
        } catch {
            activity.note(.error, "設定ファイルを作れませんでした: \(error.localizedDescription)")
        }
    }

    func openConfigInEditor() {
        guard let path = config.path else { return }
        let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        if NSWorkspace.shared.urlForApplication(toOpen: path) != nil {
            NSWorkspace.shared.open(path)
        } else {
            NSWorkspace.shared.open([path], withApplicationAt: textEdit, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    func revealConfigInFinder() {
        guard let path = config.path else { return }
        NSWorkspace.shared.activateFileViewerSelecting([path])
    }

    // MARK: - 画面

    func showTester(tab: TesterTab? = nil) {
        if tester == nil {
            tester = TesterWindowController(app: self)
        }
        tester?.show(tab: tab)
    }
}
