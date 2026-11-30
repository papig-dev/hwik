import AppKit
import os

/// 스니펫 저장소: ~/.config/hwik/snippets.json(사람이 읽고 고칠 수 있는 JSON, 스크립트 폴더 옆).
/// 설정 창이 고치면 바로 저장하고, 파일을 손으로 고치면 패널을 열 때 다시 읽는다.
final class SnippetStore: ObservableObject {
    @Published private(set) var snippets: [Snippet] = [] { didSet { cachedItems = nil } }
    private var cachedItems: [SearchItem]?
    let fileURL: URL
    private var loadedModDate: Date?
    /// 마지막으로 읽을 때 파일이 망가져 있었다 → 다음 저장 전에 그 파일을 옆에 남긴다(덮어써서 잃지 않게)
    private var brokenFileOnDisk = false
    private let log = Logger(subsystem: "dev.papig.hwik", category: "snippets")

    private struct FileFormat: Codable {
        var version: Int? = 1     // 손으로 만든 파일엔 없어도 된다
        var snippets: [Snippet]
    }

    static var defaultURL: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".config/hwik/snippets.json")
    }

    /// 처음 쓸 때 넣어 두는 예시(파일이 없을 때만, 그때 언어로)
    static var samples: [Snippet] {
        [
            Snippet(name: L("snippet.sample.today"), keyword: "today", text: L("snippet.sample.today.text")),
            Snippet(name: L("snippet.sample.now"), keyword: "now", text: "{datetime}"),
        ]
    }

    init(fileURL: URL = SnippetStore.defaultURL) {
        self.fileURL = fileURL
    }

    /// 파일을 읽는다. 없으면 seed를 넣고 만든다.
    func load(seed: [Snippet] = SnippetStore.samples) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else {
            snippets = seed
            if !seed.isEmpty { save() }
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            snippets = try JSONDecoder().decode(FileFormat.self, from: data).snippets
            loadedModDate = modDate
            brokenFileOnDisk = false
        } catch {
            // 망가진 파일은 덮어쓰지 않는다(손으로 고치다 생긴 실수일 수 있음). 그대로 두고 빈 목록으로.
            log.error("snippets.json unreadable: \(error.localizedDescription, privacy: .public)")
            loadedModDate = modDate
            brokenFileOnDisk = true
        }
    }

    /// 파일이 바깥에서 바뀌었으면 다시 읽는다(패널 열 때)
    func reloadIfChanged() {
        guard let m = modDate, m != loadedModDate else { return }
        load(seed: [])
    }

    private var modDate: Date? {
        (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.modificationDate] as? Date
    }

    func snippet(id: UUID) -> Snippet? { snippets.first { $0.id == id } }

    @discardableResult
    func add(_ s: Snippet) -> Snippet {
        snippets.append(s)
        save()
        return s
    }

    func update(_ s: Snippet) {
        guard let i = snippets.firstIndex(where: { $0.id == s.id }), snippets[i] != s else { return }
        snippets[i] = s
        save()
    }

    func delete(id: UUID) {
        snippets.removeAll { $0.id == id }
        save()
    }

    /// 같은 키워드를 쓰는 다른 스니펫
    func keywordClash(for s: Snippet) -> Snippet? {
        let k = s.trimmedKeyword
        guard !k.isEmpty else { return nil }
        return snippets.first { $0.id != s.id && $0.trimmedKeyword.caseInsensitiveCompare(k) == .orderedSame }
    }

    /// 망가진 파일을 snippets.broken-<시각>.json으로 옮긴다
    private func backUpBrokenFile() throws {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        f.locale = Locale(identifier: "en_US_POSIX")
        let backup = fileURL.deletingLastPathComponent()
            .appendingPathComponent("\(fileURL.deletingPathExtension().lastPathComponent).broken-\(f.string(from: Date())).json")
        try FileManager.default.moveItem(at: fileURL, to: backup)
        log.error("broken snippets file kept at \(backup.path, privacy: .public)")
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if brokenFileOnDisk, FileManager.default.fileExists(atPath: fileURL.path) {
                try backUpBrokenFile()
            }
            brokenFileOnDisk = false
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try enc.encode(FileFormat(snippets: snippets)).write(to: fileURL, options: .atomic)
            loadedModDate = modDate
        } catch {
            log.error("snippets save failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// 언어가 바뀌면 부제("키워드 …")를 다시 만든다
    func invalidateSearchItems() { cachedItems = nil }

    /// 런처 검색 대상
    var searchItems: [SearchItem] {
        if let cachedItems { return cachedItems }
        let items = makeSearchItems()
        cachedItems = items
        return items
    }

    private func makeSearchItems() -> [SearchItem] {
        snippets.map { s in
            let firstLine = s.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            let sub = [s.trimmedKeyword.isEmpty ? nil : L("common.keyword_value", ["keyword": s.trimmedKeyword]), firstLine.isEmpty ? nil : firstLine]
                .compactMap { $0 }.joined(separator: " · ")
            var item = SearchItem(id: "snippet:\(s.id.uuidString)", kind: .snippet, title: s.name.isEmpty ? L("snippet.untitled") : s.name,
                                  subtitle: sub.isEmpty ? L("kind.snippet") : sub,
                                  url: URL(string: "hwik://snippet/\(s.id.uuidString)")!,
                                  names: [s.trimmedKeyword, s.name])
            item.keyword = s.trimmedKeyword.isEmpty ? nil : s.trimmedKeyword
            return item
        }
    }
}

/// 스니펫 붙여넣기: 원래 클립보드를 잠깐 비켜 두었다가 돌려놓는다(스니펫이 클립보드를 덮어쓰지 않게).
enum PasteboardSnapshot {
    static func take(_ pb: NSPasteboard = .general) -> [NSPasteboardItem] {
        (pb.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for t in item.types {
                if let d = item.data(forType: t) { copy.setData(d, forType: t) }
            }
            return copy
        }
    }

    /// 휙 표시를 붙여 돌려놓는다(감시기가 같은 내용을 다시 기록하지 않게)
    static func restore(_ items: [NSPasteboardItem], to pb: NSPasteboard = .general) {
        pb.clearContents()
        guard !items.isEmpty else { return }
        items[0].setData(Data(), forType: ClipboardMonitor.internalType)
        pb.writeObjects(items)
    }
}
