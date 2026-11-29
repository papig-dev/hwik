import Foundation

/// 비교 대상 하나를 미리 소문자·단어 경계로 쪼개 둔 것(검색할 때마다 다시 계산하지 않게).
struct MatchTarget {
    let text: String
    let chars: [Character]      // 소문자
    let boundaries: [Bool]      // 단어 시작 위치

    init(_ original: String) {
        let s = original.precomposedStringWithCanonicalMapping
        text = s.lowercased()
        let orig = Array(s)
        var lower: [Character] = []
        var bounds: [Bool] = []
        lower.reserveCapacity(orig.count)
        for (i, ch) in orig.enumerated() {
            let lc = Character(String(ch).lowercased())
            lower.append(lc)
            if i == 0 {
                bounds.append(true)
            } else {
                let prev = orig[i - 1]
                let afterSeparator = !(prev.isLetter || prev.isNumber)
                let camel = ch.isUppercase && prev.isLowercase
                let digitStart = ch.isNumber && !prev.isNumber
                bounds.append((afterSeparator || camel || digitStart) && (ch.isLetter || ch.isNumber))
            }
        }
        // 소문자화로 글자 수가 바뀌는 드문 경우(İ 등)는 경계 정보를 버리고 단순 비교만
        if lower.count != bounds.count { bounds = Array(repeating: false, count: lower.count) }
        chars = lower
        boundaries = bounds
    }
}

/// 점수: 클수록 좋음. 일치 안 하면 nil.
/// 정확히 같음 > 앞부분 > 단어 앞부분 > 부분 문자열 > 머리글자·띄엄띄엄(subsequence)
enum FuzzyMatcher {
    enum Mode {
        /// 띄엄띄엄 일치까지 허용(이름)
        case full
        /// 앞부분·단어 앞부분·부분 문자열만(키 문자열·초성 — 띄엄띄엄은 잡음이 너무 많다)
        case contiguous
    }

    static func score(_ query: [Character], _ t: MatchTarget, mode: Mode = .full) -> Int? {
        guard !query.isEmpty, query.count <= t.chars.count else { return nil }
        let n = t.chars.count, m = query.count

        if n == m, t.chars == query { return 1000 }
        if t.chars.starts(with: query) {
            return 900 - min(100, n - m)               // 짧은 이름일수록 위
        }
        // 단어 앞부분: "studio" → "Visual Studio Code"
        var substringAt: Int?
        var i = 0
        while i + m <= n {
            if t.chars[i] == query[0], t.chars[i..<(i + m)].elementsEqual(query) {
                if t.boundaries[i] { return 750 - min(50, i) }
                if substringAt == nil { substringAt = i }
            }
            i += 1
        }
        if let at = substringAt { return 500 - min(100, at) }
        guard mode == .full, m >= 2 else { return nil }
        return subsequenceScore(query, t)
    }

    /// 띄엄띄엄 일치. 단어 시작에 맞으면 가산, 사이가 벌어지면 감점. 최대 450 미만.
    /// "vsc" → "Visual Studio Code"(머리글자) 가 높게 나온다.
    private static func subsequenceScore(_ q: [Character], _ t: MatchTarget) -> Int? {
        var qi = 0
        var score = 200
        var last = -1
        var boundaryHits = 0
        for (ti, ch) in t.chars.enumerated() where qi < q.count {
            guard ch == q[qi] else { continue }
            // 같은 글자가 나중에 단어 시작에 또 있으면 그쪽을 쓰는 게 낫지만, 단순 탐욕으로 충분
            if t.boundaries[ti] { boundaryHits += 1; score += 30 }
            if last >= 0 { score -= min(15, ti - last - 1) * 2 } else { score -= min(20, ti) }
            last = ti
            qi += 1
        }
        guard qi == q.count else { return nil }
        if boundaryHits == q.count { score += 120 }   // 완전한 머리글자
        return min(449, max(1, score))
    }
}
