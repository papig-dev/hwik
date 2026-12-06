import AppKit

/// 결과 목록. 키보드 포커스는 항상 검색창에 두고, 이 표는 선택 표시와 마우스만 받는다.
/// 선택은 은은한 회색(글자색 그대로), 오른쪽에는 종류(앱·명령·파일…), ⌘를 누르고 있으면 ⌘1…⌘9.
final class ResultsView: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    static let rowHeight: CGFloat = 48
    static let emphasisHeight: CGFloat = 68
    static let maxVisibleRows = 8

    private let table = ResultsTable()
    private(set) var results: [SearchResult] = []
    var onActivate: ((Int) -> Void)?
    var onSelectionChange: (() -> Void)?
    /// ⌘를 누르고 있는 동안 종류 대신 ⌘N
    var showsCommandNumbers = false { didSet { if oldValue != showsCommandNumbers { refreshHints() } } }
    /// 종류 글자를 보일지(한 종류만 나오는 스니펫 모드 등에서는 끈다)
    var showsKinds = true

    var selectedIndex: Int { table.selectedRow }
    /// "모두 보기"를 한 번 눌러 펼친 직후의 두 번째 클릭(습관적 더블클릭)이 펼쳐진 줄을 실행하지 않게
    private var ignoreDoubleClickUntil: TimeInterval = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
        automaticallyAdjustsContentInsets = false
        contentInsets = NSEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)

        let col = NSTableColumn(identifier: .init("main"))
        table.addTableColumn(col)
        table.headerView = nil
        table.backgroundColor = .clear
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.style = .plain
        table.selectionHighlightStyle = .regular
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        table.action = #selector(clicked)
        documentView = table
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ results: [SearchResult]) {
        self.results = results
        table.reloadData()
        if !results.isEmpty { select(0) }
    }

    func select(_ row: Int) {
        guard !results.isEmpty else { return }
        let r = max(0, min(results.count - 1, row))
        table.selectRowIndexes([r], byExtendingSelection: false)
        table.scrollRowToVisible(r)
        refreshHints()
    }

    /// 위/아래. wraps면 끝에서 반대쪽으로 넘어간다(긴 목록에선 끄는 게 낫다: 맨 위에서 ↑로 170번째로 가면 어색함).
    func move(_ delta: Int, wraps: Bool = true) {
        guard !results.isEmpty else { return }
        var r = table.selectedRow + delta
        if wraps {
            if r < 0 { r = results.count - 1 } else if r >= results.count { r = 0 }
        }
        select(r)
    }

    var preferredHeight: CGFloat {
        guard !results.isEmpty else { return 0 }
        // 제안이 최대(8개)일 때 그 아래 "모두 보기" 줄까지는 보이게 한 줄 더
        let extra = results.count == Self.maxVisibleRows + 1 && results.last?.action == .showAll ? 1 : 0
        let rows = results.prefix(Self.maxVisibleRows + extra)
        return rows.reduce(0) { $0 + height(of: $1) + table.intercellSpacing.height } + 8
    }

    private func height(of r: SearchResult) -> CGFloat { r.emphasis ? Self.emphasisHeight : Self.rowHeight }

    // MARK: 표

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { height(of: results[row]) }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ResultRowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = (tableView.makeView(withIdentifier: ResultCell.id, owner: nil) as? ResultCell) ?? ResultCell()
        let r = results[row]
        cell.configure(title: r.title, subtitle: r.subtitle, emphasis: r.emphasis)
        // 경로는 가운데를, 글(스니펫·클립 등)은 끝을 자른다
        switch r.action {
        case .openFile, .openApp, .openWith, .moveTo: cell.subtitle.lineBreakMode = .byTruncatingMiddle
        default: cell.subtitle.lineBreakMode = .byTruncatingTail
        }
        cell.icon.image = icon(for: r.icon)
        cell.hint.stringValue = hint(row)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        refreshHints()
        onSelectionChange?()
    }

    /// 오른쪽 글자: ⌘를 누르고 있으면 ⌘N, 아니면 종류
    private func hint(_ row: Int) -> String {
        if showsCommandNumbers { return row < 9 ? "⌘\(row + 1)" : "" }
        return showsKinds ? Self.kind(of: results[row].action) : ""
    }

    static func kind(of action: SearchResult.Action) -> String {
        switch action {
        case .openApp: return L("kind.app")
        case .copy: return L("kind.calc")
        case .command(.window): return L("kind.window")
        case .command(.script), .runScript: return L("kind.script")
        case .snippet: return L("kind.snippet")
        case .command: return L("kind.command")
        case .openFile(let u):
            // 심볼릭 링크 폴더(/tmp 등)는 가리키는 곳으로 판단(fileExists는 링크를 따라간다;
            // resourceValues(.isDirectoryKey)는 링크 자체를 봐서 "파일"이 나왔다)
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir) && isDir.boolValue ? L("kind.folder") : L("kind.file")
        case .openWith: return L("kind.app")
        case .moveTo: return L("kind.folder")
        case .openURL: return L("kind.settings")
        case .showAll: return "↓"
        case .clip, .file, .scriptItem: return ""
        }
    }

    private func refreshHints() {
        let visible = table.rows(in: table.visibleRect)
        guard visible.length > 0 else { return }
        for row in visible.location..<(visible.location + visible.length) where row < results.count {
            (table.view(atColumn: 0, row: row, makeIfNecessary: false) as? ResultCell)?.hint.stringValue = hint(row)
        }
    }

    private func icon(for icon: SearchResult.Icon) -> NSImage? {
        switch icon {
        case .file(let path):
            return IconCache.shared.icon(forFile: path)
        case .image(let path):
            return IconCache.shared.thumbnail(forImage: path) ?? IconCache.shared.tile("photo", .graphite)
        case .symbol(let name):
            let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)
            return img?.withSymbolConfiguration(.init(pointSize: 20, weight: .regular))
        case .tile(let symbol, let color):
            return IconCache.shared.tile(symbol, color)
        }
    }

    @objc private func clicked() {
        let row = table.clickedRow
        guard row >= 0 else { return }
        select(row)
        // "모두 보기"는 버튼처럼 한 번 눌러 펼친다(다른 줄은 두 번 눌러 실행)
        if results.indices.contains(row), results[row].action == .showAll {
            ignoreDoubleClickUntil = ProcessInfo.processInfo.systemUptime + NSEvent.doubleClickInterval
            onActivate?(row)
        }
    }

    @objc private func doubleClicked() {
        guard ProcessInfo.processInfo.systemUptime > ignoreDoubleClickUntil else { return }
        if table.clickedRow >= 0 { onActivate?(table.clickedRow) }
    }
}

/// 첫 응답자가 되지 않는 표(포커스는 검색창에 남는다).
private final class ResultsTable: NSTableView {
    override var acceptsFirstResponder: Bool { false }
}

/// 선택: 은은한 둥근 회색. 글자색은 바꾸지 않는다(파란 바탕 + 흰 글자는 너무 튀었다).
private final class ResultRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 8, dy: 0)
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        NSColor.labelColor.withAlphaComponent(dark ? 0.12 : 0.08).setFill()
        NSBezierPath(roundedRect: r, xRadius: 9, yRadius: 9).fill()
    }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override var isEmphasized: Bool { get { false } set {} }
}

private final class ResultCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("ResultCell")
    let icon = NSImageView()
    let title = NSTextField(labelWithString: "")
    let subtitle = NSTextField(labelWithString: "")
    let hint = NSTextField(labelWithString: "")
    private var twoLine: [NSLayoutConstraint] = []
    private var oneLine: [NSLayoutConstraint] = []
    private var iconSize: NSLayoutConstraint!

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        title.lineBreakMode = .byTruncatingTail
        subtitle.font = .systemFont(ofSize: 11.5)
        subtitle.textColor = .secondaryLabelColor
        subtitle.lineBreakMode = .byTruncatingMiddle
        hint.font = .systemFont(ofSize: 11.5, weight: .regular)
        hint.textColor = .tertiaryLabelColor
        hint.alignment = .right
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.contentTintColor = .secondaryLabelColor

        for v in [icon, title, subtitle, hint] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        hint.setContentHuggingPriority(.required, for: .horizontal)
        iconSize = icon.widthAnchor.constraint(equalToConstant: 30)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconSize,
            icon.heightAnchor.constraint(equalTo: icon.widthAnchor),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
            title.trailingAnchor.constraint(lessThanOrEqualTo: hint.leadingAnchor, constant: -12),
            subtitle.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            subtitle.trailingAnchor.constraint(lessThanOrEqualTo: hint.leadingAnchor, constant: -12),
            hint.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -22),
            hint.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        twoLine = [
            title.bottomAnchor.constraint(equalTo: centerYAnchor, constant: 1),
            subtitle.topAnchor.constraint(equalTo: centerYAnchor, constant: 2),
        ]
        oneLine = [title.centerYAnchor.constraint(equalTo: centerYAnchor)]
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 부제가 없으면 제목을 가운데로. 강조 줄(계산 결과)은 크게.
    func configure(title t: String, subtitle s: String, emphasis: Bool) {
        title.stringValue = t
        subtitle.stringValue = s
        subtitle.isHidden = s.isEmpty
        title.font = emphasis ? .systemFont(ofSize: 24, weight: .semibold) : .systemFont(ofSize: 14, weight: .medium)
        title.textColor = .labelColor
        iconSize.constant = emphasis ? 36 : 30
        NSLayoutConstraint.deactivate(twoLine + oneLine)
        NSLayoutConstraint.activate(s.isEmpty ? oneLine : twoLine)
    }
}
