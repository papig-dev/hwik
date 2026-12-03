import XCTest
@testable import Hwik

final class L10nPackTests: XCTestCase {
    private func builtin(_ c: String) throws -> LanguagePack {
        try XCTUnwrap(L10n.loadBuiltin(c, bundle: .main), "앱에 lang-\(c).json이 들어 있어야 함")
    }

    private static func placeholders(_ s: String) -> Set<String> {
        let re = try! NSRegularExpression(pattern: #"\{([a-z]+)\}"#)
        let ns = s as NSString
        return Set(re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) })
    }

    /// 코드가 넘기는 값 이름({n} 등)은 번역해도 같아야 한다. 스니펫 토큰은 글자 그대로라 예외.
    private static let snippetTokens: Set<String> = ["date", "time", "datetime", "weekday", "clipboard", "cursor", "uuid"]

    func testKoAndEnHaveSameKeysAndPlaceholders() throws {
        let ko = try builtin("ko"), en = try builtin("en")
        let koKeys = Set(ko.strings.keys), enKeys = Set(en.strings.keys.filter { !$0.contains("#") })
        XCTAssertEqual(koKeys.subtracting(enKeys), [], "영어에 빠진 키")
        XCTAssertEqual(enKeys.subtracting(koKeys), [], "한국어에 빠진 키")
        for (k, v) in en.strings {
            let base = k.components(separatedBy: "#")[0]
            guard let kv = ko.strings[base] else { continue }
            XCTAssertEqual(Self.placeholders(v).subtracting(Self.snippetTokens), Self.placeholders(kv).subtracting(Self.snippetTokens), k)
        }
        XCTAssertEqual(ko.code, "ko")
        XCTAssertEqual(en.code, "en")
    }

    /// 소스의 L("키")가 모두 팩에 있고, 팩의 키는 모두 어딘가에서 쓴다(동적 키는 접두사로)
    func testEverySourceKeyExistsAndNoneUnused() throws {
        let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Hwik")
        let re = try NSRegularExpression(pattern: #"L\(\s*"([a-z0-9_.]+)""#)
        var used = Set<String>()
        let files = FileManager.default.enumerator(at: src, includingPropertiesForKeys: nil)!
        for case let url as URL in files where url.pathExtension == "swift" {
            let s = try String(contentsOf: url, encoding: .utf8)
            let ns = s as NSString
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) { used.insert(ns.substring(with: m.range(at: 1))) }
            // 삼항 L(a ? "x" : "y")
            let tern = try NSRegularExpression(pattern: #"L\([^()"]*\?\s*"([a-z0-9_.]+)"\s*:\s*"([a-z0-9_.]+)""#)
            for m in tern.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                used.insert(ns.substring(with: m.range(at: 1))); used.insert(ns.substring(with: m.range(at: 2)))
            }
        }
        XCTAssertGreaterThan(used.count, 150, "소스 검사가 키를 못 찾음")
        // 문자열을 이어 붙여 만드는 키
        for a in WindowAction.allCases { used.formUnion(["window.\(a.rawValue)", "window.\(a.rawValue).aliases"]) }
        for a in FileAction.allCases { used.insert("file_action.\(a.rawValue)") }
        for c in ["clipboard", "files", "snippets", "keepawake"] { used.formUnion(["command.\(c)", "command.\(c).subtitle", "command.\(c).aliases"]) }
        used.insert("window.generic")
        for c in SystemCommand.allCases { used.formUnion(["system.\(c.rawValue)", "system.\(c.rawValue).subtitle", "system.\(c.rawValue).aliases"]) }

        let en = try builtin("en")
        let keys = Set(en.strings.keys.map { $0.components(separatedBy: "#")[0] })
        XCTAssertEqual(used.subtracting(keys).sorted(), [], "팩에 없는 키")
        XCTAssertEqual(keys.subtracting(used).sorted(), [], "아무도 안 쓰는 키")
    }
}

final class L10nBehaviorTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("hwik-lang-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private func make(_ preferred: [String] = ["ko-KR"]) -> L10n {
        L10n(userDir: dir, defaults: nil, preferredLanguages: { preferred })
    }

    private func write(_ name: String, _ json: String) throws {
        try json.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    func testSystemPreferenceResolution() throws {
        XCTAssertEqual(make(["ko-KR"]).code, "ko")
        XCTAssertEqual(make(["en-US"]).code, "en")
        XCTAssertEqual(make(["fr-FR"]).code, "en", "팩 없는 언어는 영어")
        XCTAssertEqual(make(["ja-JP", "ko-KR"]).code, "ko", "선호 목록에서 팩이 있는 첫 언어")
        try write("zh-Hans.json", #"{"code":"zh-Hans","name":"简体中文","strings":{"common.cancel":"取消"}}"#)
        XCTAssertEqual(make(["zh-Hans-CN"]).code, "zh-Hans", "가장 긴 앞부분이 맞는 팩")
    }

    func testExplicitChoiceAndFallback() throws {
        try write("ja.json", #"{"code":"ja","name":"日本語","locale":"ja_JP","strings":{"common.cancel":"キャンセル"}}"#)
        let l = make()
        l.setPreference("ja")
        XCTAssertEqual(l.code, "ja")
        XCTAssertEqual(l.t("common.cancel"), "キャンセル")
        XCTAssertEqual(l.t("common.delete"), "Delete", "빠진 키는 영어로")
        XCTAssertEqual(l.locale.identifier, "ja_JP")
        XCTAssertEqual(l.t("no.such.key"), "no.such.key")
        let ja = try XCTUnwrap(l.packs.first { $0.code == "ja" })
        XCTAssertFalse(ja.isBuiltin)
        XCTAssertLessThan(ja.coverage, 0.1)
        XCTAssertEqual(l.packs.first?.code, "ko", "한국어가 맨 위")
        l.setPreference("gone")
        XCTAssertEqual(l.code, "ko", "없는 언어를 고르면 시스템 언어로")
    }

    func testOverridePackForBuiltinLanguage() throws {
        try write("ko.json", #"{"code":"ko","name":"한국어","strings":{"common.cancel":"그만"}}"#)
        let l = make()
        XCTAssertEqual(l.t("common.cancel"), "그만", "일부 문구만 고쳐 쓰기")
        XCTAssertEqual(l.t("common.delete"), "삭제", "나머지는 앱에 든 한국어")
        XCTAssertEqual(l.packs.filter { $0.code == "ko" }.count, 1, "목록에 두 번 나오지 않음")
    }

    func testBrokenAndTemplateFilesAreSkipped() throws {
        try write("bad.json", "{ not json")
        try write("_draft.json", #"{"code":"de","name":"Deutsch","strings":{}}"#)
        try write("notes.txt", "hello")
        let l = make()
        XCTAssertEqual(l.problems, ["bad.json"])
        XCTAssertNil(l.packs.first { $0.code == "de" }, "밑줄 파일은 읽지 않음")
        XCTAssertEqual(l.code, "ko")
    }

    func testTemplateIsCompleteAndIgnored() throws {
        let l = make()
        let url = try l.writeTemplate()
        let t = try JSONDecoder().decode(LanguagePack.self, from: Data(contentsOf: url))
        let en = try XCTUnwrap(L10n.loadBuiltin("en", bundle: .main))
        XCTAssertEqual(Set(t.strings.keys), Set(en.strings.keys))
        XCTAssertEqual(t.code, "xx")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("_README.txt").path))
        l.reloadUserPacks()
        XCTAssertNil(l.packs.first { $0.code == "xx" })
        // 복사해서 코드만 바꾸면 바로 쓸 수 있다
        var copy = t
        copy.code = "eo"; copy.name = "Esperanto"
        try JSONEncoder().encode(copy).write(to: dir.appendingPathComponent("eo.json"))
        l.reloadUserPacks()
        XCTAssertEqual(l.packs.first { $0.code == "eo" }?.coverage, 1)
    }

    func testPluralsAndPlaceholders() throws {
        let l = make(["en-US"])
        XCTAssertEqual(l.t("preview.file_count", ["n": 1]), "1 file")
        XCTAssertEqual(l.t("preview.file_count", ["n": 3]), "3 files")
        XCTAssertEqual(l.t("preview.chars", ["n": "1"]), "1 char", "숫자를 글자로 넘겨도")
        let ko = make(["ko-KR"])
        XCTAssertEqual(ko.t("preview.file_count", ["n": 1]), "1개", "영어 단수형이 섞이지 않음")
        XCTAssertEqual(L10n.fill("{n}개 {date}", ["n": 2]), "2개 {date}", "모르는 이름은 그대로")
    }

    func testSearchNamesSpanLanguages() throws {
        let l = make(["en-US"])
        let names = l.searchNames("window.leftHalf")
        XCTAssertTrue(names.contains("Left Half"))
        XCTAssertTrue(names.contains("왼쪽 절반"), "영어 UI에서도 한국어 이름으로 찾기")
        XCTAssertTrue(names.contains("left") && names.contains("왼쪽"))
    }

    /// 실제 공유 인스턴스를 영어로 바꿨다가 되돌린다(테스트에선 저장하지 않음)
    func testSharedSwitchRebuildsCommands() {
        let shared = L10n.shared
        XCTAssertEqual(shared.code, "ko", "테스트는 한국어로 돈다")
        defer { shared.setPreference("ko") }
        let engine = SearchEngine(frecency: Frecency(fileURL: nil), apps: { [] })
        XCTAssertEqual(engine.search("클립보드").first?.title, "클립보드 기록")
        shared.setPreference("en")
        XCTAssertEqual(WindowAction.maximize.title, "Maximize")
        XCTAssertEqual(engine.search("clipboard").first?.title, "Clipboard History")
        XCTAssertEqual(engine.search("클립보드").first?.title, "Clipboard History", "한국어로 쳐도 찾음")
        XCTAssertEqual(SnippetStore.samples.first?.name, "Today's Date")
        XCTAssertEqual(LauncherController.hints(for: .command(.files)).first?.label, "Open")
    }
}

final class SnippetDateLocaleTests: XCTestCase {
    func testKoreanTemplateKeepsKoreanNames() {
        var c = DateComponents()
        c.year = 2026; c.month = 11; c.day = 29; c.hour = 14
        let now = Calendar(identifier: .gregorian).date(from: c)!
        let en = Locale(identifier: "en_US")
        XCTAssertEqual(SnippetExpander.dateLocale(for: "{date:yyyy년 M월 d일 EEEE}", appLocale: en).identifier, "ko_KR")
        XCTAssertEqual(SnippetExpander.dateLocale(for: "{weekday}", appLocale: en).identifier, "en_US")
        XCTAssertEqual(SnippetExpander.expand("{weekday}", now: now, locale: en).text, "Sunday")
        XCTAssertEqual(SnippetExpander.expand("{date:EEEE, MMMM d, yyyy}", now: now, locale: en).text, "Sunday, November 29, 2026")
    }
}

extension L10nBehaviorTests {
    func testReloadBumpsRevisionOnlyWhenTextChanges() throws {
        try write("ja.json", #"{"code":"ja","name":"日本語","strings":{"common.cancel":"キャンセル"}}"#)
        let l = make()
        l.setPreference("ja")
        let r = l.revision
        l.reloadUserPacks()
        XCTAssertEqual(l.revision, r, "바뀐 게 없으면 그대로(설정 창 열 때마다 다시 그리지 않게)")
        try write("ja.json", #"{"code":"ja","name":"日本語","strings":{"common.cancel":"取消"}}"#)
        l.reloadUserPacks()
        XCTAssertEqual(l.revision, r + 1, "같은 언어라도 글자가 바뀌면 다시 그림")
        XCTAssertEqual(l.t("common.cancel"), "取消")
    }
}

extension L10nBehaviorTests {
    func testFillDoesNotTouchBracesInsideValues() {
        XCTAssertEqual(L10n.fill("{text}  ({n})", ["text": "print(f\"{n}\")", "n": 3]), "print(f\"{n}\")  (3)")
        XCTAssertEqual(L10n.fill("{folder}: {file}", ["file": "{folder}.txt", "folder": "Docs"]), "Docs: {folder}.txt")
    }

    func testOverriddenTextDropsBuiltinSingular() throws {
        try write("en.json", #"{"code":"en","name":"English","strings":{"preview.file_count":"{n} doc(s)"}}"#)
        let l = make(["en-US"])
        XCTAssertEqual(l.t("preview.file_count", ["n": 1]), "1 doc(s)", "옛 단수형 \"1 file\"이 섞이지 않음")
    }
}

final class SnippetBrokenFileTests: XCTestCase {
    func testSavingAfterBrokenLoadKeepsTheBrokenFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hwik-snip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("snippets.json")
        try "{ broken, my snippets".write(to: url, atomically: true, encoding: .utf8)
        let store = SnippetStore(fileURL: url)
        store.load()
        store.add(Snippet(name: "new", text: "x"))
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        let backup = try XCTUnwrap(files.first { $0.hasPrefix("snippets.broken-") }, "망가진 파일을 옆에 남김")
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent(backup), encoding: .utf8), "{ broken, my snippets")
        let reread = SnippetStore(fileURL: url)
        reread.load(seed: [])
        XCTAssertEqual(reread.snippets.map(\.name), ["new"])
    }
}
