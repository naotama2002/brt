import Foundation

/// 設定ファイルと、それが置かれるフォルダを見張り、変わったら知らせる。
/// エディタは保存のときにファイルを置き換えることが多いので、変化のたびに見張り直す。
final class ConfigWatcher {
    private var sources: [DispatchSourceFileSystemObject] = []
    private var pending: DispatchWorkItem?
    private let onChange: () -> Void

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    func watch(file: URL?, directories: [URL]) {
        stop()
        var targets = directories
        if let file {
            targets.insert(file, at: 0)
        }
        for target in targets {
            let descriptor = open(target.path, O_EVTONLY)
            if descriptor < 0 {
                continue
            }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor,
                eventMask: [.write, .delete, .rename, .extend, .attrib, .link],
                queue: .main
            )
            source.setEventHandler { [weak self] in
                self?.scheduleChange()
            }
            source.setCancelHandler {
                close(descriptor)
            }
            source.resume()
            sources.append(source)
        }
    }

    func stop() {
        pending?.cancel()
        pending = nil
        for source in sources {
            source.cancel()
        }
        sources.removeAll()
    }

    private func scheduleChange() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.onChange()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }
}
