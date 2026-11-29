import Foundation
import os

/// 언어팩 하나 = JSON 파일 하나. 앱에 든 것(ko·en)과 사용자가 넣은 것(~/.config/hwik/lang/*.json)이 같은 형식이다.
///
///     { "code": "ja", "name": "日本語", "englishName": "Japanese", "locale": "ja_JP",
///       "author": "...", "version": 1,
///       "strings": { "common.open": "開く", "clip.count": "{n}件", "clip.count#one": "{n}件" } }
///
/// - `{이름}`은 코드가 넘긴 값으로 바뀐다(모르는 이름은 그대로 둔다 — 스니펫 `{date}` 같은 글자도 안전).
/// - `키#one`은 n이 1일 때 쓰는 꼴(영어 단수 등). 없으면 `키`.
/// - 빠진 키는 영어 → 한국어 → 키 이름 순으로 채운다. 그래서 일부만 번역한 팩도 쓸 수 있다.
/// - `*.aliases`는 쉼표로 나눈 검색용 다른 이름. 언어와 상관없이 모든 팩의 이름으로 검색된다.
struct LanguagePack: Codable, Equatable {
    var code: String
    var name: String
    var englishName: String?
    /// 날짜·시각 형식용(없으면 code)
    var locale: String?
    var author: String?
    var version: Int?
    var strings: [String: String]
}

final class L10n: ObservableObject {
    static let shared = L10n()
    /// 언어가 바뀌면(설정 창·언어팩 다시 읽기) 보낸다. 메뉴·창 제목처럼 SwiftUI 밖의 글자를 다시 그릴 때.
    static let didChange = Notification.Name("dev.papig.hwik.languageDidChange")
    static let systemPreference = "system"
    /// 앱에 든 팩. 앞의 것이 기본 대체 언어(빠진 키 채우기) 순서.
    static let builtinCodes = ["en", "ko"]
    static let preferenceKey = "language"

    struct PackInfo: Identifiable, Equatable {
        var id: String { code }
        let code: String
        let name: String
        let englishName: String?
        let isBuiltin: Bool
        /// 영어 팩 대비 번역한 비율(0…1)
        let coverage: Double
        let fileURL: URL?
    }

    @Published private(set) var code = "ko"
    /// 글자가 바뀔 때마다 하나씩 는다(같은 언어의 팩 파일을 고쳐 다시 읽은 경우도) — 화면 다시 그리기 기준
    @Published private(set) var revision = 0
    @Published private(set) var preference = L10n.systemPreference
    @Published private(set) var packs: [PackInfo] = []
    /// 읽지 못한 언어팩 파일(설정 창에 알림)
    @Published private(set) var problems: [String] = []

    let userDir: URL
    private let bundle: Bundle
    private let defaults: UserDefaults?
    private let preferredLanguages: () -> [String]
    private var builtins: [String: LanguagePack] = [:]
    private var userPacks: [String: LanguagePack] = [:]
    private var active: [String: String] = [:]
    private var lastApplied: [String: String]?
    private var fallbacks: [[String: String]] = []
    private var activeLocale = Locale(identifier: "ko_KR")
    private let lock = NSLock()
    private let log = Logger(subsystem: "dev.papig.hwik", category: "l10n")

    /// macOS 전체 선호 언어. Locale.preferredLanguages는 이 앱 칸의 AppleLanguages(언어를 골랐을 때 둔 값)를 먼저 보고
    /// 실행 중엔 갱신되지 않아서, "시스템 따르기"로 돌아와도 고른 언어가 남았다 → 전역 설정을 직접 읽는다.
    static func systemLanguages() -> [String] {
        let global = CFPreferencesCopyValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication,
                                            kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]
        return global ?? Locale.preferredLanguages
    }

    static var defaultUserDir: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".config/hwik/lang", isDirectory: true)
    }

    /// defaults가 nil이면 선택을 저장하지 않는다(테스트).
    init(bundle: Bundle = .main, userDir: URL = L10n.defaultUserDir, defaults: UserDefaults? = .standard,
         preferredLanguages: @escaping () -> [String] = L10n.systemLanguages) {
        self.bundle = bundle
        let testing = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        // 테스트의 공유 인스턴스는 사용자의 실제 언어팩을 읽지 않는다(기계마다 결과가 달라지지 않게)
        self.userDir = testing && userDir == L10n.defaultUserDir
            ? FileManager.default.temporaryDirectory.appendingPathComponent("hwik-no-lang-packs", isDirectory: true)
            : userDir
        self.preferredLanguages = preferredLanguages
        // 단위 테스트는 사용자가 고른 언어와 상관없이 한국어로(검사 문구가 한국어)
        self.defaults = testing && defaults === UserDefaults.standard ? nil : defaults
        for c in Self.builtinCodes {
            if let p = Self.loadBuiltin(c, bundle: bundle) { builtins[c] = p }
        }
        var pref = self.defaults?.string(forKey: Self.preferenceKey) ?? Self.systemPreference
        if testing && defaults === UserDefaults.standard { pref = "ko" }
        #if DEBUG
        // 개발용: `-HwikLanguage en` → 저장하지 않고 이번 실행만 그 언어로(화면 확인용)
        if let forced = UserDefaults.standard.string(forKey: "HwikLanguage") { pref = forced }
        #endif
        preference = pref
        reloadUserPacks(notify: false)
    }

    // MARK: 글자 찾기

    func t(_ key: String) -> String {
        lock.lock(); defer { lock.unlock() }
        return lookup(key)
    }

    func t(_ key: String, _ args: [String: Any]) -> String {
        lock.lock()
        var s = lookup(key)
        // 단수형은 원문을 찾은 바로 그 팩에서만(한국어에 없다고 영어 단수형이 섞이면 안 된다)
        if let n = args["n"], "\(n)" == "1", let table = ([active] + fallbacks).first(where: { $0[key] != nil }),
           let one = table[key + "#one"] {
            s = one
        }
        lock.unlock()
        return Self.fill(s, args)
    }

    /// 지금 언어의 날짜·숫자 형식
    var locale: Locale {
        lock.lock(); defer { lock.unlock() }
        return activeLocale
    }

    /// 이 키의 모든 팩 번역(검색용 이름 — 영어로 써도 한국어로 써도 찾게)
    func allValues(_ key: String) -> [String] {
        lock.lock(); defer { lock.unlock() }
        var out: [String] = []
        let tables = [active] + Self.builtinCodes.compactMap { builtins[$0]?.strings }
        for t in tables {
            if let v = t[key], !v.isEmpty, !out.contains(v) { out.append(v) }
        }
        return out
    }

    /// `키`의 모든 번역 + `키.aliases`(쉼표로 나눈 다른 이름들)
    func searchNames(_ key: String) -> [String] {
        var out = allValues(key)
        for line in allValues(key + ".aliases") {
            for a in line.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !a.isEmpty && !out.contains(a) {
                out.append(a)
            }
        }
        return out
    }

    private func lookupOptional(_ key: String) -> String? {
        if let v = active[key] { return v }
        for f in fallbacks { if let v = f[key] { return v } }
        return nil
    }

    private func lookup(_ key: String) -> String {
        if let v = lookupOptional(key) { return v }
        log.error("missing string: \(key, privacy: .public)")
        return key
    }

    /// 원문의 `{이름}`만 한 번에 바꾼다. 넣은 값 안의 `{…}`(파일 이름, 코드 조각)는 다시 건드리지 않는다.
    static func fill(_ s: String, _ args: [String: Any]) -> String {
        guard s.contains("{") else { return s }
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in placeholderPattern.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let name = ns.substring(with: m.range(at: 1))
            out += args[name].map { "\($0)" } ?? ns.substring(with: m.range)
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }
    private static let placeholderPattern = try! NSRegularExpression(pattern: #"\{([A-Za-z_][A-Za-z0-9_]*)\}"#)

    // MARK: 언어 고르기

    /// "system" 또는 언어 코드. 저장하고 바로 바꾼다.
    /// persist: false면 이번 실행만(개발용 화면 확인)
    func setPreference(_ p: String, persist: Bool = true) {
        guard p != preference else { return }
        preference = p
        if persist {
            defaults?.set(p, forKey: Self.preferenceKey)
            syncSystemLanguage()
        }
        apply(notify: true)
    }

    /// 언어팩 폴더를 다시 읽는다(설정 창을 열 때·파일을 넣은 뒤)
    func reloadUserPacks(notify: Bool = true) {
        var found: [String: LanguagePack] = [:]
        var bad: [String] = []
        let files = (try? FileManager.default.contentsOfDirectory(at: userDir, includingPropertiesForKeys: nil)) ?? []
        for url in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where url.pathExtension.lowercased() == "json" && !url.lastPathComponent.hasPrefix("_") {
            do {
                let p = try JSONDecoder().decode(LanguagePack.self, from: Data(contentsOf: url))
                guard !p.code.trimmingCharacters(in: .whitespaces).isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                // 같은 코드가 둘이면 나중 파일이 덮는다. 앱에 든 언어와 같은 코드면 일부 문구만 고쳐 쓰는 팩.
                if var prev = found[p.code] {
                    prev.strings.merge(p.strings) { _, new in new }
                    found[p.code] = prev
                } else {
                    found[p.code] = p
                }
            } catch {
                bad.append(url.lastPathComponent)
                log.error("language pack unreadable: \(url.lastPathComponent, privacy: .public) \(error.localizedDescription, privacy: .public)")
            }
        }
        lock.lock()
        userPacks = found
        lock.unlock()
        problems = bad
        apply(notify: notify)
    }

    /// 실제로 쓰는 언어 코드 정하기. "system"이면 macOS 선호 언어 중 팩이 있는 첫 언어, 없으면 영어.
    func resolve(_ pref: String) -> String {
        let available = Set(builtins.keys).union(userPacks.keys)
        if pref != Self.systemPreference, available.contains(pref) { return pref }
        for lang in preferredLanguages() {
            if let c = Self.match(lang, in: available) { return c }
        }
        return "en"
    }

    /// "ko-KR" → "ko", "zh-Hans-CN" → "zh-Hans"(있으면) 처럼 가장 긴 앞부분이 맞는 팩
    static func match(_ lang: String, in available: Set<String>) -> String? {
        var parts = lang.replacingOccurrences(of: "_", with: "-").split(separator: "-").map(String.init)
        while !parts.isEmpty {
            let c = parts.joined(separator: "-")
            if let hit = available.first(where: { $0.caseInsensitiveCompare(c) == .orderedSame }) { return hit }
            parts.removeLast()
        }
        return nil
    }

    private func apply(notify: Bool) {
        let c = resolve(preference)
        lock.lock()
        var table = builtins[c]?.strings ?? [:]
        if let u = userPacks[c] {
            table.merge(u.strings) { _, new in new }
            // 문구를 고쳐 쓴 키는 앱에 든 단수형도 버린다(고친 복수형 옆에 옛 단수형이 섞이지 않게)
            for k in u.strings.keys where !k.contains("#") && u.strings[k + "#one"] == nil { table[k + "#one"] = nil }
        }
        active = table
        fallbacks = Self.builtinCodes.filter { $0 != c }.compactMap { builtins[$0]?.strings }
        let pack = userPacks[c] ?? builtins[c]
        activeLocale = Locale(identifier: pack?.locale ?? builtins[c]?.locale ?? c)
        let changed = c != code || table != lastApplied
        lastApplied = table
        lock.unlock()
        let infos = makePackInfos()
        if infos != packs { packs = infos }
        guard changed else { return }       // 설정 창을 열 때마다 다시 읽어도 바뀐 게 없으면 조용히
        code = c
        revision += 1
        if notify { NotificationCenter.default.post(name: Self.didChange, object: self) }
        log.info("language: \(c, privacy: .public)")
    }

    private func makePackInfos() -> [PackInfo] {
        let reference = Set(builtins["en"]?.strings.keys.filter { !$0.contains("#") } ?? [])
        func coverage(_ p: LanguagePack) -> Double {
            guard !reference.isEmpty else { return 1 }
            return Double(reference.intersection(p.strings.keys).count) / Double(reference.count)
        }
        var out: [PackInfo] = Self.builtinCodes.compactMap { c in
            builtins[c].map { PackInfo(code: c, name: $0.name, englishName: $0.englishName, isBuiltin: true, coverage: 1, fileURL: nil) }
        }
        for (c, p) in userPacks.sorted(by: { $0.key < $1.key }) where builtins[c] == nil {
            out.append(PackInfo(code: c, name: p.name, englishName: p.englishName, isBuiltin: false, coverage: coverage(p),
                                fileURL: userDir.appendingPathComponent("\(c).json")))
        }
        // 한국어 앱이니 한국어를 맨 위에
        return out.sorted { a, b in
            if a.isBuiltin != b.isBuiltin { return a.isBuiltin }
            if a.isBuiltin { return a.code == "ko" }
            return a.name.localizedCompare(b.name) == .orderedAscending
        }
    }

    /// 시스템이 그리는 글자(글 칸 오른쪽 클릭 메뉴 등)도 맞추려면 AppleLanguages를 둔다. 다음 실행부터 적용.
    /// 앱 번들이 아는 언어(ko·en)만. 그 밖의 팩이나 "시스템"이면 지운다.
    private func syncSystemLanguage() {
        guard let defaults else { return }
        if Self.builtinCodes.contains(preference) {
            defaults.set([preference], forKey: "AppleLanguages")
        } else {
            defaults.removeObject(forKey: "AppleLanguages")
        }
    }

    // MARK: 언어팩 만들기

    /// 폴더에 `_template.json`(영어 원문 전체, code "xx")과 안내 글을 써 둔다. 밑줄로 시작하는 파일은 읽지 않는다.
    @discardableResult
    func writeTemplate() throws -> URL {
        try FileManager.default.createDirectory(at: userDir, withIntermediateDirectories: true)
        var t = builtins["en"] ?? LanguagePack(code: "en", name: "English", strings: [:])
        t.code = "xx"
        t.name = "Language name in that language"
        t.englishName = "Language name in English"
        t.locale = "xx_XX"
        t.author = ""
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let url = userDir.appendingPathComponent("_template.json")
        try enc.encode(t).write(to: url, options: .atomic)
        let readme = """
        Hwik language packs / 휙 언어팩

        1. Copy _template.json to <code>.json (e.g. ja.json) and translate the "strings" values.
           _template.json을 <코드>.json(예: ja.json)으로 복사해 "strings"의 값을 번역하세요.
        2. Set "code", "name" (in that language), "englishName", "locale" (e.g. ja_JP).
        3. Keep {placeholders} as they are. "key#one" is the singular form used when n = 1.
           {이름} 자리표시는 그대로 두세요. "키#one"은 n이 1일 때 쓰는 단수형입니다.
        4. Missing keys fall back to English, so a partial pack works.
           빠진 키는 영어로 채워지므로 일부만 번역해도 됩니다.
        5. A pack with the code of a built-in language (ko, en) overrides only the keys it has.
           ko.json·en.json으로 넣으면 그 안의 문구만 바꿔 씁니다.
        6. Open Hwik Settings → General → Language to pick it (the list reloads when the window opens).
           휙 설정 → 일반 → 언어에서 고르세요(설정 창을 열 때 다시 읽습니다).
        """
        try readme.write(to: userDir.appendingPathComponent("_README.txt"), atomically: true, encoding: .utf8)
        return url
    }

    // MARK: 앱에 든 팩

    static func loadBuiltin(_ code: String, bundle: Bundle) -> LanguagePack? {
        guard let url = bundle.url(forResource: "lang-\(code)", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(LanguagePack.self, from: data)
    }
}

/// 지금 언어의 글자. 키는 언어팩 JSON의 "strings" 키.
@inline(__always) func L(_ key: String) -> String { L10n.shared.t(key) }
/// `{이름}` 채우기. 값 "n"이 1이면 `키#one`을 먼저 찾는다.
@inline(__always) func L(_ key: String, _ args: [String: Any]) -> String { L10n.shared.t(key, args) }
