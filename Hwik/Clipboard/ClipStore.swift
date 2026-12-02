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
        /// 목록용으로 읽은 기록(recent)은 본문 앞부분만 들고 줄 수는 DB에서 센 값을 갖는다. nil이면 text가 전체 본문.
        var lineCount: Int? = nil

        var filePaths: [String] { kind == .files ? text.components(separatedBy: "\n").filter { !$0.isEmpty } : [] }
    }

    struct Limits {
        var maxCount = 1000
        var maxAgeDays: Double = 90
        /// 고정하지 않은 이미지 파일의 합계 상한. 넘으면 오래 안 쓴 이미지 기록부터 지운다(스크린샷을 많이 복사해도 디스크가 끝없이 차지 않게).
        var maxImageBytes: Int64 = 500_000_000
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

    /// 열기. 파일이 망가졌으면(DB가 아님·손상) 옆으로 치워 두고 새로 만든다 — 그대로 두면 실행할 때마다 기록이 조용히 꺼진다.
    /// 잠김·디스크 가득 참 같은 오류는 파일을 건드리지 않고 그대로 던진다.
    static func openRecovering(baseDir: URL, now: @escaping () -> Date = Date.init) throws -> ClipStore {
        do {
            return try ClipStore(baseDir: baseDir, now: now)
        } catch let e as SQLiteDB.DBError where e.isCorrupt {
            let fm = FileManager.default
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyyMMdd-HHmmss"
            let stamp = f.string(from: now())
            let path = baseDir.appendingPathComponent("clips.sqlite").path
            for suffix in ["", "-wal", "-shm"] where fm.fileExists(atPath: path + suffix) {
                try fm.moveItem(atPath: path + suffix, toPath: "\(path).corrupt-\(stamp)\(suffix)")
            }
            Logger(subsystem: "dev.papig.hwik", category: "clips")
                .error("clips.sqlite was corrupt (\(e.message, privacy: .public)), moved aside as clips.sqlite.corrupt-\(stamp, privacy: .public)")
            return try ClipStore(baseDir: baseDir, now: now)
        }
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
        var wroteImage = false
        if let png = imagePNG {
            let name = "\(h).png"
            let url = imagesDir.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: url.path) {
                do {
                    try png.write(to: url, options: .atomic)
                    wroteImage = true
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
            prune(images: imagePNG != nil)
            return clip(hash: h)
        } catch {
            log.error("add failed: \(error.localizedDescription, privacy: .public)")
            // 방금 쓴 이미지 파일이 기록 없이 남지 않게(디스크 가득 참 등)
            if wroteImage, let imageFile { removeImage(imageFile) }
            return nil
        }
    }

    /// 최근 순. query가 있으면 본문에 그 글자가 들어간 것만(대소문자 무시).
    func recent(matching query: String = "", limit: Int = 100) -> [Clip] {
        let q = query.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespaces)
        var out: [Clip] = []
        let cols = Self.listColumns
        do {
            if q.isEmpty {
                try db.query("SELECT \(cols) FROM clips ORDER BY \(Self.order) LIMIT ?", [.int(Int64(limit))]) { out.append(Self.row($0, listed: true)) }
            } else {
                // LIKE는 ASCII만 대소문자를 무시하므로 instr(lower())로. 한글은 대소문자가 없다.
                try db.query("SELECT \(cols) FROM clips WHERE instr(lower(text), lower(?)) > 0 ORDER BY \(Self.order) LIMIT ?",
                             [.text(q), .int(Int64(limit))]) { out.append(Self.row($0, listed: true)) }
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
    /// 목록용: 큰 글(최대 2MB)을 입력할 때마다 통째로 읽지 않게 앞부분만, 줄 수는 SQLite가 센다(앞뒤 공백 줄 제외 — lineCount와 같은 규칙).
    /// 붙여넣기·미리보기는 clip(id:)로 전체를 다시 읽는다.
    static let listPrefix = 4000
    /// NUL이 든 글은 SQLite 글자 함수(substr·length)가 NUL에서 멈추므로 통째로 읽고 줄 수는 Swift가 센다(드묾).
    private static let listColumns = """
        id, kind,
        CASE WHEN kind = 'text' AND instr(CAST(text AS BLOB), x'00') = 0 THEN substr(text, 1, \(listPrefix)) ELSE text END,
        hash, created, last_used, source_name, source_bundle, image_file, pinned_at,
        CASE WHEN kind = 'text' AND instr(CAST(text AS BLOB), x'00') = 0 THEN
          CASE WHEN trim(text, char(10, 13, 32, 9)) = '' THEN 0
          ELSE length(trim(text, char(10, 13, 32, 9))) - length(replace(trim(text, char(10, 13, 32, 9)), char(10), '')) + 1 END
        END
        """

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
        // 손상돼 옆으로 치워 둔 옛 기록도("모두 지우기"인데 디스크에 남지 않게)
        if let names = try? FileManager.default.contentsOfDirectory(atPath: baseDir.path) {
            for n in names where n.hasPrefix("clips.sqlite.corrupt-") {
                try? FileManager.default.removeItem(at: baseDir.appendingPathComponent(n))
            }
        }
    }

    /// 개수·기간 제한을 넘은 오래된 항목 삭제(이미지 파일도)
    /// images: 이미지 용량 상한도 본다(이미지를 넣을 때·시작할 때만 — 파일 크기를 하나씩 읽으므로)
    func prune(images: Bool = true) {
        defer { if images { pruneImages() } }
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

    /// 고정하지 않은 이미지를 최근 순으로 더해 가다 상한을 넘는 것부터 지운다. 맨 위(방금 복사한) 하나는 남긴다.
    private func pruneImages() {
        var rows: [(Int64, String)] = []
        try? db.query("""
            SELECT id, image_file FROM clips WHERE pinned_at IS NULL AND image_file IS NOT NULL
            ORDER BY last_used DESC, id DESC
            """) { r in if let f = r.text(1) { rows.append((r.int(0), f)) } }
        var total: Int64 = 0
        for (i, (id, file)) in rows.enumerated() {
            let size = (try? FileManager.default.attributesOfItem(atPath: imagesDir.appendingPathComponent(file).path))?[.size] as? Int64 ?? 0
            total += size
            guard i > 0, total > limits.maxImageBytes else { continue }
            _ = try? db.run("DELETE FROM clips WHERE id = ?", [.int(id)])
            removeImage(file)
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

    private static func row(_ r: SQLiteDB.Row, listed: Bool = false) -> Clip {
        Clip(id: r.int(0), kind: Kind(rawValue: r.text(1) ?? "") ?? .text, text: r.text(2) ?? "", hash: r.text(3) ?? "",
             created: Date(timeIntervalSince1970: r.double(4)), lastUsed: Date(timeIntervalSince1970: r.double(5)),
             sourceName: r.text(6), sourceBundle: r.text(7), imageFile: r.text(8),
             pinnedAt: r.isNull(9) ? nil : Date(timeIntervalSince1970: r.double(9)),
             lineCount: listed && !r.isNull(10) ? Int(r.int(10)) : nil)
    }
}
