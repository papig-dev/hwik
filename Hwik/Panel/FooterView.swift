import AppKit

/// 패널 하단 띠(Raycast처럼). 왼쪽: 휙 아이콘·모드 이름·바로가기(클립보드, 설정), 오른쪽: 선택한 항목에 맞는 키 안내.
/// 안내는 눌러도 동작한다.
final class FooterView: NSView {
    static let height: CGFloat = 34

    struct Hint {
        let label: String
        let key: String
        let action: (() -> Void)?
        /// 앞에 초록 점(켜짐 표시)
        var indicator = false
    }

    private let icon = NSImageView()
    private let modeLabel = NSTextField(labelWithString: "")
    private let leftStack = NSStackView()
    private let rightStack = NSStackView()
    private let line = NSBox()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        line.boxType = .separator
        icon.image = NSApp.applicationIconImage
        icon.imageScaling = .scaleProportionallyUpOrDown
        modeLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        modeLabel.textColor = .secondaryLabelColor
        for s in [leftStack, rightStack] {
            s.orientation = .horizontal
            s.spacing = 14
            s.alignment = .centerY
        }
        for v in [line, icon, modeLabel, leftStack, rightStack] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        rightStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        leftStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            line.topAnchor.constraint(equalTo: topAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 0.5),
            icon.widthAnchor.constraint(equalToConstant: 18),
            icon.heightAnchor.constraint(equalToConstant: 18),
            modeLabel.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 7),
            modeLabel.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            leftStack.leadingAnchor.constraint(equalTo: modeLabel.trailingAnchor, constant: 18),
            leftStack.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            rightStack.leadingAnchor.constraint(greaterThanOrEqualTo: leftStack.trailingAnchor, constant: 12),
            rightStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            rightStack.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(mode: String, shortcuts: [Hint], hints: [Hint]) {
        modeLabel.stringValue = mode
        Self.fill(leftStack, shortcuts, dim: true)
        Self.fill(rightStack, hints, dim: false)
        // 점의 뜻(켜짐 · 끝나는 시각)은 매번 새로 — 같은 모양이면 다시 만들지 않으므로
        for case let v as HintView in leftStack.arrangedSubviews where v.hasIndicator {
            v.setAccessibilityValue(KeepAwake.shared.statusText)
        }
        fitLeft()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fitLeft()
    }

    /// 왼쪽 바로가기가 오른쪽 안내와 겹치면 뒤에서부터 하나씩 글자를 접고 키만 보인다(글자는 툴팁으로).
    /// 켜짐 점이 붙은 항목(잠자기 방지)은 무엇의 상태인지 알 수 있게 마지막까지 글자를 남긴다.
    private func fitLeft() {
        let items = leftStack.arrangedSubviews.compactMap { $0 as? HintView }
        guard !items.isEmpty else { return }
        let width = bounds.width > 0 ? bounds.width : LauncherPanel.width
        let fixed = 14 + 18 + 7 + modeLabel.fittingSize.width + 18 + 12 + rightStack.fittingSize.width + 14
        let available = width - fixed - leftStack.spacing * CGFloat(items.count - 1)
        var total = items.map(\.fullWidth).reduce(0, +)
        var fold = Set<Int>()
        let order = items.indices.reversed().filter { !items[$0].hasIndicator } + items.indices.reversed().filter { items[$0].hasIndicator }
        for i in order where total > available {
            fold.insert(i)
            total -= items[i].fullWidth - items[i].compactWidth
        }
        for (i, v) in items.enumerated() where v.compact != fold.contains(i) { v.compact = fold.contains(i) }
    }

    /// 지금 보이는 안내(테스트·로그용)
    var rightHintTexts: [String] {
        rightStack.arrangedSubviews.compactMap { ($0 as? HintView)?.text }
    }

    private static func fill(_ stack: NSStackView, _ hints: [Hint], dim: Bool) {
        // 같은 내용이면 다시 만들지 않는다(선택이 바뀔 때마다 불림)
        let texts = hints.map { ($0.indicator ? "● " : "") + "\($0.label) \($0.key)" }
        if stack.arrangedSubviews.compactMap({ ($0 as? HintView)?.text }) == texts { return }
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for h in hints { stack.addArrangedSubview(HintView(h, dim: dim)) }
    }
}

/// "열기 ↩" 한 묶음: 글자 + 키 모양 상자. 누르면 동작.
private final class HintView: NSView {
    let text: String
    private let action: (() -> Void)?
    private var label: NSTextField!
    /// 글자를 숨기고 키만
    var compact = false { didSet { label.isHidden = compact } }
    /// 글자까지 다 보일 때 / 키(와 점)만 보일 때의 너비
    private(set) var fullWidth: CGFloat = 0
    private(set) var compactWidth: CGFloat = 0
    let hasIndicator: Bool

    init(_ hint: FooterView.Hint, dim: Bool) {
        text = (hint.indicator ? "● " : "") + "\(hint.label) \(hint.key)"
        hasIndicator = hint.indicator
        action = hint.action
        super.init(frame: .zero)
        let label = NSTextField(labelWithString: hint.label)
        self.label = label
        // 켜짐 표시가 붙은 항목은 흐리게 두지 않는다(점 색만으로 알리지 않게)
        let strong = !dim || hint.indicator
        label.font = .systemFont(ofSize: 12, weight: strong ? .medium : .regular)
        label.textColor = hint.indicator ? .labelColor : (dim ? .tertiaryLabelColor : .secondaryLabelColor)
        let key = KeyCap(hint.key)
        var views: [NSView] = [label, key]
        if hint.indicator { views.insert(OnDot(), at: 0) }
        let stack = NSStackView(views: views)
        stack.spacing = 5
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        fullWidth = stack.fittingSize.width
        compactWidth = fullWidth - label.fittingSize.width - stack.spacing
        if action != nil { addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(clicked))) }
        toolTip = hint.action != nil ? "\(hint.label) (\(hint.key))" : nil
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func clicked() { action?() }

    override func resetCursorRects() {
        if action != nil { addCursorRect(bounds, cursor: .pointingHand) }
    }
}

/// 검색 화면 아래 띠 왼쪽에 보일 바로가기. 설정에서 고른다(숨겨도 단축키는 그대로 동작).
/// 기본은 클립보드·잠자기 방지·설정만 보임.
enum FooterItem: String, CaseIterable {
    case clipboard, snippets, files, keepAwake, settings

    var defaultsKey: String { "footerShows.\(rawValue)" }
    var shownByDefault: Bool { self != .snippets && self != .files }
    var isShown: Bool {
        let d = UserDefaults.standard
        return d.object(forKey: defaultsKey) == nil ? shownByDefault : d.bool(forKey: defaultsKey)
    }

    var title: String {
        switch self {
        case .clipboard: L("footer.clipboard")
        case .snippets: L("command.snippets")
        case .files: L("command.files")
        case .keepAwake: L("command.keepawake")
        case .settings: L("footer.settings")
        }
    }

    /// 휙 창 안에서 쓰는 단축키(클립보드는 설정한 전역 단축키라 따로)
    var fixedKey: String? {
        switch self {
        case .clipboard: nil
        case .snippets: "⇧⌘S"
        case .files: "⇧⌘F"
        case .keepAwake: "⇧⌘A"
        case .settings: "⌘,"
        }
    }
}

/// 켜짐 점. 밝은 바탕에서는 시스템 초록이 흐려서 진한 초록을 쓴다.
private final class OnDot: NSView {
    static let size: CGFloat = 8
    private static let color = NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? .systemGreen
            : NSColor(srgbRed: 0.10, green: 0.56, blue: 0.22, alpha: 1)
    }

    override var intrinsicContentSize: NSSize { NSSize(width: Self.size, height: Self.size) }

    // draw()에서 칠하면 동적 색이 그때의 모양(밝음/어두움)으로 풀린다
    override func draw(_ dirtyRect: NSRect) {
        Self.color.setFill()
        NSBezierPath(ovalIn: bounds).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// 키 모양 작은 상자
private final class KeyCap: NSTextField {
    init(_ key: String) {
        super.init(frame: .zero)
        attributedStringValue = Self.render(key)
        isEditable = false
        isBordered = false
        drawsBackground = false
        font = .systemFont(ofSize: 11, weight: .medium)
        textColor = .secondaryLabelColor
        alignment = .center
        wantsLayer = true
        layer?.cornerRadius = 4
        updateColors()
    }

    /// cgColor는 그 순간의 모양(밝음/어두움)으로 굳어서, 모양이 바뀔 때마다 다시 정해야 한다
    /// (예전: 어두운 모드에서 상자 바탕이 사라짐)
    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = self.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            self.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(dark ? 0.14 : 0.08).cgColor
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// ↩ 글자는 글꼴에서 너무 가늘어 안 보여서 SF Symbol(return)로 바꿔 넣는다
    static func render(_ key: String) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: 11, weight: .medium)
        let out = NSMutableAttributedString()
        for ch in key {
            if ch == "↩", let img = NSImage(systemSymbolName: "return", accessibilityDescription: "return")?
                .withSymbolConfiguration(.init(pointSize: 10, weight: .bold)) {
                let att = NSTextAttachment()
                att.image = img
                att.bounds = NSRect(x: 0, y: -1, width: img.size.width, height: img.size.height)
                out.append(NSAttributedString(attachment: att))
            } else {
                out.append(NSAttributedString(string: String(ch), attributes: [.font: font]))
            }
        }
        out.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: NSRange(location: 0, length: out.length))
        let p = NSMutableParagraphStyle()
        p.alignment = .center
        out.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: out.length))
        return out
    }

    override var intrinsicContentSize: NSSize {
        let s = super.intrinsicContentSize
        return NSSize(width: max(s.width + 10, 20), height: s.height + 2)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }
}
