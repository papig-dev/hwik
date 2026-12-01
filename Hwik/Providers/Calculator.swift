import Foundation

/// 자체 수식 계산기. NSExpression은 잘못된 입력에 예외로 죽어서 쓰지 않는다.
/// 지원: + - * / ^ ( ), × ÷ −, 단항 부호, 소수, 숫자 속 쉼표(1,000), sqrt sin cos tan log ln abs, pi e
enum Calculator {
    struct Result: Equatable {
        let value: Double
        /// 화면용(천 단위 쉼표)
        let display: String
        /// 복사용(쉼표 없음)
        let plain: String
    }

    /// 수식처럼 보이고 끝까지 읽히면 결과. 숫자 하나("2026")나 연산 없는 입력은 nil.
    static func evaluate(_ input: String) -> Result? {
        let s = input.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, s.count <= 200, s.contains(where: \.isNumber) else { return nil }
        var p = Parser(s)
        guard let tokens = p.tokenize(), tokens.contains(where: \.isOperation) else { return nil }
        var e = Evaluator(tokens: tokens)
        guard let v = e.parse(), v.isFinite else { return nil }
        return Result(value: v, display: format(v, grouping: true), plain: format(v, grouping: false))
    }

    /// 화면용 식: 2*(3+4)/7 → 2 × (3 + 4) ÷ 7
    static func pretty(_ input: String) -> String {
        var out = ""
        let chars = Array(input.trimmingCharacters(in: .whitespaces).filter { $0 != " " })
        var prev: Character = " "
        for (i, ch) in chars.enumerated() {
            let next: Character = i + 1 < chars.count ? chars[i + 1] : " "
            switch ch {
            case "*", "×": out += " × "
            case "x" where (prev.isNumber || prev == ")") && (next.isNumber || next == "("): out += " × "   // 3x4 = 곱하기
            case "/", "÷": out += " ÷ "
            case "+": out += " + "
            case "-", "−":
                // 단항 부호(맨 앞, 여는 괄호·연산자 뒤)는 붙여 쓴다
                if "(+-*/×÷^ ".contains(prev) { out += "−" } else { out += " − " }
            case "^": out += "^"
            default: out.append(ch)
            }
            prev = ch
        }
        return out.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
    }

    static func format(_ v: Double, grouping: Bool) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.usesGroupingSeparator = grouping
        f.groupingSeparator = ","
        f.groupingSize = 3
        // 2^53까지의 정수는 정확하므로 그대로 보인다(예전엔 1e15부터 지수 표기라 999999999999999*9가 "9E+015"로 뭉개짐).
        // 1e15를 넘는 소수는 소수점 아래가 부동소수 잡음이라 지수 표기.
        let wholeAndExact = v == v.rounded() && abs(v) < 9_007_199_254_740_992
        if (abs(v) >= 1e15 && !wholeAndExact) || (abs(v) < 1e-6 && v != 0) {
            f.numberStyle = .scientific
            f.maximumSignificantDigits = 12
            f.usesSignificantDigits = true
            let r = f.string(from: NSNumber(value: v)) ?? "\(v)"
            // "1.5E+020" → "1.5e+20"(지수 앞 0 빼기, 붙여넣어도 대부분 프로그램이 읽는 꼴)
            return r.replacingOccurrences(of: #"E([+-])0*(\d)"#, with: "e$1$2", options: .regularExpression)
        }
        f.numberStyle = .decimal
        f.maximumFractionDigits = 10
        f.minimumFractionDigits = 0
        let r = f.string(from: NSNumber(value: v)) ?? "\(v)"
        return r == "-0" ? "0" : r
    }

    enum Token: Equatable {
        case number(Double)
        case op(Character)          // + - * / ^
        case lparen, rparen
        case function(String)
        case constant(Double)

        var isOperation: Bool {
            switch self {
            case .op, .function: return true
            default: return false
            }
        }
    }

    struct Parser {
        let chars: [Character]
        var i = 0
        init(_ s: String) { chars = Array(s.lowercased()) }

        static let functions: Set<String> = ["sqrt", "sin", "cos", "tan", "log", "ln", "abs"]
        static let constants: [String: Double] = ["pi": .pi, "π": .pi, "e": M_E]

        mutating func tokenize() -> [Token]? {
            var out: [Token] = []
            while i < chars.count {
                let c = chars[i]
                if c == " " { i += 1; continue }
                if c.isNumber || c == "." {
                    var num = ""
                    while i < chars.count {
                        let d = chars[i]
                        if d.isNumber || d == "." {
                            num.append(d); i += 1
                        } else if d == ",", isThousandsComma(at: i) {
                            i += 1                          // 1,000 의 쉼표는 건너뜀
                        } else { break }
                    }
                    guard num.filter({ $0 == "." }).count <= 1, let v = Double(num) else { return nil }
                    out.append(.number(v))
                    continue
                }
                switch c {
                case "+": out.append(.op("+"))
                case "-", "−": out.append(.op("-"))
                case "*", "×": out.append(.op("*"))
                case "x" where isMultiplyX(at: i): out.append(.op("*"))
                case "/", "÷": out.append(.op("/"))
                case "^": out.append(.op("^"))
                case "(": out.append(.lparen)
                case ")": out.append(.rparen)
                case "π": out.append(.constant(.pi))
                default:
                    guard c.isLetter else { return nil }
                    var word = ""
                    while i < chars.count, chars[i].isLetter { word.append(chars[i]); i += 1 }
                    if Self.functions.contains(word) { out.append(.function(word)) }
                    else if let k = Self.constants[word] { out.append(.constant(k)) }
                    else { return nil }
                    continue
                }
                i += 1
            }
            return out
        }

        /// "1,000"처럼 쉼표 뒤가 숫자 정확히 3개일 때만 천 단위 쉼표.
        private func isThousandsComma(at idx: Int) -> Bool {
            let next = chars[(idx + 1)..<min(chars.count, idx + 4)]
            guard next.count == 3, next.allSatisfy(\.isNumber) else { return false }
            return idx + 4 >= chars.count || !chars[idx + 4].isNumber
        }

        /// "3x4" 의 x 는 곱하기. 숫자 사이에서만.
        private func isMultiplyX(at idx: Int) -> Bool {
            guard idx > 0, idx + 1 < chars.count else { return false }
            let prev = chars[idx - 1], next = chars[idx + 1]
            return (prev.isNumber || prev == ")" || prev == " ") && (next.isNumber || next == "(" || next == " ")
        }
    }

    /// 재귀 하강: expr = term (+|- term)* ; term = unary (*|/ unary)* ;
    /// unary = (+|-) unary | power ; power = primary (^ unary)? (오른쪽 결합)
    struct Evaluator {
        let tokens: [Token]
        var i = 0
        var depth = 0

        mutating func parse() -> Double? {
            guard let v = expr(), i == tokens.count else { return nil }
            return v
        }

        private var peek: Token? { i < tokens.count ? tokens[i] : nil }

        private mutating func expr() -> Double? {
            guard var v = term() else { return nil }
            while case .op(let o)? = peek, o == "+" || o == "-" {
                i += 1
                guard let r = term() else { return nil }
                v = o == "+" ? v + r : v - r
            }
            return v
        }

        private mutating func term() -> Double? {
            guard var v = unary() else { return nil }
            while case .op(let o)? = peek, o == "*" || o == "/" {
                i += 1
                guard let r = unary() else { return nil }
                if o == "/" {
                    guard r != 0 else { return nil }
                    v /= r
                } else { v *= r }
            }
            return v
        }

        /// 단항 부호는 거듭제곱보다 약하다: -2^2 = -(2^2) = -4
        private mutating func unary() -> Double? {
            depth += 1
            defer { depth -= 1 }
            guard depth < 200 else { return nil }      // "-----…" 깊은 재귀 방지
            if case .op(let o)? = peek, o == "-" || o == "+" {
                i += 1
                guard let v = unary() else { return nil }
                return o == "-" ? -v : v
            }
            return power()
        }

        /// 오른쪽 결합, 지수에는 부호 허용: 2^3^2 = 2^9, 2^-1 = 0.5
        private mutating func power() -> Double? {
            guard let base = primary() else { return nil }
            if case .op("^")? = peek {
                i += 1
                guard let ex = unary() else { return nil }
                return pow(base, ex)
            }
            return base
        }

        private mutating func primary() -> Double? {
            depth += 1
            defer { depth -= 1 }
            guard depth < 200, let t = peek else { return nil }
            switch t {
            case .number(let v), .constant(let v):
                i += 1
                return v
            case .lparen:
                i += 1
                guard let v = expr(), peek == .rparen else { return nil }
                i += 1
                return v
            case .function(let name):
                i += 1
                guard peek == .lparen else { return nil }
                i += 1
                guard let a = expr(), peek == .rparen else { return nil }
                i += 1
                switch name {
                case "sqrt": return a >= 0 ? a.squareRoot() : nil
                case "sin": return sin(a)
                case "cos": return cos(a)
                case "tan": return tan(a)
                case "log": return a > 0 ? log10(a) : nil
                case "ln": return a > 0 ? log(a) : nil
                case "abs": return abs(a)
                default: return nil
                }
            default:
                return nil
            }
        }
    }
}
