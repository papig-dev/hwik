import AppKit

/// 설정 창이 고친 값을 실제로 적용하는 쪽(AppDelegate). 실패하면 그쪽이 안내창을 띄우고 원래대로 둔다.
protocol SettingsActions: AnyObject {
    func setHotKey(_ spec: HotKeySpec?, for slot: HotKeyCenter.Slot)
    /// 단축키 녹화 중에는 휙 단축키를 모두 잠시 푼다(누른 조합이 휙 명령으로 가지 않게)
    func setHotKeyRecording(_ on: Bool)
    func setLoginItem(_ on: Bool)
    func setClipboardPaused(_ paused: Bool)
    func setClipLimits(maxCount: Int, maxAgeDays: Int)
    func clearClipboardHistory()
    func setWindowHotKeysEnabled(_ on: Bool)
    func resetWindowHotKeys()
}

/// 설정 창이 보여 줄 상태. AppDelegate가 상태가 바뀔 때마다(`rebuildMenu`) 채운다 — 메뉴 막대 메뉴와 같은 원천.
final class SettingsModel: ObservableObject {
    weak var actions: SettingsActions?

    @Published var launcherHotKey: HotKeySpec?
    @Published var clipboardHotKey: HotKeySpec?
    /// 창 명령별 저장된 단축키(끈 것은 없음)와 실제로 걸린 것
    @Published var windowHotKeys: [WindowAction: HotKeySpec] = [:]
    @Published var windowActive: Set<WindowAction> = []
    @Published var windowHotKeysEnabled = true
    /// 예: "Rectangle 실행 중이라 단축키는 쉬는 중"
    @Published var windowNote: String?

    @Published var loginItem = false
    @Published var loginItemAvailable = true

    @Published var clipboardPaused = false
    @Published var clipCount = 0
    @Published var clipPinned = 0
    @Published var clipMaxCount = 1000
    @Published var clipMaxAgeDays = 90

    @Published var scripts: [ScriptCommand] = []
    @Published var scriptsDir = ""

    /// 스니펫 탭에서 고른 것(바깥에서 "이 스니펫 편집"으로 정할 수도 있음)
    @Published var snippetSelection: UUID?

    static let clipCountChoices = [200, 500, 1000, 3000]
    static var clipDayChoices: [(Int, String)] {
        [(7, L("settings.clip.age.week")), (30, L("settings.clip.age.month")), (90, L("settings.clip.age.months3")), (365, L("settings.clip.age.year"))]
    }
}
