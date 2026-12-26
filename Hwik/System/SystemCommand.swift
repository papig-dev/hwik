import AppKit
import os

/// 시스템 명령(잠자기·잠금·재시작 등). 런처에서 이름으로 찾아 ↩.
/// - 재시작·시스템 종료·로그아웃은 macOS의 확인창을 띄운다(loginwindow에 "확인창 보여 줘" 이벤트) — 바로 끄지 않는다.
/// - 휴지통 비우기는 휙이 먼저 묻고 Finder에 맡긴다.
/// - 이 넷은 Apple 이벤트라 처음 한 번 macOS가 자동화 권한을 묻는다. 나머지는 권한이 필요 없다.
enum SystemCommand: String, CaseIterable {
    case sleep, lock, displayOff = "display_off", screenSaver = "screensaver", eject, emptyTrash = "empty_trash",
         restart, shutDown = "shutdown", logOut = "logout"

    var symbol: String {
        switch self {
        case .sleep: return "moon.fill"
        case .lock: return "lock.fill"
        case .displayOff: return "display"
        case .screenSaver: return "sparkles.tv"
        case .eject: return "eject.fill"
        case .emptyTrash: return "trash.fill"
        case .restart: return "arrow.clockwise"
        case .shutDown: return "power"
        case .logOut: return "rectangle.portrait.and.arrow.right"
        }
    }

    /// 실수로 누르면 곤란한 것(빨간 타일)
    var isDestructive: Bool { [.emptyTrash, .restart, .shutDown, .logOut].contains(self) }

    /// 휙이 먼저 확인할 것(재시작·종료·로그아웃은 macOS가 묻는다)
    var needsConfirmation: Bool { self == .emptyTrash }

    var title: String { L("system.\(rawValue)") }
}

enum SystemCommands {
    private static let log = Logger(subsystem: "dev.papig.hwik", category: "system")

    enum Outcome {
        case done(String?)          // 알림 글(nil이면 알림 없음)
        case failed(String)
    }

    /// 실행. 오래 걸릴 수 있는 것(디스크 꺼내기·Apple 이벤트)은 백그라운드에서, 결과는 메인 스레드로.
    static func run(_ c: SystemCommand, completion: @escaping (Outcome) -> Void) {
        let done: (Outcome) -> Void = { o in DispatchQueue.main.async { completion(o) } }
        switch c {
        case .sleep:
            DispatchQueue.global(qos: .userInitiated).async { done(pmset("sleepnow") ? .done(nil) : .failed(L("system.failed", ["name": c.title]))) }
        case .displayOff:
            DispatchQueue.global(qos: .userInitiated).async { done(pmset("displaysleepnow") ? .done(nil) : .failed(L("system.failed", ["name": c.title]))) }
        case .lock:
            if lockScreen() { return done(.done(nil)) }
            // 못 찾으면 화면 끄기로 — 암호 요구 설정이면 그것도 잠긴다
            log.error("lock: SACLockScreenImmediate not found, using display sleep")
            DispatchQueue.global(qos: .userInitiated).async { done(pmset("displaysleepnow") ? .done(nil) : .failed(L("system.failed", ["name": c.title]))) }
        case .screenSaver:
            let url = URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app")
            NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
                if let error { log.error("screensaver: \(error.localizedDescription, privacy: .public)") }
                done(error == nil ? .done(nil) : .failed(L("system.failed", ["name": c.title])))
            }
        case .eject:
            DispatchQueue.global(qos: .userInitiated).async { done(ejectAll()) }
        case .emptyTrash:
            appleEvent(#"tell application "Finder" to empty trash"#, c, done)
        case .restart:
            appleEvent(#"tell application "loginwindow" to «event aevtrrst»"#, c, done)
        case .shutDown:
            appleEvent(#"tell application "loginwindow" to «event aevtrsdn»"#, c, done)
        case .logOut:
            appleEvent(#"tell application "loginwindow" to «event aevtlogo»"#, c, done)
        }
    }

    // MARK: 하나씩

    /// 명령을 돌리고 끝날 때까지 기다린다(메인 스레드에서 부르지 말 것). 실행조차 못 하면 nil.
    private static func runTool(_ path: String, _ args: [String]) -> (status: Int32, output: String)? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch {
            log.error("\(path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return (p.terminationStatus, out.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func pmset(_ command: String) -> Bool {
        guard let r = runTool("/usr/bin/pmset", [command]) else { return false }
        let ok = pmsetSucceeded(command, status: r.status, output: r.output)
        if !ok { log.error("pmset \(command, privacy: .public): \(r.status) \(r.output, privacy: .public)") }
        return ok
    }

    /// pmset은 실패해도 0으로 끝날 때가 있어 글까지 본다: 잠자기는 성공하면 "Sleeping now...", 화면 끄기는 실패하면 "Failed … error N".
    static func pmsetSucceeded(_ command: String, status: Int32, output: String) -> Bool {
        guard status == 0 else { return false }
        if command == "sleepnow" { return output.contains("Sleeping now") }
        return !output.localizedCaseInsensitiveContains("error") && !output.localizedCaseInsensitiveContains("failed")
    }

    /// 잠금 화면(macOS 메뉴 막대 "화면 잠금"과 같은 것). 없으면 false.
    private static func lockScreen() -> Bool {
        typealias Lock = @convention(c) () -> Void
        guard let h = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
              let sym = dlsym(h, "SACLockScreenImmediate") else { return false }
        unsafeBitCast(sym, to: Lock.self)()
        return true
    }

    // MARK: 휴지통

    enum TrashState: Equatable { case empty, hasItems, denied, unknown }

    /// 비우기 전에 휴지통이 비었는지 Finder에 묻는다(~/.Trash를 직접 읽으려면 전체 디스크 접근 권한이 필요하고, 외장 디스크 휴지통도 빠진다).
    static func checkTrash(completion: @escaping (TrashState) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let script = """
            with timeout of 5 seconds
                tell application "Finder" to count items of trash
            end timeout
            """
            let r = runTool("/usr/bin/osascript", ["-e", script])
            let state = r.map { trashState(status: $0.status, output: $0.output) } ?? .unknown
            if state == .denied || state == .unknown { log.error("trash count: \(r?.output ?? "-", privacy: .public)") }
            // 부른 쪽이 확인창(runModal)을 띄운다. main.async 블록 안에서 띄우면 창이 닫힐 때까지 메인 큐가 멈추므로 런루프에서 부른다.
            DispatchQueue.main.async { RunLoop.main.perform { completion(state) } }
        }
    }

    /// 0이 확실할 때만 비었다고 본다. 모르면 예전처럼 물어보고 비운다.
    static func trashState(status: Int32, output: String) -> TrashState {
        if status != 0 { return output.contains("-1743") ? .denied : .unknown }
        guard let n = Int(output) else { return .unknown }
        return n == 0 ? .empty : .hasItems
    }

    /// 꺼낼 수 있는 디스크(외장·이동식·네트워크)를 모두 꺼낸다. 시동 디스크·시스템 볼륨은 건드리지 않는다.
    static func ejectableVolumes() -> [URL] {
        let keys: [URLResourceKey] = [.volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsInternalKey, .volumeIsLocalKey, .volumeIsRootFileSystemKey]
        let vols = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return vols.filter { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.volumeIsRootFileSystem != true,
                  url.path.hasPrefix("/Volumes/") else { return false }
            return v.volumeIsEjectable == true || v.volumeIsRemovable == true || v.volumeIsInternal == false || v.volumeIsLocal == false
        }
    }

    private static func ejectAll() -> Outcome {
        let vols = ejectableVolumes()
        guard !vols.isEmpty else { return .done(L("system.eject.none")) }
        var failed: [String] = [], ejected = 0
        for v in vols {
            // 한 디스크의 여러 볼륨(파티션·APFS)은 첫 볼륨을 꺼낼 때 같이 빠진다 → 이미 없으면 건너뜀
            guard (try? v.checkResourceIsReachable()) == true else { continue }
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: v)
                ejected += 1
            } catch {
                log.error("eject \(v.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
                failed.append(v.lastPathComponent)
            }
        }
        if failed.isEmpty { return .done(L("system.eject.done", ["n": max(ejected, 1)])) }
        return .failed(L("system.eject.failed", ["names": failed.joined(separator: ", ")]))
    }

    /// Apple 이벤트는 osascript로(메인 스레드를 막지 않게). 자동화 권한을 거절했으면 -1743.
    private static func appleEvent(_ source: String, _ c: SystemCommand, _ done: @escaping (Outcome) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let r = runTool("/usr/bin/osascript", ["-e", source]) else {
                return done(.failed(L("system.failed", ["name": c.title])))
            }
            guard r.status != 0 else { return done(.done(nil)) }
            let msg = r.output
            log.error("\(c.rawValue, privacy: .public): \(msg, privacy: .public)")
            if msg.contains("-1743") { return done(.failed(L("system.automation_denied", ["name": c.title]))) }
            if msg.contains("-128") { return done(.done(nil)) }     // 사용자가 취소
            done(.failed(L("system.failed", ["name": c.title])))
        }
    }
}
