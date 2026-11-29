import Foundation

/// 클립보드 기록 → 결과 줄.
enum ClipResults {
    static func make(_ store: ClipStore, query: String, now: Date = Date()) -> [SearchResult] {
        store.recent(matching: query, limit: 100).enumerated().map { i, clip in
            SearchResult(id: "clip:\(clip.id)", title: title(clip), subtitle: subtitle(clip, now: now),
                         icon: icon(clip, store: store), action: .clip(clip.id), score: 1000 - i)
        }
    }

    /// 첫 줄(공백 정리, 최대 120자). 파일은 파일 이름들.
    static func title(_ clip: ClipStore.Clip) -> String {
        switch clip.kind {
        case .files:
            let names = clip.filePaths.map { ($0 as NSString).lastPathComponent }
            return names.count > 1 ? L("clip.files_more", ["first": names[0], "n": names.count - 1]) : (names.first ?? L("kind.file"))
        case .image:
            return imageSize(clip).map { L("clip.image", ["size": $0]) } ?? clip.text
        case .text:
            let line = clip.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? clip.text
            let collapsed = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
            let lines = clip.text.split(whereSeparator: \.isNewline).count
            let t = collapsed.count > 120 ? String(collapsed.prefix(120)) + "…" : collapsed
            return lines > 1 ? L("clip.title_lines", ["text": t, "n": lines]) : t
        }
    }

    /// 이미지 기록의 글("이미지 1200×800" — 기록할 때 언어로 저장됨)에서 크기만
    static func imageSize(_ clip: ClipStore.Clip) -> String? {
        clip.text.range(of: #"\d+×\d+"#, options: .regularExpression).map { String(clip.text[$0]) }
    }

    static func subtitle(_ clip: ClipStore.Clip, now: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = L10n.shared.locale
        f.unitsStyle = .short
        let when = now.timeIntervalSince(clip.lastUsed) < 5 ? L("clip.just_now") : f.localizedString(for: clip.lastUsed, relativeTo: now)
        var parts = [when]
        if clip.isPinned { parts.insert(L("clip.pinned_badge"), at: 0) }
        if let src = clip.sourceName { parts.insert(src, at: 0) }
        if clip.kind == .files, let first = clip.filePaths.first {
            parts.append((first as NSString).deletingLastPathComponent.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
        }
        return parts.joined(separator: " · ")
    }

    static func icon(_ clip: ClipStore.Clip, store: ClipStore) -> SearchResult.Icon {
        switch clip.kind {
        case .text: return .tile("text.alignleft", .graphite)
        case .image: return store.imageURL(clip).map { .image($0.path) } ?? .tile("photo", .graphite)
        case .files: return clip.filePaths.first.map { .file($0) } ?? .tile("doc", .graphite)
        }
    }
}
