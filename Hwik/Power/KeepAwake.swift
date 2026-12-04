import Foundation
import IOKit.pwr_mgt
import os

/// 잠자기 방지(`caffeinate -i` / `-d`와 같은 일). 프로세스를 띄우지 않고 전원 관리 assertion을 직접 건다.
/// - 기본은 맥만 깨워 둔다(화면은 평소대로 꺼지고 작업은 계속). 설정에서 화면도 켜 둘 수 있다.
/// - 직접 누른 잠자기·덮개 닫기·로그아웃은 막지 않는다. 휙이 끝나면 macOS가 assertion을 풀어 준다.
/// - "끌 때까지"로 켜 둔 채 휙이 다시 실행되면(업데이트·재설치) 다시 켠다. 시간을 정해 켠 것은 되살리지 않는다.
/// - 켜고 끈 일은 무엇으로 바뀌었는지와 함께 디스크에 남는 로그(notice)로 기록한다.
final class KeepAwake: ObservableObject {
    static let shared = KeepAwake()

    @Published private(set) var isOn = false
    /// 끝나는 시각(nil = 끌 때까지)
    @Published private(set) var until: Date?
    /// 고른 시간(nil = 끌 때까지) — 메뉴 체크 표시용
    @Published private(set) var duration: TimeInterval?
    /// 화면도 켜 둘지(`-d`). 저장됨.
    @Published var keepsDisplayOn: Bool {
        didSet {
            guard keepsDisplayOn != oldValue, !reverting else { return }
            // 켜져 있으면 새 종류로 바꿔 건다. 실패하면 이전 것이 그대로 걸려 있으니 설정만 되돌린다(다시 걸지 않음).
            if isOn, !reassert() {
                reverting = true
                keepsDisplayOn = oldValue
                reverting = false
                return
            }
            defaults?.set(keepsDisplayOn, forKey: Self.displayKey)
            onChange?()      // 메뉴 막대 메뉴의 체크 표시도(설정 창에서 바꾼 경우)
        }
    }
    var onChange: (() -> Void)?
    private var reverting = false

    /// 무엇으로 켜고 껐는지(로그용)
    enum Source: String {
        case shortcut, command, footer, menu, settings, timer, restore, debug, other
    }

    static let durations: [TimeInterval] = [30 * 60, 60 * 60, 2 * 60 * 60]
    private static let displayKey = "keepAwakeDisplay"
    /// "끌 때까지"로 켜져 있었는지 — 다시 실행됐을 때 되살릴지
    static let restoreKey = "keepAwakeRestore"

    private let power: PowerAssertions
    private let defaults: UserDefaults?
    private let now: () -> Date
    private var assertion: IOPMAssertionID?
    private var timer: Timer?
    private let log = Logger(subsystem: "dev.papig.hwik", category: "power")

    init(power: PowerAssertions = SystemPowerAssertions(), defaults: UserDefaults? = .standard, now: @escaping () -> Date = Date.init) {
        self.power = power
        self.defaults = defaults
        self.now = now
        keepsDisplayOn = defaults?.bool(forKey: Self.displayKey) ?? false
    }

    /// 켜기. duration이 nil이면 끌 때까지. 실패하면 false(이미 켜져 있었다면 그 상태 그대로).
    @discardableResult
    func start(for duration: TimeInterval? = nil, source: Source = .other) -> Bool {
        guard reassert() else { return false }
        self.duration = duration
        until = duration.map { now().addingTimeInterval($0) }
        isOn = true
        scheduleTimer()
        // 디버그 실행(-HwikDebugKeepAwake)은 설치된 휙과 설정을 같이 쓰므로 되살릴 표시를 남기지 않는다
        if source != .debug { defaults?.set(duration == nil, forKey: Self.restoreKey) }
        log.notice("keep awake on (\(source.rawValue, privacy: .public)): \(self.keepsDisplayOn ? "display" : "system", privacy: .public), \(duration.map { "\(Int($0))s" } ?? "until off", privacy: .public)")
        onChange?()
        return true
    }

    func stop(source: Source = .other) {
        guard isOn else { return }
        release()
        timer?.invalidate()
        timer = nil
        isOn = false
        until = nil
        duration = nil
        defaults?.removeObject(forKey: Self.restoreKey)
        log.notice("keep awake off (\(source.rawValue, privacy: .public))")
        onChange?()
    }

    func toggle(source: Source = .other) { if isOn { stop(source: source) } else { start(source: source) } }

    /// 앱을 시작할 때: "끌 때까지"로 켜 둔 채 끝났으면 다시 켠다. 켰으면 true.
    @discardableResult
    func restoreIfNeeded() -> Bool {
        guard !isOn, defaults?.bool(forKey: Self.restoreKey) == true else { return false }
        if start(source: .restore) { return true }
        defaults?.removeObject(forKey: Self.restoreKey)      // 걸지 못했으면 다음에 또 시도하지 않게
        return false
    }

    /// 끝날 시각이 지났으면 끄고, 아직이면 타이머를 다시 건다(잠에서 깬 뒤·시계가 바뀐 뒤 타이머가 일찍 울려도 놓치지 않게)
    func expireIfNeeded() {
        guard isOn, let until else { return }
        if now() >= until { stop(source: .timer) } else { scheduleTimer() }
    }

    /// 새 assertion을 먼저 걸고, 성공했을 때만 이전 것을 푼다(실패해도 깨워 두던 상태가 끊기지 않게)
    private func reassert() -> Bool {
        let type = keepsDisplayOn ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep
        guard let id = power.create(type: type as String, name: "Hwik: Keep Awake") else {
            log.error("keep awake: assertion failed")
            return false
        }
        release()
        assertion = id
        return true
    }

    private func release() {
        if let id = assertion { power.release(id) }
        assertion = nil
    }

    private func scheduleTimer() {
        timer?.invalidate()
        timer = nil
        guard let until else { return }
        let t = Timer(fire: until, interval: 0, repeats: false) { [weak self] _ in self?.expireIfNeeded() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}

/// 전원 assertion 만들기·풀기(테스트에서는 가짜로 바꾼다 — 실제 맥 잠자기 설정을 건드리지 않게)
protocol PowerAssertions {
    func create(type: String, name: String) -> IOPMAssertionID?
    func release(_ id: IOPMAssertionID)
}

struct SystemPowerAssertions: PowerAssertions {
    func create(type: String, name: String) -> IOPMAssertionID? {
        var id = IOPMAssertionID(0)
        let r = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), name as CFString, &id)
        return r == kIOReturnSuccess ? id : nil
    }

    func release(_ id: IOPMAssertionID) { IOPMAssertionRelease(id) }
}

extension KeepAwake {
    /// "꺼짐" / "켜짐 · 끌 때까지" / "켜짐 · 오후 3:20까지"
    var statusText: String {
        isOn ? L("keepawake.status_on", ["until": untilText]) : L("keepawake.status_off")
    }

    /// "끌 때까지" / "오후 3:20까지"
    var untilText: String {
        guard let until else { return L("keepawake.until_off") }
        let f = DateFormatter()
        f.locale = L10n.shared.locale
        f.setLocalizedDateFormatFromTemplate(Calendar.current.isDateInToday(until) ? "jmm" : "MMMdjmm")
        return L("keepawake.until_time", ["time": f.string(from: until)])
    }

    static func durationTitle(_ d: TimeInterval) -> String {
        let minutes = Int(d / 60)
        return minutes < 60 ? L("keepawake.minutes", ["n": minutes]) : L("keepawake.hours", ["n": minutes / 60])
    }
}
