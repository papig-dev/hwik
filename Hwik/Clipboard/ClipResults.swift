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
            // 본문 전체를 쪼개지 않는다(최대 2MB 글이면 입력할 때마다 멈춤): 첫 줄은 앞부분에서, 줄 수는 한 번 훑어서
            let head = clip.text.prefix(ClipStore.listPrefix)
            let line = head.split(whereSeparator: \.isNewline).first ?? head
            let collapsed = line.prefix(1000).split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
            let lines = clip.lineCount ?? lineCount(clip.text)
            let t = collapsed.count > 120 ? String(collapsed.prefix(120)) + "…" : collapsed
            return lines > 1 ? L("clip.title_lines", ["text": t, "n": lines]) : t
        }
    }

    /// 줄 수: 앞뒤 공백 줄을 뺀 범위의 줄바꿈 수 + 1(빈 글은 0). ClipStore 목록의 SQL과 같은 규칙. 바이트로 한 번만 훑는다.
    static func lineCount(_ s: String) -> Int {
        var lines = 0, pending = 0, started = false
        for b in s.utf8 {
            switch b {
            case 0x0A: if started { pending += 1 }
            case 0x0D, 0x20, 0x09: break
            default:
                if !started { started = true; lines = 1 }
                lines += pending
                pending = 0
            }
        }
        return lines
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
