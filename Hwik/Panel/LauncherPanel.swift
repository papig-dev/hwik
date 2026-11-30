import AppKit
import Quartz

/// 포커스를 뺏지 않는(nonactivating) 떠 있는 패널. 앞 앱은 활성 상태로 남는다(나중에 붙여넣기 대상).
final class LauncherPanel: NSPanel {
    static let width: CGFloat = 760
    static let barHeight: CGFloat = 58

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.barHeight),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        isFloatingPanel = true
        level = .modalPanel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        isMovable = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    var onCommandDigit: ((Int) -> Void)?
    var onCommandReturn: (() -> Void)?
    /// 처리했으면 true(클립보드 모드에서만). 아니면 원래대로 검색창의 줄 앞까지 지우기.
    var onCommandDelete: (() -> Bool)?

    /// ⌘1…⌘9 = n번째 결과 실행, ⌘↩ = 보조 동작. 물리 키코드로 봐서 한글 입력 상태에서도 동작.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if mods == .command {
            if let n = Self.digitKeyCodes[event.keyCode] {
                onCommandDigit?(n)
                return true
            }
            if event.keyCode == 36 || event.keyCode == 76 {   // Return, keypad Enter
                onCommandReturn?()
                return true
            }
            if event.keyCode == 51, onCommandDelete?() == true {   // ⌘⌫ (클립보드 삭제, 파일 휴지통)
                return true
            }
            if event.keyCode == 40, onCommandK?() == true { return true }   // ⌘K
            if event.keyCode == 43, let onCommandComma { onCommandComma(); return true }   // ⌘,
            if event.keyCode == 16, onCommandY?() == true { return true }   // ⌘Y
            if event.keyCode == 45, onCommandN?() == true { return true }   // ⌘N 새 스니펫(스니펫 모드)
            if event.keyCode == 14, onCommandE?() == true { return true }   // ⌘E 스니펫 편집
            if event.keyCode == 1, onCommandS?() == true { return true }    // ⌘S 클립을 스니펫으로
        }
        if mods == [.shift, .command], event.keyCode == 35, onShiftCommandP?() == true { return true }   // ⇧⌘P
        if mods == [.shift, .command], event.keyCode == 8, onShiftCommandC?() == true { return true }    // ⇧⌘C
        if mods == [.shift, .command], event.keyCode == 0, !event.isARepeat, onShiftCommandA?() == true { return true }    // ⇧⌘A 잠자기 방지(누르고 있어도 한 번만)
        if mods == [.shift, .command], event.keyCode == 1, onShiftCommandS?() == true { return true }    // ⇧⌘S 스니펫
        if mods == [.shift, .command], event.keyCode == 3, onShiftCommandF?() == true { return true }    // ⇧⌘F 파일 검색
        return super.performKeyEquivalent(with: event)
    }

    /// ⇧⌘P: 처리했으면 true(클립보드 모드에서 고정/해제)
    var onShiftCommandP: (() -> Bool)?
    /// ⌘K 동작 목록, ⌘Y 미리보기, ⇧⌘C 경로 복사. 처리했으면 true
    var onCommandK: (() -> Bool)?
    var onCommandY: (() -> Bool)?
    var onShiftCommandC: (() -> Bool)?
    /// ⇧⌘A 잠자기 방지 켜기/끄기(검색 화면에서만)
    var onShiftCommandA: (() -> Bool)?
    /// ⇧⌘S 스니펫, ⇧⌘F 파일 검색(검색 화면에서만)
    var onShiftCommandS: (() -> Bool)?
    var onShiftCommandF: (() -> Bool)?
    var onCommandN: (() -> Bool)?
    var onCommandE: (() -> Bool)?
    var onCommandS: (() -> Bool)?
    /// ⌘, 설정
    var onCommandComma: (() -> Void)?
    /// Quick Look 패널의 내용 제공자(응답 체인에서 이 창이 컨트롤러가 된다)
    weak var previewController: (NSObject & QLPreviewPanelDataSource)?

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { previewController != nil }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = previewController }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil }

    private static let digitKeyCodes: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]

    /// 마우스가 있는 화면의 위쪽 1/4 지점, 가로 가운데.
    func positionOnActiveScreen() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let top = visible.maxY - visible.height * 0.22
        let origin = NSPoint(x: (visible.midX - frame.width / 2).rounded(), y: (top - frame.height).rounded())
        setFrameOrigin(origin)
    }
}
