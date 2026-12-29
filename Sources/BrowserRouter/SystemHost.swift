import AppKit
import IOKit.ps
import RouterCore

/// 設定の中の finicky.getModifierKeys() などに、この Mac の状態を渡す。
final class SystemHost: RouterHost {
    /// 「URL を試す」画面で修飾キーを指定したときだけ使う。
    var overrideModifierKeys: ModifierKeys?

    func modifierKeys() -> ModifierKeys {
        if let overrideModifierKeys {
            return overrideModifierKeys
        }
        let flags = NSEvent.modifierFlags
        return ModifierKeys(
            shift: flags.contains(.shift),
            option: flags.contains(.option),
            command: flags.contains(.command),
            control: flags.contains(.control),
            capsLock: flags.contains(.capsLock),
            fn: flags.contains(.function)
        )
    }

    func isAppRunning(_ identifier: String) -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            app.bundleIdentifier == identifier || app.localizedName == identifier || app.bundleURL?.path == identifier
        }
    }

    func systemInfo() -> SystemInfo {
        var buffer = [CChar](repeating: 0, count: 256)
        let name = gethostname(&buffer, buffer.count) == 0 ? String(cString: buffer) : ""
        return SystemInfo(localizedName: Host.current().localizedName ?? "", name: name)
    }

    func powerInfo() -> PowerInfo {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else {
            return PowerInfo(isCharging: false, isConnected: false, percentage: nil)
        }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description["Type"] as? String == "InternalBattery"
            else { continue }
            let isCharging = description["Is Charging"] as? Bool ?? false
            let isConnected = description["Power Source State"] as? String == "AC Power"
            var percentage: Double?
            if let current = description["Current Capacity"] as? Int,
               let maximum = description["Max Capacity"] as? Int, maximum > 0 {
                percentage = Double(current) * 100 / Double(maximum)
            }
            return PowerInfo(isCharging: isCharging, isConnected: isConnected, percentage: percentage)
        }
        return PowerInfo(isCharging: false, isConnected: false, percentage: nil)
    }
}
