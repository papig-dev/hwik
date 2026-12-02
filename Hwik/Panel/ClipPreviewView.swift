import AppKit
import ImageIO
import os

/// 클립보드 모드 오른쪽 미리보기: 전체 글(또는 이미지·파일 목록) + 아래에 출처·시각·크기.
/// 키보드 포커스를 뺏지 않도록 글은 선택할 수 없게 둔다(검색창이 늘 입력을 받는다).
final class ClipPreviewView: NSView {
    private let line = Divider()
    private let textScroll = NSScrollView()
    private let textView = NSTextView()
    private let imageView = NSImageView()
    private let meta = NSStackView()
    private let metaLine = NSBox()
    private let empty = NSTextField(labelWithString: "")
    /// 정보 칸 높이는 내용에 맞춰 직접 고정(스택의 hugging만으로는 남는 높이를 다 차지해 글 칸이 28pt로 눌렸다)
    private var metaHeight: NSLayoutConstraint!

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        metaLine.boxType = .separator

        textView.isEditable = false
        textView.isSelectable = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 14, height: 12)
        // 스크롤 뷰 안 글 상자: 폭은 스크롤 칸에 맞추고 세로로만 늘어나게(안 하면 폭이 0이라 첫 줄만 보였다)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude)
        textScroll.documentView = textView
        textScroll.drawsBackground = false
        textScroll.hasVerticalScroller = true
        textScroll.autohidesScrollers = true
        textScroll.scrollerStyle = .overlay

        imageView.imageScaling = .scaleProportionallyDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 6
        imageView.layer?.masksToBounds = true

        meta.orientation = .vertical
        meta.alignment = .leading
        meta.spacing = 5
        meta.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 12, right: 16)

        empty.textColor = .tertiaryLabelColor
        empty.font = .systemFont(ofSize: 13)
        empty.alignment = .center

        for v in [line, textScroll, imageView, metaLine, meta, empty] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        // 이 칸은 늘 같은 폭이다(클립보드 모드가 아니면 패널 바깥으로 밀어 둔다). 폭이 0이 되면 안쪽 여백 제약과
        // 충돌해 AppKit이 엉뚱한 제약을 버리고 칸이 틀어졌다.
        func soft(_ c: NSLayoutConstraint) -> NSLayoutConstraint { c }
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.topAnchor.constraint(equalTo: topAnchor),
            line.bottomAnchor.constraint(equalTo: bottomAnchor),
            soft(line.widthAnchor.constraint(equalToConstant: 1)),

            meta.leadingAnchor.constraint(equalTo: line.trailingAnchor),
            soft(meta.trailingAnchor.constraint(equalTo: trailingAnchor)),
            meta.bottomAnchor.constraint(equalTo: bottomAnchor),
            metaLine.leadingAnchor.constraint(equalTo: line.trailingAnchor),
            soft(metaLine.trailingAnchor.constraint(equalTo: trailingAnchor)),
            metaLine.bottomAnchor.constraint(equalTo: meta.topAnchor),

            textScroll.leadingAnchor.constraint(equalTo: line.trailingAnchor),
            soft(textScroll.trailingAnchor.constraint(equalTo: trailingAnchor)),
            textScroll.topAnchor.constraint(equalTo: topAnchor),
            textScroll.bottomAnchor.constraint(equalTo: metaLine.topAnchor),

            soft(imageView.leadingAnchor.constraint(equalTo: line.trailingAnchor, constant: 16)),
            soft(imageView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16)),
            imageView.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            imageView.bottomAnchor.constraint(equalTo: metaLine.topAnchor, constant: -14),

            empty.centerXAnchor.constraint(equalTo: centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        metaHeight = meta.heightAnchor.constraint(equalToConstant: 0)
        metaHeight.isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let w = textScroll.contentSize.width
        if w > 0, abs(textView.frame.width - w) > 0.5 {
            textView.frame = NSRect(x: 0, y: 0, width: w, height: max(textView.frame.height, textScroll.contentSize.height))
            textView.textContainer?.containerSize = NSSize(width: w, height: CGFloat.greatestFiniteMagnitude)
            textView.layoutManager?.ensureLayout(for: textView.textContainer!)
            textView.sizeToFit()
        }
    }

    func show(_ clip: ClipStore.Clip?, store: ClipStore?) {
        guard let clip else {
            textScroll.isHidden = true
            imageView.isHidden = true
            meta.isHidden = true
            metaLine.isHidden = true
            empty.isHidden = false
            empty.stringValue = L("preview.empty")
            return
        }
        empty.isHidden = true
        meta.isHidden = false
        metaLine.isHidden = false
        var rows: [(String, String)] = []
        if let src = clip.sourceName { rows.append((L("preview.source"), src)) }
        rows.append((L("preview.copied"), Self.when(clip.lastUsed)))
        if clip.isPinned { rows.append((L("preview.pinned"), "📌")) }

        switch clip.kind {
        case .text:
            imageView.isHidden = true
            textScroll.isHidden = false
            // 보여 줄 앞부분만 검사한다(큰 글 전체에 정규식을 돌리면 선택할 때마다 멈춤)
            let head = clip.text.prefix(20_000)
            let looksLikeCode = head.contains("\n") && head.range(of: #"[{};=<>$]|^\s{2,}"#, options: .regularExpression) != nil
            let font: NSFont = looksLikeCode ? .monospacedSystemFont(ofSize: 12, weight: .regular) : .systemFont(ofSize: 13)
            let shown = head.endIndex < clip.text.endIndex ? String(head) + "\n…" : clip.text
            textView.textStorage?.setAttributedString(NSAttributedString(string: shown, attributes: [
                .font: font, .foregroundColor: NSColor.labelColor,
            ]))
            refitText()
            let lines = ClipResults.lineCount(clip.text)
            rows.append((L("preview.content"), Self.charsAndLines(clip.text.count, max(lines, 1))))
        case .image:
            textScroll.isHidden = true
            imageView.isHidden = false
            imageView.image = store?.imageURL(clip).flatMap(Self.previewImage)
            rows.append((L("preview.size"), ClipResults.imageSize(clip) ?? clip.text))
        case .files:
            imageView.isHidden = true
            textScroll.isHidden = false
            let paths = clip.filePaths
            let body = NSMutableAttributedString()
            for p in paths {
                body.append(NSAttributedString(string: (p as NSString).lastPathComponent + "\n", attributes: [
                    .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor,
                ]))
                body.append(NSAttributedString(string: (p as NSString).deletingLastPathComponent
                    .replacingOccurrences(of: NSHomeDirectory(), with: "~") + "\n\n", attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: NSColor.secondaryLabelColor,
                ]))
            }
            textView.textStorage?.setAttributedString(body)
            refitText()
            rows.append((L("preview.files"), L("preview.file_count", ["n": paths.count])))
        }
        fillMeta(rows)
    }

    /// 스니펫 미리보기: 채운 글 + 정보(키워드·자리표시). 커서 자리는 옅은 막대로 표시.
    func show(snippetText text: String, cursorBack: Int?, rows: [(String, String)]) {
        empty.isHidden = true
        meta.isHidden = false
        metaLine.isHidden = false
        imageView.isHidden = true
        textScroll.isHidden = false
        let looksLikeCode = text.contains("\n") && text.range(of: #"[{};=<>$]|^\s{2,}"#, options: .regularExpression) != nil
        let font: NSFont = looksLikeCode ? .monospacedSystemFont(ofSize: 12, weight: .regular) : .systemFont(ofSize: 13)
        let body = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        if let back = cursorBack {
            let at = text.index(text.endIndex, offsetBy: -min(back, text.count))
            let loc = NSRange(at..<at, in: text).location
            body.insert(NSAttributedString(string: "▏", attributes: [.font: font, .foregroundColor: NSColor.controlAccentColor]), at: loc)
        }
        textView.textStorage?.setAttributedString(body)
        refitText()
        fillMeta(rows)
    }

    /// 내용이 바뀌면 높이를 다시 맞추고 맨 위로
    private func refitText() {
        needsLayout = true
        layoutSubtreeIfNeeded()
        let w = max(textScroll.contentSize.width, 100)
        textView.frame.size.width = w
        textView.textContainer?.containerSize = NSSize(width: w, height: CGFloat.greatestFiniteMagnitude)
        textView.sizeToFit()
        textView.scroll(.zero)
    }

    private func fillMeta(_ rows: [(String, String)]) {
        meta.arrangedSubviews.forEach { $0.removeFromSuperview() }
        // 이름 칸 너비 = 가장 긴 이름(언어마다 다르다), 최소 42
        let keyFont = NSFont.systemFont(ofSize: 11.5)
        let keyWidth = max(42, rows.map { ceil(($0.0 as NSString).size(withAttributes: [.font: keyFont]).width) + 2 }.max() ?? 0)
        for (k, v) in rows {
            let key = NSTextField(labelWithString: k)
            key.font = keyFont
            key.textColor = .tertiaryLabelColor
            key.widthAnchor.constraint(equalToConstant: keyWidth).isActive = true
            let value = NSTextField(labelWithString: v)
            value.font = .systemFont(ofSize: 11.5, weight: .medium)
            value.textColor = .secondaryLabelColor
            value.lineBreakMode = .byTruncatingTail
            let row = NSStackView(views: [key, value])
            row.spacing = 8
            meta.addArrangedSubview(row)
        }
        // 높이 제약을 건 채로 재면 0이 나온다 → 잠시 풀고 잰다
        metaHeight.isActive = false
        let h = meta.fittingSize.height
        metaHeight.constant = h
        metaHeight.isActive = true
    }

    static func when(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = L10n.shared.locale
        if Calendar.current.isDateInToday(d) {
            f.setLocalizedDateFormatFromTemplate("jmm")
            return L("preview.today_at", ["time": f.string(from: d)])
        }
        f.setLocalizedDateFormatFromTemplate("MMMdjmm")
        return f.string(from: d)
    }

    /// "1,234자 · 3줄" / "1,234 chars · 3 lines"
    /// 미리보기 칸에 맞게 줄여 읽기(원본 전체를 풀지 않게). 긴 변 2048px.
    static func previewImage(_ url: URL) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 2048]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    static func charsAndLines(_ chars: Int, _ lines: Int) -> String {
        L("preview.chars", ["n": chars.formatted(.number.locale(L10n.shared.locale))])
            + " · " + L("preview.lines", ["n": lines])
    }
}

/// 세로 구분선(NSBox 구분선은 처음 크기가 0이면 가로로 그려져 엉뚱한 선이 생겼다)
private final class Divider: NSView {
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.backgroundColor = (dark ? NSColor.white.withAlphaComponent(0.10) : NSColor.black.withAlphaComponent(0.10)).cgColor
    }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
}
