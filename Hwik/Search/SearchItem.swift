import AppKit

/// 검색 대상 하나(앱 등). 매칭 키를 색인할 때 미리 만든다.
struct SearchItem {
    enum Kind { case app, command, snippet }

    let id: String                 // 앱은 번들 경로
    let kind: Kind
    let title: String              // 표시 이름(한국어 시스템이면 한글 이름)
    let subtitle: String
    let url: URL
    let names: [String]            // 원래 이름들(제목, 영어 이름, 파일 이름…)
    let nameTargets: [MatchTarget]
    let keystrokeTargets: [MatchTarget]   // 한글 이름의 두벌식 키 문자열
    let choseongTargets: [MatchTarget]    // 한글 이름의 초성
    /// macOS가 기억하는 마지막 실행 시각(Spotlight kMDItemLastUsedDate). 제안 목록의 보충용.
    var lastUsed: Date?
    /// 명령의 SF Symbol 아이콘과 동작
    var symbol: String?
    var command: SearchResult.Command?
    /// 스크립트 키워드. 입력과 정확히 같으면 사용 기록보다 우선(Alfred처럼 키워드는 명시적인 호출)
    var keyword: String?

    init(id: String, kind: Kind, title: String, subtitle: String, url: URL, names: [String], lastUsed: Date? = nil,
         symbol: String? = nil, command: SearchResult.Command? = nil) {
        self.lastUsed = lastUsed
        self.symbol = symbol
        self.command = command
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.url = url
        var seen = Set<String>()
        let uniq = names.map { $0.precomposedStringWithCanonicalMapping }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        self.names = uniq
        nameTargets = uniq.map(MatchTarget.init)
        let korean = uniq.filter(Hangul.containsHangul)
        keystrokeTargets = korean.map { MatchTarget(Hangul.keystrokes($0)) }
        // 띄어쓰기가 있는 이름(시스템 설정, 회사 주소)은 붙인 초성도(ㅅㅅㅌㅅㅈ로 치는 사람이 많다)
        var cho: [String] = []
        for k in korean {
            let c = Hangul.choseongString(k)
            for v in [c, c.replacingOccurrences(of: " ", with: "")] where !cho.contains(v) { cho.append(v) }
        }
        choseongTargets = cho.map(MatchTarget.init)
    }
}

/// 화면에 보여줄 결과 한 줄.
struct SearchResult {
    enum Action: Equatable {
        case openApp(URL)
        case copy(String)
        case command(Command)
        case clip(Int64)
        case openFile(URL)
        case file(FileAction, URL)
        case openWith(app: URL, file: URL)
        case moveTo(folder: URL, file: URL)
        case openURL(URL)
        case runScript(URL, arg: String?)
        case scriptItem(ScriptFilterItem)
        case snippet(UUID)
        case showAll               // 제안 아래 "모두 보기": 전체 목록으로 펼친다
    }
    enum Command: Equatable {
        case clipboard
        case files
        case window(WindowAction)
        case script(URL)
        case snippets
        case keepAwake
        case system(SystemCommand)
    }
    enum Icon {
        case file(String)          // 경로 → NSWorkspace 아이콘
        case symbol(String)        // SF Symbol
        case image(String)         // 이미지 파일 → 썸네일
        case tile(String, TileColor)   // 색 타일 위 흰 SF Symbol(명령·스크립트·계산기)
    }
    enum TileColor: String { case blue, orange, purple, green, graphite, red, teal, brown }

    let id: String
    let title: String
    let subtitle: String
    let icon: Icon
    let action: Action
    let score: Int
    /// 크게 보여 줄 줄(계산 결과)
    var emphasis: Bool = false
}
