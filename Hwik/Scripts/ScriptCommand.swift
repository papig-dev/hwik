import Foundation

/// ~/.config/hwik/scripts 의 스크립트 하나. 파일 맨 위 주석으로 정의한다.
///
///     #!/bin/bash
///     # @hwik.title    k8s 실습 VM 4칸
///     # @hwik.keyword  k8s
///     # @hwik.mode     silent          # silent | copy | paste | list
///     # @hwik.argument required        # none | optional | required
///     # @hwik.placeholder 보낼 명령
///     # @hwik.icon     server.rack     # SF Symbol
///     # @hwik.subtitle Ghostty 2x2 + ssh
///
/// 주석 기호는 #, //, -- 모두 된다. @hwik.title이 없으면 파일 이름.
struct ScriptCommand: Equatable {
    enum Mode: String { case silent, copy, paste, list }
    enum Argument: String { case none, optional, required }

    let url: URL
    let title: String
    let keyword: String?
    let mode: Mode
    let argument: Argument
    let placeholder: String
    let symbol: String
    let subtitle: String

    var id: String { "hwik:script." + url.lastPathComponent }

    /// 앞부분(최대 60줄)의 @hwik.* 주석을 읽는다. 스크립트가 아니면(숨김·백업 파일) nil.
    static func parse(_ url: URL, text: String) -> ScriptCommand? {
        let name = url.lastPathComponent
        guard !name.hasPrefix("."), !name.hasSuffix("~"), !name.hasSuffix(".md"), !name.hasSuffix(".json") else { return nil }
        var meta: [String: String] = [:]
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false).prefix(60) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let r = line.range(of: "@hwik.") else { continue }
            let prefix = line[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
            guard ["#", "//", "--"].contains(prefix) else { continue }
            let rest = line[r.upperBound...]
            let parts = rest.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard let key = parts.first else { continue }
            var value = parts.count > 1 ? String(parts[1]) : ""
            if let hash = value.range(of: "  #") { value = String(value[..<hash.lowerBound]) }   // 뒤 설명 주석
            meta[String(key).lowercased()] = value.trimmingCharacters(in: .whitespaces)
        }
        let base = url.deletingPathExtension().lastPathComponent
        let mode = Mode(rawValue: (meta["mode"] ?? "").lowercased()) ?? .silent
        return ScriptCommand(
            url: url,
            title: meta["title"].flatMap { $0.isEmpty ? nil : $0 } ?? base,
            keyword: meta["keyword"].flatMap { $0.isEmpty ? nil : $0.lowercased() },
            mode: mode,
            argument: Argument(rawValue: (meta["argument"] ?? "").lowercased()) ?? (mode == .list ? .optional : .none),
            placeholder: meta["placeholder"] ?? "",
            symbol: meta["icon"].flatMap { $0.isEmpty ? nil : $0 } ?? "terminal",
            subtitle: meta["subtitle"] ?? ""
        )
    }

    /// 런처 입력이 "키워드 인자…"이면 인자. 키워드만 쳤으면 ""(공백 뒤가 빔), 아니면 nil.
    func argument(fromLauncherInput text: String) -> String? {
        guard let kw = keyword else { return nil }
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.lowercased() == kw { return "" }
        guard text.lowercased().hasPrefix(kw + " ") else { return nil }
        return String(text.dropFirst(kw.count + 1)).trimmingCharacters(in: .whitespaces)
    }
}

/// Alfred Script Filter JSON: {"items":[{"title","subtitle","arg","uid","valid","icon":{"path"}}]}
struct ScriptFilterItem: Equatable {
    let title: String
    let subtitle: String
    let arg: String?
    let valid: Bool
    let iconPath: String?

    static func parse(_ data: Data) -> [ScriptFilterItem]? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = obj["items"] as? [[String: Any]] else { return nil }
        return items.compactMap { d in
            guard let title = d["title"] as? String else { return nil }
            var arg: String?
            if let s = d["arg"] as? String { arg = s }
            else if let arr = d["arg"] as? [String] { arg = arr.joined(separator: "\n") }
            else if let n = d["arg"] as? NSNumber { arg = n.stringValue }
            let icon = (d["icon"] as? [String: Any])?["path"] as? String
            return ScriptFilterItem(title: title, subtitle: d["subtitle"] as? String ?? "", arg: arg,
                                    valid: (d["valid"] as? Bool) ?? true, iconPath: icon)
        }
    }

    /// ↩ 기본 동작: URL·파일 경로면 열기, 아니면 복사
    var opensSomething: Bool {
        guard let a = arg else { return false }
        if let u = URL(string: a), let scheme = u.scheme, ["http", "https", "file", "mailto", "ssh", "x-apple.systempreferences"].contains(scheme) { return true }
        return a.hasPrefix("/") || a.hasPrefix("~/")
    }
}
