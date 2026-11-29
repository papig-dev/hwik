import AppKit
import Carbon.HIToolbox

/// 창 배치 명령. 기본 단축키는 Rectangle 기본값과 같다(⌃⌥ + 화살표/U I J K/↩/C/⌫).
enum WindowAction: String, CaseIterable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case maximize, center
    case nextDisplay, previousDisplay
    case restore

    /// 언어팩 키: window.<rawValue>, 검색용 다른 이름은 window.<rawValue>.aliases
    var title: String { L("window.\(rawValue)") }

    /// 검색용 이름(모든 언어팩의 이름 + 다른 이름 — 한국어 UI에서도 "left"로 찾게)
    var names: [String] {
        L10n.shared.searchNames("window.\(rawValue)")
            + L10n.shared.allValues("window.generic").flatMap { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
    }

    var symbol: String {
        switch self {
        case .leftHalf: return "rectangle.lefthalf.filled"
        case .rightHalf: return "rectangle.righthalf.filled"
        case .topHalf: return "rectangle.tophalf.filled"
        case .bottomHalf: return "rectangle.bottomhalf.filled"
        case .topLeft: return "rectangle.inset.topleft.filled"
        case .topRight: return "rectangle.inset.topright.filled"
        case .bottomLeft: return "rectangle.inset.bottomleft.filled"
        case .bottomRight: return "rectangle.inset.bottomright.filled"
        case .maximize: return "rectangle.inset.filled"
        case .center: return "rectangle.center.inset.filled"
        case .nextDisplay: return "rectangle.portrait.and.arrow.right"
        case .previousDisplay: return "rectangle.portrait.and.arrow.forward"
        case .restore: return "arrow.uturn.backward"
        }
    }

    /// Rectangle 기본 단축키(사용자가 쓰던 것: ⌃⌥←로 왼쪽 절반)
    var defaultHotKey: HotKeySpec {
        switch self {
        case .leftHalf: return HotKeySpec(keyCode: kVK_LeftArrow, modifiers: [.control, .option])
        case .rightHalf: return HotKeySpec(keyCode: kVK_RightArrow, modifiers: [.control, .option])
        case .topHalf: return HotKeySpec(keyCode: kVK_UpArrow, modifiers: [.control, .option])
        case .bottomHalf: return HotKeySpec(keyCode: kVK_DownArrow, modifiers: [.control, .option])
        case .topLeft: return HotKeySpec(keyCode: kVK_ANSI_U, modifiers: [.control, .option])
        case .topRight: return HotKeySpec(keyCode: kVK_ANSI_I, modifiers: [.control, .option])
        case .bottomLeft: return HotKeySpec(keyCode: kVK_ANSI_J, modifiers: [.control, .option])
        case .bottomRight: return HotKeySpec(keyCode: kVK_ANSI_K, modifiers: [.control, .option])
        case .maximize: return HotKeySpec(keyCode: kVK_Return, modifiers: [.control, .option])
        case .center: return HotKeySpec(keyCode: kVK_ANSI_C, modifiers: [.control, .option])
        case .nextDisplay: return HotKeySpec(keyCode: kVK_RightArrow, modifiers: [.control, .option, .command])
        case .previousDisplay: return HotKeySpec(keyCode: kVK_LeftArrow, modifiers: [.control, .option, .command])
        case .restore: return HotKeySpec(keyCode: kVK_Delete, modifiers: [.control, .option])
        }
    }
}

/// 창 위치 계산(순수 함수, Cocoa 좌표 = 왼쪽 아래 원점). 화면 접근 없이 테스트한다.
enum WindowGeometry {
    /// 같은 명령을 다시 누르면 1/2 → 2/3 → 1/3 → 1/2 …(Rectangle과 같은 순환)
    static let cycle: [CGFloat] = [1.0 / 2, 2.0 / 3, 1.0 / 3]

    static func target(_ action: WindowAction, window w: CGRect, screen s: CGRect) -> CGRect? {
        switch action {
        case .leftHalf:
            let f = fraction(next: w, screen: s) { k in CGRect(x: s.minX, y: s.minY, width: s.width * k, height: s.height) }
            return CGRect(x: s.minX, y: s.minY, width: s.width * f, height: s.height).integral
        case .rightHalf:
            let f = fraction(next: w, screen: s) { k in CGRect(x: s.maxX - s.width * k, y: s.minY, width: s.width * k, height: s.height) }
            return CGRect(x: s.maxX - s.width * f, y: s.minY, width: s.width * f, height: s.height).integral
        case .topHalf:
            let f = fraction(next: w, screen: s) { k in CGRect(x: s.minX, y: s.maxY - s.height * k, width: s.width, height: s.height * k) }
            return CGRect(x: s.minX, y: s.maxY - s.height * f, width: s.width, height: s.height * f).integral
        case .bottomHalf:
            let f = fraction(next: w, screen: s) { k in CGRect(x: s.minX, y: s.minY, width: s.width, height: s.height * k) }
            return CGRect(x: s.minX, y: s.minY, width: s.width, height: s.height * f).integral
        case .topLeft:
            return CGRect(x: s.minX, y: s.midY, width: s.width / 2, height: s.height / 2).integral
        case .topRight:
            return CGRect(x: s.midX, y: s.midY, width: s.width / 2, height: s.height / 2).integral
        case .bottomLeft:
            return CGRect(x: s.minX, y: s.minY, width: s.width / 2, height: s.height / 2).integral
        case .bottomRight:
            return CGRect(x: s.midX, y: s.minY, width: s.width / 2, height: s.height / 2).integral
        case .maximize:
            return s.integral
        case .center:
            let size = CGSize(width: min(w.width, s.width), height: min(w.height, s.height))
            return CGRect(x: s.midX - size.width / 2, y: s.midY - size.height / 2, width: size.width, height: size.height).integral
        case .nextDisplay, .previousDisplay, .restore:
            return nil      // 화면 목록·기억한 위치가 필요(WindowManager에서)
        }
    }

    /// 지금 창이 순환 단계 i에 있으면 i+1, 아니면 첫 단계(1/2)
    private static func fraction(next w: CGRect, screen s: CGRect, rect: (CGFloat) -> CGRect) -> CGFloat {
        for (i, k) in cycle.enumerated() where approximatelyEqual(w, rect(k)) {
            return cycle[(i + 1) % cycle.count]
        }
        return cycle[0]
    }

    /// 앱이 크기를 몇 pt 단위로 맞추는 경우(터미널 등)가 있어 넉넉히 비교
    static func approximatelyEqual(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 12) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }

    /// 다른 화면으로 옮길 때 화면 안에서의 상대 위치·비율을 유지(넘치면 줄임)
    static func move(_ w: CGRect, from a: CGRect, to b: CGRect) -> CGRect {
        guard a.width > 0, a.height > 0 else { return w }
        let rx = (w.minX - a.minX) / a.width, ry = (w.minY - a.minY) / a.height
        let rw = w.width / a.width, rh = w.height / a.height
        var r = CGRect(x: b.minX + rx * b.width, y: b.minY + ry * b.height, width: rw * b.width, height: rh * b.height)
        r.size.width = min(r.width, b.width)
        r.size.height = min(r.height, b.height)
        r.origin.x = min(max(r.minX, b.minX), b.maxX - r.width)
        r.origin.y = min(max(r.minY, b.minY), b.maxY - r.height)
        return r.integral
    }

    /// 창과 가장 많이 겹치는 화면(없으면 중심이 가장 가까운 화면)
    static func screenIndex(for w: CGRect, screens: [CGRect]) -> Int? {
        guard !screens.isEmpty else { return nil }
        var best = 0, bestArea: CGFloat = -1
        for (i, s) in screens.enumerated() {
            let inter = s.intersection(w)
            let area = inter.isNull ? 0 : inter.width * inter.height
            if area > bestArea { best = i; bestArea = area }
        }
        if bestArea > 0 { return best }
        let c = CGPoint(x: w.midX, y: w.midY)
        return screens.indices.min { hypot(screens[$0].midX - c.x, screens[$0].midY - c.y) < hypot(screens[$1].midX - c.x, screens[$1].midY - c.y) }
    }

    /// 손쉬운 사용 API 좌표(주 화면 왼쪽 위 원점, y 아래로) ↔ Cocoa 좌표(왼쪽 아래 원점, y 위로)
    static func flip(_ r: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }
}
