import Carbon.HIToolbox
import XCTest
@testable import Hwik

final class SnippetExpanderTests: XCTestCase {
    // 2026-11-29 14:05:09 (일요일), 시험은 현재 시간대 기준
    private let now: Date = {
        var c = DateComponents()
        c.year = 2026; c.month = 11; c.day = 29; c.hour = 14; c.minute = 5; c.second = 9
        return Calendar(identifier: .gregorian).date(from: c)!
    }()

    func testDateTimeTokens() {
        XCTAssertEqual(SnippetExpander.expand("{date}", now: now).text, "2026-11-29")
        XCTAssertEqual(SnippetExpander.expand("{time}", now: now).text, "14:05")
        XCTAssertEqual(SnippetExpander.expand("{datetime}", now: now).text, "2026-11-29 14:05")
        XCTAssertEqual(SnippetExpander.expand("{weekday}", now: now).text, "일요일")
        XCTAssertEqual(SnippetExpander.expand("{date:yyyy년 M월 d일 EEEE}", now: now).text, "2026년 11월 29일 일요일")
        XCTAssertEqual(SnippetExpander.expand("{time:HH:mm:ss}", now: now).text, "14:05:09")
    }

    func testClipboardAndUUID() {
        XCTAssertEqual(SnippetExpander.expand("> {clipboard}", clipboard: "인용").text, "> 인용")
        XCTAssertEqual(SnippetExpander.expand("[{clipboard}]", clipboard: nil).text, "[]")
        XCTAssertEqual(SnippetExpander.expand("id={uuid}", uuid: { "X" }).text, "id=X")
    }

    func testCursorPosition() {
        let e = SnippetExpander.expand("<b>{cursor}</b>")
        XCTAssertEqual(e.text, "<b></b>")
        XCTAssertEqual(e.cursorBack, 4)
        // 첫 번째 {cursor}만, 나머지는 지운다
        let two = SnippetExpander.expand("a{cursor}b{cursor}c")
        XCTAssertEqual(two.text, "abc")
        XCTAssertEqual(two.cursorBack, 2)
        XCTAssertNil(SnippetExpander.expand("plain").cursorBack)
        // 한글·줄바꿈도 글자 하나씩(← 한 번 = 글자 하나)
        let ko = SnippetExpander.expand("안녕{cursor}하세요\n끝")
        XCTAssertEqual(ko.cursorBack, 5)
    }

    func testUnknownBracesUntouched() {
        let code = "func f() { return {x} } {date"
        XCTAssertEqual(SnippetExpander.expand(code, now: now).text, code)
        XCTAssertEqual(SnippetExpander.placeholders(in: "{date} {cursor} {date} {foo}"), ["{date}", "{cursor}"])
    }
}

final class SnippetStoreTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("hwik-snip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    func testSeedsWhenMissingAndRoundTrips() throws {
        let url = dir.appendingPathComponent("sub/snippets.json")
        let store = SnippetStore(fileURL: url)
        store.load()
        XCTAssertEqual(store.snippets.count, SnippetStore.samples.count)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        var s = store.add(Snippet(name: "주소", keyword: ";addr", text: "서울시\n{cursor}"))
        s.text = "부산시"
        store.update(s)
        let again = SnippetStore(fileURL: url)
        again.load()
        XCTAssertEqual(again.snippet(id: s.id)?.text, "부산시")
        again.delete(id: s.id)
        let third = SnippetStore(fileURL: url)
        third.load()
        XCTAssertNil(third.snippet(id: s.id))
    }

    func testHandEditedFileWithoutIDs() throws {
        let url = dir.appendingPathComponent("snippets.json")
        try #"{"snippets":[{"name":"서명","text":"감사합니다"}]}"#.write(to: url, atomically: true, encoding: .utf8)
        let store = SnippetStore(fileURL: url)
        store.load()
        XCTAssertEqual(store.snippets.map(\.name), ["서명"])
        XCTAssertEqual(store.snippets.first?.keyword, "")
    }

    func testBrokenFileIsNotOverwritten() throws {
        let url = dir.appendingPathComponent("snippets.json")
        try "{ broken".write(to: url, atomically: true, encoding: .utf8)
        let store = SnippetStore(fileURL: url)
        store.load()
        XCTAssertTrue(store.snippets.isEmpty)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "{ broken")
    }

    func testSaveKeepsOutsideEditMadeWhileOpen() throws {
        let url = dir.appendingPathComponent("snippets.json")
        let store = SnippetStore(fileURL: url)
        store.load(seed: [Snippet(name: "a", text: "1")])
        // 설정 창이 열린 사이 손으로 고침(아직 다시 읽지 않음) → 설정 창에서 저장
        try #"{"snippets":[{"name":"hand","text":"2"}]}"#.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: url.path)
        store.add(Snippet(name: "b", text: "3"))
        let kept = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("snippets.conflict-") }
        XCTAssertEqual(kept.count, 1, "덮어쓰기 전에 손으로 고친 파일을 남김")
        XCTAssertTrue(try String(contentsOf: dir.appendingPathComponent(kept[0]), encoding: .utf8).contains("hand"))
        // 평소 저장은 백업을 만들지 않음
        store.add(Snippet(name: "c", text: "4"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.contains(".conflict-") }.count, 1)
        // 같은 초에 또 바깥에서 고쳐도 백업 이름이 겹쳐 저장이 멈추지 않음
        try #"{"snippets":[{"name":"hand2","text":"5"}]}"#.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(10)], ofItemAtPath: url.path)
        store.add(Snippet(name: "d", text: "6"))
        XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).contains("\"d\""), "저장됨")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.contains(".conflict-") }.count, 2)
    }

    func testSaveFollowsSymlink() throws {
        let real = dir.appendingPathComponent("dotfiles/snippets.json")
        try FileManager.default.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #"{"snippets":[]}"#.write(to: real, atomically: true, encoding: .utf8)
        let link = dir.appendingPathComponent("snippets.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let store = SnippetStore(fileURL: link)
        store.load()
        store.add(Snippet(name: "linked", text: "x"))
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link.path), "링크는 링크로 남음")
        XCTAssertTrue(try String(contentsOf: real, encoding: .utf8).contains("linked"), "가리키는 파일에 저장")
        // 링크 너머 파일을 바깥에서 고치면 알아챈다(링크 자체의 시각은 안 바뀜)
        try #"{"snippets":[{"name":"pulled","text":"y"}]}"#.write(to: real, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: real.path)
        store.reloadIfChanged()
        XCTAssertEqual(store.snippets.map(\.name), ["pulled"])
    }

    func testDuplicateIDsGetSeparated() throws {
        let url = dir.appendingPathComponent("snippets.json")
        let id = UUID().uuidString
        try #"{"snippets":[{"id":"\#(id)","name":"a","text":"1"},{"id":"\#(id)","name":"b","text":"2"}]}"#
            .write(to: url, atomically: true, encoding: .utf8)
        let store = SnippetStore(fileURL: url)
        store.load()
        XCTAssertEqual(Set(store.snippets.map(\.id)).count, 2)
        let again = SnippetStore(fileURL: url)
        again.load()
        XCTAssertEqual(again.snippets.map(\.id), store.snippets.map(\.id), "새 id는 저장돼 다시 읽어도 같음")
        store.delete(id: store.snippets[1].id)
        XCTAssertEqual(store.snippets.map(\.name), ["a"], "하나만 지워짐")
    }

    func testReloadIfChangedPicksUpOutsideEdits() throws {
        let url = dir.appendingPathComponent("snippets.json")
        let store = SnippetStore(fileURL: url)
        store.load(seed: [Snippet(name: "a", text: "1")])
        try #"{"snippets":[{"name":"b","text":"2"}]}"#.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: url.path)
        store.reloadIfChanged()
        XCTAssertEqual(store.snippets.map(\.name), ["b"])
    }

    func testKeywordClash() {
        let store = SnippetStore(fileURL: dir.appendingPathComponent("x.json"))
        store.load(seed: [])
        let a = store.add(Snippet(name: "A", keyword: ";sig", text: ""))
        let b = store.add(Snippet(name: "B", keyword: " ;SIG ", text: ""))
        let c = store.add(Snippet(name: "C", keyword: "", text: ""))
        XCTAssertEqual(store.keywordClash(for: b)?.id, a.id)
        XCTAssertNil(store.keywordClash(for: c))
    }

    func testSearchFindsSnippetByKeywordAndHangul() {
        let store = SnippetStore(fileURL: dir.appendingPathComponent("x.json"))
        store.load(seed: [Snippet(name: "회사 주소", keyword: "addr", text: "서울시 어딘가")])
        let engine = SearchEngine(frecency: Frecency(fileURL: nil), apps: { [] })
        engine.snippets = { store.searchItems }
        let byKeyword = engine.search("addr")
        XCTAssertEqual(byKeyword.first?.title, "회사 주소")
        if case .snippet(let id) = byKeyword.first?.action { XCTAssertEqual(id, store.snippets[0].id) } else { XCTFail() }
        XCTAssertEqual(engine.search("ㅎㅅㅈㅅ").first?.title, "회사 주소")      // 띄어쓰기 없는 초성
        XCTAssertEqual(engine.search("ㅎㅅ ㅈㅅ").first?.title, "회사 주소")
        XCTAssertEqual(ResultsView.kind(of: byKeyword[0].action), "스니펫")
        XCTAssertEqual(LauncherController.hints(for: byKeyword[0].action).map(\.key), ["↩", "⌘↩", "⌘E"])
        // 고치면 검색 대상도 바로 바뀐다(캐시 무효화)
        var s = store.snippets[0]
        s.name = "집 주소"
        store.update(s)
        XCTAssertEqual(engine.search("addr").first?.title, "집 주소")
    }

    func testSnippetsCommandListed() {
        let engine = SearchEngine(frecency: Frecency(fileURL: nil), apps: { [] })
        XCTAssertEqual(engine.search("스니펫").first?.action, .command(.snippets))
        XCTAssertEqual(engine.search("snippet").first?.action, .command(.snippets))
    }

    func testPasteboardSnapshotRestore() {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        pb.clearContents()
        pb.setString("원래 내용", forType: .string)
        pb.setString("<b>원래</b>", forType: .html)
        let saved = PasteboardSnapshot.take(pb)
        pb.clearContents()
        pb.setString("스니펫", forType: .string)
        PasteboardSnapshot.restore(saved, to: pb)
        XCTAssertEqual(pb.string(forType: .string), "원래 내용")
        XCTAssertEqual(pb.string(forType: .html), "<b>원래</b>")
        XCTAssertTrue(pb.types?.contains(ClipboardMonitor.internalType) ?? false)   // 다시 기록되지 않게
    }
}

final class HotKeyRecorderRulesTests: XCTestCase {
    func testAcceptableCombos() {
        XCTAssertTrue(HotKeySpec.isAcceptable(keyCode: kVK_Space, modifiers: [.option]))
        XCTAssertTrue(HotKeySpec.isAcceptable(keyCode: kVK_ANSI_V, modifiers: [.control, .command]))
        XCTAssertFalse(HotKeySpec.isAcceptable(keyCode: kVK_ANSI_A, modifiers: []))
        XCTAssertFalse(HotKeySpec.isAcceptable(keyCode: kVK_ANSI_A, modifiers: [.shift]))
    }

    func testMoreKeyNames() {
        XCTAssertEqual(HotKeySpec(keyCode: kVK_ANSI_5, modifiers: [.command]).display, "⌘5")
        XCTAssertEqual(HotKeySpec(keyCode: kVK_F5, modifiers: [.control]).display, "⌃F5")
        XCTAssertEqual(HotKeySpec(keyCode: kVK_ANSI_Slash, modifiers: [.option, .command]).display, "⌥⌘/")
        XCTAssertEqual(HotKeySpec.modifierSymbols([.command, .control]), "⌃⌘")
    }
}
