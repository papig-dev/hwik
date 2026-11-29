import Foundation

/// 한글 검색 보조: 초성 추출, 두벌식 자판 키 문자열 변환.
///
/// 핵심 아이디어: 한글을 "두벌식에서 누른 키" 문자열로 바꾸면
/// - 한글 상태로 친 영어 이름(`초개ㅡㄷ` → `chrome`)
/// - 영어 상태로 친 한글 이름(`zkzkdhxhr` ↔ 카카오톡의 키 문자열 `zkzkdhxhr`)
/// - 조합 중인 글자(`카카오ㅌ` → `zkzkdhx`, 카카오톡 키 문자열의 앞부분)
/// 를 모두 같은 공간에서 앞부분 비교로 찾을 수 있다. 영→한 조합 오토마타가 필요 없다.
enum Hangul {
    static let syllableBase: UInt32 = 0xAC00
    static let syllableLast: UInt32 = 0xD7A3

    static let choseong: [Character] = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ")
    static let jungseong: [Character] = Array("ㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ")
    /// 0번은 받침 없음.
    static let jongseong: [Character?] = [nil] + Array("ㄱㄲㄳㄴㄵㄶㄷㄹㄺㄻㄼㄽㄾㄿㅀㅁㅂㅄㅅㅆㅇㅈㅊㅋㅌㅍㅎ").map { Optional($0) }

    /// 호환 자모 → 두벌식 키. 겹자음·겹모음은 두 키.
    static let keys: [Character: String] = [
        "ㄱ": "r", "ㄲ": "R", "ㄴ": "s", "ㄷ": "e", "ㄸ": "E", "ㄹ": "f", "ㅁ": "a", "ㅂ": "q", "ㅃ": "Q",
        "ㅅ": "t", "ㅆ": "T", "ㅇ": "d", "ㅈ": "w", "ㅉ": "W", "ㅊ": "c", "ㅋ": "z", "ㅌ": "x", "ㅍ": "v", "ㅎ": "g",
        "ㅏ": "k", "ㅐ": "o", "ㅑ": "i", "ㅒ": "O", "ㅓ": "j", "ㅔ": "p", "ㅕ": "u", "ㅖ": "P", "ㅗ": "h",
        "ㅘ": "hk", "ㅙ": "ho", "ㅚ": "hl", "ㅛ": "y", "ㅜ": "n", "ㅝ": "nj", "ㅞ": "np", "ㅟ": "nl",
        "ㅠ": "b", "ㅡ": "m", "ㅢ": "ml", "ㅣ": "l",
        "ㄳ": "rt", "ㄵ": "sw", "ㄶ": "sg", "ㄺ": "fr", "ㄻ": "fa", "ㄼ": "fq", "ㄽ": "ft", "ㄾ": "fx",
        "ㄿ": "fv", "ㅀ": "fg", "ㅄ": "qt",
    ]

    struct Syllable {
        let cho: Character
        let jung: Character
        let jong: Character?
    }

    static func decompose(_ scalar: Unicode.Scalar) -> Syllable? {
        let v = scalar.value
        guard v >= syllableBase, v <= syllableLast else { return nil }
        let i = Int(v - syllableBase)
        return Syllable(cho: choseong[i / 588], jung: jungseong[(i % 588) / 28], jong: jongseong[i % 28])
    }

    static func isSyllable(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value >= syllableBase && scalar.value <= syllableLast
    }

    /// 호환 자모(ㄱ~ㅣ, U+3131–3163)
    static func isCompatJamo(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value >= 0x3131 && scalar.value <= 0x3163
    }

    /// 호환 자음(ㄱ~ㅎ, U+3131–314E)
    static func isCompatConsonant(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value >= 0x3131 && scalar.value <= 0x314E
    }

    static func containsHangul(_ s: String) -> Bool {
        s.unicodeScalars.contains { isSyllable($0) || isCompatJamo($0) }
    }

    /// 입력이 초성(자음)만으로 이뤄졌는가. 공백은 허용. 예: "ㅋㅋㅇㅌ"
    static func isChoseongQuery(_ s: String) -> Bool {
        var sawConsonant = false
        for u in s.unicodeScalars {
            if isCompatConsonant(u) { sawConsonant = true } else if u != " " { return false }
        }
        return sawConsonant
    }

    /// 음절은 초성으로, 나머지 글자는 그대로. "카카오톡" → "ㅋㅋㅇㅌ"
    static func choseongString(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in s.unicodeScalars {
            if let syl = decompose(u) {
                out.append(contentsOf: syl.cho.unicodeScalars)
            } else {
                out.append(u)
            }
        }
        return String(out)
    }

    /// 두벌식으로 이 글을 칠 때 누르는 키. 한글이 아닌 글자는 그대로.
    /// "카카오톡" → "zkzkdhxhr", "초개ㅡㄷ" → "chrome", "쪽뷰" → "Whrqb"
    static func keystrokes(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.unicodeScalars.count * 2)
        for u in s.unicodeScalars {
            if let syl = decompose(u) {
                out += keys[syl.cho] ?? ""
                out += keys[syl.jung] ?? ""
                if let jong = syl.jong { out += keys[jong] ?? "" }
            } else if isCompatJamo(u), let k = keys[Character(u)] {
                out += k
            } else {
                out.unicodeScalars.append(u)
            }
        }
        return out
    }
}
