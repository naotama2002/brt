import Foundation
import XCTest
@testable import RouterCore

final class StubHost: RouterHost {
    var keys = ModifierKeys()
    var running: Set<String> = []

    func modifierKeys() -> ModifierKeys { keys }
    func isAppRunning(_ identifier: String) -> Bool { running.contains(identifier) }
    func systemInfo() -> SystemInfo { SystemInfo(localizedName: "テストの Mac", name: "test.local") }
    func powerInfo() -> PowerInfo { PowerInfo(isCharging: false, isConnected: true, percentage: 55) }
}

final class RouterEngineTests: XCTestCase {
    private func engine(_ source: String, host: StubHost = StubHost(), file: String = "finicky.js") throws -> RouterEngine {
        let engine = RouterEngine(host: host)
        try engine.load(source: source, fileName: file)
        return engine
    }

    func testRuntimeScriptMatchesJavaScriptFile() throws {
        // js/runtime.js を変えたのに埋め込みを作り直し忘れていないか
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = try String(contentsOf: root.appendingPathComponent("js/runtime.js"), encoding: .utf8)
        XCTAssertEqual(RuntimeScript.source + "\n", script)
    }

    func testReadmeExample() throws {
        let engine = try engine("""
        export default {
          defaultBrowser: "Google Chrome",
          rewrite: [
            { match: "x.com/*", url: (url) => { url.host = "xcancel.com"; return url; } },
          ],
          handlers: [
            { match: "bsky.app/*", browser: "Firefox" },
            { match: ["google.com/*", "*.google.com*"], browser: "Google Chrome" },
          ],
        };
        """)
        XCTAssertEqual(engine.summary, ConfigSummary(handlers: 2, rewrites: 1, defaultBrowser: "Google Chrome"))
        XCTAssertEqual(engine.options, .defaults)

        let x = try engine.route(url: "https://x.com/a/status/1", opener: nil)
        XCTAssertEqual(x.url, "https://xcancel.com/a/status/1")
        XCTAssertEqual(x.browser, BrowserTarget(name: "Google Chrome", appType: .appName))
        XCTAssertNil(x.handlerIndex)
        XCTAssertEqual(x.rewrites, [0])

        let bsky = try engine.route(url: "https://bsky.app/profile/a", opener: nil)
        XCTAssertEqual(bsky.browser.name, "Firefox")
        XCTAssertEqual(bsky.handlerIndex, 0)
    }

    func testURLIsProvidedInsideJavaScriptCore() throws {
        let engine = try engine("""
        export default {
          defaultBrowser: "Safari",
          rewrite: [{
            match: "*",
            url: (url) => {
              url.searchParams.delete("utm_source");
              url.hash = "";
              return url;
            },
          }],
        };
        """)
        let outcome = try engine.route(url: "https://例え.jp/パス?utm_source=a&id=1#top", opener: nil)
        XCTAssertEqual(outcome.url, "https://xn--r8jz45g.jp/%E3%83%91%E3%82%B9?id=1")
    }

    func testOpenerModifiersAndHostFunctions() throws {
        let host = StubHost()
        let source = """
        export default {
          defaultBrowser: "Safari",
          handlers: [
            { match: (url, { opener }) => opener?.bundleId === "com.tinyspeck.slackmacgap", browser: "Google Chrome:仕事" },
            { match: () => finicky.getModifierKeys().option, browser: "Firefox" },
            { match: () => finicky.isAppRunning("Arc"), browser: { name: "company.thebrowser.Browser", openInBackground: true } },
            { match: () => finicky.getPowerInfo().percentage === 55 && finicky.getSystemInfo().name === "test.local", browser: null },
          ],
        };
        """
        let engine = try engine(source, host: host)

        let slack = OpenerInfo(name: "Slack", bundleId: "com.tinyspeck.slackmacgap", path: "/Applications/Slack.app")
        let fromSlack = try engine.route(url: "https://a.com/", opener: slack)
        XCTAssertEqual(fromSlack.browser, BrowserTarget(name: "Google Chrome", appType: .appName, profile: "仕事"))

        host.keys = ModifierKeys(option: true)
        XCTAssertEqual(try engine.route(url: "https://a.com/", opener: nil).browser.name, "Firefox")

        host.keys = ModifierKeys()
        host.running = ["Arc"]
        let arc = try engine.route(url: "https://a.com/", opener: nil).browser
        // オブジェクトで書いて appType を省くと、Finicky と同じく「アプリ名」として扱う
        XCTAssertEqual(arc.appType, .appName)
        XCTAssertEqual(arc.name, "company.thebrowser.Browser")
        XCTAssertEqual(arc.openInBackground, true)

        host.running = []
        XCTAssertEqual(try engine.route(url: "https://a.com/", opener: nil).browser.appType, AppType.none)
    }

    func testConsoleLogReachesSwift() throws {
        var logs: [LogEntry] = []
        let engine = RouterEngine(host: StubHost())
        engine.onLog = { logs.append($0) }
        try engine.load(source: """
        export default {
          defaultBrowser: "Safari",
          handlers: [{ match: (url) => { console.log("見た:", url.hostname); return false; }, browser: "Firefox" }],
        };
        """)
        _ = try engine.route(url: "https://a.com/", opener: nil)
        XCTAssertTrue(logs.contains { $0.level == .info && $0.message == "見た: a.com" })
    }

    func testOptions() throws {
        let engine = try engine("""
        export default {
          defaultBrowser: "Safari",
          options: { hideIcon: true, keepRunning: false, logRequests: true, checkForUpdates: true },
        };
        """)
        XCTAssertEqual(engine.options, ConfigOptions(hideIcon: true, keepRunning: false, logRequests: true))
        XCTAssertTrue(engine.warnings.contains { $0.contains("checkForUpdates") })
    }

    func testSyntaxErrorHasLineNumber() {
        let engine = RouterEngine(host: StubHost())
        XCTAssertThrowsError(try engine.load(source: "export default {\n  defaultBrowser: \"Safari\",\n  handlers: [ oops oops ]\n};")) { error in
            let message = (error as? ConfigLoadError)?.errorDescription ?? ""
            XCTAssertTrue(message.contains("3 行目"), message)
        }
        XCTAssertFalse(engine.isLoaded)
    }

    func testValidationProblems() {
        let engine = RouterEngine(host: StubHost())
        XCTAssertThrowsError(try engine.load(source: "export default { handlers: [{ match: 1 }] };")) { error in
            let messages = (error as? ConfigLoadError)?.messages ?? []
            XCTAssertTrue(messages.contains("defaultBrowser がありません"), "\(messages)")
            XCTAssertTrue(messages.contains { $0.hasPrefix("handlers[0].match") }, "\(messages)")
        }
    }

    func testFailedReloadKeepsPreviousConfig() throws {
        let engine = try engine("export default { defaultBrowser: \"Firefox\" };")
        XCTAssertThrowsError(try engine.load(source: "export default { };"))
        XCTAssertTrue(engine.isLoaded)
        XCTAssertEqual(try engine.route(url: "https://a.com/", opener: nil).browser.name, "Firefox")
    }

    func testRuleErrorFallsBackToDefault() throws {
        let engine = try engine("""
        export default {
          defaultBrowser: "Safari",
          handlers: [{ match: () => { throw new Error("壊れた"); }, browser: "Firefox" }],
        };
        """)
        let outcome = try engine.route(url: "https://a.com/", opener: nil)
        XCTAssertEqual(outcome.browser.name, "Safari")
        XCTAssertEqual(outcome.error, "壊れた")
    }

    func testDefaultBrowserErrorThrows() throws {
        let engine = try engine("export default { defaultBrowser: () => { throw new Error(\"だめ\"); } };")
        XCTAssertThrowsError(try engine.route(url: "https://a.com/", opener: nil))
    }

    func testTypeScriptConfig() throws {
        let engine = try engine("""
        import type { FinickyConfig } from "/Applications/Finicky.app/Contents/Resources/finicky.d.ts";

        type Name = "Firefox" | "Safari";
        const pick = (url: URL, { opener }: { opener: { bundleId: string } | null }): Name =>
          opener?.bundleId === "com.apple.mail" ? "Firefox" : "Safari";

        export default {
          defaultBrowser: "Safari",
          handlers: [{ match: (url: URL) => url.hostname.endsWith(".jp"), browser: pick }],
        } satisfies FinickyConfig;
        """, file: "finicky.ts")
        let mail = OpenerInfo(name: "メール", bundleId: "com.apple.mail", path: "/System/Applications/Mail.app")
        XCTAssertEqual(try engine.route(url: "https://a.jp/", opener: mail).browser.name, "Firefox")
        XCTAssertEqual(try engine.route(url: "https://a.jp/", opener: nil).browser.name, "Safari")
    }

    func testTypeScriptUnsupportedSyntaxHasLineNumber() {
        let engine = RouterEngine(host: StubHost())
        XCTAssertThrowsError(try engine.load(source: "const a = 1;\nenum Color { Red }\nexport default { defaultBrowser: \"Safari\" };", fileName: "finicky.ts")) { error in
            XCTAssertTrue(error.localizedDescription.contains("2 行目"), error.localizedDescription)
        }
    }

    func testTypeOnlyImportsAreIgnored() throws {
        let engine = try engine("""
        // @ts-check
        import type { FinickyConfig } from "/Applications/Finicky.app/Contents/Resources/finicky.d.ts";

        /** @type {import("/Applications/Finicky.app/Contents/Resources/finicky.d.ts").FinickyConfig} */
        export default { defaultBrowser: "Safari" };
        """)
        XCTAssertEqual(try engine.route(url: "https://a.com/", opener: nil).browser.name, "Safari")
    }

    func testLegacyModuleExports() throws {
        let engine = try engine("module.exports = { defaultBrowser: \"Firefox\" };")
        XCTAssertEqual(try engine.route(url: "https://a.com/", opener: nil).browser.name, "Firefox")
    }

    func testNoNetworkAPIsInsideJavaScript() throws {
        // JavaScriptCore の中には通信の手段がないこと
        let engine = try engine("""
        export default {
          defaultBrowser: () => [typeof fetch, typeof XMLHttpRequest, typeof WebSocket, typeof require].join(","),
        };
        """)
        XCTAssertEqual(try engine.route(url: "https://a.com/", opener: nil).browser.name, "undefined,undefined,undefined,undefined")
    }
}
