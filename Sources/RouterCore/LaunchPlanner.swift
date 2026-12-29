import Foundation

/// ブラウザの開き方（/usr/bin/open に渡す引数）を決める。Finicky v4 と同じ組み立て方。
public enum LaunchPlanner {
    /// - Returns: open コマンドの引数。何も開かないときは nil。
    public static func openArguments(
        target: BrowserTarget,
        url: String,
        profileArguments: [String]?,
        openInBackgroundByDefault: Bool,
        home: URL
    ) -> [String]? {
        if target.appType == .none || target.name.isEmpty {
            return nil
        }

        var arguments: [String]
        switch target.appType {
        case .bundleId:
            arguments = ["-b", target.name]
        case .path:
            arguments = ["-a", ConfigLocator.expandTilde(target.name, home: home)]
        case .appName, .none:
            arguments = ["-a", target.name]
        }

        if target.openInBackground ?? openInBackgroundByDefault {
            arguments.append("-g")
        }

        let profileArguments = profileArguments ?? []
        let hasProfile = !profileArguments.isEmpty
        let hasCustomArguments = !target.args.isEmpty

        // プロファイルを切り替えるには、新しく起動する形（-n）にする必要がある
        if hasProfile {
            arguments.append("-n")
        }

        if hasProfile || hasCustomArguments {
            if !target.args.contains("--args") {
                arguments.append("--args")
            }
            arguments.append(contentsOf: profileArguments)
            if hasCustomArguments {
                // args を書いたときは URL を自分で args に入れる（Finicky と同じ）
                arguments.append(contentsOf: target.args)
            } else {
                arguments.append(url)
            }
        } else {
            arguments.append(url)
        }
        return arguments
    }

    /// 画面に出す用の、シェルでそのまま使える形。
    public static func commandLine(_ arguments: [String]) -> String {
        (["open"] + arguments).map(shellQuote).joined(separator: " ")
    }

    static func shellQuote(_ text: String) -> String {
        if !text.isEmpty, text.allSatisfy({ $0.isLetter || $0.isNumber || "-_./:=@%+,".contains($0) }), text.unicodeScalars.allSatisfy(\.isASCII) {
            return text
        }
        return "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
