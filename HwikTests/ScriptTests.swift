import XCTest
@testable import Hwik

final class ScriptTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("hwik-scripts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    @discardableResult
    private func write(_ name: String, _ body: String, exec: Bool = true) throws -> URL {
        let u = dir.appendingPathComponent(name)
        try body.write(to: u, atomically: true, encoding: .utf8)
        if exec { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: u.path) }
        return u
    }

    private func run(_ s: ScriptCommand, _ arg: String?, timeout: TimeInterval = 10) -> ScriptRunner.Output {
        let e = expectation(description: "run")
        var out: ScriptRunner.Output!
        ScriptRunner.shared.run(s, argument: arg, timeout: timeout) { out = $0; e.fulfill() }
        wait(for: [e], timeout: timeout + 5)
        return out
    }

    func testParseMetadata() throws {
        let u = try write("k8s-all.sh", """
        #!/bin/bash
        # @hwik.title       k8s 모든 칸에 명령
        # @hwik.keyword     K8sAll
        # @hwik.mode        silent
        # @hwik.argument    required  # 반드시 입력
        # @hwik.placeholder 보낼 명령
        # @hwik.icon        rectangle.split.2x2
        echo hi
        """)
        let s = try XCTUnwrap(ScriptCommand.parse(u, text: try String(contentsOf: u, encoding: .utf8)))
        XCTAssertEqual(s.title, "k8s 모든 칸에 명령")
        XCTAssertEqual(s.keyword, "k8sall", "키워드는 소문자")
        XCTAssertEqual(s.argument, .required, "뒤 설명 주석은 빠짐")
        XCTAssertEqual(s.placeholder, "보낼 명령")
        XCTAssertEqual(s.symbol, "rectangle.split.2x2")

        let bare = try XCTUnwrap(ScriptCommand.parse(dir.appendingPathComponent("uuid.py"), text: "print(1)"))
        XCTAssertEqual(bare.title, "uuid", "제목 없으면 파일 이름")
        XCTAssertEqual(bare.mode, .silent)
        XCTAssertNil(ScriptCommand.parse(dir.appendingPathComponent("README.md"), text: "# @hwik.title x"))
        let list = try XCTUnwrap(ScriptCommand.parse(dir.appendingPathComponent("l.js"), text: "// @hwik.mode list"))
        XCTAssertEqual(list.mode, .list)
        XCTAssertEqual(list.argument, .optional, "목록 모드 기본 인자는 선택")
        // 코드 속 문자열은 메타데이터가 아님
        let code = try XCTUnwrap(ScriptCommand.parse(dir.appendingPathComponent("c.sh"), text: "echo '@hwik.title nope'"))
        XCTAssertEqual(code.title, "c")
    }

    func testKeywordArgument() throws {
        let s = ScriptCommand(url: dir.appendingPathComponent("a"), title: "A", keyword: "k8sall", mode: .silent,
                              argument: .required, placeholder: "", symbol: "x", subtitle: "")
        XCTAssertEqual(s.argument(fromLauncherInput: "k8sall sudo apt update"), "sudo apt update")
        XCTAssertEqual(s.argument(fromLauncherInput: "K8SALL ls"), "ls")
        XCTAssertEqual(s.argument(fromLauncherInput: "k8sall"), "")
        XCTAssertNil(s.argument(fromLauncherInput: "k8sallx ls"))
        XCTAssertNil(s.argument(fromLauncherInput: "k8s ls"))
    }

    func testScriptFilterJSON() {
        let json = #"{"items":[{"title":"Google","subtitle":"web","arg":"https://google.com"},{"title":"x","arg":["a","b"],"valid":false},{"subtitle":"no title"},{"title":"path","arg":"~/Downloads"}]}"#
        let items = ScriptFilterItem.parse(Data(json.utf8))!
        XCTAssertEqual(items.map(\.title), ["Google", "x", "path"])
        XCTAssertTrue(items[0].opensSomething)
        XCTAssertEqual(items[1].arg, "a\nb")
        XCTAssertFalse(items[1].valid)
        XCTAssertTrue(items[2].opensSomething)
        XCTAssertNil(ScriptFilterItem.parse(Data("not json".utf8)))
    }

    func testRunnerPassesArgumentAndPath() throws {
        let u = try write("echo.sh", "#!/bin/bash\necho \"arg=$1\"\necho \"$PATH\" | tr ':' '\\n' | grep -c '.local/bin'\n")
        let s = try XCTUnwrap(ScriptCommand.parse(u, text: ""))
        let out = run(s, "안녕 world")
        XCTAssertTrue(out.ok, out.stderr)
        let lines = out.stdout.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, "arg=안녕 world", "인자는 한 덩어리로")
        XCTAssertGreaterThanOrEqual(Int(lines.last ?? "0") ?? 0, 1, "PATH에 ~/.local/bin")
    }

    func testRunnerNonExecutableUsesShAndReportsFailure() throws {
        let u = try write("plain.sh", "echo plain\n", exec: false)
        XCTAssertEqual(run(try XCTUnwrap(ScriptCommand.parse(u, text: "")), nil).stdout, "plain\n")
        let bad = try write("bad.sh", "#!/bin/bash\necho oops >&2\nexit 3\n")
        let out = run(try XCTUnwrap(ScriptCommand.parse(bad, text: "")), nil)
        XCTAssertFalse(out.ok)
        XCTAssertEqual(out.status, 3)
        XCTAssertEqual(out.errorLine, "oops")
    }

    func testRunnerTimeoutAndLargeOutput() throws {
        let slow = try write("slow.sh", "#!/bin/bash\nsleep 5\n")
        let t0 = Date()
        let out = run(try XCTUnwrap(ScriptCommand.parse(slow, text: "")), nil, timeout: 0.5)
        XCTAssertTrue(out.timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(t0), 3)
        // 파이프 버퍼(64KB)보다 큰 출력도 막히지 않음
        let big = try write("big.sh", "#!/bin/bash\nhead -c 300000 /dev/zero | tr '\\0' 'a'\n")
        XCTAssertEqual(run(try XCTUnwrap(ScriptCommand.parse(big, text: "")), nil).stdout.count, 300_000)
    }

    func testRunnerCapsEndlessOutput() throws {
        let flood = try write("flood.sh", "#!/bin/bash\nyes hwik\n")
        let t0 = Date()
        let out = run(try XCTUnwrap(ScriptCommand.parse(flood, text: "")), nil, timeout: 20)
        XCTAssertTrue(out.truncated)
        XCTAssertFalse(out.ok)
        XCTAssertLessThanOrEqual(out.stdout.utf8.count, ScriptRunner.outputLimit)
        XCTAssertLessThan(Date().timeIntervalSince(t0), 10, "상한에서 바로 멈춤(시간 제한까지 기다리지 않음)")
    }

    func testRunnerFinishesWhenBackgroundChildKeepsOutputOpen() throws {
        // 자식이 출력을 물려받은 채 남아도 스크립트가 끝나면 끝(시간 초과가 아님)
        let bg = try write("bg.sh", "#!/bin/bash\nsleep 30 &\necho done\n")
        let t0 = Date()
        let out = run(try XCTUnwrap(ScriptCommand.parse(bg, text: "")), nil, timeout: 10)
        XCTAssertTrue(out.ok, out.errorLine)
        XCTAssertEqual(out.stdout, "done\n")
        XCTAssertLessThan(Date().timeIntervalSince(t0), 3)
    }

    func testBackgroundJobCanStillWriteAfterScriptEnds() throws {
        // 끝난 뒤에 출력하는 백그라운드 작업이 SIGPIPE로 죽지 않아야 한다
        let mark = dir.appendingPathComponent("survived")
        let bg = try write("late.sh", "#!/bin/bash\n(sleep 1; echo late; echo late >&2; touch '\(mark.path)') &\necho ok\n")
        XCTAssertTrue(run(try XCTUnwrap(ScriptCommand.parse(bg, text: "")), nil).ok)
        let e = expectation(description: "background job finished")
        func check(_ n: Int) {
            if FileManager.default.fileExists(atPath: mark.path) { e.fulfill() }
            else if n < 40 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { check(n + 1) } }
        }
        check(0)
        wait(for: [e], timeout: 6)
    }

    func testStoreRewatchesRecreatedFolderAndCatchesInPlaceEdits() throws {
        let sdir = dir.appendingPathComponent("scripts")
        try FileManager.default.createDirectory(at: sdir, withIntermediateDirectories: true)
        let store = ScriptStore(dir: sdir)
        store.start()
        XCTAssertTrue(store.scripts.isEmpty)
        // 폴더를 지웠다 다시 만들고(dotfiles 다시 연결 등) 스크립트를 넣으면, 다시 실행하지 않아도 보인다
        try FileManager.default.removeItem(at: sdir)
        try FileManager.default.createDirectory(at: sdir, withIntermediateDirectories: true)
        let u = sdir.appendingPathComponent("hello.sh")
        try "#!/bin/bash\n# @hwik.title 안녕\necho hi\n".write(to: u, atomically: true, encoding: .utf8)
        let seen = expectation(description: "reloaded after recreate")
        func check() { if store.scripts.map(\.title) == ["안녕"] { seen.fulfill() } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: check) } }
        check()
        wait(for: [seen], timeout: 5)
        // 제자리 편집(폴더 이벤트 없음)은 패널을 열 때 잡는다
        let h = try FileHandle(forWritingTo: u)
        try h.truncate(atOffset: 0)
        h.write(Data("#!/bin/bash\n# @hwik.title 바뀜\necho hi\n".utf8))
        try h.close()
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: u.path)
        store.reloadIfChanged()
        XCTAssertEqual(store.scripts.map(\.title), ["바뀜"])
    }

    func testStoreLoadsAndSearchFindsScripts() throws {
        try write("k8s.sh", "#!/bin/bash\n# @hwik.title k8s 실습 VM 4칸 열기\n# @hwik.keyword k8s\n")
        try write(".hidden.sh", "#!/bin/bash\n")
        let store = ScriptStore(dir: dir)
        store.reload()
        XCTAssertEqual(store.scripts.map(\.title), ["k8s 실습 VM 4칸 열기"])
        let engine = SearchEngine(frecency: Frecency(fileURL: nil), apps: { [] })
        engine.scripts = { store.searchItems }
        let top = engine.search("k8s").first
        XCTAssertEqual(top?.title, "k8s 실습 VM 4칸 열기")
        guard case .command(.script(let u))? = top?.action else { return XCTFail("스크립트 명령이 아님") }
        XCTAssertNotNil(store.script(at: u))
        XCTAssertNotNil(store.script(at: dir.appendingPathComponent("k8s.sh")), "/var ↔ /private/var 표기가 달라도 같은 스크립트")
    }

    func testExactKeywordBeatsLearnedChoice() throws {
        try write("k8s-dusktty.sh", "#!/bin/bash\n# @hwik.title k8s 4칸 (dusktty)\n# @hwik.keyword k8s\n")
        try write("k8s-all.sh", "#!/bin/bash\n# @hwik.title k8s 모든 칸에 명령\n# @hwik.keyword k8sall\n")
        let store = ScriptStore(dir: dir)
        store.reload()
        let f = Frecency(fileURL: nil)
        let engine = SearchEngine(frecency: f, apps: { [] })
        engine.scripts = { store.searchItems }
        // "k8s"를 치고 k8s-all을 여러 번 골랐어도
        let all = try XCTUnwrap(engine.search("k8s").first { $0.title == "k8s 모든 칸에 명령" })
        for _ in 0..<5 { engine.didChoose(all, query: "k8s") }
        XCTAssertEqual(engine.search("k8s").first?.title, "k8s 4칸 (dusktty)", "키워드가 정확히 같으면 맨 위")
        XCTAssertEqual(engine.search("k8").first?.title, "k8s 모든 칸에 명령", "키워드가 아니면 학습대로")
    }
}
