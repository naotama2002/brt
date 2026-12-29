import Foundation

/// URL を開こうとしたアプリ（Slack やメールなど）。
public struct OpenerInfo: Codable, Equatable, Sendable {
    public var name: String
    public var bundleId: String
    public var path: String
    /// 手前のウィンドウの名前。アクセシビリティの許可があるときだけ入る。
    public var windowTitle: String?

    public init(name: String, bundleId: String, path: String, windowTitle: String? = nil) {
        self.name = name
        self.bundleId = bundleId
        self.path = path
        self.windowTitle = windowTitle
    }
}

/// ブラウザの指定のしかた。
public enum AppType: String, Codable, Sendable {
    /// アプリ名（"Google Chrome"）
    case appName
    /// バンドル ID（"com.google.Chrome"）
    case bundleId
    /// アプリの場所（"/Applications/Firefox.app"）
    case path
    /// 何も開かない（browser: null）
    case none
}

/// 振り分けの結果として使うブラウザ。
public struct BrowserTarget: Codable, Equatable, Sendable {
    public var name: String
    public var appType: AppType
    /// nil のときは、URL が来たときの状況で決める（Finicky と同じ）。
    public var openInBackground: Bool?
    public var profile: String
    public var args: [String]

    public init(name: String, appType: AppType, openInBackground: Bool? = nil, profile: String = "", args: [String] = []) {
        self.name = name
        self.appType = appType
        self.openInBackground = openInBackground
        self.profile = profile
        self.args = args
    }

    /// 画面に出す名前。
    public var displayName: String {
        switch appType {
        case .none:
            return "（開かない）"
        default:
            return profile.isEmpty ? name : "\(name)（\(profile)）"
        }
    }
}

/// 1つの URL を振り分けた結果。
public struct RouteOutcome: Codable, Equatable, Sendable {
    /// 書き換えたあとの URL。
    public var url: String
    public var browser: BrowserTarget
    /// ルールの途中でエラーが出たとき（そのときは既定のブラウザで開く）。
    public var error: String?
    /// 当てはまった handlers の番号（0 から）。nil なら既定のブラウザ。
    public var handlerIndex: Int?
    /// 当てはまった rewrite の番号。
    public var rewrites: [Int]
}

/// 設定ファイルの options のうち、アプリが使うもの。
public struct ConfigOptions: Codable, Equatable, Sendable {
    public var hideIcon: Bool
    public var keepRunning: Bool
    public var logRequests: Bool

    public init(hideIcon: Bool = false, keepRunning: Bool = true, logRequests: Bool = false) {
        self.hideIcon = hideIcon
        self.keepRunning = keepRunning
        self.logRequests = logRequests
    }

    public static let defaults = ConfigOptions()
}

/// 読み込んだ設定の概要。
public struct ConfigSummary: Codable, Equatable, Sendable {
    public var handlers: Int
    public var rewrites: Int
    public var defaultBrowser: String
}

public struct ModifierKeys: Equatable, Sendable {
    public var shift = false
    public var option = false
    public var command = false
    public var control = false
    public var capsLock = false
    public var fn = false

    public init(shift: Bool = false, option: Bool = false, command: Bool = false, control: Bool = false, capsLock: Bool = false, fn: Bool = false) {
        self.shift = shift
        self.option = option
        self.command = command
        self.control = control
        self.capsLock = capsLock
        self.fn = fn
    }
}

public struct SystemInfo: Equatable, Sendable {
    public var localizedName: String
    public var name: String

    public init(localizedName: String, name: String) {
        self.localizedName = localizedName
        self.name = name
    }
}

public struct PowerInfo: Equatable, Sendable {
    public var isCharging: Bool
    public var isConnected: Bool
    /// 0〜100。バッテリーがないときは nil。
    public var percentage: Double?

    public init(isCharging: Bool, isConnected: Bool, percentage: Double?) {
        self.isCharging = isCharging
        self.isConnected = isConnected
        self.percentage = percentage
    }
}

/// 設定の中から呼べる、Mac の状態を調べる関数（finicky.getModifierKeys など）の中身。
/// テストでは差し替える。
public protocol RouterHost: AnyObject {
    func modifierKeys() -> ModifierKeys
    func isAppRunning(_ identifier: String) -> Bool
    func systemInfo() -> SystemInfo
    func powerInfo() -> PowerInfo
}

public enum LogLevel: String, Codable, Sendable {
    case debug, info, warning, error

    public var label: String {
        switch self {
        case .debug: return "デバッグ"
        case .info: return "情報"
        case .warning: return "注意"
        case .error: return "エラー"
        }
    }
}

public struct LogEntry: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let date: Date
    public let level: LogLevel
    public let message: String

    public init(date: Date = Date(), level: LogLevel, message: String) {
        self.id = UUID()
        self.date = date
        self.level = level
        self.message = message
    }
}
