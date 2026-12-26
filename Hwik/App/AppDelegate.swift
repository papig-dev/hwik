import AppKit
import ApplicationServices
import os

@main
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, SettingsActions {
    /// 시작할 때 지운 터미널 세션 변수(`TerminalEnv`)
    private static var scrubbedEnv: [String] = []

    static func main() {
        scrubbedEnv = TerminalEnv.scrub()   // 무엇보다 먼저: 휙이 여는 앱·스크립트가 터미널 세션을 물려받지 않게
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory) // Dock 아이콘 없음(Info.plist LSUIElement와 같은 뜻)
        app.run()
    }

    private let appIndex = AppIndex()
    private lazy var engine = SearchEngine(frecency: Frecency(), apps: { [unowned self] in self.appIndex.items })
    private lazy var launcher = LauncherController(engine: engine)
    private let hotKeys = HotKeyCenter()
    private var clipStore: ClipStore?
    private var clipMonitor: ClipboardMonitor?
    private let scriptStore = ScriptStore()
    private lazy var snippetStore = SnippetStore(fileURL: Self.snippetsFileURL)
    private let settingsModel = SettingsModel()
    private var settingsWindow: SettingsWindowController?
    private let windows = WindowManager()
    /// 다른 앱(Rectangle 등)이 이미 쓰고 있어 등록하지 못한 창 단축키
    private var windowConflicts: [WindowAction] = []
    private static let windowHotKeysOffKey = "windowHotKeysOff"
    /// 같은 단축키를 독점하지 않고 등록해서 겹침 검사로 안 잡히는 창 관리 앱들. 실행 중이면 휙은 창 단축키를 쉬고,
    /// 종료되면 자동으로 이어받는다(두 앱이 같은 키에 동시에 반응하면 1/2→2/3 순환이 꼬인다).
    static let otherWindowManagers: [String: String] = [
        "com.knollsoft.Rectangle": "Rectangle", "com.knollsoft.Hookshot": "Rectangle Pro",
        "com.divisiblebyzero.Spectacle": "Spectacle", "com.manytricks.Moom": "Moom",
        "id.arusoft.magnet": "Magnet", "com.crowdcafe.windowmagnet": "Magnet",
    ]
    private var windowBlockedBy: String?
    private var runningAppsObservation: NSKeyValueObservation?
    private var statusItem: NSStatusItem!
    private let log = Logger(subsystem: "dev.papig.hwik", category: "app")

    private static let clipboardPausedKey = "clipboardPaused"
    private static let clipMaxCountKey = "clipMaxCount"
    private static let clipMaxAgeDaysKey = "clipMaxAgeDays"

    /// 개발용 빌드는 `-HwikDebugSnippetsFile 경로`로 시험용 파일을 쓸 수 있다(실제 스니펫을 건드리지 않게)
    private static var snippetsFileURL: URL {
        #if DEBUG
        if let p = UserDefaults.standard.string(forKey: "HwikDebugSnippetsFile") { return URL(fileURLWithPath: p) }
        #endif
        return SnippetStore.defaultURL
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 단위 테스트 호스트로 뜬 경우: 단축키·색인·메뉴 막대 없이(실행 중인 휙과 단축키가 겹쳐 경고창이 뜬다)
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        setupClipboard()
        setupStatusItem()
        setupMainMenu()
        NotificationCenter.default.addObserver(self, selector: #selector(languageDidChange), name: L10n.didChange, object: nil)
        settingsModel.actions = self
        KeepAwake.shared.onChange = { [weak self] in
            self?.rebuildMenu()
            self?.launcher.keepAwakeDidChange()
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            KeepAwake.shared.expireIfNeeded()      // 잠든 사이에 끝날 시각이 지났으면
        }
        // "끌 때까지"로 켜 둔 채 끝났으면(업데이트·재설치) 다시 켠다. 디버그 실행(화면 확인용)은 건드리지 않는다.
        #if DEBUG
        let debugRun = ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-HwikDebug") })
        #else
        let debugRun = false
        #endif
        if !debugRun { KeepAwake.shared.restoreIfNeeded() }
        snippetStore.load()
        engine.snippets = { [unowned self] in self.snippetStore.searchItems }
        launcher.snippetStore = snippetStore
        launcher.onEditSnippet = { [weak self] id, text in self?.editSnippet(id: id, newText: text) }
        ScriptRunner.shared.warmUpPath()
        engine.scripts = { [unowned self] in self.scriptStore.searchItems }
        launcher.scriptStore = scriptStore
        scriptStore.start()
        hotKeys.handlers[.launcher] = { [weak self] in self?.launcher.toggle(trigger: CACurrentMediaTime()) }
        hotKeys.handlers[.clipboard] = { [weak self] in self?.launcher.toggle(trigger: CACurrentMediaTime(), mode: .clipboard) }
        for slot in [HotKeyCenter.Slot.launcher, .clipboard] {
            if let spec = HotKeyPreferences.load(slot) { apply(spec, for: slot, userInitiated: false) }
        }
        for a in WindowAction.allCases {
            hotKeys.handlers[.window(a)] = { [weak self] in self?.runWindowAction(a) }
        }
        registerWindowHotKeys(userInitiated: false)
        // 실행 중인 앱 목록 변화를 KVO로 본다. 실행/종료 알림(didLaunch/didTerminate)은 Dock에 있는 앱만 오는데
        // Rectangle 같은 메뉴 막대 앱은 오지 않아서 이어받기가 안 됐다(실제로 겪음).
        runningAppsObservation = NSWorkspace.shared.observe(\.runningApplications, options: []) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, self.runningWindowManager != self.windowBlockedBy else { return }
                // 단축키 녹화 중(모두 쉬는 중)이면 지금 걸지 않고 녹화가 끝난 뒤 다시 정한다 —
                // 지금 걸면 녹화하려던 조합이 창 명령으로 실행되고, 끝난 뒤엔 쉬기 전 목록이 Rectangle과 겹쳐 되살아난다
                if self.hotKeys.isSuspended { self.windowHotKeysStale = true; return }
                self.registerWindowHotKeys(userInitiated: false)
            }
        }
        rebuildMenu()
        launcher.onShow = { [weak self] in
            self?.appIndex.refreshLastUsedIfStale()
            self?.snippetStore.reloadIfChanged()      // 파일을 손으로 고쳤으면 다시 읽기
            self?.scriptStore.reloadIfChanged()       // 폴더 감시가 못 보는 변경(제자리 편집·링크 다시 연결)
        }
        launcher.onPasteDenied = { [weak self] in self?.explainAccessibility(for: .paste) }
        launcher.onWindowAction = { [weak self] a in self?.runWindowAction(a) }
        launcher.onSystemCommand = { [weak self] c in self?.runSystemCommand(c) }
        launcher.onOpenSettings = { [weak self] in self?.openSettings(.general) }
        scriptStore.onChange = { [weak self] in
            self?.launcher.refresh()
            self?.syncSettings()
        }
        appIndex.onChange = { [weak self] in
            self?.launcher.refresh()
            self?.showDebugQueryIfRequested()
        }
        appIndex.start()
        launcher.warmUp()
        LoginItem.enableOnFirstInstall()
        if !Self.scrubbedEnv.isEmpty {
            log.info("cleared terminal env: \(Self.scrubbedEnv.joined(separator: " "), privacy: .public)")
        }
        log.info("launched from \(Bundle.main.bundleURL.path, privacy: .public), accessibility \(AXIsProcessTrusted() ? "trusted" : "not trusted", privacy: .public), login item \(LoginItem.isEnabled ? "on" : "off", privacy: .public)")
    }

    // MARK: 클립보드

    private func setupClipboard() {
        do {
            let store = try ClipStore.openRecovering(baseDir: ClipStore.defaultBaseDir)
            let monitor = ClipboardMonitor(store: store)
            monitor.isPaused = UserDefaults.standard.bool(forKey: Self.clipboardPausedKey)
            let d = UserDefaults.standard
            if d.integer(forKey: Self.clipMaxCountKey) > 0 { store.limits.maxCount = d.integer(forKey: Self.clipMaxCountKey) }
            if d.integer(forKey: Self.clipMaxAgeDaysKey) > 0 { store.limits.maxAgeDays = Double(d.integer(forKey: Self.clipMaxAgeDaysKey)) }
            store.prune()
            monitor.onSaved = { [weak self] in
                guard let self, self.launcher.mode == .clipboard else { return }
                self.launcher.refresh()
            }
            monitor.start()
            clipStore = store
            clipMonitor = monitor
            launcher.clipStore = store
        } catch {
            log.error("clipboard store failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    enum AccessibilityReason { case paste, window }

    /// 손쉬운 사용 권한 안내(붙여넣기·창 관리). 붙여넣기는 항목이 이미 클립보드에 있으니 ⌘V로 직접 붙일 수 있다.
    private var explainingAccessibility = false
    private func explainAccessibility(for reason: AccessibilityReason) {
        guard !explainingAccessibility else { return }      // 키를 연달아 눌러도 안내창은 하나만
        explainingAccessibility = true
        defer { explainingAccessibility = false }
        let alert = NSAlert()
        let howTo = L("access.how_to")
        switch reason {
        case .paste:
            alert.messageText = L("access.paste.title")
            alert.informativeText = L("access.paste.body", ["how": howTo])
        case .window:
            alert.messageText = L("access.window.title")
            alert.informativeText = L("access.window.body", ["how": howTo])
        }
        alert.addButton(withTitle: L("access.open_settings"))
        alert.addButton(withTitle: L("common.later"))
        if runAlert(alert) == .alertFirstButtonReturn {
            Paster.requestAccessibility()
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    // MARK: 창 관리

    private var checkingTrash = false

    /// 시스템 명령: 휴지통 비우기는 먼저 묻고(비어 있으면 알림만), 나머지는 바로(재시작·종료·로그아웃은 macOS가 확인창을 띄운다)
    private func runSystemCommand(_ c: SystemCommand) {
        guard c.needsConfirmation else { return performSystemCommand(c) }
        guard !checkingTrash else { return }        // 답을 기다리는 중에 또 누르면 확인창이 겹친다
        checkingTrash = true
        SystemCommands.checkTrash { [weak self] state in
            guard let self else { return }
            defer { self.checkingTrash = false }
            switch state {
            case .empty: return Toast.shared.show(L("system.empty_trash.none"), symbol: c.symbol)
            case .denied:
                return Toast.shared.show(L("system.automation_denied", ["name": c.title]), symbol: "exclamationmark.triangle.fill")
            case .hasItems, .unknown: break
            }
            let alert = NSAlert()
            alert.messageText = L("system.empty_trash.confirm")
            alert.informativeText = L("system.empty_trash.confirm_detail")
            alert.addButton(withTitle: L("system.empty_trash.button")).hasDestructiveAction = true
            alert.addButton(withTitle: L("common.cancel"))
            guard self.runAlert(alert) == .alertFirstButtonReturn else { return }
            self.performSystemCommand(c)
        }
    }

    private func performSystemCommand(_ c: SystemCommand) {
        SystemCommands.run(c) { outcome in
            switch outcome {
            case .done(let text?): Toast.shared.show(text, symbol: c.symbol)
            case .done(nil): break
            case .failed(let text): Toast.shared.show(text, symbol: "exclamationmark.triangle.fill")
            }
        }
    }

    private func runWindowAction(_ a: WindowAction) {
        log.info("window action: \(a.rawValue, privacy: .public)")
        switch windows.perform(a) {
        case .success, .failure(.noWindow), .failure(.notMovable):
            break       // 창이 없거나 크기 고정 창은 조용히 넘어간다(로그에 남음)
        case .failure(.notTrusted):
            explainAccessibility(for: .window)
        }
    }

    /// 녹화 중에 창 관리 앱이 켜지거나 꺼져서, 녹화가 끝나면 창 단축키를 다시 정해야 함
    private var windowHotKeysStale = false

    private var windowHotKeysEnabled: Bool { !UserDefaults.standard.bool(forKey: Self.windowHotKeysOffKey) }

    /// 창 단축키를 모두 등록. 다른 앱이 쓰고 있는 것은 건너뛰고 모아 둔다(시작할 때마다 경고창을 띄우지 않음).
    private func registerWindowHotKeys(userInitiated: Bool) {
        windowConflicts = []
        windowBlockedBy = runningWindowManager
        for a in WindowAction.allCases {
            let slot = HotKeyCenter.Slot.window(a)
            hotKeys.unregister(slot)
            guard windowHotKeysEnabled, windowBlockedBy == nil, let spec = HotKeyPreferences.load(slot) else { continue }
            if case .failure = hotKeys.register(spec, for: slot) { windowConflicts.append(a) }
        }
        log.info("window hotkeys: \(self.windowBlockedBy.map { "paused for \($0)" } ?? "\(WindowAction.allCases.count - self.windowConflicts.count) active", privacy: .public)")
        if !windowConflicts.isEmpty {
            log.info("window hotkeys taken: \(self.windowConflicts.map(\.rawValue).joined(separator: ","), privacy: .public)")
        }
        if userInitiated, !windowConflicts.isEmpty { warnWindowConflicts() }
        rebuildMenu()
    }

    private var rectangleRunning: Bool { runningWindowManager?.hasPrefix("Rectangle") == true }

    /// KVO로 감시하는 바로 그 목록(NSWorkspace.runningApplications)에서 찾는다.
    /// runningApplications(withBundleIdentifier:)는 갱신 시점이 달라 켜고 끌 때 상태가 뒤집혔다.
    private var runningWindowManager: String? {
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated {
            if let bid = app.bundleIdentifier, let name = Self.otherWindowManagers[bid] { return name }
        }
        return nil
    }

    private func warnWindowConflicts() {
        let alert = NSAlert()
        let n = windowConflicts.count, total = WindowAction.allCases.count
        alert.messageText = L("window.conflict.title", ["total": total, "n": n])
        alert.informativeText = L(rectangleRunning ? "window.conflict.rectangle" : "window.conflict.other")
            + "\n\n" + L("window.conflict.list", ["list": windowConflicts.map { "\($0.defaultHotKey.display) \($0.title)" }.joined(separator: ", ")])
        _ = runAlert(alert)
    }

    @objc private func toggleWindowHotKeys() {
        UserDefaults.standard.set(windowHotKeysEnabled, forKey: Self.windowHotKeysOffKey)   // 켜짐 ↔ 꺼짐
        registerWindowHotKeys(userInitiated: windowHotKeysEnabled)
    }

    @objc private func retryWindowHotKeys() {
        registerWindowHotKeys(userInitiated: true)
    }

    // MARK: 개발용

    /// 개발용: `open Hwik.app --args -HwikDebugQuery 'ㅋㅋㅇㅌ'` → 색인 후 그 입력으로 패널을 띄운다(화면 확인용).
    /// `-HwikDebugMode clipboard`면 클립보드 모드로. 키 이벤트를 흉내 내지 않는다(osascript 키는 맨 앞 앱=터미널로 가서 위험).
    private var debugQueryShown = false
    private func showDebugQueryIfRequested() {
        #if DEBUG
        // "c|ch|chr" 처럼 | 로 나누면 0.4초 간격으로 차례로 입력(타이핑 진행 흉내, 키 이벤트는 안 보냄)
        // -HwikDebugTrashCheck YES: "휴지통 비우기"를 고른 것처럼(빈 휴지통 알림 확인용. 비어 있지 않으면 아무것도 안 함)
        if !debugQueryShown, UserDefaults.standard.bool(forKey: "HwikDebugTrashCheck") {
            debugQueryShown = true
            SystemCommands.checkTrash { [weak self] state in if state == .empty { self?.runSystemCommand(.emptyTrash) } }
            return
        }
        guard !debugQueryShown, let raw = UserDefaults.standard.string(forKey: "HwikDebugQuery") else { return }
        debugQueryShown = true
        let steps = raw.components(separatedBy: "|")
        let delay = UserDefaults.standard.double(forKey: "HwikDebugDelay")   // 실제 사용처럼 켜진 뒤 잠시 있다가
        // -HwikDebugAppearance dark|light: 이 앱만 그 모드로(시스템 설정은 그대로)
        switch UserDefaults.standard.string(forKey: "HwikDebugAppearance") {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        // -HwikDebugKeepAwake YES: 잠자기 방지를 켠 채로(아래 띠의 점 확인용, 앱이 끝나면 풀림)
        if UserDefaults.standard.bool(forKey: "HwikDebugKeepAwake") { KeepAwake.shared.start(source: .debug) }
        let modeName = UserDefaults.standard.string(forKey: "HwikDebugMode")
        let mode: LauncherController.Mode = ["clipboard": .clipboard, "files": .files, "snippets": .snippets][modeName ?? ""] ?? .search
        // -HwikDebugSettings general|clipboard|snippets|windows|scripts: 패널 대신 설정 창
        if let tabName = UserDefaults.standard.string(forKey: "HwikDebugSettings") {
            let tab = SettingsWindowController.Tab.allCases.first { "\($0)" == tabName } ?? .general
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.openSettings(tab) }
            // -HwikDebugSwitchLanguage ko: 3초 뒤 언어 전환(저장 안 함) — 열린 창이 바로 바뀌는지 확인
            if let to = UserDefaults.standard.string(forKey: "HwikDebugSwitchLanguage") {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay + 3) { L10n.shared.setPreference(to, persist: false) }
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.launcher.show(query: steps[0], mode: mode)
            let gap = max(0.4, UserDefaults.standard.double(forKey: "HwikDebugGap"))
            for (i, q) in steps.dropFirst().enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + gap * Double(i + 1)) { [weak self] in
                    self?.launcher.debugSetQuery(q)
                }
            }
            // -HwikDebugDown N: 마지막 입력 뒤 ↓를 N번(0.3초 간격, "모두 보기" 펼침 확인)
            let downs = UserDefaults.standard.integer(forKey: "HwikDebugDown")
            for i in 0..<max(0, downs) {
                DispatchQueue.main.asyncAfter(deadline: .now() + gap * Double(steps.count - 1) + 0.3 * Double(i + 1)) { [weak self] in
                    self?.launcher.debugMoveDown()
                }
            }
            // -HwikDebugActions YES: 마지막 입력 뒤 ⌘K(동작 목록)
            if UserDefaults.standard.bool(forKey: "HwikDebugActions") {
                DispatchQueue.main.asyncAfter(deadline: .now() + gap * Double(steps.count) + 0.3) { [weak self] in
                    self?.launcher.debugCommandK()
                }
            }
        }
        #endif
    }

    /// Finder에서 이미 실행 중인 앱을 다시 열면 패널을 띄운다.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        launcher.show()
        return false
    }

    // MARK: 단축키

    /// spec이 nil이면 끄기(클립보드 단축키만).
    private func apply(_ spec: HotKeySpec?, for slot: HotKeyCenter.Slot, userInitiated: Bool) {
        guard let spec else {
            hotKeys.unregister(slot)
            HotKeyPreferences.save(nil, for: slot)
            rebuildMenu()
            return
        }
        let previous = hotKeys.current[slot]
        let previousShared = hotKeys.isShared(slot)
        var result = hotKeys.register(spec, for: slot)
        if case .failure(.taken) = result, SystemShortcuts.isDisabledSystemShortcut(spec) {
            // 꺼진 시스템 단축키(⌘Space 등): 시스템은 가로채지 않지만 Carbon이 독점을 거부 → 공유로 등록
            result = hotKeys.register(spec, for: slot, shared: true)
            log.info("hotkey \(spec.display, privacy: .public) is a disabled system shortcut, registered shared")
        }
        switch result {
        case .success:
            HotKeyPreferences.save(spec, for: slot)
            log.info("hotkey registered: \(spec.display, privacy: .public) for \(String(describing: slot), privacy: .public)")
            if userInitiated, spec == .commandSpace, SystemShortcuts.spotlightEnabled {
                warnSpotlight()
            }
        case .failure(let error):
            log.error("hotkey failed: \(spec.display, privacy: .public) \(String(describing: error), privacy: .public)")
            var showsAlert = true
            #if DEBUG
            // 화면 확인용 실행(설치된 휙이 같은 단축키를 쥐고 있음)에서는 경고 창이 화면을 막지 않게
            if UserDefaults.standard.string(forKey: "HwikDebugQuery") != nil { showsAlert = false }
            #endif
            if showsAlert {
                let alert = NSAlert()
                alert.messageText = L("hotkey.unavailable.title", ["key": spec.display])
                alert.informativeText = error == .taken
                    ? L("hotkey.unavailable.taken")
                    : L("hotkey.unavailable.failed", ["error": error])
                _ = runAlert(alert)
            }
            // 실패했으면 이전 단축키로 되돌린다. 공유로 걸려 있던 것(Spotlight를 끈 ⌘Space)은 공유로 — 독점으로는 다시 안 걸린다.
            if let previous, hotKeys.current[slot] != previous {
                if case .failure(let e) = hotKeys.register(previous, for: slot, shared: previousShared) {
                    log.error("hotkey restore failed: \(previous.display, privacy: .public) \(String(describing: e), privacy: .public)")
                }
            }
        }
        rebuildMenu()
    }

    private func warnSpotlight() {
        let alert = NSAlert()
        alert.messageText = L("spotlight.title")
        alert.informativeText = L("spotlight.body")
        alert.addButton(withTitle: L("common.open_settings"))
        alert.addButton(withTitle: L("common.close"))
        if runAlert(alert) == .alertFirstButtonReturn {
            SystemShortcuts.openKeyboardShortcutsSettings()
        }
    }

    // MARK: 메뉴 막대

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Self.menuBarIcon(awake: KeepAwake.shared.isOn)
        rebuildMenu()
    }

    /// 메뉴 막대 아이콘: 앱 아이콘과 같은 별똥별(단색 템플릿 — 메뉴 막대 밝기에 자동으로 맞춰짐).
    /// 큰 공 + 삼각형 꼬리는 콘 아이스크림처럼 보여서, 작은 머리와 길게 휘며 옅어지는 꼬리로 그린다.
    /// awake: 잠자기 방지 중이면 오른쪽 아래에 작은 점
    static func menuBarIcon(awake: Bool = false) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let head = NSPoint(x: 14.0, y: 13.4), ctrl = NSPoint(x: 8.2, y: 10.6), end = NSPoint(x: 1.6, y: 3.0)
            func pt(_ t: CGFloat) -> NSPoint {
                let u = 1 - t
                return NSPoint(x: u * u * head.x + 2 * u * t * ctrl.x + t * t * end.x,
                               y: u * u * head.y + 2 * u * t * ctrl.y + t * t * end.y)
            }
            // 꼬리: 짧은 선분을 이어 그리며 끝으로 갈수록 가늘고 옅게
            let n = 40
            for i in stride(from: n - 1, through: 0, by: -1) {
                let t0 = CGFloat(i) / CGFloat(n), t1 = CGFloat(i + 1) / CGFloat(n)
                let path = NSBezierPath()
                path.move(to: pt(t0))
                path.line(to: pt(t1))
                path.lineWidth = 2.6 * pow(1 - t0, 1.2) + 0.25
                path.lineCapStyle = .round
                NSColor.black.withAlphaComponent(0.95 * pow(1 - t0, 1.3)).setStroke()
                path.stroke()
            }
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: head.x - 2.1, y: head.y - 2.1, width: 4.2, height: 4.2)).fill()
            // 반짝이는 별(작은 십자) 하나
            let star = NSPoint(x: 5.0, y: 13.6)
            let cross = NSBezierPath()
            cross.move(to: NSPoint(x: star.x - 1.8, y: star.y)); cross.line(to: NSPoint(x: star.x, y: star.y + 0.45))
            cross.line(to: NSPoint(x: star.x + 1.8, y: star.y)); cross.line(to: NSPoint(x: star.x, y: star.y - 0.45)); cross.close()
            cross.move(to: NSPoint(x: star.x, y: star.y - 1.8)); cross.line(to: NSPoint(x: star.x + 0.45, y: star.y))
            cross.line(to: NSPoint(x: star.x, y: star.y + 1.8)); cross.line(to: NSPoint(x: star.x - 0.45, y: star.y)); cross.close()
            cross.fill()
            if awake {
                NSBezierPath(ovalIn: NSRect(x: 12.6, y: 1.2, width: 4.6, height: 4.6)).fill()
            }
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = L("app.name")
        return img
    }

    private func rebuildMenu() {
        launcher.clipboardHotKeyDisplay = hotKeys.current[.clipboard]?.display
        syncSettings()
        guard statusItem != nil else { return }
        statusItem.button?.image = Self.menuBarIcon(awake: KeepAwake.shared.isOn)
        statusItem.button?.toolTip = KeepAwake.shared.isOn ? "\(L("command.keepawake")): \(KeepAwake.shared.untilText)" : nil
        let menu = NSMenu()

        let open = NSMenuItem(title: L("menu.open"), action: #selector(openLauncher), keyEquivalent: "")
        open.target = self
        if let k = hotKeys.current[.launcher] { open.title = L("menu.open_with_key", ["key": k.display]) }
        menu.addItem(open)
        let clip = NSMenuItem(title: L("menu.clipboard"), action: #selector(openClipboard), keyEquivalent: "")
        clip.target = self
        if let k = hotKeys.current[.clipboard] { clip.title = L("menu.clipboard_with_key", ["key": k.display]) }
        menu.addItem(clip)
        menu.addItem(.separator())

        menu.addItem(hotKeyMenu(L("menu.hotkey"), slot: .launcher, presets: HotKeySpec.presets, allowOff: false))
        menu.addItem(hotKeyMenu(L("menu.clipboard_hotkey"), slot: .clipboard, presets: HotKeySpec.clipboardPresets, allowOff: true))
        menu.addItem(windowMenu())
        menu.addItem(keepAwakeMenu())
        menu.addItem(.separator())

        let login = NSMenuItem(title: L("menu.login"), action: #selector(toggleLoginItem), keyEquivalent: "")
        login.target = self
        login.state = LoginItem.isEnabled ? .on : .off
        if !LoginItem.isInApplications { login.title = L("menu.login_unavailable"); login.isEnabled = false }
        menu.addItem(login)
        menu.addItem(.separator())

        let pause = NSMenuItem(title: L("menu.clip_pause"), action: #selector(togglePause), keyEquivalent: "")
        pause.target = self
        pause.state = (clipMonitor?.isPaused ?? false) ? .on : .off
        menu.addItem(pause)
        let clear = NSMenuItem(title: L("menu.clip_clear"), action: #selector(clearClipboard), keyEquivalent: "")
        clear.target = self
        menu.addItem(clear)
        menu.addItem(.separator())

        let settings = NSMenuItem(title: L("menu.settings"), action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let about = NSMenuItem(title: L("menu.version", ["version": version]), action: nil, keyEquivalent: "")
        about.isEnabled = false
        menu.addItem(about)
        menu.addItem(NSMenuItem(title: L("menu.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    private func keepAwakeMenu() -> NSMenuItem {
        let k = KeepAwake.shared
        let item = NSMenuItem(title: L("command.keepawake"), action: nil, keyEquivalent: "")
        item.state = k.isOn ? .on : .off
        let sub = NSMenu()
        let status = NSMenuItem(title: k.statusText, action: nil, keyEquivalent: "")
        status.isEnabled = false
        status.tag = Self.keepAwakeStatusTag
        sub.addItem(status)
        sub.delegate = self          // 열 때 상태 줄을 다시 쓴다(자정이 지나 날짜 형식이 바뀌는 경우 등)
        sub.addItem(.separator())
        let forever = NSMenuItem(title: L("keepawake.until_off"), action: #selector(keepAwakeFromMenu(_:)), keyEquivalent: "")
        forever.target = self
        forever.representedObject = 0.0
        forever.state = k.isOn && k.until == nil ? .on : .off
        sub.addItem(forever)
        for d in KeepAwake.durations {
            let mi = NSMenuItem(title: KeepAwake.durationTitle(d), action: #selector(keepAwakeFromMenu(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = d
            mi.state = k.isOn && k.duration == d ? .on : .off
            sub.addItem(mi)
        }
        if k.isOn {
            let off = NSMenuItem(title: L("keepawake.turn_off"), action: #selector(keepAwakeOff), keyEquivalent: "")
            off.target = self
            sub.addItem(off)
        }
        sub.addItem(.separator())
        let display = NSMenuItem(title: L("keepawake.display"), action: #selector(toggleKeepAwakeDisplay), keyEquivalent: "")
        display.target = self
        display.state = k.keepsDisplayOn ? .on : .off
        sub.addItem(display)
        item.submenu = sub
        return item
    }

    private static let keepAwakeStatusTag = 7701

    func menuWillOpen(_ menu: NSMenu) {
        menu.item(withTag: Self.keepAwakeStatusTag)?.title = KeepAwake.shared.statusText
    }

    @objc private func keepAwakeFromMenu(_ sender: NSMenuItem) {
        guard let d = sender.representedObject as? Double else { return }
        if !KeepAwake.shared.start(for: d > 0 ? d : nil, source: .menu) {
            Toast.shared.show(L("keepawake.toast_failed"), symbol: "exclamationmark.triangle.fill")
        }
    }

    @objc private func keepAwakeOff() { KeepAwake.shared.stop(source: .menu) }

    @objc private func toggleKeepAwakeDisplay() {
        KeepAwake.shared.keepsDisplayOn.toggle()      // onChange가 메뉴를 다시 만든다
    }

    private func windowMenu() -> NSMenuItem {
        let total = WindowAction.allCases.count
        let active = WindowAction.allCases.filter { hotKeys.current[.window($0)] != nil }.count
        let item = NSMenuItem(title: L("menu.windows"), action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let toggle = NSMenuItem(title: L("menu.windows.use"), action: #selector(toggleWindowHotKeys), keyEquivalent: "")
        toggle.target = self
        toggle.state = windowHotKeysEnabled ? .on : .off
        sub.addItem(toggle)
        if windowHotKeysEnabled, let other = windowBlockedBy {
            for line in [L("menu.windows.paused", ["app": other]), L("menu.windows.takeover", ["app": other])] {
                let mi = NSMenuItem(title: line, action: nil, keyEquivalent: "")
                mi.isEnabled = false
                sub.addItem(mi)
            }
        } else if windowHotKeysEnabled {
            let status = NSMenuItem(title: L("menu.windows.status", ["total": total, "n": active]), action: nil, keyEquivalent: "")
            status.isEnabled = false
            sub.addItem(status)
            if !windowConflicts.isEmpty {
                let why = NSMenuItem(title: L(rectangleRunning ? "menu.windows.rest_rectangle" : "menu.windows.rest_other"),
                                     action: nil, keyEquivalent: "")
                why.isEnabled = false
                sub.addItem(why)
                let retry = NSMenuItem(title: L("menu.windows.retry"), action: #selector(retryWindowHotKeys), keyEquivalent: "")
                retry.target = self
                sub.addItem(retry)
            }
        }
        sub.addItem(.separator())
        for a in WindowAction.allCases {
            let spec = HotKeyPreferences.load(.window(a))
            let mi = NSMenuItem(title: "\(a.title)\t\(spec?.display ?? "")", action: #selector(runWindowFromMenu(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = a.rawValue
            mi.state = hotKeys.current[.window(a)] != nil ? .on : .off
            sub.addItem(mi)
        }
        item.submenu = sub
        return item
    }

    @objc private func runWindowFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let a = WindowAction(rawValue: raw) else { return }
        runWindowAction(a)
    }

    private struct HotKeyChoice {
        let slot: HotKeyCenter.Slot
        let spec: HotKeySpec?
    }

    private func hotKeyMenu(_ title: String, slot: HotKeyCenter.Slot, presets: [HotKeySpec], allowOff: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let current = hotKeys.current[slot]
        for spec in presets {
            let mi = NSMenuItem(title: spec.display, action: #selector(pickHotKey(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = HotKeyChoice(slot: slot, spec: spec)
            mi.state = spec == current ? .on : .off
            sub.addItem(mi)
        }
        if allowOff {
            sub.addItem(.separator())
            let off = NSMenuItem(title: L("menu.off"), action: #selector(pickHotKey(_:)), keyEquivalent: "")
            off.target = self
            off.representedObject = HotKeyChoice(slot: slot, spec: nil)
            off.state = current == nil ? .on : .off
            sub.addItem(off)
        }
        item.submenu = sub
        return item
    }

    @objc private func openLauncher() {
        launcher.show()
    }

    @objc private func openClipboard() {
        launcher.show(mode: .clipboard)
    }

    @objc private func pickHotKey(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? HotKeyChoice, choice.spec != hotKeys.current[choice.slot] else { return }
        apply(choice.spec, for: choice.slot, userInitiated: true)
    }

    @objc private func toggleLoginItem() {
        if !LoginItem.set(!LoginItem.isEnabled) {
            let alert = NSAlert()
            alert.messageText = L("login.failed.title")
            alert.informativeText = L("login.failed.body")
            _ = runAlert(alert)
        }
        rebuildMenu()
    }

    @objc private func togglePause() {
        guard let m = clipMonitor else { return }
        m.isPaused.toggle()
        UserDefaults.standard.set(m.isPaused, forKey: Self.clipboardPausedKey)
        rebuildMenu()
    }

    @objc private func clearClipboard() {
        guard let store = clipStore else { return }
        let alert = NSAlert()
        let pinned = store.pinnedCount
        alert.messageText = L("clip.clear.title", ["n": store.count - pinned])
        alert.informativeText = pinned > 0 ? L("clip.clear.keeps_pinned", ["n": pinned]) : L("clip.clear.irreversible")
        alert.addButton(withTitle: L("clip.clear.button"))
        alert.addButton(withTitle: L("common.cancel"))
        alert.buttons.first?.hasDestructiveAction = true
        if runAlert(alert) == .alertFirstButtonReturn { store.clearAll() }
        syncSettings()
    }

    // MARK: 언어

    /// 언어가 바뀌면 SwiftUI 밖의 글자(메뉴·검색 목록·런처)를 다시 만든다
    @objc private func languageDidChange() {
        setupMainMenu()
        snippetStore.invalidateSearchItems()
        rebuildMenu()
        launcher.languageDidChange()
    }

    // MARK: 설정 창

    @objc private func openSettingsFromMenu() { openSettings(.general) }

    private func openSettings(_ tab: SettingsWindowController.Tab) {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(model: settingsModel, snippets: snippetStore)
            settingsWindow?.onClose = { [weak self] in self?.resumeHotKeys() }    // 녹화 중에 닫아도 단축키 복구
        }
        snippetStore.reloadIfChanged()
        syncSettings()
        settingsWindow?.show(tab)
    }

    /// 런처에서 ⌘E(편집)·⌘N(새로)·클립보드 ⌘S(스니펫으로 저장)
    private func editSnippet(id: UUID?, newText: String?) {
        if let id {
            settingsModel.snippetSelection = id
        } else {
            let text = newText ?? ""
            let firstLine = text.split(whereSeparator: \.isNewline).first.map { String($0.prefix(30)) } ?? ""
            let s = snippetStore.add(Snippet(name: firstLine.isEmpty ? L("snippet.new") : firstLine, text: text))
            settingsModel.snippetSelection = s.id
        }
        openSettings(.snippets)
    }

    /// 설정 창이 보는 상태를 채운다(메뉴 막대 메뉴와 같은 원천). 단축키는 녹화 중에도 맞도록 저장된 값으로.
    private func syncSettings() {
        let m = settingsModel
        m.launcherHotKey = HotKeyPreferences.load(.launcher)
        m.clipboardHotKey = HotKeyPreferences.load(.clipboard)
        var keys: [WindowAction: HotKeySpec] = [:]
        for a in WindowAction.allCases { keys[a] = HotKeyPreferences.load(.window(a)) }
        m.windowHotKeys = keys
        if !hotKeys.isSuspended {
            m.windowActive = Set(WindowAction.allCases.filter { hotKeys.current[.window($0)] != nil })
        }
        m.windowHotKeysEnabled = windowHotKeysEnabled
        if windowHotKeysEnabled, let other = windowBlockedBy {
            m.windowNote = L("settings.window.note_paused", ["app": other])
        } else if windowHotKeysEnabled, !windowConflicts.isEmpty {
            m.windowNote = L("settings.window.note_conflicts", ["list": windowConflicts.map(\.title).joined(separator: ", ")])
        } else {
            m.windowNote = nil
        }
        m.loginItem = LoginItem.isEnabled
        m.loginItemAvailable = LoginItem.isInApplications
        m.clipboardPaused = clipMonitor?.isPaused ?? false
        m.clipCount = clipStore?.count ?? 0
        m.clipPinned = clipStore?.pinnedCount ?? 0
        m.clipMaxCount = clipStore?.limits.maxCount ?? 1000
        m.clipMaxAgeDays = Int(clipStore?.limits.maxAgeDays ?? 90)
        m.scripts = scriptStore.scripts
        m.scriptsDir = scriptStore.dir.path
    }

    // SettingsActions

    func setHotKey(_ spec: HotKeySpec?, for slot: HotKeyCenter.Slot) {
        if let a = slot.windowAction { setWindowHotKey(a, spec); return }
        guard spec != hotKeys.current[slot] else { return }
        apply(spec, for: slot, userInitiated: true)
    }

    func setHotKeyRecording(_ on: Bool) {
        if on { hotKeys.suspendAll() } else { resumeHotKeys(); rebuildMenu() }
    }

    /// 쉬던 단축키를 되살린다. 쉬는 사이 다른 창 관리 앱이 켜지거나 꺼졌으면 창 단축키를 다시 정한다.
    private func resumeHotKeys() {
        hotKeys.resumeAll()
        if windowHotKeysStale {
            windowHotKeysStale = false
            registerWindowHotKeys(userInitiated: false)
        }
    }

    func setLoginItem(_ on: Bool) {
        if LoginItem.isEnabled != on { toggleLoginItem() } else { syncSettings() }
    }

    func setClipboardPaused(_ paused: Bool) {
        guard let m = clipMonitor, m.isPaused != paused else { return }
        togglePause()
    }

    func setClipLimits(maxCount: Int, maxAgeDays: Int) {
        guard let store = clipStore else { return }
        store.limits.maxCount = maxCount
        store.limits.maxAgeDays = Double(maxAgeDays)
        UserDefaults.standard.set(maxCount, forKey: Self.clipMaxCountKey)
        UserDefaults.standard.set(maxAgeDays, forKey: Self.clipMaxAgeDaysKey)
        store.prune()
        syncSettings()
    }

    func clearClipboardHistory() {
        clipStore?.clearAll()
        if launcher.mode == .clipboard { launcher.refresh() }
        syncSettings()
    }

    func setWindowHotKeysEnabled(_ on: Bool) {
        if on != windowHotKeysEnabled { toggleWindowHotKeys() }
    }

    func resetWindowHotKeys() {
        for a in WindowAction.allCases { HotKeyPreferences.save(a.defaultHotKey, for: .window(a)) }
        registerWindowHotKeys(userInitiated: true)
    }

    /// 창 명령 하나의 단축키 바꾸기. 못 쓰는 조합이면 알리고 원래대로.
    private func setWindowHotKey(_ a: WindowAction, _ spec: HotKeySpec?) {
        let slot = HotKeyCenter.Slot.window(a)
        let previous = HotKeyPreferences.load(slot)
        guard spec != previous else { return }
        // 런처·클립보드·다른 창 명령과 겹치면(저장값 기준 — Rectangle 때문에 쉬는 중이어도) 거절
        if let spec {
            let others: [(HotKeyCenter.Slot, HotKeySpec?)] = [(.launcher, HotKeyPreferences.load(.launcher)), (.clipboard, HotKeyPreferences.load(.clipboard))]
                + WindowAction.allCases.filter { $0 != a }.map { (.window($0), HotKeyPreferences.load(.window($0))) }
            if let clash = others.first(where: { $0.1 == spec }) {
                warnHotKey(spec, L("hotkey.clash_hwik", ["name": Self.slotTitle(clash.0)]))
                syncSettings()
                return
            }
        }
        HotKeyPreferences.save(spec, for: slot)
        if windowHotKeysEnabled, windowBlockedBy == nil {
            hotKeys.unregister(slot)
            if let spec, case .failure = hotKeys.register(spec, for: slot) {
                HotKeyPreferences.save(previous, for: slot)
                if let previous { _ = hotKeys.register(previous, for: slot) }
                warnHotKey(spec, L("hotkey.taken"))
            } else {
                windowConflicts.removeAll { $0 == a }
            }
        }
        rebuildMenu()
    }

    private static func slotTitle(_ slot: HotKeyCenter.Slot) -> String {
        if slot == .launcher { return L("settings.hotkey.launcher") }
        if slot == .clipboard { return L("settings.hotkey.clipboard") }
        return slot.windowAction?.title ?? "?"
    }

    /// 경고창은 앞으로 가져와 띄우고, 닫으면 원래 앱에게 돌려준다(창 없는 휙이 활성 앱으로 남으면 다음 붙여넣기 ⌘V·창 명령이 휙에게 가서 사라진다).
    /// 설정 창이 열려 있으면 그대로 둔다.
    private func runAlert(_ alert: NSAlert) -> NSApplication.ModalResponse {
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if settingsWindow?.window?.isVisible != true {
            DispatchQueue.main.async { NSApp.deactivate() }
        }
        return response
    }

    private func warnHotKey(_ spec: HotKeySpec, _ why: String) {
        let alert = NSAlert()
        alert.messageText = L("hotkey.unavailable.title", ["key": spec.display])
        alert.informativeText = L("hotkey.choose_other", ["why": why])
        if let w = settingsWindow?.window, w.isVisible { alert.beginSheetModal(for: w) } else { _ = runAlert(alert) }
    }

    /// Dock 없는 앱이라 메뉴 막대는 안 보이지만, 메인 메뉴가 있어야 글 칸에서 ⌘C·⌘V·⌘A·⌘Z가 동작한다
    /// (설정 창의 스니펫 편집, 런처 검색창 붙여넣기).
    private func setupMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let settings = NSMenuItem(title: L("menu.settings"), action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: L("mainmenu.edit"))
        edit.addItem(withTitle: L("mainmenu.undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: L("mainmenu.redo"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: L("mainmenu.cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("mainmenu.copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("mainmenu.paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("mainmenu.select_all"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: L("mainmenu.window"))
        windowMenu.addItem(withTitle: L("mainmenu.close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.mainMenu = main
    }
}
