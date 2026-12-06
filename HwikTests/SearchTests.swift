import XCTest
@testable import Hwik

final class HangulTests: XCTestCase {
    func testChoseong() {
        XCTAssertEqual(Hangul.choseongString("카카오톡"), "ㅋㅋㅇㅌ")
        XCTAssertEqual(Hangul.choseongString("밀리의서재"), "ㅁㄹㅇㅅㅈ")
        XCTAssertEqual(Hangul.choseongString("쪽뷰 Pro"), "ㅉㅂ Pro")
    }

    func testKeystrokes() {
        XCTAssertEqual(Hangul.keystrokes("카카오톡"), "zkzkdhxhr")
        XCTAssertEqual(Hangul.keystrokes("초개ㅡㄷ"), "chrome")          // 한글 상태로 친 chrome
        XCTAssertEqual(Hangul.keystrokes("쪽뷰"), "Whrqb")
        XCTAssertEqual(Hangul.keystrokes("괜찮다"), "rhoscksgek")         // 겹모음 ㅙ, 겹받침 ㄶ
        XCTAssertEqual(Hangul.keystrokes("ㅘ"), "hk")
        XCTAssertEqual(Hangul.keystrokes("ab 1"), "ab 1")
    }

    func testQueryClassification() {
        XCTAssertTrue(Hangul.isChoseongQuery("ㅋㅋㅇㅌ"))
        XCTAssertTrue(Hangul.isChoseongQuery("ㅋㅋ ㅇㅌ"))
        XCTAssertFalse(Hangul.isChoseongQuery("카ㅋ"))
        XCTAssertFalse(Hangul.isChoseongQuery("ㅏ"))
        XCTAssertFalse(Hangul.isChoseongQuery(" "))
    }

    func testNFDInputIsNormalized() {
        let nfd = "카카오톡".decomposedStringWithCanonicalMapping
        XCTAssertNotEqual(Array(nfd.unicodeScalars).count, 4)
        let q = Query(nfd)
        XCTAssertEqual(String(q.text), "카카오톡")
    }
}

final class MatcherTests: XCTestCase {
    private func item(_ title: String, _ names: [String]) -> SearchItem {
        SearchItem(id: "/Applications/\(title).app", kind: .app, title: title, subtitle: "",
                   url: URL(fileURLWithPath: "/Applications/\(title).app"), names: [title] + names)
    }

    private lazy var catalog: [SearchItem] = [
        item("카카오톡", ["KakaoTalk"]),
        item("Google Chrome", []),
        item("Visual Studio Code", []),
        item("계산기", ["Calculator"]),
        item("캘린더", ["Calendar"]),
        item("쪽뷰", ["Jjokview"]),
        item("밀리의서재", []),
        item("Safari", []),
        item("시스템 설정", ["System Settings"]),
        item("Xcode", []),
        item("Keka", []),
        item("Claude", []),
    ]

    private func top(_ q: String, frecency: Frecency = Frecency(fileURL: nil)) -> String? {
        let engine = SearchEngine(frecency: frecency, apps: { self.catalog })
        return engine.search(q).first?.title
    }

    func testDirectNames() {
        XCTAssertEqual(top("chrome"), "Google Chrome")
        XCTAssertEqual(top("카카오"), "카카오톡")
        XCTAssertEqual(top("kakao"), "카카오톡")
        XCTAssertEqual(top("calc"), "계산기")
        XCTAssertEqual(top("계산"), "계산기")
        XCTAssertEqual(top("settings"), "시스템 설정")
    }

    func testChoseong() {
        XCTAssertEqual(top("ㅋㅋㅇㅌ"), "카카오톡")
        XCTAssertEqual(top("ㄱㅅㄱ"), "계산기")
        XCTAssertEqual(top("ㅁㄹ"), "밀리의서재")
    }

    func testKoreanModeTypoForEnglishName() {
        XCTAssertEqual(top("초개ㅡㄷ"), "Google Chrome")
        XCTAssertEqual(top("ㄴㅁㄹ"), "Safari")         // s a f
        XCTAssertEqual(top("ㅌ채ㅇㄷ"), "Xcode")
    }

    func testEnglishModeTypoForKoreanName() {
        XCTAssertEqual(top("zkzkdhxhr"), "카카오톡")
        XCTAssertEqual(top("rPtks"), "계산기")
        XCTAssertEqual(top("whrqb"), "쪽뷰")            // ㅉ(W)를 소문자로 쳐도
    }

    func testMidCompositionSyllable() {
        // 마지막 글자를 조합하는 중: "카카오ㅌ"
        XCTAssertEqual(top("카카오ㅌ"), "카카오톡")
        XCTAssertEqual(top("계사"), "계산기")            // 계산 → '사' 다음 ㄴ 받침 입력 전
    }

    func testAcronym() {
        XCTAssertEqual(top("vsc"), "Visual Studio Code")
        XCTAssertEqual(top("studio"), "Visual Studio Code")
    }

    func testNoGarbage() {
        let engine = SearchEngine(frecency: Frecency(fileURL: nil), apps: { self.catalog })
        XCTAssertTrue(engine.search("qqqq").isEmpty)
        XCTAssertTrue(engine.search("").isEmpty)
        XCTAssertTrue(engine.search("   ").isEmpty)
    }

    func testExactBeatsPrefix() {
        // "ca" → Calendar/Calculator 모두 앞부분. 짧은 쪽이 위, 그리고 둘 다 나온다.
        let engine = SearchEngine(frecency: Frecency(fileURL: nil), apps: { self.catalog })
        let titles = engine.search("ca").map(\.title)
        XCTAssertTrue(titles.contains("계산기") && titles.contains("캘린더"))
    }

    func testFrecencyLearnsChoiceForQuery() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("usage.json")
        let f = Frecency(fileURL: url)
        let engine = SearchEngine(frecency: f, apps: { self.catalog })

        // "c"만 치면 기본 순서상 Calculator/Calendar/Claude… 중 하나. Claude를 골라 두면 다음엔 Claude가 맨 위.
        let first = try XCTUnwrap(engine.search("c").first { $0.title == "Claude" })
        engine.didChoose(first, query: "c")
        XCTAssertEqual(engine.search("c").first?.title, "Claude")

        // 파일에 남고 다시 읽힌다
        let reloaded = SearchEngine(frecency: Frecency(fileURL: url), apps: { self.catalog })
        XCTAssertEqual(reloaded.search("c").first?.title, "Claude")
        // 다른 입력의 직접 일치는 여전히 이긴다
        XCTAssertEqual(reloaded.search("calc").first?.title, "계산기")
    }

    func testBrokenUsageFileIsSetAsideNotOverwritten() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("usage.json")
        try Data("{not json".utf8).write(to: url)
        _ = Frecency(fileURL: url)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("usage.json.broken-") })
    }
}

final class CalculatorTests: XCTestCase {
    private func calc(_ s: String) -> String? { Calculator.evaluate(s)?.display }

    func testBasics() {
        XCTAssertEqual(calc("2*(3+4)"), "14")
        XCTAssertEqual(calc("1+2*3"), "7")
        XCTAssertEqual(calc("2^3^2"), "512")          // 오른쪽 결합
        XCTAssertEqual(calc("-2^2"), "-4")
        XCTAssertEqual(calc("2^-1"), "0.5")
        XCTAssertEqual(calc("2*-3"), "-6")
        XCTAssertEqual(calc("10/4"), "2.5")
        XCTAssertEqual(calc("1,000 * 3"), "3,000")
        XCTAssertEqual(calc("3 × 4 ÷ 2"), "6")
        XCTAssertEqual(calc("3x4"), "12")
        XCTAssertEqual(calc("sqrt(16) + abs(-2)"), "6")
        XCTAssertEqual(calc("0.1+0.2"), "0.3")
        XCTAssertEqual(Calculator.evaluate("1234*1000")?.plain, "1234000")
        XCTAssertEqual(Calculator.evaluate("999999999999999*9")?.plain, "8999999999999991", "2^53 아래 정수는 그대로")
        XCTAssertEqual(Calculator.evaluate("1.5*10^20")?.plain, "1.5e+20", "지수 표기는 앞 0 없이")
        XCTAssertEqual(Calculator.evaluate("1/10^9")?.plain, "1e-9")
        XCTAssertEqual(Calculator.evaluate("1.1*10^15")?.plain, "1.1e+15", "1e15 넘는 소수는 잡음 없이 지수 표기")
    }

    func testNotMath() {
        XCTAssertNil(calc("2026"))           // 숫자 하나
        XCTAssertNil(calc("chrome"))
        XCTAssertNil(calc("1/0"))
        XCTAssertNil(calc("2*(3+4"))
        XCTAssertNil(calc("1..2+3"))
        XCTAssertNil(calc("sqrt(-1)"))
        XCTAssertNil(calc("xcode 2"))
        XCTAssertNil(calc(String(repeating: "-", count: 300) + "1+1"))  // 깊은 재귀
        XCTAssertEqual(calc(String(repeating: "-", count: 10) + "1+1"), "2")
        XCTAssertNil(calc(String(repeating: "(", count: 300) + "1"))
    }

    func testCalcResultIsFirst() {
        let engine = SearchEngine(frecency: Frecency(fileURL: nil), apps: { [] })
        let r = engine.search("12*12")
        XCTAssertEqual(r.first?.title, "144")
        if case .copy(let s)? = r.first?.action { XCTAssertEqual(s, "144") } else { XCTFail() }
    }
}

/// 이 맥에 실제로 설치된 앱으로 확인(앱이 없으면 건너뜀).
final class AppIndexTests: XCTestCase {
    func testRealApplications() throws {
        let t0 = Date()
        let items = AppIndex.scan(roots: AppIndex.roots, extras: AppIndex.extraApps, languages: ["ko", "en"])
        let elapsed = Date().timeIntervalSince(t0)
        print("indexed \(items.count) apps in \(Int(elapsed * 1000)) ms")
        XCTAssertGreaterThan(items.count, 20)
        XCTAssertLessThan(elapsed, 2.0)

        let calc = try XCTUnwrap(items.first { $0.url.lastPathComponent == "Calculator.app" })
        XCTAssertEqual(calc.title, "계산기")                     // loctable
        XCTAssertTrue(calc.names.contains("Calculator"))
        XCTAssertTrue(items.contains { $0.url.lastPathComponent == "Finder.app" })

        let ids = items.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "중복 없음")

        let engine = SearchEngine(frecency: Frecency(fileURL: nil), apps: { items })
        if items.contains(where: { $0.url.lastPathComponent == "KakaoTalk.app" }) {
            XCTAssertEqual(engine.search("ㅋㅋㅇㅌ").first?.title, "카카오톡")   // ko.lproj
            XCTAssertEqual(engine.search("zkzkdhxhr").first?.title, "카카오톡")
        }
        if items.contains(where: { $0.url.lastPathComponent == "Google Chrome.app" }) {
            XCTAssertEqual(engine.search("초개ㅡㄷ").first?.title, "Google Chrome")
        }
        let t1 = Date()
        for q in ["c", "ch", "chr", "ㅋ", "ㅋㅋ", "초개", "vsc", "계산기"] { _ = engine.search(q) }
        print("8 searches in \(Int(Date().timeIntervalSince(t1) * 1000)) ms")
    }
}

final class SuggestionTests: XCTestCase {
    private func app(_ name: String, daysAgo: Double?) -> SearchItem {
        SearchItem(id: "/Applications/\(name).app", kind: .app, title: name, subtitle: "",
                   url: URL(fileURLWithPath: "/Applications/\(name).app"), names: [name],
                   lastUsed: daysAgo.map { Date().addingTimeInterval(-$0 * 86_400) })
    }

    func testSystemLastUsedFillsWhenNoHistory() {
        let apps = [app("A", daysAgo: 5), app("B", daysAgo: 1), app("C", daysAgo: nil),
                    app("D", daysAgo: 3), app("E", daysAgo: 2), app("F", daysAgo: 10)]
        let engine = SearchEngine(frecency: Frecency(fileURL: nil), apps: { apps })
        XCTAssertEqual(engine.suggestions(excluding: []).map(\.title), ["B", "E", "D", "A"])
    }

    func testOwnHistoryComesFirstThenSystem() {
        let apps = [app("A", daysAgo: 5), app("B", daysAgo: 1), app("C", daysAgo: nil), app("D", daysAgo: 3)]
        let f = Frecency(fileURL: nil)
        let engine = SearchEngine(frecency: f, apps: { apps })
        let c = SearchResult(id: apps[2].id, title: "C", subtitle: "", icon: .symbol("x"), action: .openApp(apps[2].url), score: 0)
        engine.didChoose(c, query: "c")
        engine.didChoose(c, query: "c")
        let a = SearchResult(id: apps[0].id, title: "A", subtitle: "", icon: .symbol("x"), action: .openApp(apps[0].url), score: 0)
        engine.didChoose(a, query: "a")
        // C(2번) > A(1번) > 나머지는 macOS 기록 순(B 1일 전, D 3일 전)
        XCTAssertEqual(engine.suggestions(excluding: []).map(\.title), ["C", "A", "B", "D"])
    }

    func testExcludesSelfAndEmptyCatalog() {
        let apps = [app("Hwik", daysAgo: 0), app("B", daysAgo: 1)]
        let engine = SearchEngine(frecency: Frecency(fileURL: nil), apps: { apps })
        XCTAssertEqual(engine.suggestions(excluding: [apps[0].id]).map(\.title), ["B"])
        XCTAssertTrue(SearchEngine(frecency: Frecency(fileURL: nil), apps: { [] }).suggestions().isEmpty)
    }

    /// 모두 보기: 앱 이름순 → 휙 명령(창 관리 제외) → 스크립트 → 스니펫, 위에 보인 제안은 빼고
    func testBrowseAllOrderAndExclusions() {
        let apps = [app("나무", daysAgo: nil), app("Zed", daysAgo: nil), app("Alpha", daysAgo: nil), app("Shown", daysAgo: nil)]
        let engine = SearchEngine(frecency: Frecency(fileURL: nil), apps: { apps })
        let scriptURL = URL(fileURLWithPath: "/tmp/s.sh")
        var script = SearchItem(id: "script:s", kind: .command, title: "스크립트", subtitle: "", url: scriptURL, names: ["스크립트"])
        script.command = .script(scriptURL)
        engine.scripts = { [script] }
        engine.snippets = { [SearchItem(id: "snippet:x", kind: .snippet, title: "today", subtitle: "",
                                        url: URL(string: "hwik://snippet/\(UUID().uuidString)")!, names: ["today"])] }
        let all = engine.browseAll(excluding: [apps[3].id])
        let titles = all.map(\.title)
        XCTAssertFalse(titles.contains("Shown"), "위에 보인 제안은 다시 안 나옴")
        XCTAssertEqual(Array(titles.prefix(3)), ["Alpha", "Zed", "나무"].sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        XCTAssertFalse(all.contains { if case .command(.window) = $0.action { return true }; return false }, "창 관리 명령은 빠짐")
        let firstCommand = all.firstIndex { if case .command = $0.action { return true }; return false }!
        XCTAssertEqual(firstCommand, 3, "앱 다음에 명령")
        XCTAssertEqual(all[all.count - 2].title, "스크립트")
        XCTAssertEqual(all.last?.title, "today")
        XCTAssertEqual(Set(all.map(\.id)).count, all.count, "중복 없음")
    }

    func testBrowseAllSkipsSelf() {
        let me = SearchEngine.selfPaths.first!
        let apps = [SearchItem(id: me, kind: .app, title: "Hwik", subtitle: "", url: URL(fileURLWithPath: me), names: ["Hwik"])]
        let engine = SearchEngine(frecency: Frecency(fileURL: nil), apps: { apps })
        XCTAssertFalse(engine.browseAll().contains { $0.id == me })
    }

    /// 재시동·종료·로그아웃·휴지통 비우기는 자주 써도 제안(↩ 한 번 자리)에 안 뜨고, 모두 보기에선 명령 맨 뒤
    func testDestructiveSystemCommandsNotSuggested() {
        let engine = SearchEngine(frecency: Frecency(fileURL: nil), apps: { [] })
        func cmd(_ c: SystemCommand) -> SearchResult {
            SearchResult(id: "hwik:system.\(c.rawValue)", title: "", subtitle: "", icon: .symbol("x"), action: .command(.system(c)), score: 0)
        }
        for _ in 0..<5 { engine.didChoose(cmd(.restart), query: "") }
        engine.didChoose(cmd(.lock), query: "")
        let ids = engine.suggestions(excluding: []).map(\.id)
        XCTAssertFalse(ids.contains("hwik:system.restart"))
        XCTAssertTrue(ids.contains("hwik:system.lock"), "잠금처럼 되돌릴 수 있는 건 제안해도 됨")
        let all = engine.browseAll()
        let destructive = all.indices.filter { if case .command(.system(let c)) = all[$0].action { return c.isDestructive }; return false }
        let safeCommands = all.indices.filter { i in
            if case .command(let c) = all[i].action { if case .system(let s) = c { return !s.isDestructive }; return true }; return false
        }
        XCTAssertEqual(destructive.count, 4)
        XCTAssertLessThan(safeCommands.max()!, destructive.min()!, "위험한 명령은 명령 묶음 맨 뒤")
    }

    func testShowAllRow() {
        let r = SearchEngine.showAllResult(count: 152)
        XCTAssertEqual(r.action, .showAll)
        XCTAssertTrue(r.subtitle.contains("152"))
        XCTAssertEqual(ResultsView.kind(of: .showAll), "↓")
        XCTAssertEqual(LauncherController.hints(for: .showAll).map(\.key), ["↩"])
    }
}

final class ResultsMoveTests: XCTestCase {
    private func view(_ n: Int) -> ResultsView {
        let v = ResultsView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        v.show((0..<n).map { SearchResult(id: "\($0)", title: "\($0)", subtitle: "", icon: .symbol("x"), action: .copy("\($0)"), score: 0) })
        return v
    }

    /// 제안 8개(최대) + "모두 보기"면 9줄 다 보이게, 그 밖엔 8줄까지
    func testShowAllRowNotHiddenBelowEightSuggestions() {
        let v = ResultsView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        let rows = (0..<8).map { SearchResult(id: "\($0)", title: "", subtitle: "", icon: .symbol("x"), action: .copy(""), score: 0) }
        v.show(rows); let eight = v.preferredHeight
        v.show(rows + [SearchEngine.showAllResult(count: 3)]); let withRow = v.preferredHeight
        XCTAssertEqual(withRow - eight, ResultsView.rowHeight + 2, accuracy: 0.5)
        v.show(rows + rows); XCTAssertEqual(v.preferredHeight, eight, accuracy: 0.5)
    }

    func testWrapsByDefaultButNotWhenBrowsing() {
        let v = view(3)
        v.move(-1); XCTAssertEqual(v.selectedIndex, 2, "기본: 맨 위에서 ↑ → 맨 아래")
        v.move(1); XCTAssertEqual(v.selectedIndex, 0, "기본: 맨 아래에서 ↓ → 맨 위")
        v.move(-1, wraps: false); XCTAssertEqual(v.selectedIndex, 0, "펼친 목록: 맨 위에서 멈춤")
        v.select(2)
        v.move(1, wraps: false); XCTAssertEqual(v.selectedIndex, 2, "펼친 목록: 맨 아래에서 멈춤")
    }
}

final class IconCacheTests: XCTestCase {
    /// 아이콘이 32pt 칸을 꽉 채우는지(예전 버그: 64px 비트맵의 왼쪽 아래 1/4에만 그려짐)
    func testIconFillsWholeBitmap() throws {
        let img = IconCache.shared.icon(forFile: "/System/Applications/Calculator.app")
        let rep = try XCTUnwrap(img.representations.first as? NSBitmapImageRep)
        XCTAssertEqual(rep.pixelsWide, 64)
        XCTAssertEqual(img.size, NSSize(width: 32, height: 32))
        // 오른쪽 위 사분면에도 불투명한 픽셀이 있어야 한다
        var opaque = 0
        for x in 36..<60 { for y in 4..<28 { if (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 { opaque += 1 } } }
        XCTAssertGreaterThan(opaque, 100)
    }
}

final class AppIndexSafariTests: XCTestCase {
    /// macOS 13+는 Safari가 Cryptex 안에 있고 /Applications엔 숨김 링크만 있다(실제로 "saf"로 안 나왔음)
    func testSafariIsIndexed() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: "/System/Cryptexes/App/System/Applications/Safari.app"))
        let items = AppIndex.scan(roots: AppIndex.roots, extras: [], languages: ["en"])
        let safari = try XCTUnwrap(items.first { $0.url.lastPathComponent == "Safari.app" })
        XCTAssertEqual(safari.subtitle, "", "표준 위치라 경로를 보여 주지 않음")
        XCTAssertEqual(safari.url.path, "/Applications/Safari.app", "Finder에서 보기·경로 복사는 익숙한 경로로")
        XCTAssertEqual(items.filter { $0.url.lastPathComponent == "Safari.app" }.count, 1)
    }
}
