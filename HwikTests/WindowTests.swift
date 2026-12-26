import XCTest
@testable import Hwik

final class WindowGeometryTests: XCTestCase {
    // 메뉴 막대·Dock을 뺀 화면(Cocoa 좌표, 왼쪽 아래 원점)
    let screen = CGRect(x: 0, y: 70, width: 1512, height: 870)
    let window = CGRect(x: 300, y: 300, width: 800, height: 500)

    private func t(_ a: WindowAction, _ w: CGRect? = nil) -> CGRect? {
        WindowGeometry.target(a, window: w ?? window, screen: screen)
    }

    func testHalves() {
        XCTAssertEqual(t(.leftHalf), CGRect(x: 0, y: 70, width: 756, height: 870))
        XCTAssertEqual(t(.rightHalf), CGRect(x: 756, y: 70, width: 756, height: 870))
        XCTAssertEqual(t(.topHalf), CGRect(x: 0, y: 505, width: 1512, height: 435))
        XCTAssertEqual(t(.bottomHalf), CGRect(x: 0, y: 70, width: 1512, height: 435))
    }

    func testRepeatCyclesHalfTwoThirdsThird() {
        let half = t(.leftHalf)!
        let twoThirds = t(.leftHalf, half)!
        XCTAssertEqual(twoThirds.width, 1008)
        let third = t(.leftHalf, twoThirds)!
        XCTAssertEqual(third.width, 504)
        XCTAssertEqual(t(.leftHalf, third)!.width, 756, "다시 1/2로")
        // 앱이 크기를 몇 pt 깎아도(터미널 칸 단위) 같은 단계로 본다
        let snapped = CGRect(x: 0, y: 70, width: 750, height: 864)
        XCTAssertEqual(t(.leftHalf, snapped)!.width, 1008)
        // 오른쪽도
        let r = t(.rightHalf)!
        XCTAssertEqual(t(.rightHalf, r), CGRect(x: 504, y: 70, width: 1008, height: 870))
    }

    func testQuartersMaximizeCenter() {
        XCTAssertEqual(t(.topLeft), CGRect(x: 0, y: 505, width: 756, height: 435))
        XCTAssertEqual(t(.bottomRight), CGRect(x: 756, y: 70, width: 756, height: 435))
        XCTAssertEqual(t(.maximize), screen)
        XCTAssertEqual(t(.center), CGRect(x: 356, y: 255, width: 800, height: 500))
        // 화면보다 큰 창은 줄여서 가운데
        XCTAssertEqual(t(.center, CGRect(x: 0, y: 0, width: 3000, height: 2000)), screen)
        XCTAssertNil(t(.restore))
        XCTAssertNil(t(.nextDisplay))
    }

    func testMoveToOtherDisplayKeepsRelativePlacement() {
        let external = CGRect(x: 1512, y: 0, width: 2560, height: 1415)
        let left = t(.leftHalf)!
        let moved = WindowGeometry.move(left, from: screen, to: external)
        XCTAssertEqual(moved, CGRect(x: 1512, y: 0, width: 1280, height: 1415))
        // 넘치면 화면 안으로
        let big = CGRect(x: 1400, y: 900, width: 3000, height: 3000)
        let m2 = WindowGeometry.move(big, from: external, to: screen)
        XCTAssertTrue(screen.contains(m2))
    }

    func testScreenPickAndFlip() {
        let a = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let b = CGRect(x: 1512, y: 0, width: 2560, height: 1440)
        XCTAssertEqual(WindowGeometry.screenIndex(for: CGRect(x: 1400, y: 100, width: 600, height: 400), screens: [a, b]), 1, "더 많이 겹치는 화면")
        XCTAssertEqual(WindowGeometry.screenIndex(for: CGRect(x: 9000, y: 9000, width: 10, height: 10), screens: [a, b]), 1, "안 겹치면 가까운 화면")
        // AX(왼쪽 위 원점) ↔ Cocoa(왼쪽 아래 원점): 주 화면 높이 982, 맨 위 메뉴 막대 바로 아래 창
        let ax = CGRect(x: 10, y: 33, width: 400, height: 300)
        let cocoa = WindowGeometry.flip(ax, primaryHeight: 982)
        XCTAssertEqual(cocoa, CGRect(x: 10, y: 649, width: 400, height: 300))
        XCTAssertEqual(WindowGeometry.flip(cocoa, primaryHeight: 982), ax, "두 번 뒤집으면 원래대로")
    }

    func testDefaultHotKeysMatchRectangleAndAreUnique() {
        XCTAssertEqual(WindowAction.leftHalf.defaultHotKey.display, "⌃⌥←")
        XCTAssertEqual(WindowAction.maximize.defaultHotKey.display, "⌃⌥↩")
        XCTAssertEqual(WindowAction.bottomRight.defaultHotKey.display, "⌃⌥K")
        XCTAssertEqual(WindowAction.restore.defaultHotKey.display, "⌃⌥⌫")
        let specs = WindowAction.allCases.map(\.defaultHotKey)
        XCTAssertEqual(Set(specs).count, specs.count, "창 단축키끼리 겹치지 않음")
        XCTAssertFalse(specs.contains(.optionSpace))
        XCTAssertFalse(specs.contains(.controlCommandV))
    }

    func testSlotsRoundTrip() {
        for a in WindowAction.allCases {
            XCTAssertEqual(HotKeyCenter.Slot.window(a).windowAction, a)
        }
        XCTAssertNil(HotKeyCenter.Slot.launcher.windowAction)
    }

    func testWindowCommandsSearchable() {
        let engine = SearchEngine(frecency: Frecency(fileURL: nil), apps: { [] })
        XCTAssertEqual(engine.search("왼쪽 절반").first?.action, .command(.window(.leftHalf)))
        XCTAssertEqual(engine.search("최대").first?.action, .command(.window(.maximize)))
        XCTAssertEqual(engine.search("maximize").first?.action, .command(.window(.maximize)))
        XCTAssertEqual(engine.search("ㅊㄷㅎ").first?.action, .command(.window(.maximize)))   // 최대화 초성
        XCTAssertEqual(engine.search("ㅇㄹㄷㄹ").first?.action, .command(.window(.restore)))  // 원래대로
    }
}

final class KeepAwakeTests: XCTestCase {
    /// 실제 전원 설정을 건드리지 않는 가짜
    final class FakePower: PowerAssertions {
        var live: [IOPMAssertionID: String] = [:]
        var next: IOPMAssertionID = 1
        var fail = false
        func create(type: String, name: String) -> IOPMAssertionID? {
            if fail { return nil }
            defer { next += 1 }
            live[next] = type
            return next
        }
        func release(_ id: IOPMAssertionID) { live[id] = nil }
    }

    private var clock = Date(timeIntervalSince1970: 1_000_000)

    private func make(_ power: FakePower) -> KeepAwake {
        KeepAwake(power: power, defaults: nil, now: { [unowned self] in self.clock })
    }

    func testToggleHoldsOneSystemAssertion() {
        let p = FakePower(), k = make(p)
        k.toggle()
        XCTAssertTrue(k.isOn)
        XCTAssertNil(k.until, "끌 때까지")
        XCTAssertEqual(Array(p.live.values), ["PreventUserIdleSystemSleep"], "기본은 맥만(화면은 꺼짐)")
        k.toggle()
        XCTAssertFalse(k.isOn)
        XCTAssertTrue(p.live.isEmpty, "끄면 풀림")
    }

    func testDisplayModeSwapsAssertionWhileOn() {
        let p = FakePower(), k = make(p)
        k.start()
        k.keepsDisplayOn = true
        XCTAssertEqual(Array(p.live.values), ["PreventUserIdleDisplaySleep"], "하나만 남고 종류가 바뀜")
        k.stop()
        XCTAssertTrue(p.live.isEmpty)
    }

    func testTimedStopsAfterDeadline() {
        let p = FakePower(), k = make(p)
        k.start(for: 3600)
        XCTAssertEqual(k.until, clock.addingTimeInterval(3600))
        clock = clock.addingTimeInterval(1800)
        k.expireIfNeeded()
        XCTAssertTrue(k.isOn)
        clock = clock.addingTimeInterval(1801)
        k.expireIfNeeded()
        XCTAssertFalse(k.isOn)
        XCTAssertTrue(p.live.isEmpty)
    }

    func testRestartingReplacesDeadline() {
        let p = FakePower(), k = make(p)
        k.start(for: 1800)
        k.start()
        XCTAssertNil(k.until, "시간 제한에서 끌 때까지로")
        XCTAssertEqual(p.live.count, 1)
    }

    func testFailedRestartKeepsTheOldAssertion() {
        let p = FakePower(), k = make(p)
        k.start(for: 1800)
        let until = k.until
        p.fail = true
        XCTAssertFalse(k.start())
        XCTAssertTrue(k.isOn)
        XCTAssertEqual(p.live.count, 1, "이전 assertion이 그대로 — 켜짐 표시와 실제가 어긋나지 않음")
        XCTAssertEqual(k.until, until)
        k.keepsDisplayOn = true
        XCTAssertFalse(k.keepsDisplayOn, "바꾸지 못했으면 설정도 되돌림")
        XCTAssertEqual(Array(p.live.values), ["PreventUserIdleSystemSleep"])
    }

    func testRestoresOnlyUntilOff() {
        let suite = "hwik.test.keepawake.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let mk = { KeepAwake(power: FakePower(), defaults: d, now: { [unowned self] in self.clock }) }

        // 끌 때까지 켠 채 끝남 → 다음 실행에서 다시 켜짐
        mk().start(source: .shortcut)
        let next = mk()
        XCTAssertTrue(next.restoreIfNeeded())
        XCTAssertTrue(next.isOn)
        XCTAssertNil(next.until)

        // 직접 끄면 되살리지 않음
        next.stop(source: .shortcut)
        XCTAssertFalse(mk().restoreIfNeeded())

        // 시간을 정해 켠 것은 되살리지 않음
        mk().start(for: 1800, source: .menu)
        XCTAssertFalse(mk().restoreIfNeeded())

        // 끌 때까지 → 시간 제한으로 바꾸면 표시가 지워짐, 시간이 다 돼 꺼져도 마찬가지
        let k = mk()
        k.start(source: .menu)
        k.start(for: 600, source: .menu)
        XCTAssertFalse(mk().restoreIfNeeded())
        k.start(source: .menu)
        k.start(for: 600, source: .menu)
        clock = clock.addingTimeInterval(601)
        k.expireIfNeeded()
        XCTAssertFalse(k.isOn)
        XCTAssertFalse(mk().restoreIfNeeded())

        // 디버그 실행은 표시를 남기지 않음
        mk().start(source: .debug)
        XCTAssertFalse(mk().restoreIfNeeded())

        // 되살리다 실패하면 표시를 지워 다음에 또 시도하지 않음
        d.set(true, forKey: KeepAwake.restoreKey)
        let broken = FakePower(); broken.fail = true
        let k2 = KeepAwake(power: broken, defaults: d, now: { [unowned self] in self.clock })
        XCTAssertFalse(k2.restoreIfNeeded())
        XCTAssertFalse(k2.isOn)
        XCTAssertFalse(d.bool(forKey: KeepAwake.restoreKey))
    }

    func testFailedStartStaysOff() {
        let p = FakePower(), k = make(p)
        p.fail = true
        XCTAssertFalse(k.start(for: 600))
        XCTAssertFalse(k.isOn)
        XCTAssertNil(k.until)
    }

    func testSystemCommandsAreSearchable() {
        let engine = SearchEngine(frecency: Frecency(fileURL: nil), apps: { [] })
        XCTAssertEqual(engine.search("재시작").first?.action, .command(.system(.restart)))
        XCTAssertEqual(engine.search("reboot").first?.action, .command(.system(.restart)), "영어 별명")
        XCTAssertEqual(engine.search("휴지통 비우기").first?.action, .command(.system(.emptyTrash)))
        XCTAssertEqual(engine.search("ㅎㅁ ㅈㄱ").first?.action, .command(.system(.lock)), "띄어 쓴 초성")
        XCTAssertEqual(engine.search("eject").first?.action, .command(.system(.eject)))
        XCTAssertTrue(SystemCommand.restart.isDestructive && !SystemCommand.sleep.isDestructive)
        XCTAssertEqual(SystemCommand.allCases.filter(\.needsConfirmation), [.emptyTrash], "재시작·종료·로그아웃은 macOS가 묻는다")
        // 시동 디스크·시스템 볼륨은 꺼낼 목록에 없음(실제로 꺼내지는 않음)
        XCTAssertFalse(SystemCommands.ejectableVolumes().contains { $0.path == "/" || !$0.path.hasPrefix("/Volumes/") })
    }

    /// pmset은 실패해도 0으로 끝날 수 있다(글로 가림). 실제로 재우지는 않는다.
    func testPmsetFailureDetected() {
        XCTAssertTrue(SystemCommands.pmsetSucceeded("sleepnow", status: 0, output: "Sleeping now..."))
        XCTAssertFalse(SystemCommands.pmsetSucceeded("sleepnow", status: 0, output: ""))
        XCTAssertFalse(SystemCommands.pmsetSucceeded("sleepnow", status: 0, output: "Unable to sleep system: error 0xe00002c1"))
        XCTAssertTrue(SystemCommands.pmsetSucceeded("displaysleepnow", status: 0, output: ""))
        XCTAssertFalse(SystemCommands.pmsetSucceeded("displaysleepnow", status: 0, output: "pmset: Failed to put the display to sleep, error 1000"))
        XCTAssertFalse(SystemCommands.pmsetSucceeded("displaysleepnow", status: 1, output: ""))
    }

    /// 알림 창이 0×0으로 떠서 안 보이던 버그(0.1.6까지). 글 길이가 바뀌어도 맞는 크기여야 한다.
    func testToastHasVisibleSize() throws {
        let toast = Toast()
        toast.show("휴지통이 비어 있습니다", symbol: "trash.fill")
        let p = try XCTUnwrap(toast.panel)
        XCTAssertGreaterThanOrEqual(p.frame.width, 160)
        XCTAssertGreaterThan(p.frame.height, 20)
        let short = p.frame.width
        toast.show(String(repeating: "긴 알림 글 ", count: 8))
        XCTAssertGreaterThan(p.frame.width, short)
        XCTAssertEqual(p.contentView?.frame.size, p.frame.size)
        // 최대 폭을 넘어도 글이 창 안에, 여러 줄은 한 줄 높이로
        let height = p.frame.height
        toast.show(String(repeating: "아주 긴 글\n", count: 60))
        p.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(p.frame.height, height)
        let stack = try XCTUnwrap(p.contentView?.subviews.first as? NSStackView)
        XCTAssertLessThanOrEqual(stack.frame.maxX, p.frame.width)
        XCTAssertLessThanOrEqual(stack.views[1].frame.maxX, p.frame.width)
        p.orderOut(nil)
        XCTAssertEqual(Toast.duration("휴지통이 비어 있습니다"), 1.4)
        XCTAssertEqual(Toast.duration(String(repeating: "가", count: 200)), 4)
    }

    /// 앞 알림이 사라지는 중(0.25초)에 띄운 새 알림이 같이 내려가면 안 된다
    func testToastSurvivesPreviousFade() throws {
        let toast = Toast()
        toast.show("하나")
        RunLoop.main.run(until: Date() + 1.5)
        toast.show("둘")
        RunLoop.main.run(until: Date() + 0.6)
        let p = try XCTUnwrap(toast.panel)
        XCTAssertTrue(p.isVisible)
        XCTAssertEqual(p.alphaValue, 1, accuracy: 0.01)
        RunLoop.main.run(until: Date() + 1.3)
        XCTAssertFalse(p.isVisible, "마지막 알림은 사라진다")
    }

    func testTrashState() {
        XCTAssertEqual(SystemCommands.trashState(status: 0, output: "0"), .empty)
        XCTAssertEqual(SystemCommands.trashState(status: 0, output: "12"), .hasItems)
        XCTAssertEqual(SystemCommands.trashState(status: 0, output: ""), .unknown, "모르면 비었다고 하지 않는다")
        XCTAssertEqual(SystemCommands.trashState(status: 1, output: "execution error: Not authorized to send Apple events to Finder. (-1743)"), .denied)
        XCTAssertEqual(SystemCommands.trashState(status: 1, output: "execution error: Finder got an error: AppleEvent timed out. (-1712)"), .unknown)
    }

    func testCommandIsSearchable() {
        let engine = SearchEngine(frecency: Frecency(fileURL: nil), apps: { [] })
        XCTAssertEqual(engine.search("caffeinate").first?.action, .command(.keepAwake), "한국어 화면에서도 영어 별명으로")
        XCTAssertEqual(engine.search("잠자기 방지").first?.action, .command(.keepAwake))
        XCTAssertEqual(engine.search("ㅈㅈㄱㅂㅈ").first?.action, .command(.keepAwake), "초성")
        XCTAssertEqual(engine.search("잠자기").first?.action, .command(.system(.sleep)), "정확한 이름은 시스템 잠자기")
    }
}

/// ⇧⌘A(잠자기 방지) 키 연결. 실제 키 이벤트를 보내지 않고 NSEvent를 만들어 패널에 직접 넘긴다.
final class LauncherPanelKeyTests: XCTestCase {
    private func key(_ code: UInt16, _ mods: NSEvent.ModifierFlags, _ chars: String, repeat: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0,
                         context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: `repeat`, keyCode: code)!
    }

    func testShiftCommandAToggles() {
        let panel = LauncherPanel()
        var calls = 0
        panel.onShiftCommandA = { calls += 1; return true }
        XCTAssertTrue(panel.performKeyEquivalent(with: key(0, [.shift, .command], "A")))
        // 한글 입력 상태(같은 물리 키, 다른 글자)에서도
        XCTAssertTrue(panel.performKeyEquivalent(with: key(0, [.shift, .command], "ㅁ")))
        XCTAssertEqual(calls, 2)
        // 누르고 있어 반복되는 입력은 무시(켜짐/꺼짐이 깜빡이지 않게)
        XCTAssertFalse(panel.performKeyEquivalent(with: key(0, [.shift, .command], "A", repeat: true)))
        XCTAssertEqual(calls, 2)
        // ⌘A(전체 선택)는 가로채지 않는다
        _ = panel.performKeyEquivalent(with: key(0, [.command], "a"))
        XCTAssertEqual(calls, 2)
    }

    func testShiftCommandSAndF() {
        let panel = LauncherPanel()
        var got: [String] = []
        panel.onShiftCommandS = { got.append("S"); return true }
        panel.onShiftCommandF = { got.append("F"); return true }
        XCTAssertTrue(panel.performKeyEquivalent(with: key(1, [.shift, .command], "ㄴ")))
        XCTAssertTrue(panel.performKeyEquivalent(with: key(3, [.shift, .command], "F")))
        XCTAssertEqual(got, ["S", "F"])
    }

    func testFooterDefaults() {
        let shown = FooterItem.allCases.filter(\.shownByDefault)
        XCTAssertEqual(shown, [.clipboard, .keepAwake, .settings])
        // 단축키가 서로 겹치지 않는다
        let keys = FooterItem.allCases.compactMap(\.fixedKey)
        XCTAssertEqual(Set(keys).count, keys.count)
    }
}
