import AppKit
import RouterCore
import ServiceManagement

/// メニューバーのアイコンとメニュー。
final class StatusBarController: NSObject, NSMenuDelegate {
    private unowned let app: AppDelegate
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()

    init(app: AppDelegate) {
        self.app = app
        super.init()
        menu.delegate = self
        item.menu = menu
        refresh()
    }

    deinit {
        NSStatusBar.system.removeStatusItem(item)
    }

    func refresh() {
        let hasProblem = app.config.error != nil || app.lastLaunchProblem != nil
        let symbol = hasProblem ? "exclamationmark.triangle" : "arrow.triangle.branch"
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "ブラウザ振り分け")
        item.button?.toolTip = hasProblem ? "ブラウザ振り分け（問題があります）" : "ブラウザ振り分け"
    }

    // MARK: - メニュー

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let config = app.config
        let home = app.home.path

        if let path = config.path {
            let shortPath = path.path.replacingOccurrences(of: home, with: "~")
            menu.addItem(disabled("設定: \(shortPath)"))
            if let summary = config.summary {
                menu.addItem(disabled("ルール \(summary.handlers) 件・書き換え \(summary.rewrites) 件・既定 \(summary.defaultBrowser)"))
            }
        }
        if let error = config.error {
            let first = error.split(separator: "\n").first.map(String.init) ?? error
            menu.addItem(disabled("⚠︎ " + truncate(first, 70)))
        }
        if let problem = app.lastLaunchProblem {
            menu.addItem(disabled("⚠︎ 前回: " + truncate(problem, 70)))
        }

        menu.addItem(.separator())

        let recent = NSMenuItem(title: "最近の振り分け", action: nil, keyEquivalent: "")
        let recentMenu = NSMenu()
        let records = app.activity.records.prefix(15)
        if records.isEmpty {
            recentMenu.addItem(disabled("まだありません"))
        } else {
            for record in records {
                let from = record.openerName.map { "\($0) → " } ?? ""
                let title = "\(from)\(record.browser)　\(truncate(Self.shortURL(record.finalURL), 60))"
                let entry = NSMenuItem(title: title, action: #selector(copyURL(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = record.finalURL
                entry.toolTip = "元: \(record.originalURL)\n開いた URL: \(record.finalURL)\nルール: \(record.rule)" + (record.problem.map { "\n\($0)" } ?? "") + "\nクリックで URL をコピー"
                if record.problem != nil {
                    entry.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "問題あり")
                }
                recentMenu.addItem(entry)
            }
        }
        recent.submenu = recentMenu
        menu.addItem(recent)

        menu.addItem(action("ログを見る…", #selector(openLog), key: "l"))
        menu.addItem(action("URL を試す…", #selector(openTester), key: "t"))

        menu.addItem(.separator())

        if config.path != nil {
            menu.addItem(action("設定ファイルを開く", #selector(openConfig), key: "e"))
            menu.addItem(action("設定ファイルを Finder で表示", #selector(revealConfig)))
        } else {
            menu.addItem(action("設定ファイルを作る（~/.finicky.js）", #selector(createConfig)))
        }
        menu.addItem(action("設定を読み直す", #selector(reloadConfig), key: "r"))

        menu.addItem(.separator())

        let isDefault = DefaultBrowser.isThisAppDefault
        let makeDefault = action(isDefault ? "既定のブラウザになっています" : "既定のブラウザにする…", #selector(makeDefaultBrowser))
        makeDefault.state = isDefault ? .on : .off
        makeDefault.isEnabled = !isDefault
        menu.addItem(makeDefault)

        let fallback = NSMenuItem(title: "設定が読めないときに使うブラウザ", action: nil, keyEquivalent: "")
        let fallbackMenu = NSMenu()
        let current = app.settings.fallbackBrowserBundleId
        for browser in DefaultBrowser.installedBrowsers() {
            let entry = NSMenuItem(title: browser.name, action: #selector(chooseFallback(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = browser.bundleId
            entry.state = browser.bundleId == current ? .on : .off
            fallbackMenu.addItem(entry)
        }
        fallback.submenu = fallbackMenu
        menu.addItem(fallback)

        let login = action("ログイン時に起動", #selector(toggleLoginItem))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        menu.addItem(action("終了", #selector(quit), key: "q"))
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func action(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = self
        return item
    }

    private func truncate(_ text: String, _ length: Int) -> String {
        text.count > length ? String(text.prefix(length - 1)) + "…" : text
    }

    static func shortURL(_ text: String) -> String {
        var result = text
        for prefix in ["https://", "http://"] where result.hasPrefix(prefix) {
            result.removeFirst(prefix.count)
        }
        return result
    }

    // MARK: - 操作

    @objc private func copyURL(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url, forType: .string)
    }

    @objc private func openLog() {
        app.showTester(tab: .log)
    }

    @objc private func openTester() {
        app.showTester(tab: .tryURL)
    }

    @objc private func openConfig() {
        app.openConfigInEditor()
    }

    @objc private func revealConfig() {
        app.revealConfigInFinder()
    }

    @objc private func createConfig() {
        app.createStarterConfig()
    }

    @objc private func reloadConfig() {
        app.reloadConfig(onlyIfChanged: false)
    }

    @objc private func makeDefaultBrowser() {
        DefaultBrowser.makeThisAppDefault { [weak self] error in
            guard let self else { return }
            if let error {
                self.app.activity.note(.error, "既定のブラウザにできませんでした: \(error)")
            } else {
                self.app.activity.note(.info, "既定のブラウザにしました")
            }
        }
    }

    @objc private func chooseFallback(_ sender: NSMenuItem) {
        guard let bundleId = sender.representedObject as? String else { return }
        app.settings.fallbackBrowserBundleId = bundleId
    }

    @objc private func toggleLoginItem() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            app.activity.note(.error, "ログイン時に起動の設定を変えられませんでした: \(error.localizedDescription)")
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
