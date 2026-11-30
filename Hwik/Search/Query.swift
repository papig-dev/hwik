import Foundation

/// 입력 하나를 여러 형태로 미리 바꿔 둔 것.
struct Query {
    let raw: String
    let text: [Character]          // 소문자 NFC, 앞뒤 공백 제거
    /// 한글이 섞여 있으면 두벌식 키 문자열(소문자). 영어 상태 오타·조합 중 글자 매칭용.
    let keystrokes: [Character]?
    /// 영문자만이면 그대로 키 문자열로 쓸 수 있다(영어 상태로 친 한글 이름).
    let asciiLetters: Bool
    let isChoseong: Bool

    init(_ raw: String) {
        self.raw = raw
        let t = raw.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespaces).lowercased()
        text = Array(t)
        if Hangul.containsHangul(t) {
            keystrokes = Array(Hangul.keystrokes(t).lowercased())
        } else {
            keystrokes = nil
        }
        asciiLetters = !t.isEmpty && t.unicodeScalars.allSatisfy { ($0.value >= 0x61 && $0.value <= 0x7A) || $0 == " " }
        isChoseong = Hangul.isChoseongQuery(t)
    }

    var isEmpty: Bool { text.isEmpty }
}

enum ItemMatcher {
    /// 항목의 모든 키에 대해 가장 좋은 점수. 오타·초성 경로는 조금 깎는다(직접 일치가 이기게).
    static func score(_ q: Query, _ item: SearchItem) -> Int? {
        var best: Int?
        func take(_ s: Int?, _ factor: Double) {
            guard let s else { return }
            let v = Int(Double(s) * factor)
            if v > (best ?? 0) { best = v }
        }
        for t in item.nameTargets {
            take(FuzzyMatcher.score(q.text, t), 1.0)
            // 한글 상태로 친 영어 이름: 초개ㅡㄷ → chrome
            if let k = q.keystrokes { take(FuzzyMatcher.score(k, t), 0.92) }
        }
        // 영어 상태로 친 한글 이름(zkzkdhxhr) / 조합 중인 글자(카카오ㅌ → zkzkdhx)
        let ks: [Character]? = q.keystrokes ?? (q.asciiLetters ? q.text : nil)
        if let ks, ks.count >= 2 {
            for t in item.keystrokeTargets { take(FuzzyMatcher.score(ks, t, mode: .contiguous), 0.9) }
        }
        if q.isChoseong {
            for t in item.choseongTargets { take(FuzzyMatcher.score(q.text, t, mode: .contiguous), 0.95) }
        }
        return best
    }
}
