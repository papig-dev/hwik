import AppKit
import XCTest
@testable import Hwik

/// 실제 클립보드(.general)는 건드리지 않는다: 이름 붙은 임시 클립보드 + 임시 폴더.
final class ClipboardTests: XCTestCase {
    private var dir: URL!
    private var pb: NSPasteboard!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("hwik-clip-\(UUID().uuidString)")
        pb = NSPasteboard.withUniqueName()
    }

    override func tearDownWithError() throws {
        pb.releaseGlobally()
        try? FileManager.default.removeItem(at: dir)
    }

    private func makeStore() throws -> ClipStore {
        try ClipStore(baseDir: dir, now: { [unowned self] in self.clock })
    }

    private func makeMonitor(_ store: ClipStore, front: String? = "com.example.editor") -> ClipboardMonitor {
        ClipboardMonitor(pasteboard: pb, store: store, frontmost: { ("Editor", front) })
    }

    // MARK: 저장소

    func testAddDedupeAndOrder() throws {
        let s = try makeStore()
        s.add(kind: .text, text: "hello", hashData: Data("hello".utf8), sourceName: "A", sourceBundle: nil)
        clock += 10
        s.add(kind: .text, text: "world", hashData: Data("world".utf8), sourceName: "B", sourceBundle: nil)
        clock += 10
        s.add(kind: .text, text: "hello", hashData: Data("hello".utf8), sourceName: "C", sourceBundle: nil)   // 같은 내용
        XCTAssertEqual(s.count, 2, "같은 내용은 하나로")
        XCTAssertEqual(s.recent().map(\.text), ["hello", "world"], "다시 복사하면 맨 위로")
        XCTAssertEqual(s.recent().first?.sourceName, "C")
    }

    func testSearchIsCaseInsensitiveAndKorean() throws {
        let s = try makeStore()
        for t in ["Kubectl get pods", "안녕하세요 반갑습니다", "50% off"] {
            s.add(kind: .text, text: t, hashData: Data(t.utf8), sourceName: nil, sourceBundle: nil)
            clock += 1
        }
        XCTAssertEqual(s.recent(matching: "KUBECTL").map(\.text), ["Kubectl get pods"])
        XCTAssertEqual(s.recent(matching: "반갑").map(\.text), ["안녕하세요 반갑습니다"])
        XCTAssertEqual(s.recent(matching: "%").map(\.text), ["50% off"], "LIKE 와일드카드로 해석하지 않음")
        XCTAssertEqual(s.recent(matching: "'; DROP TABLE clips; --").count, 0)
        XCTAssertEqual(s.count, 3)
    }

    func testTouchDeletePruneAndPermissions() throws {
        let s = try makeStore()
        s.limits.maxCount = 3
        s.limits.maxAgeDays = 30
        var ids: [Int64] = []
        for i in 0..<5 {
            ids.append(s.add(kind: .text, text: "t\(i)", hashData: Data("t\(i)".utf8), sourceName: nil, sourceBundle: nil)!.id)
            clock += 1
        }
        XCTAssertEqual(s.recent().map(\.text), ["t4", "t3", "t2"], "개수 제한")
        s.touch(id: ids[2])
        XCTAssertEqual(s.recent().first?.text, "t2")
        s.delete(id: ids[3])
        XCTAssertEqual(s.recent().map(\.text), ["t2", "t4"])
        clock += 31 * 86_400
        s.prune()
        XCTAssertEqual(s.count, 0, "기간 제한")

        let attrs = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("clips.sqlite").path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let dirAttrs = try FileManager.default.attributesOfItem(atPath: s.imagesDir.path)
        XCTAssertEqual((dirAttrs[.posixPermissions] as? NSNumber)?.intValue, 0o700)
    }

    func testImageFileLifecycle() throws {
        let s = try makeStore()
        let png = Self.samplePNG()
        let c = try XCTUnwrap(s.add(kind: .image, text: "이미지 4×3", hashData: png, imagePNG: png, sourceName: nil, sourceBundle: nil))
        let url = try XCTUnwrap(s.imageURL(c))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNotNil(IconCache.shared.thumbnail(forImage: url.path), "목록 썸네일(줄여 읽기)")
        s.delete(id: c.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "삭제하면 파일도")
    }

    func testImageBytesCapDropsOldestUnpinned() throws {
        let s = try makeStore()
        let png = Self.samplePNG()
        s.limits.maxImageBytes = Int64(png.count * 2)      // 이미지 두 장까지
        var ids: [Int64] = []
        for i in 0..<4 {
            clock += 1
            // 내용이 달라야 다른 기록·파일(해시) — 같은 그림에 다른 해시 데이터
            let c = try XCTUnwrap(s.add(kind: .image, text: "이미지 \(i)", hashData: Data("img\(i)".utf8), imagePNG: png,
                                        sourceName: nil, sourceBundle: nil))
            ids.append(c.id)
            if i == 0 { s.togglePin(id: c.id) }             // 고정은 상한에 안 셈
        }
        let left = Set(s.recent().map(\.id))
        XCTAssertEqual(left, [ids[0], ids[2], ids[3]], "고정 + 최근 두 장만 남음")
        let files = try FileManager.default.contentsOfDirectory(atPath: s.imagesDir.path)
        XCTAssertEqual(files.count, 3, "지운 기록의 파일도 지움")
    }

    func testReopenKeepsHistory() throws {
        do {
            let s = try makeStore()
            s.add(kind: .text, text: "persist", hashData: Data("persist".utf8), sourceName: nil, sourceBundle: nil)
        }
        XCTAssertEqual(try makeStore().recent().map(\.text), ["persist"])
    }

    // MARK: 감시

    func testMonitorCapturesTextOnceAndIgnoresStartupContent() throws {
        pb.clearContents()
        pb.setString("이미 있던 내용", forType: .string)
        let s = try makeStore()
        let m = makeMonitor(s)
        XCTAssertEqual(m.poll(), .unchanged, "실행 전 내용은 기록 안 함")

        pb.clearContents()
        pb.setString("새로 복사", forType: .string)
        XCTAssertEqual(m.poll(), .saved(.text))
        XCTAssertEqual(m.poll(), .unchanged)
        XCTAssertEqual(s.recent().map(\.text), ["새로 복사"])
    }

    func testMonitorSkipsConcealedExcludedSelfAndBlank() throws {
        let s = try makeStore()
        let m = makeMonitor(s)

        pb.clearContents()
        pb.setString("secret-password", forType: .string)
        pb.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        XCTAssertEqual(m.poll(), .skippedConcealed)

        pb.clearContents()
        pb.setString("   \n ", forType: .string)
        XCTAssertEqual(m.poll(), .skippedEmpty)

        let m2 = makeMonitor(s, front: "com.1password.1password")
        pb.clearContents()
        pb.setString("from 1password", forType: .string)
        XCTAssertEqual(m2.poll(), .skippedExcludedApp)

        // 휙이 붙여넣기용으로 쓴 내용
        let c = try XCTUnwrap(s.add(kind: .text, text: "old", hashData: Data("old".utf8), sourceName: nil, sourceBundle: nil))
        Paster.write(c, store: s, to: pb)
        XCTAssertEqual(pb.string(forType: .string), "old")
        XCTAssertEqual(m.poll(), .skippedSelf)

        m.isPaused = true
        pb.clearContents()
        pb.setString("while paused", forType: .string)
        XCTAssertEqual(m.poll(), .paused)

        XCTAssertEqual(s.recent().map(\.text), ["old"], "아무것도 새로 기록되지 않음")
    }

    func testMonitorFilesAndImages() throws {
        let s = try makeStore()
        let m = makeMonitor(s)

        pb.clearContents()
        pb.writeObjects([URL(fileURLWithPath: "/Applications/Safari.app") as NSURL, URL(fileURLWithPath: "/tmp") as NSURL])
        XCTAssertEqual(m.poll(), .saved(.files))
        let files = try XCTUnwrap(s.recent().first)
        XCTAssertEqual(files.filePaths, ["/Applications/Safari.app", "/tmp"])
        XCTAssertEqual(ClipResults.title(files), "Safari.app 외 1개")

        clock += 1
        pb.clearContents()
        pb.setData(Self.samplePNG(), forType: .png)
        XCTAssertEqual(m.poll(), .saved(.image))
        let img = try XCTUnwrap(s.recent().first)
        XCTAssertEqual(img.text, "이미지 4×3")

        // 다시 넣으면 원래 형태로 복원된다
        Paster.write(files, store: s, to: pb)
        let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        XCTAssertEqual(urls?.map(\.path), ["/Applications/Safari.app", "/tmp"])
        Paster.write(img, store: s, to: pb)
        XCTAssertNotNil(pb.data(forType: .png))
    }

    func testTooLargeTextSkipped() throws {
        let s = try makeStore()
        let m = makeMonitor(s)
        pb.clearContents()
        pb.setString(String(repeating: "a", count: ClipboardMonitor.maxTextBytes + 1), forType: .string)
        XCTAssertEqual(m.poll(), .skippedTooLarge)
    }

    // MARK: 결과 줄

    func testCorruptDatabaseIsMovedAsideAndRecreated() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("this is not a database at all, just junk bytes".utf8).write(to: dir.appendingPathComponent("clips.sqlite"))
        let s = try ClipStore.openRecovering(baseDir: dir)
        XCTAssertNotNil(s.add(kind: .text, text: "다시 기록", hashData: Data("r".utf8), sourceName: nil, sourceBundle: nil))
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("clips.sqlite.corrupt-") }, "망가진 파일은 지우지 않고 남김")
        s.clearAll()
        let after = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertFalse(after.contains { $0.hasPrefix("clips.sqlite.corrupt-") }, "모두 지우기는 치워 둔 옛 기록도 지움")
        XCTAssertTrue(after.contains("clips.sqlite"))
    }

    func testTextWithNULAndLargeTextInList() throws {
        let s = try makeStore()
        let nul = "앞\u{0}뒤"
        let c = try XCTUnwrap(s.add(kind: .text, text: nul, hashData: Data(nul.utf8), sourceName: nil, sourceBundle: nil))
        XCTAssertEqual(s.clip(id: c.id)?.text, nul, "NUL 뒤가 잘리지 않음")
        let nulLines = "a\u{0}\nb\nc"
        let n = try XCTUnwrap(s.add(kind: .text, text: nulLines, hashData: Data(nulLines.utf8), sourceName: nil, sourceBundle: nil))
        let listedNul = try XCTUnwrap(s.recent().first { $0.id == n.id })
        XCTAssertEqual(ClipResults.title(listedNul), ClipResults.title(n), "목록 줄도 NUL에서 안 잘림")
        let big = "첫 줄\n" + String(repeating: "가나다라\n", count: 50_000) + "\n\n"
        let b = try XCTUnwrap(s.add(kind: .text, text: big, hashData: Data(big.utf8), sourceName: nil, sourceBundle: nil))
        let listed = try XCTUnwrap(s.recent().first { $0.id == b.id })
        XCTAssertLessThanOrEqual(listed.text.count, ClipStore.listPrefix, "목록은 앞부분만 읽음")
        XCTAssertEqual(listed.lineCount, 50_001)
        XCTAssertEqual(ClipResults.lineCount(big), 50_001, "DB와 같은 규칙")
        XCTAssertEqual(ClipResults.title(listed), ClipResults.title(try XCTUnwrap(s.clip(id: b.id))))
        XCTAssertEqual(s.clip(id: b.id)?.text, big, "붙여넣기용은 전체")
    }

    func testResultTitles() throws {
        let s = try makeStore()
        let c = try XCTUnwrap(s.add(kind: .text, text: "  첫 줄   입니다\n둘째 줄\n셋째", hashData: Data("x".utf8),
                                     sourceName: "메모", sourceBundle: nil))
        XCTAssertEqual(ClipResults.title(c), "첫 줄 입니다  (3줄)")
        XCTAssertTrue(ClipResults.subtitle(c, now: clock).hasPrefix("메모 · 방금"))
        let results = ClipResults.make(s, query: "")
        XCTAssertEqual(results.first?.action, .clip(c.id))
    }

    // MARK: 런처 명령·단축키 설정

    func testClipboardCommandIsSearchable() {
        let engine = SearchEngine(frecency: Frecency(fileURL: nil), apps: { [] })
        for q in ["클립", "clip", "ㅋㄹㅂㄷ", "zmfflq"] {
            XCTAssertEqual(engine.search(q).first?.action, .command(.clipboard), q)
        }
    }

    func testClipboardHotKeyPreferences() throws {
        let suite = "dev.papig.hwik.tests.\(UUID().uuidString)"
        let d = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        XCTAssertEqual(HotKeyPreferences.load(.clipboard, d), .controlCommandV, "기본값")
        HotKeyPreferences.save(.shiftCommandV, for: .clipboard, d)
        XCTAssertEqual(HotKeyPreferences.load(.clipboard, d), .shiftCommandV)
        HotKeyPreferences.save(nil, for: .clipboard, d)
        XCTAssertNil(HotKeyPreferences.load(.clipboard, d), "끄기")
        HotKeyPreferences.save(.optionCommandC, for: .clipboard, d)
        XCTAssertEqual(HotKeyPreferences.load(.clipboard, d), .optionCommandC, "다시 켜기")
        XCTAssertEqual(HotKeyPreferences.load(.launcher, d), .optionSpace, "런처 단축키는 그대로")
        XCTAssertEqual(HotKeySpec.controlCommandV.display, "⌃⌘V")
    }

    // MARK: 도우미

    static func samplePNG() -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 3, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.setColor(.red, atX: 1, y: 1)
        return rep.representation(using: .png, properties: [:])!
    }
}

final class ClipPinTests: XCTestCase {
    private var dir: URL!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() { dir = FileManager.default.temporaryDirectory.appendingPathComponent("hwik-pin-\(UUID().uuidString)") }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func store() throws -> ClipStore { try ClipStore(baseDir: dir, now: { [unowned self] in self.clock }) }

    @discardableResult
    private func add(_ s: ClipStore, _ t: String) -> Int64 {
        clock += 1
        return s.add(kind: .text, text: t, hashData: Data(t.utf8), sourceName: nil, sourceBundle: nil)!.id
    }

    func testPinnedFirstInPinOrderAndSurvivesNewCopies() throws {
        let s = try store()
        let a = add(s, "a"), b = add(s, "b")
        add(s, "c")
        clock += 1; s.togglePin(id: b)
        clock += 1; s.togglePin(id: a)
        add(s, "d")
        add(s, "b")                                   // 고정 항목을 다시 복사해도 자리는 그대로
        XCTAssertEqual(s.recent().map(\.text), ["b", "a", "d", "c"])
        XCTAssertEqual(s.recent(matching: "a").map(\.text), ["a"])
        XCTAssertTrue(s.clip(id: b)!.isPinned)
        XCTAssertFalse(s.togglePin(id: b), "다시 누르면 해제")
        XCTAssertEqual(s.recent().map(\.text), ["a", "b", "d", "c"])
    }

    func testPinnedExemptFromLimitsAndClearAll() throws {
        let s = try store()
        s.limits.maxCount = 2
        s.limits.maxAgeDays = 1
        let keep = add(s, "keep")
        s.togglePin(id: keep)
        for i in 0..<5 { add(s, "n\(i)") }
        XCTAssertEqual(s.recent().map(\.text), ["keep", "n4", "n3"], "고정은 개수에 안 셈")
        clock += 3 * 86_400
        s.prune()
        XCTAssertEqual(s.recent().map(\.text), ["keep"], "기간 제한에서도 빠짐")
        add(s, "x")
        s.clearAll()
        XCTAssertEqual(s.recent().map(\.text), ["keep"], "모두 지우기에서도 남김")
        XCTAssertEqual(s.pinnedCount, 1)
    }

    func testMigratesOldDatabaseWithoutPinColumn() throws {
        // M2 첫 버전 스키마로 만든 파일
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let old = try SQLiteDB(path: dir.appendingPathComponent("clips.sqlite").path)
        try old.exec("""
            CREATE TABLE clips(id INTEGER PRIMARY KEY, kind TEXT NOT NULL, text TEXT NOT NULL, hash TEXT NOT NULL UNIQUE,
              created REAL NOT NULL, last_used REAL NOT NULL, source_name TEXT, source_bundle TEXT, image_file TEXT);
            INSERT INTO clips(kind, text, hash, created, last_used) VALUES('text', 'legacy', 'h1', 1, 1);
            """)
        let s = try store()
        XCTAssertEqual(s.recent().map(\.text), ["legacy"])
        let id = try XCTUnwrap(s.recent().first?.id)
        XCTAssertTrue(s.togglePin(id: id))
        XCTAssertTrue(ClipResults.subtitle(s.clip(id: id)!, now: clock).hasPrefix("📌 고정"))
    }
}
