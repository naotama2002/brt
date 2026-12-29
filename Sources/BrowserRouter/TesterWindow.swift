import AppKit
import RouterCore
import SwiftUI

/// 画面のタブ。
enum TesterTab: Hashable {
    case log
    case tryURL
    case config
}

/// 「ログ」「URL を試す」「設定ファイル」の画面。
final class TesterWindowController: NSWindowController, NSWindowDelegate {
    private let model: TesterModel
    private var hasBeenShown = false

    init(app: AppDelegate) {
        model = TesterModel(app: app)
        let view = TesterView(model: model, app: app, activity: app.activity)
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = "ブラウザ振り分け"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 780, height: 640))
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func show(tab: TesterTab? = nil) {
        guard let window else { return }
        if let tab {
            model.tab = tab
        }
        if !hasBeenShown {
            window.center()
            hasBeenShown = true
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func refresh() {
        model.objectWillChange.send()
    }
}

/// 試した結果。
struct TestResult {
    var outcome: RouteOutcome?
    var target: BrowserTarget?
    var problems: [String]
    var command: String?
}

final class TesterModel: ObservableObject {
    unowned let app: AppDelegate

    @Published var urlText = "https://example.com/"
    @Published var openerName = ""
    @Published var openerBundleId = ""
    @Published var openerPath = ""
    @Published var windowTitle = ""
    @Published var useModifiers = false
    @Published var shift = false
    @Published var option = false
    @Published var command = false
    @Published var control = false
    @Published var openInBackgroundByDefault = false
    @Published var result: TestResult?
    @Published var customPath: String
    @Published var tab: TesterTab = .log
    @Published var showDebug = false
    @Published var autoScroll = true
    @Published var filterText = ""

    init(app: AppDelegate) {
        self.app = app
        self.customPath = app.settings.customConfigPath ?? ""
    }

    var opener: OpenerInfo? {
        let name = openerName.trimmingCharacters(in: .whitespaces)
        let bundleId = openerBundleId.trimmingCharacters(in: .whitespaces)
        if name.isEmpty && bundleId.isEmpty { return nil }
        let title = windowTitle.trimmingCharacters(in: .whitespaces)
        return OpenerInfo(name: name, bundleId: bundleId, path: openerPath, windowTitle: title.isEmpty ? nil : title)
    }

    var runningApps: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .sorted { ($0.localizedName ?? "").localizedStandardCompare($1.localizedName ?? "") == .orderedAscending }
    }

    func chooseOpener(_ application: NSRunningApplication?) {
        openerName = application?.localizedName ?? ""
        openerBundleId = application?.bundleIdentifier ?? ""
        openerPath = application?.bundleURL?.path ?? ""
    }

    func run() {
        let url = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return }

        if useModifiers {
            app.host.overrideModifierKeys = ModifierKeys(shift: shift, option: option, command: command, control: control)
        }
        defer { app.host.overrideModifierKeys = nil }

        var problems: [String] = []
        var outcome: RouteOutcome?
        var target: BrowserTarget?
        do {
            let routed = try app.engine.route(url: url, opener: opener)
            outcome = routed
            target = routed.browser
            if let error = routed.error {
                problems.append("ルールでエラーが出たため既定のブラウザにしました: \(error)")
            }
        } catch {
            problems.append(error.localizedDescription)
            target = app.fallbackTarget
            problems.append("実際には予備のブラウザ（\(app.fallbackTarget.name)）で開きます")
        }

        var commandLine: String?
        if let target {
            var profileArguments: [String]?
            switch app.profileResolver.resolve(target) {
            case .notRequested:
                break
            case .arguments(let arguments):
                profileArguments = arguments
            case .failed(let reason):
                problems.append(reason)
            }
            if Launcher.pointsToSelf(target) {
                problems.append("振り分け先がこのアプリ自身です。実際には予備のブラウザで開きます")
            }
            if let arguments = LaunchPlanner.openArguments(
                target: target,
                url: outcome?.url ?? url,
                profileArguments: profileArguments,
                openInBackgroundByDefault: openInBackgroundByDefault,
                home: app.home
            ) {
                commandLine = LaunchPlanner.commandLine(arguments)
            }
        }
        result = TestResult(outcome: outcome, target: target, problems: problems, command: commandLine)
    }

    func openForReal() {
        let url = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return }
        if useModifiers {
            app.host.overrideModifierKeys = ModifierKeys(shift: shift, option: option, command: command, control: control)
        }
        app.handle(urlString: url, opener: opener, openInBackgroundByDefault: openInBackgroundByDefault)
        app.host.overrideModifierKeys = nil
    }

    func applyCustomPath() {
        let trimmed = customPath.trimmingCharacters(in: .whitespaces)
        app.settings.customConfigPath = trimmed.isEmpty ? nil : trimmed
        app.reloadConfig(onlyIfChanged: false)
    }
}

/// ログの1行。時刻と種類は左に固定し、本文は残りの幅で折り返す。
struct LogLineView: View {
    let entry: LogEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(TesterView.timeFormatter.string(from: entry.date))
                .foregroundStyle(.secondary)
                .fixedSize()
            Text(entry.level.label)
                .foregroundStyle(TesterView.color(for: entry.level))
                .frame(width: 56, alignment: .leading)
            Text(entry.message)
                .foregroundStyle(entry.level == .debug ? Color.secondary : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(.callout, design: .monospaced))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TesterView: View {
    @ObservedObject var model: TesterModel
    @ObservedObject var app: AppDelegate
    @ObservedObject var activity: ActivityLog

    var body: some View {
        TabView(selection: $model.tab) {
            logTab
                .tabItem { Text("ログ") }
                .tag(TesterTab.log)
            tryTab
                .tabItem { Text("URL を試す") }
                .tag(TesterTab.tryURL)
            configTab
                .tabItem { Text("設定ファイル") }
                .tag(TesterTab.config)
        }
        .padding()
        .frame(minWidth: 640, minHeight: 520)
    }

    // MARK: - URL を試す

    private var tryTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox("開く URL") {
                    TextField("https://…", text: $model.urlText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .onSubmit { model.run() }
                        .padding(4)
                }

                GroupBox("条件") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("送り元のアプリ")
                                .frame(width: 110, alignment: .leading)
                            Menu(model.openerName.isEmpty ? "なし" : model.openerName) {
                                Button("なし") { model.chooseOpener(nil) }
                                Divider()
                                ForEach(model.runningApps, id: \.processIdentifier) { application in
                                    Button(application.localizedName ?? application.bundleIdentifier ?? "?") {
                                        model.chooseOpener(application)
                                    }
                                }
                            }
                            .frame(width: 220)
                            TextField("バンドル ID", text: $model.openerBundleId)
                                .textFieldStyle(.roundedBorder)
                        }
                        HStack {
                            Text("ウィンドウ名")
                                .frame(width: 110, alignment: .leading)
                            TextField("opener.windowTitle（空でよい）", text: $model.windowTitle)
                                .textFieldStyle(.roundedBorder)
                        }
                        HStack {
                            Toggle("修飾キーを押していることにする", isOn: $model.useModifiers)
                            Toggle("⇧", isOn: $model.shift).disabled(!model.useModifiers)
                            Toggle("⌥", isOn: $model.option).disabled(!model.useModifiers)
                            Toggle("⌘", isOn: $model.command).disabled(!model.useModifiers)
                            Toggle("⌃", isOn: $model.control).disabled(!model.useModifiers)
                        }
                        Toggle("ほかのアプリが手前にある（裏で開くのを既定にする）", isOn: $model.openInBackgroundByDefault)
                    }
                    .padding(4)
                }

                HStack {
                    Button("試す") { model.run() }
                        .keyboardShortcut(.return, modifiers: [.command])
                        .disabled(!app.engine.isLoaded)
                    Button("この条件で実際に開く") { model.openForReal() }
                    Spacer()
                    if !app.engine.isLoaded {
                        Text("設定が読み込まれていません")
                            .foregroundStyle(.red)
                    }
                }

                if let result = model.result {
                    resultView(result)
                }
            }
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private func resultView(_ result: TestResult) -> some View {
        GroupBox("結果") {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                if let target = result.target {
                    row("ブラウザ", target.displayName)
                    row("指定のしかた", Self.appTypeLabel(target.appType))
                    if let background = target.openInBackground {
                        row("裏で開く", background ? "はい" : "いいえ")
                    }
                    if !target.args.isEmpty {
                        row("起動オプション", target.args.joined(separator: " "))
                    }
                }
                if let outcome = result.outcome {
                    row("開く URL", outcome.url)
                    row("当てはまったルール", AppDelegate.ruleDescription(outcome))
                }
                if let command = result.command {
                    row("実行する命令", command)
                }
                ForEach(Array(result.problems.enumerated()), id: \.offset) { _, problem in
                    GridRow {
                        Text("注意").foregroundStyle(.orange)
                        Text(problem).foregroundStyle(.orange).textSelection(.enabled)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
        }
    }

    static func appTypeLabel(_ type: AppType) -> String {
        switch type {
        case .appName: return "アプリ名"
        case .bundleId: return "バンドル ID"
        case .path: return "アプリの場所"
        case .none: return "開かない"
        }
    }

    // MARK: - 設定ファイル

    private var configTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let path = app.config.path {
                Text(path.path)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
            }
            if let summary = app.config.summary {
                Text("ルール \(summary.handlers) 件・書き換え \(summary.rewrites) 件・既定のブラウザ \(summary.defaultBrowser)")
            }
            if let loadedAt = app.config.loadedAt {
                Text("読み込んだ時刻: \(loadedAt.formatted(date: .omitted, time: .standard))")
                    .foregroundStyle(.secondary)
            }
            if let error = app.config.error {
                Text(error)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
            ForEach(app.config.warnings, id: \.self) { warning in
                Text("注意: \(warning)")
                    .foregroundStyle(.orange)
            }

            HStack {
                Button("設定ファイルを開く") { app.openConfigInEditor() }
                    .disabled(app.config.path == nil)
                Button("Finder で表示") { app.revealConfigInFinder() }
                    .disabled(app.config.path == nil)
                Button("読み直す") { app.reloadConfig(onlyIfChanged: false) }
                if app.config.path == nil {
                    Button("ひな形を作る") { app.createStarterConfig() }
                }
            }

            HStack {
                Text("設定ファイルの場所")
                TextField("空なら ~/.finicky.js などを探します", text: $model.customPath)
                    .textFieldStyle(.roundedBorder)
                Button("使う") { model.applyCustomPath() }
            }

            ScrollView([.vertical, .horizontal]) {
                Text(app.config.source.isEmpty ? "（中身なし）" : app.config.source)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(8)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .border(Color(nsColor: .separatorColor))
        }
        .padding(.vertical, 8)
    }

    // MARK: - ログ

    private var visibleMessages: [LogEntry] {
        let filter = model.filterText.trimmingCharacters(in: .whitespaces).lowercased()
        return activity.messages.filter { entry in
            (model.showDebug || entry.level != .debug) &&
                (filter.isEmpty || entry.message.lowercased().contains(filter))
        }
    }

    static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    static func line(_ entry: LogEntry) -> String {
        "\(timeFormatter.string(from: entry.date))  [\(entry.level.label)]  \(entry.message)"
    }

    private var logTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                TextField("絞り込み", text: $model.filterText)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)
                Toggle("詳しいログも出す", isOn: $model.showDebug)
                Toggle("新しいログへ自動で移動", isOn: $model.autoScroll)
                Spacer()
                Button("コピー") {
                    let text = visibleMessages.map(Self.line).joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                Button("消去") { activity.clear() }
            }

            ScrollViewReader { proxy in
                // 縦だけに流し、長い行は折り返す（横にもスクロールさせると、長い行の時刻が左に隠れたり、
                // 行の高さの見積もりが狂って大きな空白ができたりするため）
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        let messages = visibleMessages
                        if messages.isEmpty {
                            Text("まだログはありません。リンクを開くと、ここに流れます。")
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ForEach(messages) { entry in
                            LogLineView(entry: entry)
                                .id(entry.id)
                        }
                        Color.clear
                            .frame(height: 1)
                            .id("bottom")
                    }
                    .padding(8)
                }
                .background(Color(nsColor: .textBackgroundColor))
                .border(Color(nsColor: .separatorColor))
                .onAppear {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
                .onChange(of: activity.messages.count) {
                    if model.autoScroll {
                        proxy.scrollTo("bottom", anchor: .bottom)
                    }
                }
            }

            HStack {
                if let path = app.config.path {
                    Text(path.path.replacingOccurrences(of: app.home.path, with: "~"))
                        .font(.system(.caption, design: .monospaced))
                    if let summary = app.config.summary {
                        Text("ルール \(summary.handlers) 件・書き換え \(summary.rewrites) 件")
                            .font(.caption)
                    }
                }
                if app.config.error != nil {
                    Text("設定にエラーがあります（設定ファイルのタブを見てください）")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                Spacer()
                if FileManager.default.fileExists(atPath: ActivityLog.requestLogFile.path) {
                    Button("記録ファイルを Finder で表示") {
                        NSWorkspace.shared.activateFileViewerSelecting([ActivityLog.requestLogFile])
                    }
                    .font(.caption)
                }
            }
        }
        .padding(.vertical, 8)
    }

    static func color(for level: LogLevel) -> Color {
        switch level {
        case .debug: return .secondary
        case .info: return .primary
        case .warning: return .orange
        case .error: return .red
        }
    }
}
