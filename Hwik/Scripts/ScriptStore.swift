import Foundation
import os

/// 스크립트 폴더를 읽고 바뀌면 다시 읽는다. 기본 위치: ~/.config/hwik/scripts
final class ScriptStore {
    let dir: URL
    private(set) var scripts: [ScriptCommand] = []
    var onChange: (() -> Void)?
    private var watcher: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    private let log = Logger(subsystem: "dev.papig.hwik", category: "scripts")

    static var defaultDir: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".config/hwik/scripts", isDirectory: true)
    }

    init(dir: URL = ScriptStore.defaultDir) {
        self.dir = dir
    }

    func start() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        reload()
        watch()
    }

    func reload() {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])) ?? []
        scripts = files.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count < 2_000_000,
                  let text = String(data: data.prefix(8192), encoding: .utf8)
            else { return nil }
            return ScriptCommand.parse(url, text: text)
        }
        log.info("scripts: \(self.scripts.map(\.title).joined(separator: ", "), privacy: .public)")
        onChange?()
    }

    /// URL ==는 /var ↔ /private/var 같은 표기 차이로 어긋난다 → 실제 경로로 비교
    func script(at url: URL) -> ScriptCommand? {
        let target = url.resolvingSymlinksInPath().standardizedFileURL.path
        return scripts.first { $0.url.resolvingSymlinksInPath().standardizedFileURL.path == target }
    }

    /// 런처 검색 대상
    var searchItems: [SearchItem] {
        scripts.map { s in
            var names = [s.title, s.url.deletingPathExtension().lastPathComponent]
            if let k = s.keyword { names.insert(k, at: 0) }
            let sub = [s.keyword.map { L("common.keyword_value", ["keyword": $0]) }, s.subtitle.isEmpty ? nil : s.subtitle].compactMap { $0 }
            var item = SearchItem(id: s.id, kind: .command, title: s.title,
                                  subtitle: sub.isEmpty ? L("script.default_subtitle") : sub.joined(separator: " · "),
                                  url: s.url, names: names, symbol: s.symbol, command: .script(s.url))
            item.keyword = s.keyword
            return item
        }
    }

    private func watch() {
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .extend], queue: .main)
        src.setEventHandler { [weak self] in
            self?.pending?.cancel()
            let w = DispatchWorkItem { self?.reload() }
            self?.pending = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        watcher = src
    }
}
