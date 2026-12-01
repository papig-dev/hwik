import Foundation
import os

/// 스크립트 폴더를 읽고 바뀌면 다시 읽는다. 기본 위치: ~/.config/hwik/scripts
final class ScriptStore {
    let dir: URL
    private(set) var scripts: [ScriptCommand] = []
    var onChange: (() -> Void)?
    private var watcher: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    /// 마지막으로 읽었을 때의 폴더 실제 경로 + 파일 이름·수정 시각
    private var signature = ""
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
        signature = currentSignature()
        log.info("scripts: \(self.scripts.map(\.title).joined(separator: ", "), privacy: .public)")
        onChange?()
    }

    /// 패널을 열 때: 폴더 이벤트가 안 나는 변경(편집기가 파일을 제자리에서 고침, 링크를 다른 폴더로 다시 연결)도 잡는다
    func reloadIfChanged() {
        guard currentSignature() != signature else { return }
        watch()
        reload()
    }

    private func currentSignature() -> String {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey],
                                                                  options: [.skipsHiddenFiles])) ?? []
        let entries = files.map { u in
            "\(u.lastPathComponent):\((try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0)"
        }.sorted()
        return ([dir.resolvingSymlinksInPath().path] + entries).joined(separator: "\n")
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
        watcher?.cancel()
        watcher = nil
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .extend], queue: .main)
        src.setEventHandler { [weak self, weak src] in
            guard let self else { return }
            // 폴더 자체가 지워지거나 옮겨지면(dotfiles 다시 연결, rm -rf 후 다시 만들기) 이 감시는 옛 폴더에 묶여 있다 → 새 폴더에 다시 건다
            let replaced = src.map { !$0.data.intersection([.delete, .rename]).isEmpty } ?? false
            self.pending?.cancel()
            let w = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if replaced { self.rewatch() }
                self.reload()
            }
            self.pending = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        watcher = src
    }

    /// 폴더가 다시 생길 때까지 잠깐씩 기다렸다가 감시를 다시 건다(없는 동안은 스크립트가 없는 것)
    private func rewatch(attempt: Int = 0) {
        if FileManager.default.fileExists(atPath: dir.path) {
            watch()
            reload()
        } else {
            watcher?.cancel()
            watcher = nil
            guard attempt < 60 else { return }      // 1분 안에 안 생기면 다음 실행 때까지(열 때 다시 확인)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.rewatch(attempt: attempt + 1) }
        }
    }
}
