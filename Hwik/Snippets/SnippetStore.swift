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
            let decoded = try JSONDecoder().decode(FileFormat.self, from: data).snippets
            snippets = Self.uniqueIDs(decoded)
            loadedModDate = modDate
            brokenFileOnDisk = false
            // 겹친 id를 바꿨으면 바로 저장해 둔다(안 그러면 다시 읽을 때마다 새 id라 선택·사용 기록이 안 붙는다)
            if snippets.map(\.id) != decoded.map(\.id) { save() }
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

    /// 손으로 항목을 복사해 id까지 겹치면 뒤의 것에 새 id(겹친 채면 지우기는 둘 다 지우고 고치기는 앞의 것을 고친다)
    static func uniqueIDs(_ list: [Snippet]) -> [Snippet] {
        var seen = Set<UUID>()
        return list.map { s in
            var s = s
            if !seen.insert(s.id).inserted { s.id = UUID() }
            seen.insert(s.id)
            return s
        }
    }

    /// 실제로 쓸 파일: 심볼릭 링크(dotfiles 등)면 가리키는 파일에 쓴다 — 원자적 저장이 링크를 일반 파일로 바꾸지 않게
    private var writeURL: URL {
        guard let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: fileURL.path) else { return fileURL }
        return URL(fileURLWithPath: dest, relativeTo: fileURL.deletingLastPathComponent()).standardizedFileURL
    }

    /// 실제 파일의 수정 시각(링크면 가리키는 파일 — 링크 자체의 시각은 바뀌지 않는다)
    private var modDate: Date? {
        (try? FileManager.default.attributesOfItem(atPath: writeURL.path))?[.modificationDate] as? Date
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

    /// 지금 파일을 snippets.<what>-<시각>.json으로 남긴다(broken: 망가진 파일, conflict: 바깥에서 고친 뒤 아직 안 읽은 파일)
    private func backUpFile(_ what: String) throws {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        f.locale = Locale(identifier: "en_US_POSIX")
        let base = "\(fileURL.deletingPathExtension().lastPathComponent).\(what)-\(f.string(from: Date()))"
        let dir = fileURL.deletingLastPathComponent()
        // 같은 초에 또 남기면 이름이 겹쳐 copyItem이 실패하고 저장까지 멈춘다 → -2, -3…
        var backup = dir.appendingPathComponent("\(base).json")
        var n = 2
        while FileManager.default.fileExists(atPath: backup.path) {
            backup = dir.appendingPathComponent("\(base)-\(n).json")
            n += 1
        }
        try FileManager.default.copyItem(at: writeURL, to: backup)
        log.error("snippets file kept at \(backup.path, privacy: .public) (\(what, privacy: .public))")
    }

    private func save() {
        do {
            let target = writeURL
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: target.path) {
                if brokenFileOnDisk {
                    try backUpFile("broken")
                } else if modDate != loadedModDate {
                    // 설정 창이 열린 사이 파일을 손으로 고쳤다 → 덮어쓰기 전에 그 내용을 남긴다
                    try backUpFile("conflict")
                }
            }
            brokenFileOnDisk = false
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try enc.encode(FileFormat(snippets: snippets)).write(to: target, options: .atomic)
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
