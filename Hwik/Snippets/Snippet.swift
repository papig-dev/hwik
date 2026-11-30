import Foundation

/// 자주 쓰는 글. 이름·키워드로 찾아 붙여넣는다(자동 확장은 2차).
struct Snippet: Codable, Identifiable, Equatable, Hashable {
    var id: UUID
    var name: String
    /// 런처에서 정확히 치면 맨 위로 오는 짧은 단어(없어도 됨)
    var keyword: String
    var text: String

    init(id: UUID = UUID(), name: String, keyword: String = "", text: String) {
        self.id = id
        self.name = name
        self.keyword = keyword
        self.text = text
    }

    /// 손으로 고친 파일도 읽히게: id·keyword가 없어도 된다(id는 새로 만든다)
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        keyword = (try? c.decode(String.self, forKey: .keyword)) ?? ""
        text = (try? c.decode(String.self, forKey: .text)) ?? ""
    }

    var trimmedKeyword: String { keyword.trimmingCharacters(in: .whitespaces) }
}

/// `{date}` 같은 자리표시를 채운다. 순수 함수라 시각·클립보드를 넣어 시험한다.
///
/// - `{date}` 2026-11-29 · `{time}` 14:05 · `{datetime}` 2026-11-29 14:05 · `{weekday}` 일요일
/// - `{date:yyyy년 M월 d일}`처럼 `:` 뒤에 형식(DateFormatter). `{time:…}`도 같다. 요일·월 이름 언어는 `dateLocale`.
/// - `{clipboard}` 지금 클립보드 글 · `{uuid}` · `{cursor}` 붙여넣은 뒤 커서를 둘 자리(첫 번째 것만)
/// - 모르는 `{…}`는 그대로 둔다(코드 조각의 중괄호를 망치지 않게).
enum SnippetExpander {
    struct Expansion: Equatable {
        let text: String
        /// 붙여넣은 뒤 ←를 몇 번 눌러야 커서 자리인가(없으면 nil)
        let cursorBack: Int?
    }

    static let tokens = ["date", "time", "datetime", "weekday", "clipboard", "cursor", "uuid"]
    private static let pattern = try! NSRegularExpression(pattern: #"\{(date|time|datetime|weekday|clipboard|cursor|uuid)(?::([^}\n]*))?\}"#)

    /// 날짜 이름(요일·월)의 언어: 스니펫 글에 한글이 있으면 한국어(영어 화면에서 "11월 29일 Sunday"가 되지 않게),
    /// 없으면 휙 언어. `locale`을 주면 그것.
    static func expand(_ template: String, now: Date = Date(), clipboard: String? = nil, locale: Locale? = nil,
                       uuid: () -> String = { UUID().uuidString }) -> Expansion {
        let locale = locale ?? dateLocale(for: template)
        let ns = template as NSString
        var out = ""
        var cursorAt: Int?          // out에서 커서 자리(글자 수)
        var last = 0
        for m in pattern.matches(in: template, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            last = m.range.location + m.range.length
            let name = ns.substring(with: m.range(at: 1))
            let arg = m.range(at: 2).location == NSNotFound ? nil : ns.substring(with: m.range(at: 2))
            switch name {
            case "date": out += format(now, arg ?? "yyyy-MM-dd", locale)
            case "time": out += format(now, arg ?? "HH:mm", locale)
            case "datetime": out += format(now, arg ?? "yyyy-MM-dd HH:mm", locale)
            case "weekday": out += format(now, "EEEE", locale)
            case "clipboard": out += clipboard ?? ""
            case "uuid": out += uuid()
            case "cursor": if cursorAt == nil { cursorAt = out.count }
            default: break
            }
        }
        out += ns.substring(from: last)
        return Expansion(text: out, cursorBack: cursorAt.map { out.count - $0 })
    }

    static func dateLocale(for template: String, appLocale: Locale = L10n.shared.locale) -> Locale {
        let hasHangul = template.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) || (0x3131...0x318E).contains($0.value) }
        return hasHangul ? Locale(identifier: "ko_KR") : appLocale
    }

    /// 들어 있는 자리표시 이름들(미리보기 정보 칸용)
    static func placeholders(in template: String) -> [String] {
        let ns = template as NSString
        var seen: [String] = []
        for m in pattern.matches(in: template, range: NSRange(location: 0, length: ns.length)) {
            let whole = ns.substring(with: m.range)
            if !seen.contains(whole) { seen.append(whole) }
        }
        return seen
    }

    private static func format(_ d: Date, _ f: String, _ locale: Locale) -> String {
        let df = DateFormatter()
        df.locale = locale
        df.calendar = Calendar(identifier: .gregorian)
        df.dateFormat = f
        return df.string(from: d)
    }
}
