import Foundation
import XCTest
@testable import RouterCore

final class LaunchPlannerTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/Users/test")

    func testAppName() {
        let args = LaunchPlanner.openArguments(
            target: BrowserTarget(name: "Google Chrome", appType: .appName),
            url: "https://a.com/", profileArguments: nil, openInBackgroundByDefault: false, home: home
        )
        XCTAssertEqual(args, ["-a", "Google Chrome", "https://a.com/"])
    }

    func testBundleIdInBackground() {
        let args = LaunchPlanner.openArguments(
            target: BrowserTarget(name: "org.mozilla.firefox", appType: .bundleId),
            url: "https://a.com/", profileArguments: nil, openInBackgroundByDefault: true, home: home
        )
        XCTAssertEqual(args, ["-b", "org.mozilla.firefox", "-g", "https://a.com/"])
    }

    func testExplicitForegroundWins() {
        let args = LaunchPlanner.openArguments(
            target: BrowserTarget(name: "Safari", appType: .appName, openInBackground: false),
            url: "https://a.com/", profileArguments: nil, openInBackgroundByDefault: true, home: home
        )
        XCTAssertEqual(args, ["-a", "Safari", "https://a.com/"])
    }

    func testPathWithTilde() {
        let args = LaunchPlanner.openArguments(
            target: BrowserTarget(name: "~/Applications/Arc.app", appType: .path),
            url: "https://a.com/", profileArguments: nil, openInBackgroundByDefault: false, home: home
        )
        XCTAssertEqual(args, ["-a", "/Users/test/Applications/Arc.app", "https://a.com/"])
    }

    func testProfile() {
        let args = LaunchPlanner.openArguments(
            target: BrowserTarget(name: "Google Chrome", appType: .appName, profile: "仕事"),
            url: "https://a.com/", profileArguments: ["--profile-directory=Profile 1"], openInBackgroundByDefault: false, home: home
        )
        XCTAssertEqual(args, ["-a", "Google Chrome", "-n", "--args", "--profile-directory=Profile 1", "https://a.com/"])
    }

    func testCustomArgsReplaceURL() {
        let args = LaunchPlanner.openArguments(
            target: BrowserTarget(name: "Firefox", appType: .appName, args: ["--new-window", "https://b.com/"]),
            url: "https://a.com/", profileArguments: nil, openInBackgroundByDefault: false, home: home
        )
        XCTAssertEqual(args, ["-a", "Firefox", "--args", "--new-window", "https://b.com/"])
    }

    func testNoneOpensNothing() {
        XCTAssertNil(LaunchPlanner.openArguments(
            target: BrowserTarget(name: "", appType: .none),
            url: "https://a.com/", profileArguments: nil, openInBackgroundByDefault: false, home: home
        ))
    }

    func testCommandLineQuoting() {
        XCTAssertEqual(
            LaunchPlanner.commandLine(["-a", "Google Chrome", "https://a.com/?q=it's"]),
            "open -a 'Google Chrome' 'https://a.com/?q=it'\\''s'"
        )
    }
}

final class ProfileResolverTests: XCTestCase {
    private var support: URL!

    override func setUpWithError() throws {
        support = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let chrome = support.appendingPathComponent("Google/Chrome")
        try FileManager.default.createDirectory(at: chrome, withIntermediateDirectories: true)
        let localState = """
        {"profile": {"info_cache": {
          "Default": {"name": "個人"},
          "Profile 1": {"name": "仕事"}
        }}}
        """
        try localState.write(to: chrome.appendingPathComponent("Local State"), atomically: true, encoding: .utf8)

        let firefox = support.appendingPathComponent("Firefox")
        try FileManager.default.createDirectory(at: firefox, withIntermediateDirectories: true)
        let ini = """
        [Profile1]
        Name=work
        IsRelative=1
        Path=Profiles/abc.work

        [Profile0]
        Name=default-release
        IsRelative=1
        Path=Profiles/xyz.default-release
        """
        try ini.write(to: firefox.appendingPathComponent("profiles.ini"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: support)
    }

    func testChromiumByDisplayName() {
        let resolver = ProfileResolver(applicationSupport: support)
        let target = BrowserTarget(name: "Google Chrome", appType: .appName, profile: "仕事")
        XCTAssertEqual(resolver.resolve(target), .arguments(["--profile-directory=Profile 1"]))
    }

    func testChromiumByFolderNameAndBundleId() {
        let resolver = ProfileResolver(applicationSupport: support)
        let target = BrowserTarget(name: "com.google.Chrome", appType: .bundleId, profile: "Default")
        XCTAssertEqual(resolver.resolve(target), .arguments(["--profile-directory=Default"]))
    }

    func testFirefox() {
        let resolver = ProfileResolver(applicationSupport: support)
        let target = BrowserTarget(name: "Firefox", appType: .appName, profile: "work")
        XCTAssertEqual(resolver.resolve(target), .arguments(["-P", "work"]))
        XCTAssertEqual(resolver.profileNames(for: "org.mozilla.firefox"), ["work", "default-release"])
    }

    func testMissingProfileAndUnknownBrowser() {
        let resolver = ProfileResolver(applicationSupport: support)
        if case .failed(let reason) = resolver.resolve(BrowserTarget(name: "Google Chrome", appType: .appName, profile: "ない")) {
            XCTAssertTrue(reason.contains("仕事"), reason)
        } else {
            XCTFail("見つからないはず")
        }
        if case .failed = resolver.resolve(BrowserTarget(name: "Safari", appType: .appName, profile: "仕事")) {
        } else {
            XCTFail("Safari はプロファイルを指定できない")
        }
        XCTAssertEqual(resolver.resolve(BrowserTarget(name: "Safari", appType: .appName)), .notRequested)
    }

    func testCatalogFindsByPath() {
        XCTAssertEqual(BrowserCatalog.find("/Applications/Google Chrome.app")?.bundleId, "com.google.Chrome")
        XCTAssertEqual(BrowserCatalog.find("FIREFOX")?.bundleId, "org.mozilla.firefox")
        XCTAssertNil(BrowserCatalog.find("Safari"))
    }
}

final class ConfigLocatorTests: XCTestCase {
    func testOrderAndCustomPath() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".config/finicky"), withIntermediateDirectories: true)

        XCTAssertNil(ConfigLocator.find(home: home))

        let nested = home.appendingPathComponent(".config/finicky/finicky.js")
        try "x".write(to: nested, atomically: true, encoding: .utf8)
        XCTAssertEqual(ConfigLocator.find(home: home)?.lastPathComponent, "finicky.js")

        let top = home.appendingPathComponent(".finicky.js")
        try "x".write(to: top, atomically: true, encoding: .utf8)
        XCTAssertEqual(ConfigLocator.find(home: home)?.resolvingSymlinksInPath(), top.resolvingSymlinksInPath())

        let custom = home.appendingPathComponent("my-rules.js")
        try "x".write(to: custom, atomically: true, encoding: .utf8)
        XCTAssertEqual(ConfigLocator.find(home: home, customPath: custom.path)?.lastPathComponent, "my-rules.js")
        XCTAssertNil(ConfigLocator.find(home: home, customPath: home.appendingPathComponent("none.js").path))

        XCTAssertEqual(ConfigLocator.candidates(home: home).count, 6)
        XCTAssertEqual(ConfigLocator.expandTilde("~/x.js", home: URL(fileURLWithPath: "/Users/a")), "/Users/a/x.js")
    }
}
