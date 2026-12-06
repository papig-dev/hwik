import AppKit
import os
import Quartz

/// 패널 표시·숨김, 검색창, 결과 목록. 모드는 스택으로 쌓아 Esc로 한 단계씩 돌아간다
/// (예: 런처 → 파일 검색 → ⌘K 동작 목록 → 다른 앱으로 열기).
final class LauncherController: NSObject, NSWindowDelegate, NSTextFieldDelegate, QLPreviewPanelDataSource {
    private let panel = LauncherPanel()
    private let field = NSTextField()
    private let separator = NSBox()
    private let header = NSTextField(labelWithString: L("launcher.suggestions"))
    private var headerHeight: NSLayoutConstraint!
    static let headerSize: CGFloat = 24
    var onShow: (() -> Void)?
    /// 붙여넣기를 하려는데 손쉬운 사용 권한이 없을 때
    var onPasteDenied: (() -> Void)?
    var clipStore: ClipStore?
    var scriptStore: ScriptStore?
    var snippetStore: SnippetStore?
    /// 설정 창의 스니펫 탭 열기: (고칠 스니펫, 새로 만들 때 채울 글). 둘 다 nil이면 새 스니펫.
    var onEditSnippet: ((UUID?, String?) -> Void)?
    /// 창 명령 실행(패널을 내린 뒤 앞 앱 창에)
    var onWindowAction: ((WindowAction) -> Void)?
    /// 시스템 명령(확인창·실행·알림은 AppDelegate)
    var onSystemCommand: ((SystemCommand) -> Void)?
    /// 하단 띠의 "설정"·⌘,
    var onOpenSettings: (() -> Void)?
    /// 하단 띠에 보여 줄 클립보드 단축키(끄면 nil)
    var clipboardHotKeyDisplay: String? { didSet { updateFooter() } }
    private let footer = FooterView()
    private let preview = ClipPreviewView()
    /// 클립보드 모드: 목록을 왼쪽으로 좁히고 오른쪽에 미리보기
    private var fullWidth: [NSLayoutConstraint] = []
    private var splitWidth: [NSLayoutConstraint] = []
    static let splitListFraction: CGFloat = 0.42

    enum Mode: Equatable {
        case search
        case clipboard
        case snippets
        case files
        case fileActions(URL)
        case openWith(URL)
        case moveTo(URL)
        case scriptArgument(URL)     // 인자가 필요한 스크립트: 입력 = 인자
        case scriptList(URL)         // 목록(Alfred Script Filter) 스크립트: 입력마다 다시 실행
    }
    private(set) var mode: Mode = .search
    /// 이전 모드와 그때의 입력. Esc(입력이 빈 상태)로 하나씩 꺼낸다. 단축키로 바로 연 모드는 비어 있어 닫힌다.
    private var modeStack: [(Mode, String)] = []

    private let resultsView = ResultsView()
    private let engine: SearchEngine
    private let fileSearch = FileSearch()
    /// 지금 화면이 기다리는 파일 검색 요청(늦게 온 결과는 버린다)
    private var awaitingFiles: FileSearch.Request?
    /// 권한이 없는 보호 폴더(nil = 아직 확인 전). 앱 실행 중 처음 파일 검색할 때 한 번 확인한다.
    private var foldersWithoutAccess: [URL]?
    private var probingAccess = false
    private var accessCheckedThisShow = false
    private let log = Logger(subsystem: "dev.papig.hwik", category: "panel")
    private var showStartedAt: CFTimeInterval = 0
    private var lastQuery = ""
    /// 빈 입력에서 "모두 보기"로 전체 목록을 펼쳤는지. 글자를 치거나 모드가 바뀌거나 다시 열면 접힌다.
    private var browsingAll = false

    var isVisible: Bool { panel.isVisible }

    init(engine: SearchEngine) {
        self.engine = engine
        super.init()
        panel.delegate = self
        panel.onCommandDigit = { [weak self] n in self?.activate(row: n - 1) }
        panel.onCommandReturn = { [weak self] in self?.activateSecondary() }
        panel.onCommandDelete = { [weak self] in self?.deleteSelected() ?? false }
        panel.onShiftCommandP = { [weak self] in self?.togglePinSelectedClip() ?? false }
        panel.onCommandK = { [weak self] in self?.showActionsForSelection() ?? false }
        panel.onCommandY = { [weak self] in self?.toggleQuickLook() ?? false }
        panel.onShiftCommandC = { [weak self] in self?.copySelectedPath() ?? false }
        panel.onShiftCommandA = { [weak self] in self?.runFooterItem(.keepAwake, source: .shortcut) ?? false }
        panel.onShiftCommandS = { [weak self] in self?.runFooterItem(.snippets) ?? false }
        panel.onShiftCommandF = { [weak self] in self?.runFooterItem(.files) ?? false }
        panel.onCommandN = { [weak self] in self?.newSnippet() ?? false }
        panel.onCommandE = { [weak self] in self?.editSelectedSnippet() ?? false }
        panel.onCommandS = { [weak self] in self?.saveSelectedClipAsSnippet() ?? false }
        panel.previewController = self
        resultsView.onActivate = { [weak self] row in self?.activate(row: row) }
        resultsView.onSelectionChange = { [weak self] in
            self?.reloadQuickLookIfVisible()
            self?.updateFooter()
            self?.updatePreview()
        }
        panel.onCommandComma = { [weak self] in self?.openSettings() }
        fileSearch.onResults = { [weak self] req, hits in self?.fileResultsArrived(req, hits) }
        // ⌘를 누르고 있는 동안 오른쪽 종류 글자 대신 ⌘1…⌘9
        NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] e in
            let onlyCommand = e.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
            self?.resultsView.showsCommandNumbers = onlyCommand
            return e
        }
        buildContent()
        // 한글 조합 중(밑줄 글자)에도 검색하도록 필드 편집기의 변경·선택 변경을 모두 듣는다.
        NotificationCenter.default.addObserver(self, selector: #selector(editorChanged(_:)),
                                               name: NSText.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(editorChanged(_:)),
                                               name: NSTextView.didChangeSelectionNotification, object: nil)
    }

    private func buildContent() {
        let bg = PanelBackground()

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 17, weight: .medium)
        icon.contentTintColor = .tertiaryLabelColor

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 21, weight: .regular)
        field.placeholderString = L("launcher.placeholder.search")
        field.cell?.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = self

        separator.boxType = .separator
        separator.isHidden = true
        header.font = .systemFont(ofSize: 11, weight: .semibold)
        header.textColor = .tertiaryLabelColor
        header.lineBreakMode = .byTruncatingTail
        header.isHidden = true

        preview.isHidden = true
        for v in [icon, field, separator, header, resultsView, footer, preview] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            bg.addSubview(v)
        }
        headerHeight = resultsView.topAnchor.constraint(equalTo: separator.bottomAnchor)   // 머리글 자리(0 또는 30)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 22),
            icon.centerYAnchor.constraint(equalTo: bg.topAnchor, constant: LauncherPanel.barHeight / 2),
            icon.widthAnchor.constraint(equalToConstant: 22),
            field.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -22),
            field.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            separator.topAnchor.constraint(equalTo: bg.topAnchor, constant: LauncherPanel.barHeight),
            separator.leadingAnchor.constraint(equalTo: bg.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: bg.trailingAnchor),
            header.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 22),
            header.trailingAnchor.constraint(lessThanOrEqualTo: bg.trailingAnchor, constant: -20),
            header.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 8),
            headerHeight,
            resultsView.leadingAnchor.constraint(equalTo: bg.leadingAnchor),
            resultsView.bottomAnchor.constraint(equalTo: footer.topAnchor),
            preview.topAnchor.constraint(equalTo: separator.bottomAnchor),
            preview.bottomAnchor.constraint(equalTo: footer.topAnchor),
            footer.leadingAnchor.constraint(equalTo: bg.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: bg.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: bg.bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: FooterView.height),
        ])
        // 미리보기 칸은 폭을 늘 고정하고, 평소엔 패널 오른쪽 바깥(가려짐)에, 클립보드 모드에선 안쪽에 둔다
        preview.widthAnchor.constraint(equalTo: bg.widthAnchor, multiplier: 1 - Self.splitListFraction).isActive = true
        fullWidth = [resultsView.trailingAnchor.constraint(equalTo: bg.trailingAnchor),
                     preview.leadingAnchor.constraint(equalTo: bg.trailingAnchor)]
        splitWidth = [resultsView.trailingAnchor.constraint(equalTo: preview.leadingAnchor),
                      preview.trailingAnchor.constraint(equalTo: bg.trailingAnchor)]
        NSLayoutConstraint.activate(fullWidth)
        panel.contentView = bg
    }

    /// 미리보기 칸이 있는 모드(클립보드·스니펫)
    private var hasPreview: Bool { mode == .clipboard || mode == .snippets }

    /// 미리보기 칸을 보일지
    private func applySplit() {
        let split = hasPreview
        preview.isHidden = !split
        NSLayoutConstraint.deactivate(split ? fullWidth : splitWidth)
        NSLayoutConstraint.activate(split ? splitWidth : fullWidth)
    }

    private func updatePreview() {
        if mode == .snippets { updateSnippetPreview(); return }
        guard mode == .clipboard else { return }
        let row = resultsView.selectedIndex
        var clip: ClipStore.Clip?
        if resultsView.results.indices.contains(row), case .clip(let id) = resultsView.results[row].action {
            clip = clipStore?.clip(id: id)
        }
        preview.show(clip, store: clipStore)
    }

    private func updateSnippetPreview() {
        let row = resultsView.selectedIndex
        guard resultsView.results.indices.contains(row), case .snippet(let id) = resultsView.results[row].action,
              let s = snippetStore?.snippet(id: id) else { preview.show(nil, store: nil); return }
        let exp = SnippetExpander.expand(s.text, clipboard: NSPasteboard.general.string(forType: .string))
        var rows: [(String, String)] = []
        if !s.trimmedKeyword.isEmpty { rows.append((L("preview.keyword"), s.trimmedKeyword)) }
        let ph = SnippetExpander.placeholders(in: s.text)
        if !ph.isEmpty { rows.append((L("preview.fills"), ph.joined(separator: " "))) }
        rows.append((L("preview.content"), L("preview.chars", ["n": exp.text.count.formatted(.number.locale(L10n.shared.locale))])))
        preview.show(snippetText: exp.text, cursorBack: exp.cursorBack, rows: rows)
    }

    // MARK: 표시

    func toggle(trigger: CFTimeInterval = CACurrentMediaTime(), mode: Mode = .search) {
        if isVisible && self.mode == mode { hide() } else { show(trigger: trigger, mode: mode) }
    }

    func show(trigger: CFTimeInterval = CACurrentMediaTime(), query: String = "", mode: Mode = .search) {
        showStartedAt = trigger
        onShow?()
        accessCheckedThisShow = false
        modeStack = []
        setMode(mode)
        field.stringValue = query
        lastQuery = "\u{0}"           // 같은 입력이어도 다시 검색
        updateResults(query)
        panel.positionOnActiveScreen()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: (query as NSString).length, length: 0)
        panel.invalidateShadow()
        // 다음 런루프 = 첫 프레임 커밋 이후. 단축키 → 화면까지 걸린 시간을 남긴다.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let ms = (CACurrentMediaTime() - self.showStartedAt) * 1000
            self.log.info("shown in \(ms, format: .fixed(precision: 1), privacy: .public) ms")
        }
    }

    /// 앱 시작 시 한 번: 투명하게 띄웠다 내려서 창 서버 쪽 첫 생성 비용을 미리 치른다(첫 단축키 반응 개선).
    func warmUp() {
        panel.alphaValue = 0
        panel.positionOnActiveScreen()
        panel.orderFrontRegardless()
        panel.displayIfNeeded()
        panel.orderOut(nil)
        panel.alphaValue = 1
    }

    private func setMode(_ m: Mode) {
        mode = m
        browsingAll = false
        applySplit()
        resultsView.showsKinds = m != .snippets
        switch m {
        case .search: field.placeholderString = L("launcher.placeholder.search")
        case .clipboard: field.placeholderString = L("launcher.placeholder.clipboard")
        case .snippets: field.placeholderString = L("launcher.placeholder.snippets")
        case .files: field.placeholderString = L("launcher.placeholder.files")
        case .fileActions(let url): field.placeholderString = L("launcher.placeholder.file_actions", ["file": url.lastPathComponent])
        case .openWith(let url): field.placeholderString = L("launcher.placeholder.open_with", ["file": url.lastPathComponent])
        case .moveTo(let url): field.placeholderString = L("launcher.placeholder.move_to", ["file": url.lastPathComponent])
        case .scriptArgument(let url), .scriptList(let url):
            let s = scriptStore?.script(at: url)
            field.placeholderString = s.map { $0.placeholder.isEmpty ? L("launcher.placeholder.script_input", ["title": $0.title]) : $0.placeholder } ?? L("launcher.placeholder.input")
        }
    }

    /// 새 모드로 들어간다(지금 모드와 입력은 스택에 보관)
    private func pushMode(_ m: Mode) {
        modeStack.append((mode, currentText))
        setMode(m)
        field.stringValue = ""
        lastQuery = "\u{0}"
        updateResults("")
    }

    /// 이전 모드로 돌아간다. 돌아갈 곳이 없으면 false
    @discardableResult
    private func popMode() -> Bool {
        guard let (m, text) = modeStack.popLast() else { return false }
        setMode(m)
        field.stringValue = text
        lastQuery = "\u{0}"
        updateResults(text)
        return true
    }

    func hide(reason: String = "toggle") {
        guard panel.isVisible else { return }
        resultsView.showsCommandNumbers = false
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible { QLPreviewPanel.shared().orderOut(nil) }
        fileSearch.cancel()
        awaitingFiles = nil
        scriptListToken += 1
        panel.orderOut(nil)
        log.info("hidden: \(reason, privacy: .public)")
    }

    /// 언어가 바뀌면 입력칸 안내·머리글·아래 띠를 새 언어로
    func languageDidChange() {
        setMode(mode)
        lastQuery = "\u{0}"
        if panel.isVisible { updateResults(currentText) } else { updateFooter() }
    }

    /// 아래 띠 바로가기(누르거나 그 단축키). 검색 화면에서만.
    @discardableResult
    private func runFooterItem(_ item: FooterItem, source: KeepAwake.Source = .footer) -> Bool {
        guard mode == .search else { return false }
        switch item {
        case .clipboard: pushMode(.clipboard)
        case .snippets: pushMode(.snippets)
        case .files: pushMode(.files)
        case .keepAwake: toggleKeepAwake(source: source)
        case .settings: openSettings()
        }
        return true
    }

    /// 잠자기 방지 켜기/끄기 + 알림. 패널은 그대로 둔다(아래 띠의 점이 바로 바뀜).
    func toggleKeepAwake(source: KeepAwake.Source) {
        let k = KeepAwake.shared
        if k.isOn {
            k.stop(source: source)
            Toast.shared.show(L("keepawake.toast_off"), symbol: "moon.zzz.fill")
        } else if k.start(source: source) {
            Toast.shared.show(L(k.keepsDisplayOn ? "keepawake.toast_on_display" : "keepawake.toast_on"), symbol: "cup.and.saucer.fill")
        } else {
            Toast.shared.show(L("keepawake.toast_failed"), symbol: "exclamationmark.triangle.fill")
        }
    }

    /// 잠자기 방지가 바뀌면(메뉴·설정·단축키): 아래 띠의 점, 결과에 보이는 잠자기 방지 줄의 설명·안내
    func keepAwakeDidChange() {
        if panel.isVisible, resultsView.results.contains(where: { if case .command(.keepAwake) = $0.action { return true }; return false }) {
            // 다시 검색해도 보던 줄은 그대로
            let row = resultsView.selectedIndex
            refresh()
            if row > 0, row < resultsView.results.count { resultsView.select(row) }
        } else {
            updateFooter()
        }
    }

    /// 색인이 바뀌면(앱 설치 등) 보이는 중일 때 다시 검색
    func refresh() {
        guard panel.isVisible else { return }
        let row = resultsView.selectedIndex
        let selectedID = resultsView.results.indices.contains(row) ? resultsView.results[row].id : nil
        lastQuery = "\u{0}"
        updateResults(currentText)
        // 앱 업데이트·스크립트 변경으로 다시 그려도 보던 줄은 그대로(긴 "모두 보기" 목록에서 맨 위로 튀지 않게)
        if let selectedID, let i = resultsView.results.firstIndex(where: { $0.id == selectedID }), i != resultsView.selectedIndex {
            resultsView.select(i)
        }
    }

    // MARK: 검색

    /// 조합 중인 글자까지 포함한 현재 입력
    private var currentText: String {
        (field.currentEditor() as? NSTextView)?.string ?? field.stringValue
    }

    @objc private func editorChanged(_ note: Notification) {
        guard panel.isVisible, let editor = field.currentEditor(), note.object as AnyObject === editor else { return }
        updateResults(currentText)
    }

    func controlTextDidChange(_ obj: Notification) {
        updateResults(currentText)
    }

    /// 런처 입력이 `'`나 `f `로 시작하면 파일 검색(Alfred 방식)
    static func inlineFileQuery(_ text: String) -> String? {
        if text.hasPrefix("'") { return String(text.dropFirst()) }
        if text.hasPrefix("f ") { return String(text.dropFirst(2)) }
        return nil
    }

    private func updateResults(_ text: String) {
        guard text != lastQuery else { return }
        lastQuery = text
        scriptListToken += 1        // 입력·모드가 바뀌면 아직 오는 중인 목록 스크립트 결과는 버린다
        let t0 = CACurrentMediaTime()
        var results: [SearchResult] = []
        var headerText: String?
        awaitingFiles = nil

        switch mode {
        case .search:
            if !text.isEmpty { browsingAll = false }     // 무엇이든 입력하면(공백·' 포함) 접는다
            if let fq = Self.inlineFileQuery(text) {
                startFileSearch(fq, foldersOnly: false)
                headerText = L("launcher.searching_files")
                results = resultsView.results.filter { if case .openFile = $0.action { return true } else { return false } }
            } else if let (script, arg) = keywordScript(text), script.mode == .list {
                runScriptList(script, query: arg)
                headerText = script.title
                results = resultsView.results.filter { if case .scriptItem = $0.action { return true } else { return false } }
            } else {
                // 입력이 비었으면 제안(자주·최근 쓴 앱, 기본 4개 — 설정에서 끄거나 개수 변경). 첫 줄이 선택돼 있어 ↩로 바로 실행, ↓로 내려간다.
                // 제안 아래 "모두 보기" 줄 → ↓·↩로 펼치면 앱·명령 전체(제안을 꺼 뒀으면 줄은 없고 ↓로 바로 펼침).
                let suggesting = text.trimmingCharacters(in: .whitespaces).isEmpty
                typealias P = SearchEngine.SuggestionPrefs
                if suggesting {
                    let shown = P.shown ? engine.suggestions(limit: P.count) : []
                    let shownIDs = Set(shown.map(\.id))
                    if browsingAll {
                        results = shown + engine.browseAll(excluding: shownIDs)
                        headerText = L("launcher.all_items")
                    } else {
                        results = shown
                        if !shown.isEmpty {
                            let more = engine.browseCount(excluding: shownIDs)
                            if more > 0 { results.append(SearchEngine.showAllResult(count: more)) }
                            headerText = L("launcher.suggestions")
                        }
                    }
                } else {
                    results = engine.search(text)
                }
                // "키워드 인자"면 그 스크립트를 인자와 함께 맨 위에
                if let (script, arg) = keywordScript(text), !arg.isEmpty {
                    results.insert(Self.scriptRunResult(script, arg: arg), at: 0)
                }
            }
        case .clipboard:
            results = clipStore.map { ClipResults.make($0, query: text) } ?? []
            headerText = results.isEmpty
                ? (text.isEmpty ? L("launcher.clipboard.empty") : L("launcher.clipboard.no_match"))
                : L("launcher.clipboard")
        case .snippets:
            results = snippetResults(text)
            headerText = results.isEmpty
                ? (text.isEmpty ? L("launcher.snippets.empty") : L("launcher.snippets.no_match"))
                : L("launcher.snippets")
        case .files:
            startFileSearch(text, foldersOnly: false)
            headerText = L("launcher.searching_files")
            results = resultsView.results.filter { if case .openFile = $0.action { return true } else { return false } }
        case .fileActions(let url):
            results = Self.actionResults(for: url, query: text)
            headerText = FileOps.displayPath(url)
        case .openWith(let url):
            results = Self.openWithResults(for: url, query: text)
            headerText = results.isEmpty ? L("launcher.open_with.none") : L("launcher.open_with.header", ["file": url.lastPathComponent])
        case .scriptArgument(let url):
            if let s = scriptStore?.script(at: url) {
                let arg = text.trimmingCharacters(in: .whitespaces)
                if arg.isEmpty && s.argument == .required {
                    headerText = L("launcher.script.needs_input", ["title": s.title])
                } else {
                    results = [Self.scriptRunResult(s, arg: arg.isEmpty ? nil : arg)]
                    headerText = s.title
                }
            }
        case .scriptList(let url):
            if let s = scriptStore?.script(at: url) {
                runScriptList(s, query: text)
                headerText = s.title
                results = resultsView.results.filter { if case .scriptItem = $0.action { return true } else { return false } }
            }
        case .moveTo(let url):
            if text.trimmingCharacters(in: .whitespaces).isEmpty {
                results = FileOps.defaultFolders.map { Self.folderResult($0, file: url) }
                headerText = L("launcher.move_to.header_empty")
            } else {
                startFileSearch(text, foldersOnly: true)
                headerText = L("launcher.searching_folders")
            }
        }
        render(results, header: headerText, t0: t0)
    }

    private func render(_ results: [SearchResult], header headerText: String?, t0: CFTimeInterval) {
        let t1 = CACurrentMediaTime()
        header.stringValue = headerText ?? ""
        header.isHidden = headerText == nil
        headerHeight.constant = headerText == nil ? 0 : Self.headerSize + 6
        resultsView.show(results)
        updateFooter()
        updatePreview()
        resize()
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        let searchMs = (t1 - t0) * 1000, totalMs = (CACurrentMediaTime() - t0) * 1000
        #if DEBUG
        let slow = true
        #else
        let slow = totalMs > 16
        #endif
        if slow {
            log.info("query \(results.count) results: search \(searchMs, format: .fixed(precision: 1), privacy: .public) ms, total \(totalMs, format: .fixed(precision: 1), privacy: .public) ms")
        }
    }

    #if DEBUG
    /// 개발용: 입력을 바꾼 것처럼(타이핑 흉내 없이) 검색을 돌린다.
    func debugSetQuery(_ q: String) {
        field.stringValue = q
        updateResults(q)
    }

    /// 개발용: 지금 선택한 결과에서 ⌘K
    func debugCommandK() { _ = showActionsForSelection() }

    /// 개발용: ↓ 키와 같은 동작
    func debugMoveDown() { moveDown() }
    #endif

    private func resize() {
        // 미리보기 칸이 있는 모드는 항목 수와 상관없이 높이를 고정
        let listHeight = hasPreview
            ? CGFloat(ResultsView.maxVisibleRows) * (ResultsView.rowHeight + 2) + 8
            : resultsView.preferredHeight
        let below = listHeight + headerHeight.constant      // 결과가 없어도 머리글은 보일 수 있다
        separator.isHidden = false                          // 하단 띠가 늘 있어서 구분선도 늘 보인다
        let height = LauncherPanel.barHeight + 1 + below + (listHeight == 0 && below > 0 ? 8 : 0) + FooterView.height
        var frame = panel.frame
        guard frame.height != height else { return }
        frame.origin.y += frame.height - height      // 위쪽 고정, 아래로 늘어남
        frame.size.height = height
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    // MARK: 스크립트

    /// 런처 입력이 어떤 스크립트의 "키워드 …"인가
    private func keywordScript(_ text: String) -> (ScriptCommand, String)? {
        guard let store = scriptStore else { return nil }
        for s in store.scripts {
            if let arg = s.argument(fromLauncherInput: text), text.contains(" ") || s.mode == .list && arg.isEmpty && text.hasSuffix(" ") {
                return (s, arg)
            }
        }
        return nil
    }

    static func scriptRunResult(_ s: ScriptCommand, arg: String?) -> SearchResult {
        let title = (arg ?? "").isEmpty ? s.title : "\(s.title): \(arg!)"
        let how: String
        switch s.mode {
        case .silent: how = L("script.run.silent")
        case .copy: how = L("script.run.copy")
        case .paste: how = L("script.run.paste")
        case .list: how = L("script.run.list")
        }
        return SearchResult(id: "\(s.id).run", title: title, subtitle: s.subtitle.isEmpty ? how : "\(how) · \(s.subtitle)",
                            icon: .tile(s.symbol, .green), action: .runScript(s.url, arg: arg), score: 100_000)
    }

    /// 런처에서 스크립트를 골랐을 때
    private func openScript(_ url: URL) {
        guard let s = scriptStore?.script(at: url) else { return }
        switch (s.mode, s.argument) {
        case (.list, _): pushMode(.scriptList(url))
        case (_, .required): pushMode(.scriptArgument(url))
        default: runScript(s, argument: nil)
        }
    }

    private func runScript(_ s: ScriptCommand, argument: String?) {
        hide(reason: "script")
        // 붙여넣을 앱: 패널은 앞 앱을 바꾸지 않으므로 지금 맨 앞 앱. 끝날 때(최대 30초 뒤) 다른 앱이면 붙여넣지 않는다.
        let target = NSWorkspace.shared.frontmostApplication?.processIdentifier
        ScriptRunner.shared.run(s, argument: argument) { [weak self] out in
            guard out.ok else {
                Toast.shared.show(L("toast.script_failed", ["title": s.title, "error": out.errorLine]), symbol: "exclamationmark.triangle.fill")
                return
            }
            let text = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            switch s.mode {
            case .silent, .list:
                if let first = text.split(whereSeparator: \.isNewline).first { Toast.shared.show(String(first.prefix(80)), symbol: "terminal.fill") }
            case .copy:
                guard !text.isEmpty else { Toast.shared.show(L("toast.script_no_output", ["title": s.title]), symbol: "exclamationmark.circle.fill"); return }
                FileOps.copyText(text)
                Toast.shared.show(L("toast.copied_text", ["text": text.prefix(60)]), symbol: "doc.on.clipboard.fill")
            case .paste:
                guard !text.isEmpty else { Toast.shared.show(L("toast.script_no_output", ["title": s.title]), symbol: "exclamationmark.circle.fill"); return }
                FileOps.copyText(text)
                let stillThere = NSWorkspace.shared.frontmostApplication?.processIdentifier == target && self?.panel.isVisible != true
                if !stillThere {
                    // 그 사이 다른 앱으로 갔거나 휙을 다시 열었다 → 엉뚱한 곳에 붙이지 않고 복사만
                    Toast.shared.show(L("toast.script_copied_not_pasted", ["title": s.title]), symbol: "doc.on.clipboard.fill")
                } else if Paster.canPaste {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { Paster.sendCommandV() }
                } else {
                    self?.onPasteDenied?()
                }
            }
        }
    }

    /// 목록 스크립트: 입력마다 다시 실행(이전 실행은 멈춤), Alfred JSON을 결과 줄로
    private var scriptListToken = 0
    /// 스니펫 붙여넣기 뒤 돌려놓을 원래 클립보드와, 그때 스니펫을 넣은 changeCount
    private var pendingSnippetRestore: (items: [NSPasteboardItem], changeCount: Int)?
    private func runScriptList(_ s: ScriptCommand, query: String) {
        scriptListToken += 1
        let token = scriptListToken
        ScriptRunner.shared.run(s, argument: query, timeout: 10, cancelPrevious: true) { [weak self] out in
            guard let self, token == self.scriptListToken, self.panel.isVisible else { return }
            let t0 = CACurrentMediaTime()
            guard out.ok, let items = ScriptFilterItem.parse(Data(out.stdout.utf8)) else {
                self.render([], header: L("launcher.script.error", ["title": s.title, "error": out.ok ? L("launcher.script.not_json") : out.errorLine]), t0: t0)
                return
            }
            let results = items.enumerated().map { i, item in
                SearchResult(id: "sitem:\(i):\(item.title)", title: item.title, subtitle: item.subtitle,
                             icon: item.iconPath.map { .file(($0 as NSString).expandingTildeInPath) } ?? .tile(s.symbol, .green),
                             action: .scriptItem(item), score: 0)
            }
            self.render(results, header: results.isEmpty ? L("launcher.script.no_results", ["title": s.title]) : s.title, t0: t0)
        }
    }

    // MARK: 하단 띠

    private var modeTitle: String {
        switch mode {
        case .search: return L("launcher.title.search")
        case .clipboard: return L("launcher.clipboard")
        case .snippets: return L("launcher.snippets")
        case .files: return L("launcher.title.files")
        case .fileActions: return L("launcher.title.file_actions")
        case .openWith: return L("launcher.title.open_with")
        case .moveTo: return L("launcher.title.move_to")
        case .scriptArgument(let u), .scriptList(let u): return scriptStore?.script(at: u)?.title ?? L("launcher.title.script")
        }
    }

    /// 선택한 결과에 맞는 오른쪽 안내(누르면 실행)
    /// pinned: 고른 클립이 이미 고정됐으면 ⇧⌘P는 "고정 해제"
    static func hints(for action: SearchResult.Action?, pinned: Bool = false) -> [(label: String, key: String)] {
        guard let action else { return [] }
        switch action {
        case .openApp: return [(L("hint.open"), "↩"), (L("hint.actions"), "⌘K")]
        case .openFile: return [(L("hint.open"), "↩"), (L("hint.quick_look"), "⌘Y"), (L("hint.actions"), "⌘K")]
        case .clip: return [(L("hint.paste"), "↩"), (L("hint.copy_only"), "⌘↩"), (L(pinned ? "hint.unpin" : "hint.pin"), "⇧⌘P"), (L("hint.save_snippet"), "⌘S"), (L("hint.delete"), "⌘⌫")]
        case .copy: return [(L("hint.copy"), "↩")]
        case .command(.window), .command(.script), .command(.system): return [(L("hint.run"), "↩")]
        case .command(.keepAwake): return [(L(KeepAwake.shared.isOn ? "hint.turn_off" : "hint.turn_on"), "↩")]
        case .command: return [(L("hint.open"), "↩")]
        case .file: return [(L("hint.select"), "↩")]
        case .openWith: return [(L("hint.open"), "↩")]
        case .moveTo: return [(L("hint.move_here"), "↩"), ("Finder", "⌘↩")]
        case .openURL: return [(L("hint.open_settings"), "↩")]
        case .runScript: return [(L("hint.run"), "↩")]
        case .scriptItem(let item): return item.opensSomething ? [(L("hint.open"), "↩")] : (item.arg == nil ? [] : [(L("hint.copy"), "↩")])
        case .snippet: return [(L("hint.paste"), "↩"), (L("hint.copy_only"), "⌘↩"), (L("hint.edit"), "⌘E")]
        case .showAll: return [(L("hint.show_all"), "↩")]
        }
    }

    private func updateFooter() {
        let row = resultsView.selectedIndex
        let action = resultsView.results.indices.contains(row) ? resultsView.results[row].action : nil
        var pinned = false
        if case .clip(let id)? = action { pinned = clipStore?.clip(id: id)?.isPinned ?? false }
        let right = Self.hints(for: action, pinned: pinned).map { h in
            FooterView.Hint(label: h.label, key: h.key, action: { [weak self] in self?.runHint(h.key) })
        }
        var left: [FooterView.Hint] = []
        if mode == .search && browsingAll {
            left.append(.init(label: L("footer.collapse"), key: "esc", action: { [weak self] in self?.collapseAll() }))
        }
        if mode == .search {
            for item in FooterItem.allCases where item.isShown {
                guard let key = item == .clipboard ? clipboardHotKeyDisplay : item.fixedKey else { continue }
                left.append(.init(label: item.title, key: key, action: { [weak self] in _ = self?.runFooterItem(item) },
                                  indicator: item == .keepAwake && KeepAwake.shared.isOn))
            }
        } else if !modeStack.isEmpty {
            left.append(.init(label: L("footer.back"), key: "esc", action: { [weak self] in self?.popMode() }))
        } else {
            left.append(.init(label: L("footer.close"), key: "esc", action: { [weak self] in self?.hide(reason: "footer") }))
        }
        if mode == .snippets {
            left.append(.init(label: L("footer.new_snippet"), key: "⌘N", action: { [weak self] in _ = self?.newSnippet() }))
        }
        footer.update(mode: modeTitle, shortcuts: left, hints: right)
    }

    /// 하단 안내를 눌렀을 때: 그 키를 누른 것과 같게
    private func runHint(_ key: String) {
        switch key {
        case "↩": activate(row: resultsView.selectedIndex)
        case "⌘↩": activateSecondary()
        case "⌘K": _ = showActionsForSelection()
        case "⌘Y": _ = toggleQuickLook()
        case "⇧⌘P": _ = togglePinSelectedClip()
        case "⌘⌫": _ = deleteSelected()
        case "⌘E": _ = editSelectedSnippet()
        case "⌘S": _ = saveSelectedClipAsSnippet()
        default: break
        }
    }

    private func openSettings() {
        hide(reason: "settings")
        onOpenSettings?()
    }

    #if DEBUG
    var debugFooterHints: [String] { footer.rightHintTexts }
    #endif

    // MARK: 파일 검색 결과

    private func startFileSearch(_ text: String, foldersOnly: Bool) {
        let req = FileSearch.Request(text: text.trimmingCharacters(in: .whitespaces), foldersOnly: foldersOnly)
        awaitingFiles = req
        fileSearch.search(text, foldersOnly: foldersOnly)
        checkFolderAccessOnce()
    }

    /// 패널을 열고 처음 파일 검색할 때 보호 폴더를 읽어 본다(처음엔 macOS 허락 창). 결과가 바뀌었으면 같은 검색을 다시 해 빠졌던 파일을 채운다.
    /// 패널을 열 때마다 다시 확인한다: 나중에 설정에서 허용하거나 뺀 것도 다시 실행하지 않고 반영.
    private func checkFolderAccessOnce() {
        guard !accessCheckedThisShow, !probingAccess else { return }
        probingAccess = true
        FileAccess.probe { [weak self] missing in
            guard let self else { return }
            self.probingAccess = false
            self.accessCheckedThisShow = true
            let changed = missing != self.foldersWithoutAccess
            self.foldersWithoutAccess = missing
            guard changed, self.panel.isVisible else { return }
            self.fileSearch.cancel()
            self.lastQuery = "\u{0}"
            self.updateResults(self.currentText)
        }
    }

    /// 권한 없는 폴더가 있으면 결과 맨 위에 안내 줄
    private func accessNotice() -> SearchResult? {
        guard let missing = foldersWithoutAccess, !missing.isEmpty else { return nil }
        return SearchResult(id: "notice:access", title: L("notice.access.title", ["folders": FileAccess.names(missing)]),
                            subtitle: L("notice.access.subtitle"),
                            icon: .tile("lock.fill", .red), action: .openURL(FileAccess.fullDiskAccessSettings), score: 0)
    }

    private func fileResultsArrived(_ req: FileSearch.Request, _ hits: [FileSearch.Hit]) {
        guard panel.isVisible, req == awaitingFiles else { return }
        let t0 = CACurrentMediaTime()
        let ranked = FileRanker.rank(hits, query: req.text)
        let results: [SearchResult]
        let headerText: String
        if case .moveTo(let file) = mode {
            results = ranked.filter(\.isFolder).map { Self.folderResult($0.url, file: file) }
            headerText = results.isEmpty ? L("launcher.move_to.none") : L("launcher.move_to.header")
        } else {
            results = (accessNotice().map { [$0] } ?? []) + ranked.map(Self.fileResult)
            let base = req.text.isEmpty ? L("launcher.files.recent") : L("launcher.files.header")
            headerText = ranked.isEmpty ? L("launcher.files.none") : base
        }
        let keepSelection = resultsView.results.indices.contains(resultsView.selectedIndex)
            ? resultsView.results[resultsView.selectedIndex].id : nil
        render(results, header: headerText, t0: t0)
        // 결과가 모이는 동안 여러 번 갱신되므로 선택을 유지
        if let id = keepSelection, let row = results.firstIndex(where: { $0.id == id }) { resultsView.select(row) }
    }

    static func fileResult(_ h: FileSearch.Hit) -> SearchResult {
        SearchResult(id: "file:" + h.url.path, title: h.name,
                     subtitle: FileOps.displayPath(h.url.deletingLastPathComponent()),
                     icon: .file(h.url.path), action: .openFile(h.url), score: 0)
    }

    static func folderResult(_ folder: URL, file: URL) -> SearchResult {
        SearchResult(id: "move:" + folder.path, title: folder.lastPathComponent,
                     subtitle: FileOps.displayPath(folder), icon: .file(folder.path),
                     action: .moveTo(folder: folder, file: file), score: 0)
    }

    static func actionResults(for url: URL, query: String) -> [SearchResult] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return FileAction.allCases
            .filter { q.isEmpty || $0.title.lowercased().contains(q) || Hangul.choseongString($0.title).contains(q) }
            .map { a in
                SearchResult(id: "action:" + a.rawValue, title: a.title, subtitle: a.shortcut,
                             icon: .tile(a.symbol, a == .trash ? .red : .graphite), action: .file(a, url), score: 0)
            }
    }

    static func openWithResults(for url: URL, query: String) -> [SearchResult] {
        let ws = NSWorkspace.shared
        let defaultApp = ws.urlForApplication(toOpen: url)
        var apps = ws.urlsForApplications(toOpen: url)
        if let d = defaultApp { apps.removeAll { $0 == d }; apps.insert(d, at: 0) }
        let q = Query(query)
        return apps.compactMap { app in
            let name = FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
            if !q.isEmpty {
                let item = SearchItem(id: app.path, kind: .app, title: name, subtitle: "", url: app,
                                      names: [name, app.deletingPathExtension().lastPathComponent])
                guard ItemMatcher.score(q, item) != nil else { return nil }
            }
            return SearchResult(id: "with:" + app.path, title: name,
                                subtitle: app == defaultApp ? L("launcher.default_app") : FileOps.displayPath(app.deletingLastPathComponent()),
                                icon: .file(app.path), action: .openWith(app: app, file: url), score: 0)
        }
    }

    // MARK: 실행

    private func activate(row: Int) {
        let results = resultsView.results
        guard results.indices.contains(row) else { return }
        let r = results[row]
        let query = lastQuery
        switch r.action {
        case .showAll:
            expandAll()
            return
        case .openApp(let url):
            hide(reason: "launch")
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] _, error in
                if let error { self?.log.error("open failed: \(error.localizedDescription, privacy: .public)") }
            }
        case .copy(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            hide(reason: "copy")
        case .command(.clipboard):
            engine.didChoose(r, query: query)
            pushMode(.clipboard)
            return
        case .command(.files):
            engine.didChoose(r, query: query)
            pushMode(.files)
            return
        case .command(.snippets):
            engine.didChoose(r, query: query)
            pushMode(.snippets)
            return
        case .command(.keepAwake):
            engine.didChoose(r, query: query)
            hide(reason: "keepAwake")
            toggleKeepAwake(source: .command)
        case .snippet(let id):
            pasteSnippet(id, intoApp: true)
        case .command(.window(let a)):
            hide(reason: "window")
            onWindowAction?(a)
        case .command(.system(let c)):
            engine.didChoose(r, query: query)
            hide(reason: "system")
            onSystemCommand?(c)
        case .command(.script(let url)):
            engine.didChoose(r, query: query)
            openScript(url)
            return
        case .runScript(let url, let arg):
            guard let s = scriptStore?.script(at: url) else { return }
            if s.argument == .required && (arg ?? "").isEmpty { pushMode(.scriptArgument(url)); return }
            runScript(s, argument: arg)
        case .scriptItem(let item):
            guard item.valid, let arg = item.arg else { return }
            hide(reason: "script-item")
            if item.opensSomething {
                let expanded = (arg as NSString).expandingTildeInPath
                NSWorkspace.shared.open(arg.hasPrefix("/") || arg.hasPrefix("~/") ? URL(fileURLWithPath: expanded) : URL(string: arg)!)
            } else {
                FileOps.copyText(arg)
                Toast.shared.show(L("toast.copied_text", ["text": arg.prefix(60)]), symbol: "doc.on.clipboard.fill")
            }
        case .clip(let id):
            paste(clipID: id, intoApp: true)
        case .openFile(let url):
            hide(reason: "open-file")
            NSWorkspace.shared.open(url)
        case .file(let action, let url):
            perform(action, on: url)
        case .openWith(let app, let file):
            hide(reason: "open-with")
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.open([file], withApplicationAt: app, configuration: config) { [weak self] _, error in
                if let error { self?.log.error("open-with failed: \(error.localizedDescription, privacy: .public)") }
            }
        case .moveTo(let folder, let file):
            move(file, into: folder)
        case .openURL(let url):
            hide(reason: "open-url")
            NSWorkspace.shared.open(url)
        }
        engine.didChoose(r, query: query)
    }

    private func perform(_ action: FileAction, on url: URL) {
        switch action {
        case .open:
            hide(reason: "open-file")
            NSWorkspace.shared.open(url)
        case .reveal:
            hide(reason: "reveal")
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case .quickLook:
            _ = toggleQuickLook(url)
        case .openWith:
            pushMode(.openWith(url))
        case .moveTo:
            pushMode(.moveTo(url))
        case .copyPath:
            FileOps.copyPath(url)
            hide(reason: "copy-path")
            Toast.shared.show(L("toast.path_copied"), symbol: "link")
        case .copyFile:
            FileOps.copyFile(url)
            hide(reason: "copy-file")
            Toast.shared.show(L("toast.file_copied", ["file": url.lastPathComponent]), symbol: "doc.on.doc.fill")
        case .trash:
            trash(url)
        }
    }

    private func move(_ file: URL, into folder: URL) {
        do {
            let dest = try FileOps.move(file, into: folder)
            hide(reason: "move")
            let args: [String: Any] = ["file": file.lastPathComponent, "folder": folder.lastPathComponent, "name": dest.lastPathComponent]
            Toast.shared.show(L(dest.lastPathComponent != file.lastPathComponent ? "toast.moved_renamed" : "toast.moved", args), symbol: "folder.fill")
        } catch FileOps.MoveError.sameFolder {
            Toast.shared.show(L("toast.already_there"), symbol: "exclamationmark.circle.fill")
        } catch FileOps.MoveError.intoItself {
            Toast.shared.show(L("toast.move_into_self"), symbol: "exclamationmark.circle.fill")
        } catch {
            log.error("move failed: \(error.localizedDescription, privacy: .public)")
            Toast.shared.show(L("toast.move_failed", ["error": error.localizedDescription]), symbol: "exclamationmark.triangle.fill")
        }
    }

    private func trash(_ url: URL) {
        NSWorkspace.shared.recycle([url]) { [weak self] _, error in
            DispatchQueue.main.async {
                if let error {
                    self?.log.error("trash failed: \(error.localizedDescription, privacy: .public)")
                    Toast.shared.show(L("toast.trash_failed"), symbol: "exclamationmark.triangle.fill")
                    return
                }
                Toast.shared.show(L("toast.trashed", ["file": url.lastPathComponent]), symbol: "trash.fill")
                guard let self, self.panel.isVisible else { return }
                // 동작 목록에서 지웠으면 파일 목록으로 돌아가고, 목록을 새로 받는다
                self.fileSearch.cancel()        // 아직 모으는 중인 같은 질의라도 새로 돌린다
                if case .fileActions = self.mode { self.popMode() }
                self.lastQuery = "\u{0}"
                self.updateResults(self.currentText)
            }
        }
    }

    /// 기록 항목을 클립보드에 넣고(맨 위로 올림), intoApp이면 앞 앱에 ⌘V까지.
    private func paste(clipID: Int64, intoApp: Bool) {
        guard let store = clipStore, let clip = store.clip(id: clipID) else { return }
        store.touch(id: clipID)
        Paster.write(clip, store: store)
        hide(reason: intoApp ? "paste" : "copy-clip")
        guard intoApp else { return }
        if Paster.canPaste {
            // 패널이 내려가고 앞 앱 창이 다시 키 입력을 받을 때까지 잠깐 기다린다
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { Paster.sendCommandV() }
        } else {
            onPasteDenied?()
        }
    }

    /// 지금 선택한 결과의 파일(앱 포함) 위치
    private var selectedFileURL: URL? {
        let row = resultsView.selectedIndex
        let results = resultsView.results
        guard results.indices.contains(row) else { return nil }
        switch results[row].action {
        case .openFile(let u), .openApp(let u): return u
        case .file(_, let u): return u
        case .moveTo(let folder, _): return folder
        case .openWith(let app, _): return app
        default: return nil
        }
    }

    /// ⌘K: 파일·앱 동작 목록
    private func showActionsForSelection() -> Bool {
        if case .fileActions = mode { popMode(); return true }    // 다시 누르면 닫기
        guard let url = selectedFileURL else { return false }
        pushMode(.fileActions(url))
        return true
    }

    private func copySelectedPath() -> Bool {
        guard let url = selectedFileURL else { return false }
        perform(.copyPath, on: url)
        return true
    }

    /// 고정/해제 후 같은 항목을 계속 선택해 둔다(위치가 바뀌므로 id로 다시 찾음).
    private func togglePinSelectedClip() -> Bool {
        guard mode == .clipboard, let store = clipStore else { return false }
        let row = resultsView.selectedIndex
        let results = resultsView.results
        guard results.indices.contains(row), case .clip(let id) = results[row].action else { return true }
        store.togglePin(id: id)
        lastQuery = "\u{0}"
        updateResults(currentText)
        if let newRow = resultsView.results.firstIndex(where: { $0.action == .clip(id) }) { resultsView.select(newRow) }
        return true
    }

    /// ⌘⌫: 클립보드는 기록 삭제, 파일은 휴지통으로. 그 밖에는 검색창의 원래 동작(줄 앞까지 지우기).
    private func deleteSelected() -> Bool {
        let row = resultsView.selectedIndex
        let results = resultsView.results
        guard results.indices.contains(row) else { return mode == .clipboard }
        switch results[row].action {
        case .clip(let id):
            guard let store = clipStore else { return true }
            store.delete(id: id)
            lastQuery = "\u{0}"
            updateResults(currentText)
            resultsView.select(min(row, resultsView.results.count - 1))
            return true
        case .openFile(let url), .file(_, let url):
            trash(url)
            return true
        default:
            return false
        }
    }

    /// ⌘↩: 앱·파일은 Finder에서 보기, 클립보드는 복사만
    private func activateSecondary() {
        let row = resultsView.selectedIndex
        let results = resultsView.results
        guard results.indices.contains(row) else { return }
        switch results[row].action {
        case .openApp(let url), .openFile(let url), .file(_, let url):
            hide(reason: "reveal")
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case .moveTo(let folder, _):
            hide(reason: "reveal")
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        case .clip(let id):
            paste(clipID: id, intoApp: false)
        case .snippet(let id):
            pasteSnippet(id, intoApp: false)
        default:
            break
        }
    }

    // MARK: 스니펫

    private func snippetResults(_ text: String) -> [SearchResult] {
        guard let store = snippetStore else { return [] }
        let items = store.searchItems
        let q = Query(text)
        let picked: [SearchItem] = q.isEmpty ? items : items
            .compactMap { item in ItemMatcher.score(q, item).map { (item, $0) } }
            .sorted { $0.1 > $1.1 }.map(\.0)
        return picked.map { item in
            SearchResult(id: item.id, title: item.title, subtitle: item.subtitle, icon: .tile("text.quote", .teal),
                         action: .snippet(UUID(uuidString: item.url.lastPathComponent) ?? UUID()), score: 0)
        }
    }

    /// 스니펫을 채워서 앞 앱에 붙여넣는다. 원래 클립보드는 잠시 비켜 두었다가 돌려놓는다(Raycast처럼).
    /// 권한이 없으면 클립보드에 남겨 두고 안내.
    private func pasteSnippet(_ id: UUID, intoApp: Bool) {
        guard let s = snippetStore?.snippet(id: id) else { return }
        let pb = NSPasteboard.general
        // 앞 스니펫을 아직 돌려놓기 전이면(빠르게 두 번) 지금 클립보드는 앞 스니펫이다 → 처음 비켜 둔 원래 것을 쓴다
        let pending = pendingSnippetRestore.flatMap { pb.changeCount == $0.changeCount ? $0.items : nil }
        let original = pending.map { $0.first?.string(forType: .string) } ?? pb.string(forType: .string)
        let exp = SnippetExpander.expand(s.text, clipboard: original)
        hide(reason: intoApp ? "snippet" : "snippet-copy")
        guard intoApp else {
            FileOps.copyText(exp.text)
            Toast.shared.show(L("toast.snippet_copied", ["name": s.name]), symbol: "doc.on.clipboard.fill")
            return
        }
        guard Paster.canPaste else {
            FileOps.copyText(exp.text)
            onPasteDenied?()
            return
        }
        let saved = pending ?? PasteboardSnapshot.take(pb)
        pb.clearContents()
        pb.setString(exp.text, forType: .string)
        pb.setData(Data(), forType: ClipboardMonitor.internalType)      // 스니펫은 클립보드 기록에 남기지 않는다
        let ours = pb.changeCount
        pendingSnippetRestore = (saved, ours)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            Paster.sendCommandV()
            if let back = exp.cursorBack { Paster.sendLeftArrow(count: back) }
            // 앞 앱이 붙여넣기를 마칠 시간을 두고 돌려놓는다. 그 사이 누가 클립보드를 바꿨으면 건드리지 않는다.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                if pb.changeCount == ours { PasteboardSnapshot.restore(saved, to: pb) }
                if self?.pendingSnippetRestore?.changeCount == ours { self?.pendingSnippetRestore = nil }
            }
        }
    }

    private var selectedSnippetID: UUID? {
        let row = resultsView.selectedIndex
        guard resultsView.results.indices.contains(row), case .snippet(let id) = resultsView.results[row].action else { return nil }
        return id
    }

    /// ⌘N: 스니펫 모드에서 새 스니펫(설정 창)
    private func newSnippet() -> Bool {
        guard mode == .snippets else { return false }
        hide(reason: "snippet-new")
        onEditSnippet?(nil, nil)
        return true
    }

    /// ⌘E: 선택한 스니펫을 설정 창에서 고치기
    private func editSelectedSnippet() -> Bool {
        guard let id = selectedSnippetID else { return false }
        hide(reason: "snippet-edit")
        onEditSnippet?(id, nil)
        return true
    }

    /// ⌘S: 클립보드 모드에서 고른 글을 새 스니펫으로
    private func saveSelectedClipAsSnippet() -> Bool {
        guard mode == .clipboard else { return false }
        let row = resultsView.selectedIndex
        guard resultsView.results.indices.contains(row), case .clip(let id) = resultsView.results[row].action,
              let clip = clipStore?.clip(id: id), clip.kind == .text else { return true }
        hide(reason: "clip-to-snippet")
        onEditSnippet?(nil, clip.text)
        return true
    }

    // MARK: 모두 보기

    /// ↓로 펼칠 자리인가: 빈 입력의 검색 화면에서 "모두 보기" 줄에 있거나, 제안을 꺼 둬서 목록이 비었을 때
    private var canExpandWithDown: Bool {
        guard mode == .search, !browsingAll, currentText.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        let results = resultsView.results, row = resultsView.selectedIndex
        if results.isEmpty { return true }
        return results.indices.contains(row) && results[row].action == .showAll
    }

    /// ↓: "모두 보기" 줄(또는 빈 목록)이면 펼치고, 아니면 한 칸 아래로
    private func moveDown() {
        if canExpandWithDown { expandAll() } else { resultsView.move(1, wraps: !browsingAll) }
    }

    /// "모두 보기" 줄 자리에 전체 목록을 펴고, 그 자리(새로 나온 첫 줄)를 고른다
    private func expandAll() {
        let row = resultsView.results.firstIndex { $0.action == .showAll } ?? 0
        browsingAll = true
        lastQuery = "\u{0}"
        updateResults(currentText)
        resultsView.select(row)
        updateFooter()
        log.info("browse all: \(self.resultsView.results.count) items")
    }

    /// Esc: 펼친 목록을 다시 제안 + "모두 보기"로 접는다
    private func collapseAll() {
        browsingAll = false
        lastQuery = "\u{0}"
        updateResults(currentText)
        if let i = resultsView.results.firstIndex(where: { $0.action == .showAll }) { resultsView.select(i) }
        updateFooter()
    }

    // MARK: 미리보기(Quick Look)

    private var previewURL: URL?

    private func toggleQuickLook(_ url: URL? = nil) -> Bool {
        let ql = QLPreviewPanel.shared()!
        if QLPreviewPanel.sharedPreviewPanelExists(), ql.isVisible {
            ql.orderOut(nil)
            return true
        }
        guard let target = url ?? selectedFileURL else { return false }
        previewURL = target
        ql.updateController()
        ql.reloadData()
        ql.orderFront(nil)      // 키 창은 휙 패널에 남긴다(입력·↑↓ 계속)
        return true
    }

    private func reloadQuickLookIfVisible() {
        guard QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible,
              let url = selectedFileURL, url != previewURL else { return }
        previewURL = url
        QLPreviewPanel.shared().reloadData()
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewURL == nil ? 0 : 1 }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        previewURL as NSURL?
    }

    // MARK: NSWindowDelegate

    /// 다른 곳을 클릭하는 등 포커스를 잃으면 닫는다(미리보기 창으로 간 것은 예외).
    func windowDidResignKey(_ notification: Notification) {
        if let key = NSApp.keyWindow, key is QLPreviewPanel { return }
        hide(reason: "resignKey")
    }

    // MARK: NSTextFieldDelegate

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)):
            // Esc: 입력이 있으면 지우고, 비어 있으면 이전 모드로(없으면 닫기)
            if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible {
                QLPreviewPanel.shared().orderOut(nil)
            } else if currentText.isEmpty {
                if browsingAll { collapseAll() } else if !popMode() { hide(reason: "esc") }
            } else {
                field.stringValue = ""
                updateResults("")
            }
            return true
        case #selector(NSResponder.insertNewline(_:)):
            activate(row: resultsView.selectedIndex)
            return true
        case #selector(NSResponder.moveUp(_:)):
            resultsView.move(-1, wraps: !browsingAll)
            return true
        case #selector(NSResponder.moveDown(_:)):
            moveDown()
            return true
        default:
            return false
        }
    }
}

/// 패널 바탕: 흐린 유리 + 둥근 모서리 + 얇은 테두리(모양이 바뀌면 색을 다시 정함)
private final class PanelBackground: NSVisualEffectView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        updateBorder()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateBorder() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = self.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            self.layer?.borderColor = (dark ? NSColor.white.withAlphaComponent(0.12) : NSColor.black.withAlphaComponent(0.10)).cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorder()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateBorder()
    }
}
