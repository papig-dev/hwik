import Foundation

/// 입력 → 결과 목록. 각 공급원(앱, 계산기…)의 결과를 점수로 합쳐 정렬한다.
final class SearchEngine {
    let frecency: Frecency
    var apps: () -> [SearchItem]
    /// 사용자 스크립트(~/.config/hwik/scripts)
    var scripts: () -> [SearchItem] = { [] }
    /// 스니펫(~/.config/hwik/snippets.json)
    var snippets: () -> [SearchItem] = { [] }
    var limit = 30

    init(frecency: Frecency, apps: @escaping () -> [SearchItem]) {
        self.frecency = frecency
        self.apps = apps
    }

    /// 휙 내장 명령(앱과 같이 검색된다). 이름은 언어팩에서 — 언어가 바뀌면 다시 만든다.
    static var commands: [SearchItem] {
        let rev = L10n.shared.revision        // 언어팩 파일을 고쳐 다시 읽어도 바뀌게(언어 코드만으론 부족)
        if let c = cachedCommands, c.revision == rev { return c.items }
        let items = makeCommands()
        cachedCommands = (rev, items)
        return items
    }
    private static var cachedCommands: (revision: Int, items: [SearchItem])?

    private static func makeCommands() -> [SearchItem] {
        func command(_ key: String, _ cmd: SearchResult.Command, symbol: String) -> SearchItem {
            SearchItem(id: "hwik:\(key)", kind: .command, title: L("command.\(key)"), subtitle: L("command.\(key).subtitle"),
                       url: URL(string: "hwik://\(key)")!, names: L10n.shared.searchNames("command.\(key)"),
                       symbol: symbol, command: cmd)
        }
        return [
            command("clipboard", .clipboard, symbol: "doc.on.clipboard"),
            command("files", .files, symbol: "doc.text.magnifyingglass"),
            command("snippets", .snippets, symbol: "text.quote"),
            command("keepawake", .keepAwake, symbol: "cup.and.saucer.fill"),
        ] + SystemCommand.allCases.map { c in
            SearchItem(id: "hwik:system.\(c.rawValue)", kind: .command, title: c.title, subtitle: L("system.\(c.rawValue).subtitle"),
                       url: URL(string: "hwik://system/\(c.rawValue)")!, names: L10n.shared.searchNames("system.\(c.rawValue)"),
                       symbol: c.symbol, command: .system(c))
        } + WindowAction.allCases.map { a in
            SearchItem(id: "hwik:window.\(a.rawValue)", kind: .command, title: a.title, subtitle: a.defaultHotKey.display,
                       url: URL(string: "hwik://window/\(a.rawValue)")!, names: a.names, symbol: a.symbol, command: .window(a))
        }
    }

    private var catalog: [SearchItem] { Self.commands + snippets() + scripts() + apps() }

    private func result(_ item: SearchItem, score: Int) -> SearchResult {
        switch item.kind {
        case .app:
            return SearchResult(id: item.id, title: item.title, subtitle: item.subtitle,
                                icon: .file(item.url.path), action: .openApp(item.url), score: score)
        case .command:
            // 창 명령 부제 = 지금 단축키(설정에서 바꿀 수 있음)
            var subtitle = item.subtitle
            if case .window(let a)? = item.command { subtitle = HotKeyPreferences.load(.window(a))?.display ?? "" }
            if item.command == .keepAwake, KeepAwake.shared.isOn { subtitle = KeepAwake.shared.statusText }   // 꺼져 있으면 설명
            return SearchResult(id: item.id, title: item.title, subtitle: subtitle,
                                icon: .tile(item.symbol ?? "command", Self.tileColor(item.command)),
                                action: .command(item.command ?? .clipboard),
                                score: score)
        case .snippet:
            return SearchResult(id: item.id, title: item.title, subtitle: item.subtitle, icon: .tile("text.quote", .teal),
                                action: .snippet(UUID(uuidString: item.url.lastPathComponent) ?? UUID()), score: score)
        }
    }

    func search(_ raw: String) -> [SearchResult] {
        let q = Query(raw)
        guard !q.isEmpty else { return [] }
        var results: [SearchResult] = []

        if let calc = Calculator.evaluate(raw) {
            results.append(SearchResult(
                id: "calc", title: calc.display, subtitle: Calculator.pretty(raw),
                icon: .tile("equal", .graphite), action: .copy(calc.plain), score: 10_000, emphasis: true
            ))
        }

        let typed = String(q.text)
        for item in catalog {
            guard let s = ItemMatcher.score(q, item) else { continue }
            let keywordBonus = item.keyword == typed ? 1_000 : 0      // 사용 기록 가산(최대 ~470)보다 크게
            results.append(result(item, score: s + frecency.boost(id: item.id, query: raw) + keywordBonus))
        }

        results.sort { a, b in
            a.score != b.score ? a.score > b.score
                : a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
        if results.count > limit { results.removeLast(results.count - limit) }
        return results
    }

    /// 빈 입력일 때 제안 보이기·개수(설정 → 일반). 기본은 보이고 4개.
    enum SuggestionPrefs {
        static let shownKey = "suggestionsShown"
        static let countKey = "suggestionsCount"
        static let defaultCount = 4
        static let countRange = 1...ResultsView.maxVisibleRows

        static var shown: Bool {
            let d = UserDefaults.standard
            return d.object(forKey: shownKey) == nil ? true : d.bool(forKey: shownKey)
        }
        static var count: Int {
            let n = UserDefaults.standard.integer(forKey: countKey)
            return countRange.contains(n) ? n : defaultCount
        }
    }

    /// 입력이 비었을 때 보여줄 제안: 휙에서 자주·최근 실행한 앱 → 모자라면 macOS 마지막 실행 시각 순.
    func suggestions(limit: Int = 4, excluding excluded: Set<String> = SearchEngine.selfPaths) -> [SearchResult] {
        // 재시동·종료·로그아웃·휴지통 비우기는 한 번 썼다고 열 때마다 맨 위에 두지 않는다(↩ 한 번에 실행되는 자리)
        let items = catalog.filter { item in
            if excluded.contains(item.id) { return false }
            if case .system(let c)? = item.command, c.isDestructive { return false }
            return true
        }
        var picked: [SearchItem] = items
            .map { ($0, frecency.usage(id: $0.id)) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
            .prefix(limit).map(\.0)
        if picked.count < limit {
            let have = Set(picked.map(\.id))
            picked += items
                .filter { !have.contains($0.id) && $0.lastUsed != nil }
                .sorted { $0.lastUsed! > $1.lastUsed! }
                .prefix(limit - picked.count)
        }
        return picked.enumerated().map { i, item in result(item, score: limit - i) }
    }

    /// 제안 아래 "모두 보기"로 펼친 목록: 앱(이름순) → 휙 명령(정한 순서, 위험한 것은 끝) → 스크립트 → 스니펫(이름순).
    /// 창 관리 명령은 둘러볼 때 잡음이라 뺀다(검색하면 나옴). 위에 이미 보인 제안(excluding)과 휙 자신도 뺀다.
    func browseAll(excluding shown: Set<String> = []) -> [SearchResult] {
        var apps: [SearchItem] = [], commands: [SearchItem] = [], scripts: [SearchItem] = [], snippets: [SearchItem] = []
        for item in browsable(excluding: shown) {
            switch (item.kind, item.command) {
            case (.app, _): apps.append(item)
            case (.snippet, _): snippets.append(item)
            case (.command, .script?): scripts.append(item)
            case (.command, _): commands.append(item)
            }
        }
        let byName: (SearchItem, SearchItem) -> Bool = { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        // 위험한 시스템 명령은 명령 묶음 맨 뒤로
        let isDestructive: (SearchItem) -> Bool = { if case .system(let c)? = $0.command { return c.isDestructive }; return false }
        let ordered = commands.filter { !isDestructive($0) } + commands.filter(isDestructive)
        let items = apps.sorted(by: byName) + ordered + scripts.sorted(by: byName) + snippets.sorted(by: byName)
        return items.map { result($0, score: 0) }
    }

    /// 펼치면 몇 개가 더 나오나(접힌 "모두 보기" 줄의 부제용 — 정렬·결과 만들기 없이 세기만)
    func browseCount(excluding shown: Set<String> = []) -> Int { browsable(excluding: shown).count }

    private func browsable(excluding shown: Set<String>) -> [SearchItem] {
        let excluded = shown.union(Self.selfPaths)
        return catalog.filter { item in
            if excluded.contains(item.id) { return false }
            if case .window? = item.command { return false }
            return true
        }
    }

    /// "모두 보기" 줄. 누르거나(↩) 그 줄에서 ↓를 누르면 browseAll로 펼친다.
    static func showAllResult(count: Int) -> SearchResult {
        SearchResult(id: "hwik:show-all", title: L("launcher.show_all"), subtitle: L("launcher.show_all.subtitle", ["n": count]),
                     icon: .tile("square.grid.2x2", .graphite), action: .showAll, score: 0)
    }

    static func tileColor(_ c: SearchResult.Command?) -> SearchResult.TileColor {
        switch c {
        case .clipboard?: return .blue
        case .files?: return .orange
        case .window?: return .purple
        case .script?: return .green
        case .snippets?: return .teal
        case .keepAwake?: return .brown
        case .system(let s)?: return s.isDestructive ? .red : .graphite
        case nil: return .graphite
        }
    }

    /// 휙 자신은 제안하지 않는다.
    static var selfPaths: Set<String> { [Bundle.main.bundleURL.path] }

    func didChoose(_ result: SearchResult, query: String) {
        switch result.action {
        case .openApp, .command, .snippet: frecency.record(id: result.id, query: query)
        case .runScript(let url, _): frecency.record(id: "hwik:script." + url.lastPathComponent, query: query)
        case .copy, .clip, .openFile, .file, .openWith, .moveTo, .openURL, .scriptItem, .showAll: break
        }
    }
}
