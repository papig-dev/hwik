import AppKit

/// 패널 하단 띠(Raycast처럼). 왼쪽: 휙 아이콘·모드 이름·바로가기(클립보드, 설정), 오른쪽: 선택한 항목에 맞는 키 안내.
/// 안내는 눌러도 동작한다.
final class FooterView: NSView {
    static let height: CGFloat = 34

    struct Hint {
        let label: String
        let key: String
        let action: (() -> Void)?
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
    }

    /// 지금 보이는 안내(테스트·로그용)
    var rightHintTexts: [String] {
        rightStack.arrangedSubviews.compactMap { ($0 as? HintView)?.text }
    }

    private static func fill(_ stack: NSStackView, _ hints: [Hint], dim: Bool) {
        // 같은 내용이면 다시 만들지 않는다(선택이 바뀔 때마다 불림)
        let texts = hints.map { "\($0.label) \($0.key)" }
        if stack.arrangedSubviews.compactMap({ ($0 as? HintView)?.text }) == texts { return }
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for h in hints { stack.addArrangedSubview(HintView(h, dim: dim)) }
    }
}

/// "열기 ↩" 한 묶음: 글자 + 키 모양 상자. 누르면 동작.
private final class HintView: NSView {
    let text: String
    private let action: (() -> Void)?

    init(_ hint: FooterView.Hint, dim: Bool) {
        text = "\(hint.label) \(hint.key)"
        action = hint.action
        super.init(frame: .zero)
        let label = NSTextField(labelWithString: hint.label)
        label.font = .systemFont(ofSize: 12, weight: dim ? .regular : .medium)
        label.textColor = dim ? .tertiaryLabelColor : .secondaryLabelColor
        let key = KeyCap(hint.key)
        let stack = NSStackView(views: [label, key])
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        if action != nil { addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(clicked))) }
        toolTip = hint.action != nil ? "\(hint.label) (\(hint.key))" : nil
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func clicked() { action?() }

    override func resetCursorRects() {
        if action != nil { addCursorRect(bounds, cursor: .pointingHand) }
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
