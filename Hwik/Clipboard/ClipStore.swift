import CryptoKit
import Foundation
import os

/// 클립보드 기록 저장소.
/// ~/Library/Application Support/Hwik/clips.sqlite (권한 0600) + clips/<해시>.png (폴더 0700)
final class ClipStore {
    enum Kind: String { case text, image, files }

    struct Clip: Equatable {
        let id: Int64
        let kind: Kind
        /// 텍스트 본문 / 이미지 설명("이미지 1920×1080") / 파일 경로(줄바꿈으로 구분)
        let text: String
        let hash: String
        let created: Date
        let lastUsed: Date
        let sourceName: String?
        let sourceBundle: String?
        let imageFile: String?       // clips/ 안의 파일 이름
        /// 고정한 시각. 고정 항목은 맨 위(고정한 순서대로)이고 개수·기간 제한·모두 지우기에서 빠진다.
        var pinnedAt: Date? = nil
        var isPinned: Bool { pinnedAt != nil }

        var filePaths: [String] { kind == .files ? text.components(separatedBy: "\n").filter { !$0.isEmpty } : [] }
    }

    struct Limits {
        var maxCount = 1000
        var maxAgeDays: Double = 90
    }

    let baseDir: URL
    var imagesDir: URL { baseDir.appendingPathComponent("clips", isDirectory: true) }
    var limits = Limits()
    private let db: SQLiteDB
    private let now: () -> Date
    private let log = Logger(subsystem: "dev.papig.hwik", category: "clips")

    init(baseDir: URL, now: @escaping () -> Date = Date.init) throws {
        self.baseDir = baseDir
        self.now = now
        let fm = FileManager.default
        try fm.createDirectory(at: baseDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: baseDir.appendingPathComponent("clips"), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        let path = baseDir.appendingPathComponent("clips.sqlite").path
        db = try SQLiteDB(path: path)
        for suffix in ["", "-wal", "-shm"] where fm.fileExists(atPath: path + suffix) {
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path + suffix)
        }
        try db.exec("""
            CREATE TABLE IF NOT EXISTS clips(
              id INTEGER PRIMARY KEY,
              kind TEXT NOT NULL,
              text TEXT NOT NULL,
              hash TEXT NOT NULL UNIQUE,
              created REAL NOT NULL,
              last_used REAL NOT NULL,
              source_name TEXT,
              source_bundle TEXT,
              image_file TEXT
            );
            CREATE INDEX IF NOT EXISTS clips_last_used ON clips(last_used DESC);
            """)
        try migrate()
    }

    /// 예전 파일에 없는 열 추가(M2 첫 버전 → 핀)
    private func migrate() throws {
        var cols = Set<String>()
        try db.query("PRAGMA table_info(clips)") { if let n = $0.text(1) { cols.insert(n) } }
        if !cols.contains("pinned_at") { try db.exec("ALTER TABLE clips ADD COLUMN pinned_at REAL") }
    }

    static var defaultBaseDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hwik", isDirectory: true)
    }

    static func hash(kind: Kind, data: Data) -> String {
        var h = SHA256()
        h.update(data: Data(kind.rawValue.utf8))
        h.update(data: data)
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// 추가. 같은 내용(해시)이 있으면 새로 만들지 않고 맨 위로(last_used 갱신).
    @discardableResult
    func add(kind: Kind, text: String, hashData: Data, imagePNG: Data? = nil,
             sourceName: String?, sourceBundle: String?) -> Clip? {
        let h = Self.hash(kind: kind, data: hashData)
        let t = now().timeIntervalSince1970
        var imageFile: String?
        if let png = imagePNG {
            let name = "\(h).png"
            let url = imagesDir.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: url.path) {
                do {
                    try png.write(to: url, options: .atomic)
                    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                } catch {
                    log.error("image write failed: \(error.localizedDescription, privacy: .public)")
                    return nil
                }
            }
            imageFile = name
        }
        do {
            try db.run("""
                INSERT INTO clips(kind, text, hash, created, last_used, source_name, source_bundle, image_file)
                VALUES(?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(hash) DO UPDATE SET last_used = excluded.last_used,
                  source_name = excluded.source_name, source_bundle = excluded.source_bundle
                """, [.text(kind.rawValue), .text(text), .text(h), .double(t), .double(t),
                      sourceName.map { .text($0) } ?? .null, sourceBundle.map { .text($0) } ?? .null,
                      imageFile.map { .text($0) } ?? .null])
            prune()
            return clip(hash: h)
        } catch {
            log.error("add failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// 최근 순. query가 있으면 본문에 그 글자가 들어간 것만(대소문자 무시).
    func recent(matching query: String = "", limit: Int = 100) -> [Clip] {
        let q = query.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespaces)
        var out: [Clip] = []
        let cols = Self.columns
        do {
            if q.isEmpty {
                try db.query("SELECT \(cols) FROM clips ORDER BY \(Self.order) LIMIT ?", [.int(Int64(limit))]) { out.append(Self.row($0)) }
            } else {
                // LIKE는 ASCII만 대소문자를 무시하므로 instr(lower())로. 한글은 대소문자가 없다.
                try db.query("SELECT \(cols) FROM clips WHERE instr(lower(text), lower(?)) > 0 ORDER BY \(Self.order) LIMIT ?",
                             [.text(q), .int(Int64(limit))]) { out.append(Self.row($0)) }
            }
        } catch {
            log.error("query failed: \(error.localizedDescription, privacy: .public)")
        }
        return out
    }

    func clip(id: Int64) -> Clip? { fetchOne("id = ?", .int(id)) }
    func clip(hash: String) -> Clip? { fetchOne("hash = ?", .text(hash)) }

    var count: Int {
        var n = 0
        try? db.query("SELECT COUNT(*) FROM clips") { n = Int($0.int(0)) }
        return n
    }

    /// 고정 항목 먼저(고정한 순서), 나머지는 최근 순
    private static let order = "(pinned_at IS NULL), pinned_at ASC, last_used DESC, id DESC"
    private static let columns = "id, kind, text, hash, created, last_used, source_name, source_bundle, image_file, pinned_at"

    /// 고정/해제. 반환값 = 바뀐 뒤 고정 상태
    @discardableResult
    func togglePin(id: Int64) -> Bool {
        guard let c = clip(id: id) else { return false }
        let pin = !c.isPinned
        _ = try? db.run("UPDATE clips SET pinned_at = ? WHERE id = ?",
                    [pin ? .double(now().timeIntervalSince1970) : .null, .int(id)])
        return pin
    }

    var pinnedCount: Int {
        var n = 0
        try? db.query("SELECT COUNT(*) FROM clips WHERE pinned_at IS NOT NULL") { n = Int($0.int(0)) }
        return n
    }

    /// 붙여넣기 등으로 다시 쓰면 맨 위로
    func touch(id: Int64) {
        _ = try? db.run("UPDATE clips SET last_used = ? WHERE id = ?", [.double(now().timeIntervalSince1970), .int(id)])
    }

    func delete(id: Int64) {
        let file = clip(id: id)?.imageFile
        _ = try? db.run("DELETE FROM clips WHERE id = ?", [.int(id)])
        if let file { removeImage(file) }
    }

    /// 고정하지 않은 기록을 모두 지운다(고정 항목은 남김).
    func clearAll() {
        var keep = Set<String>()
        try? db.query("SELECT image_file FROM clips WHERE pinned_at IS NOT NULL AND image_file IS NOT NULL") {
            if let f = $0.text(0) { keep.insert(f) }
        }
        _ = try? db.run("DELETE FROM clips WHERE pinned_at IS NULL")
        try? db.exec("VACUUM")
        if let names = try? FileManager.default.contentsOfDirectory(atPath: imagesDir.path) {
            for n in names where !keep.contains(n) { removeImage(n) }
        }
    }

    /// 개수·기간 제한을 넘은 오래된 항목 삭제(이미지 파일도)
    func prune() {
        let cutoff = now().timeIntervalSince1970 - limits.maxAgeDays * 86_400
        var doomed: [(Int64, String?)] = []
        try? db.query("""
            SELECT id, image_file FROM clips
            WHERE pinned_at IS NULL AND (last_used < ? OR id NOT IN
              (SELECT id FROM clips WHERE pinned_at IS NULL ORDER BY last_used DESC, id DESC LIMIT ?))
            """, [.double(cutoff), .int(Int64(limits.maxCount))]) { doomed.append(($0.int(0), $0.text(1))) }
        guard !doomed.isEmpty else { return }
        for (id, file) in doomed {
            _ = try? db.run("DELETE FROM clips WHERE id = ?", [.int(id)])
            if let file { removeImage(file) }
        }
    }

    func imageURL(_ clip: Clip) -> URL? {
        clip.imageFile.map { imagesDir.appendingPathComponent($0) }
    }

    // MARK: 내부

    private func removeImage(_ name: String) {
        // 이름은 우리가 만든 "<해시>.png"만. 경로 조작 방지.
        guard !name.contains("/"), !name.hasPrefix(".") else { return }
        try? FileManager.default.removeItem(at: imagesDir.appendingPathComponent(name))
    }

    private func fetchOne(_ whereSQL: String, _ arg: SQLiteDB.Value) -> Clip? {
        var c: Clip?
        try? db.query("SELECT \(Self.columns) FROM clips WHERE \(whereSQL)",
                      [arg]) { c = Self.row($0) }
        return c
    }

    private static func row(_ r: SQLiteDB.Row) -> Clip {
        Clip(id: r.int(0), kind: Kind(rawValue: r.text(1) ?? "") ?? .text, text: r.text(2) ?? "", hash: r.text(3) ?? "",
             created: Date(timeIntervalSince1970: r.double(4)), lastUsed: Date(timeIntervalSince1970: r.double(5)),
             sourceName: r.text(6), sourceBundle: r.text(7), imageFile: r.text(8),
             pinnedAt: r.isNull(9) ? nil : Date(timeIntervalSince1970: r.double(9)))
    }
}
