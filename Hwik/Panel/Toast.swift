import AppKit

/// 동작 결과를 잠깐 보여 주는 작은 알림(1.4초, 긴 글은 4초까지 보이고 사라짐). 클릭을 막지 않는다.
final class Toast {
    static let shared = Toast()
    private(set) var panel: NSPanel?
    private var hideWork: DispatchWorkItem?
    /// 몇 번째 알림인가. 앞 알림의 사라지는 애니메이션이 끝나면서 새 알림까지 내리지 않게 한다.
    private var generation = 0

    /// 읽을 시간: 짧은 글은 1.4초, 권한 안내처럼 긴 글은 길이만큼(최대 4초)
    static func duration(_ text: String) -> TimeInterval { min(max(1.4, Double(text.count) * 0.06), 4) }

    func show(_ text: String, symbol: String = "checkmark.circle.fill") {
        generation += 1
        let mine = generation
        // 여러 줄 글(복사한 글·시스템 오류)은 한 줄로
        let text = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.lineBreakMode = .byTruncatingMiddle
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 14, weight: .semibold)
        icon.contentTintColor = .controlAccentColor
        let stack = NSStackView(views: [icon, label])
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 16)
        let size = stack.fittingSize
        let width = min(max(size.width, 160), 680)

        let p = panel ?? makePanel()
        panel = p
        let bg = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: size.height))
        bg.material = .hudWindow
        bg.state = .active
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 10
        bg.layer?.masksToBounds = true
        // 최대 폭을 넘는 글은 가운데를 줄인다(스택이 글 폭만큼 늘어나 오른쪽이 잘리지 않게)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stack.translatesAutoresizingMaskIntoConstraints = true
        stack.frame = bg.bounds
        bg.addSubview(stack)
        // 크기부터 정한다: contentView를 먼저 넣으면 bg가 창 크기(처음엔 0×0)로 줄어 알림이 안 보인다
        p.setContentSize(bg.frame.size)
        p.contentView = bg

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let v = screen?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: (v.midX - width / 2).rounded(), y: (v.minY + v.height * 0.18).rounded()))
        }
        p.alphaValue = 1
        p.orderFrontRegardless()

        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self, weak p] in
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; p?.animator().alphaValue = 0 }, completionHandler: {
                if self?.generation == mine { p?.orderOut(nil) }
            })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.duration(text), execute: work)
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        return p
    }
}
