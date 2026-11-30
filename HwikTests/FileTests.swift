import XCTest
@testable import Hwik

final class FileTests: XCTestCase {
    let home = "/Users/me"

    func testExclusions() {
        XCTAssertTrue(FileRanker.isExcluded("/Users/me/Library/Caches/x.txt", home: home))
        XCTAssertTrue(FileRanker.isExcluded("/Users/me/dev/app/node_modules/a/index.js", home: home))
        XCTAssertTrue(FileRanker.isExcluded("/Users/me/dev/tools/dusktty/target/debug/x.md", home: home))
        XCTAssertTrue(FileRanker.isExcluded("/Users/me/dev/hwik/build/dd/Hwik.app", home: home))
        XCTAssertTrue(FileRanker.isExcluded("/Users/me/.config/x.toml", home: home), "숨김 폴더")
        XCTAssertTrue(FileRanker.isExcluded("/Users/me/dev/.hidden.md", home: home), "숨김 파일")
        XCTAssertFalse(FileRanker.isExcluded("/Users/me/dev/apps-mac/hwik/DESIGN.md", home: home))
        XCTAssertTrue(FileRanker.isExcluded("/Users/me/Applications/Chrome Apps.localized/YouTube.app", home: home), "앱은 런처가 맡음")
        XCTAssertFalse(FileRanker.isExcluded("/Users/me/Downloads/[사진,원본] 여행 (1-25)", home: home))
    }

    func testRankPrefersNameMatchThenRecent() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func hit(_ path: String, daysAgo: Double?) -> FileSearch.Hit {
            FileSearch.Hit(url: URL(fileURLWithPath: path), name: (path as NSString).lastPathComponent,
                           lastUsed: daysAgo.map { now.addingTimeInterval(-$0 * 86_400) }, modified: nil, isFolder: false)
        }
        let hits = [
            hit("/Users/me/a/old-design-notes.md", daysAgo: 400),
            hit("/Users/me/a/DESIGN.md", daysAgo: 300),
            hit("/Users/me/a/b/c/d/design-recent.md", daysAgo: 0.5),
            hit("/Users/me/a/redesign.md", daysAgo: 200),
        ]
        let ranked = FileRanker.rank(hits, query: "design", now: now).map(\.name)
        XCTAssertEqual(ranked.first, "design-recent.md", "앞부분 일치 + 어제 연 파일")
        XCTAssertEqual(ranked[1], "DESIGN.md", "정확히 같은 이름")
        XCTAssertEqual(ranked.last, "redesign.md", "단어 중간 일치는 아래")
        XCTAssertEqual(FileRanker.rank(hits, query: "", now: now).first?.name, "design-recent.md", "빈 입력은 최근 순")
    }

    func testLikeEscapingAndPredicate() {
        XCTAssertEqual(FileSearch.escapeLike("a*b?c\\d"), "a\\*b\\?c\\\\d")
        let p = FileSearch.predicate(for: .init(text: "사진 여행", foldersOnly: true)).predicateFormat
        XCTAssertTrue(p.contains("사진") && p.contains("여행") && p.contains("public.folder"), p)
        let recent = FileSearch.predicate(for: .init(text: "  ", foldersOnly: false)).predicateFormat
        XCTAssertTrue(recent.contains("kMDItemLastUsedDate"), recent)
    }

    /// 실제 질의 객체에 넣어 본다(범위를 정한 질의라야 Spotlight가 조건을 검사한다).
    /// 예전 버그: 빈 입력의 1개짜리 AND 묶음 → NSInvalidArgumentException으로 앱 종료
    func testPredicatesAcceptedBySpotlight() {
        for (text, folders) in [("", false), ("design", false), ("사진 여행", false), ("", true), ("a*b?", true)] {
            let p = FileSearch.predicate(for: .init(text: text, foldersOnly: folders))
            if let c = p as? NSCompoundPredicate { XCTAssertGreaterThan(c.subpredicates.count, 1, "1개짜리 묶음 금지: \(text)") }
            let q = NSMetadataQuery()
            q.searchScopes = [NSMetadataQueryUserHomeScope]
            q.predicate = p       // 거부하면 여기서 예외(테스트 실패)
        }
    }

    func testInlineFilePrefix() {
        XCTAssertEqual(LauncherController.inlineFileQuery("'design"), "design")
        XCTAssertEqual(LauncherController.inlineFileQuery("f 만화"), "만화")
        XCTAssertNil(LauncherController.inlineFileQuery("firefox"))
        XCTAssertNil(LauncherController.inlineFileQuery("chrome"))
    }

    func testMoveKeepsBothAndRefusesNonsense() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("hwik-move-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b")
        try fm.createDirectory(at: a, withIntermediateDirectories: true)
        try fm.createDirectory(at: b, withIntermediateDirectories: true)
        let f1 = a.appendingPathComponent("보고서.txt")
        try Data("1".utf8).write(to: f1)
        try Data("existing".utf8).write(to: b.appendingPathComponent("보고서.txt"))

        let moved = try FileOps.move(f1, into: b)
        XCTAssertEqual(moved.lastPathComponent, "보고서 2.txt", "같은 이름이 있으면 둘 다 유지")
        XCTAssertFalse(fm.fileExists(atPath: f1.path))
        XCTAssertEqual(try String(contentsOf: b.appendingPathComponent("보고서.txt"), encoding: .utf8), "existing", "기존 파일 그대로")

        XCTAssertThrowsError(try FileOps.move(moved, into: b)) { XCTAssertEqual($0 as? FileOps.MoveError, .sameFolder) }
        let inner = a.appendingPathComponent("inner")
        try fm.createDirectory(at: inner, withIntermediateDirectories: true)
        XCTAssertThrowsError(try FileOps.move(a, into: inner)) { XCTAssertEqual($0 as? FileOps.MoveError, .intoItself) }

        let noExt = a.appendingPathComponent("Makefile")
        try Data().write(to: noExt)
        try Data().write(to: b.appendingPathComponent("Makefile"))
        XCTAssertEqual(try FileOps.move(noExt, into: b).lastPathComponent, "Makefile 2")
    }

    func testActionListFilterAndShortcuts() {
        let url = URL(fileURLWithPath: "/tmp/x.txt")
        XCTAssertEqual(LauncherController.actionResults(for: url, query: "").count, FileAction.allCases.count)
        XCTAssertEqual(LauncherController.actionResults(for: url, query: "휴지").first?.action, .file(.trash, url))
        XCTAssertEqual(LauncherController.actionResults(for: url, query: "ㄱㄹ").first?.action, .file(.copyPath, url), "경로 복사 초성")
        XCTAssertEqual(FileAction.trash.shortcut, "⌘⌫")
    }

    func testOpenWithListsDefaultAppFirst() throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("hwik-openwith-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: f)
        defer { try? FileManager.default.removeItem(at: f) }
        let all = LauncherController.openWithResults(for: f, query: "")
        XCTAssertFalse(all.isEmpty, "텍스트 파일을 열 앱이 있어야 함")
        XCTAssertEqual(all.first?.subtitle, "기본 앱")
        if case .openWith(let app, let file)? = all.first?.action {
            XCTAssertEqual(app, NSWorkspace.shared.urlForApplication(toOpen: f))
            XCTAssertEqual(file, f)
        } else { XCTFail() }
        XCTAssertEqual(Set(all.map(\.id)).count, all.count, "앱 중복 없음")
        XCTAssertTrue(LauncherController.openWithResults(for: f, query: "zzzz-없는앱").isEmpty)
    }

    func testFileCommandSearchable() {
        let engine = SearchEngine(frecency: Frecency(fileURL: nil), apps: { [] })
        XCTAssertEqual(engine.search("파일").first?.action, .command(.files))
        XCTAssertEqual(engine.search("ㅍㅇ ㄱㅅ").first?.action, .command(.files))
    }
}

final class FooterHintTests: XCTestCase {
    func testHintsFollowSelection() {
        let u = URL(fileURLWithPath: "/tmp/x")
        func keys(_ a: SearchResult.Action?) -> [String] { LauncherController.hints(for: a).map(\.key) }
        XCTAssertEqual(keys(.openApp(u)), ["↩", "⌘K"])
        XCTAssertEqual(keys(.openFile(u)), ["↩", "⌘Y", "⌘K"])
        XCTAssertEqual(keys(.clip(1)), ["↩", "⌘↩", "⇧⌘P", "⌘S", "⌘⌫"])
        XCTAssertEqual(keys(.copy("1")), ["↩"])
        XCTAssertEqual(LauncherController.hints(for: .command(.window(.maximize))).first?.label, "실행")
        XCTAssertEqual(keys(nil), [], "결과가 없으면 오른쪽은 비움")
        XCTAssertEqual(LauncherController.hints(for: .command(.script(u))).first?.label, "실행", "스크립트는 열기가 아니라 실행")
        XCTAssertEqual(LauncherController.hints(for: .command(.files)).first?.label, "열기")
    }
}

final class DesignTests: XCTestCase {
    func testPrettyExpression() {
        XCTAssertEqual(Calculator.pretty("2*(3+4)/7"), "2 × (3 + 4) ÷ 7")
        XCTAssertEqual(Calculator.pretty("-2^2"), "−2^2")
        XCTAssertEqual(Calculator.pretty("3 x 4"), "3 × 4", "숫자 사이 x는 곱하기")
        XCTAssertEqual(Calculator.pretty("3x4"), "3 × 4")
        XCTAssertEqual(Calculator.pretty("10-(-3)"), "10 − (−3)")
    }

    func testKindLabels() {
        let u = URL(fileURLWithPath: "/tmp")
        XCTAssertEqual(ResultsView.kind(of: .openApp(u)), "앱")
        XCTAssertEqual(ResultsView.kind(of: .command(.window(.maximize))), "창 관리")
        XCTAssertEqual(ResultsView.kind(of: .command(.script(u))), "스크립트")
        XCTAssertEqual(ResultsView.kind(of: .command(.clipboard)), "명령")
        XCTAssertEqual(ResultsView.kind(of: .openFile(u)), "폴더", "/tmp는 /private/tmp를 가리키는 링크")
        XCTAssertEqual(ResultsView.kind(of: .openFile(URL(fileURLWithPath: "/etc/hosts"))), "파일")
        XCTAssertEqual(ResultsView.kind(of: .clip(1)), "")
    }

    func testCalcRowIsEmphasizedTile() {
        let engine = SearchEngine(frecency: Frecency(fileURL: nil), apps: { [] })
        let r = engine.search("1+1").first
        XCTAssertEqual(r?.emphasis, true)
        XCTAssertEqual(r?.subtitle, "1 + 1")
    }

    func testStandardAppFolderHasNoPathSubtitle() throws {
        let calc = try XCTUnwrap(AppIndex.makeItem(URL(fileURLWithPath: "/System/Applications/Calculator.app"), languages: ["ko", "en"]))
        XCTAssertEqual(calc.item.subtitle, "Calculator", "표준 폴더는 경로 대신 영어 이름")
        let finder = try XCTUnwrap(AppIndex.makeItem(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"), languages: ["ko", "en"]))
        XCTAssertFalse(finder.item.subtitle.hasPrefix("/Applications"))
    }
}
