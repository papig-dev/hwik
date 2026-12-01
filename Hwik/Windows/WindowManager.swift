import AppKit
import ApplicationServices
import os

/// 앞 앱의 포커스 창을 손쉬운 사용 API로 옮긴다.
final class WindowManager {
    enum Failure: Error, Equatable {
        case notTrusted          // 손쉬운 사용 권한 없음
        case noWindow            // 앞 앱에 포커스 창이 없음(또는 휙 자신)
        case notMovable
    }

    private let log = Logger(subsystem: "dev.papig.hwik", category: "windows")
    /// "원래대로"용: 창마다 마지막으로 휙이 옮기기 전 위치(Cocoa 좌표)
    private var previousFrames: [WindowKey: CGRect] = [:]

    private struct WindowKey: Hashable {
        let pid: pid_t
        let hash: CFHashCode
    }

    @discardableResult
    func perform(_ action: WindowAction) -> Result<Void, Failure> {
        guard AXIsProcessTrusted() else {
            log.info("\(action.rawValue, privacy: .public): no accessibility permission")
            return .failure(.notTrusted)
        }
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier,
              let window = Self.focusedWindow(pid: app.processIdentifier),
              let axFrame = Self.frame(of: window)
        else {
            log.info("\(action.rawValue, privacy: .public): no focused window in \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?", privacy: .public)")
            return .failure(.noWindow)
        }

        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let current = WindowGeometry.flip(axFrame, primaryHeight: primaryHeight)
        let screens = NSScreen.screens.map(\.visibleFrame)
        guard let si = WindowGeometry.screenIndex(for: current, screens: screens) else { return .failure(.noWindow) }
        let key = WindowKey(pid: app.processIdentifier, hash: CFHash(window))

        let target: CGRect
        switch action {
        case .restore:
            guard let prev = previousFrames[key] else { return .success(()) }
            target = prev
        case .nextDisplay, .previousDisplay:
            guard screens.count > 1 else { return .success(()) }
            // 화면을 왼쪽→오른쪽 순으로 정렬해 다음/이전
            let order = screens.indices.sorted { screens[$0].minX < screens[$1].minX }
            let pos = order.firstIndex(of: si) ?? 0
            let step = action == .nextDisplay ? 1 : order.count - 1
            target = WindowGeometry.move(current, from: screens[si], to: screens[order[(pos + step) % order.count]])
        default:
            guard let t = WindowGeometry.target(action, window: current, screen: screens[si]) else { return .success(()) }
            target = t
        }

        if action != .restore { previousFrames[key] = current } else { previousFrames[key] = nil }
        let ok = Self.setFrame(window, app: AXUIElementCreateApplication(app.processIdentifier),
                               WindowGeometry.flip(target, primaryHeight: primaryHeight))
        log.info("\(action.rawValue, privacy: .public): \(app.bundleIdentifier ?? "?", privacy: .public) \(ok ? "ok" : "failed", privacy: .public)")
        return ok ? .success(()) : .failure(.notMovable)
    }

    // MARK: 손쉬운 사용 API

    /// 앞 앱이 멈춰 있으면 AX 호출 하나가 기본 약 6초씩 막힌다(창 명령 한 번에 여러 번 → 휙 전체가 멈춤).
    /// 시스템 전체 요소에 걸면 휙의 모든 AX 호출에 적용된다.
    private static let shortMessagingTimeout: Void = {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1.0)
    }()

    static func focusedWindow(pid: pid_t) -> AXUIElement? {
        _ = shortMessagingTimeout
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return (value as! AXUIElement)
    }

    /// AX 좌표(왼쪽 위 원점)
    static func frame(of window: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?, sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef
        else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(posRef as! AXValue, .cgPoint, &p), AXValueGetValue(sizeRef as! AXValue, .cgSize, &s) else { return nil }
        return CGRect(origin: p, size: s)
    }

    /// 크기 → 위치 → 크기 순(화면 경계 때문에 앱이 크기를 깎는 경우를 피함).
    /// AXEnhancedUserInterface가 켜진 앱(VoiceOver 등)은 옮길 때 애니메이션이 생겨 잠시 끈다.
    static func setFrame(_ window: AXUIElement, app: AXUIElement, _ r: CGRect) -> Bool {
        let enhanced = "AXEnhancedUserInterface" as CFString
        var enhancedValue: CFTypeRef?
        let wasEnhanced = AXUIElementCopyAttributeValue(app, enhanced, &enhancedValue) == .success
            && (enhancedValue as? Bool) == true
        if wasEnhanced { AXUIElementSetAttributeValue(app, enhanced, kCFBooleanFalse) }
        defer { if wasEnhanced { AXUIElementSetAttributeValue(app, enhanced, kCFBooleanTrue) } }

        var size = r.size, origin = r.origin
        guard let sizeValue = AXValueCreate(.cgSize, &size), let posValue = AXValueCreate(.cgPoint, &origin) else { return false }
        let a = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        let b = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posValue)
        let c = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        return b == .success && (a == .success || c == .success)
    }
}
