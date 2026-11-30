import AppKit

/// macOS 시스템 단축키 상태 읽기(읽기 전용).
enum SystemShortcuts {
    /// AppleSymbolicHotKeys 64 = "Spotlight 검색 보기"(⌘Space). 항목이 없으면 기본값 = 켜짐.
    static var spotlightEnabled: Bool {
        isSymbolicHotKeyEnabled(64, in: CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString,
                                                                  "com.apple.symbolichotkeys" as CFString) as? [String: Any])
    }

    private static var table: [String: Any]? {
        CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString) as? [String: Any]
    }

    /// 이 조합이 꺼져 있는 시스템 단축키인가(Spotlight ⌘Space 등). 꺼져 있어도 Carbon은 독점 등록을 거부한다.
    static func isDisabledSystemShortcut(_ spec: HotKeySpec) -> Bool {
        isDisabledSystemShortcut(spec, in: table)
    }

    static func isDisabledSystemShortcut(_ spec: HotKeySpec, in table: [String: Any]?) -> Bool {
        // 항목이 없는 기본 단축키 중 이 앱이 쓸 만한 것: Spotlight 64 = ⌘Space (꺼진 경우만 해당)
        let defaults: [String: (key: Int, mods: UInt)] = ["64": (49, NSEvent.ModifierFlags.command.rawValue)]
        for (id, d) in defaults where table?[id] == nil && d.key == Int(spec.keyCode) && d.mods == spec.modifierFlags {
            return false        // 항목이 없으면 기본값 = 켜짐
        }
        for (_, raw) in table ?? [:] {
            guard let entry = raw as? [String: Any], !isEnabled(entry),
                  let value = entry["value"] as? [String: Any],
                  let params = value["parameters"] as? [Any], params.count >= 3,
                  let key = (params[1] as? NSNumber)?.intValue, let mods = (params[2] as? NSNumber)?.uintValue
            else { continue }
            let relevant = mods & HotKeySpec.relevant.rawValue
            if key == Int(spec.keyCode) && relevant == spec.modifierFlags { return true }
        }
        return false
    }

    private static func isEnabled(_ entry: [String: Any]) -> Bool {
        if let b = entry["enabled"] as? Bool { return b }
        if let n = entry["enabled"] as? NSNumber { return n.boolValue }
        return true
    }

    static func isSymbolicHotKeyEnabled(_ id: Int, in table: [String: Any]?) -> Bool {
        guard let entry = table?[String(id)] as? [String: Any] else { return true }
        if let b = entry["enabled"] as? Bool { return b }
        if let n = entry["enabled"] as? NSNumber { return n.boolValue }
        return true
    }

    static func openKeyboardShortcutsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
