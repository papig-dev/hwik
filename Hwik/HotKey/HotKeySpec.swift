import AppKit
import Carbon.HIToolbox

/// 전역 단축키 하나. 키는 물리 키코드로 저장한다(한글 입력 상태와 무관하게 같은 키).
struct HotKeySpec: Codable, Equatable, Hashable {
    var keyCode: UInt32
    /// NSEvent.ModifierFlags의 rawValue 중 ⌃⌥⇧⌘만.
    var modifierFlags: UInt

    init(keyCode: Int, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = UInt32(keyCode)
        self.modifierFlags = modifiers.intersection(Self.relevant).rawValue
    }

    static let relevant: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    static let optionSpace = HotKeySpec(keyCode: kVK_Space, modifiers: [.option])
    static let commandSpace = HotKeySpec(keyCode: kVK_Space, modifiers: [.command])
    static let controlSpace = HotKeySpec(keyCode: kVK_Space, modifiers: [.control])
    static let optionCommandSpace = HotKeySpec(keyCode: kVK_Space, modifiers: [.option, .command])

    static let `default` = optionSpace
    static let presets: [HotKeySpec] = [.optionSpace, .commandSpace, .controlSpace, .optionCommandSpace]

    var modifiers: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifierFlags) }

    var carbonModifiers: UInt32 {
        var m: UInt32 = 0
        if modifiers.contains(.command) { m |= UInt32(cmdKey) }
        if modifiers.contains(.option) { m |= UInt32(optionKey) }
        if modifiers.contains(.control) { m |= UInt32(controlKey) }
        if modifiers.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    /// 맥 관례 순서(⌃⌥⇧⌘) + 키 이름. 예: "⌥Space"
    var display: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        return s + Self.keyName(Int(keyCode))
    }

    static func keyName(_ code: Int) -> String {
        switch code {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Escape: return "⎋"
        case kVK_Delete: return "⌫"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_ForwardDelete: return "⌦"
        case kVK_Home: return "↖"
        case kVK_End: return "↘"
        case kVK_PageUp: return "⇞"
        case kVK_PageDown: return "⇟"
        case kVK_ANSI_KeypadEnter: return "⌅"
        default:
            if let f = functionKeys[code] { return f }
            if let p = punctuation[code] { return p }
            if let letter = letters[code] { return letter }
            return "Key\(code)"
        }
    }

    private static let letters: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E",
        kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J",
        kVK_ANSI_K: "K", kVK_ANSI_L: "L", kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O",
        kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
        kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X", kVK_ANSI_Y: "Y",
        kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4",
        kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
    ]

    private static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18",
        kVK_F19: "F19", kVK_F20: "F20",
    ]

    private static let punctuation: [Int: String] = [
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
        kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".",
        kVK_ANSI_Slash: "/", kVK_ANSI_Backslash: "\\", kVK_ANSI_Grave: "`",
    ]

    /// 녹화한 키 조합을 단축키로 받을지. ⌃⌥⌘ 중 하나는 있어야 한다(⇧만 붙은 글자는 타자와 겹치고,
    /// 수식키 없는 단축키는 저장해도 `HotKeyPreferences.load`가 기본값으로 되돌린다).
    static func isAcceptable(keyCode: Int, modifiers: NSEvent.ModifierFlags) -> Bool {
        !modifiers.intersection([.control, .option, .command]).isEmpty
    }
}

extension HotKeySpec {
    /// 클립보드 기록 단축키 기본값과 프리셋. ⌥⌘C(Finder 경로 복사)·⌥⌘V(Finder 이동)는 기본값으로 쓰지 않는다.
    static let controlCommandV = HotKeySpec(keyCode: kVK_ANSI_V, modifiers: [.control, .command])
    static let optionCommandC = HotKeySpec(keyCode: kVK_ANSI_C, modifiers: [.option, .command])
    static let shiftCommandV = HotKeySpec(keyCode: kVK_ANSI_V, modifiers: [.shift, .command])
    static let optionCommandV = HotKeySpec(keyCode: kVK_ANSI_V, modifiers: [.option, .command])
    static let clipboardDefault = controlCommandV
    static let clipboardPresets: [HotKeySpec] = [.controlCommandV, .optionCommandC, .shiftCommandV, .optionCommandV]
}

/// 설정 저장(UserDefaults). 읽기 실패 시 기본값. 끈 단축키는 nil.
enum HotKeyPreferences {
    static let launcherKey = "hotKey"
    static let clipboardKey = "clipboardHotKey"

    static func load(_ defaults: UserDefaults = .standard) -> HotKeySpec {
        load(key: launcherKey, fallback: .default, defaults) ?? .default
    }

    static func save(_ spec: HotKeySpec, _ defaults: UserDefaults = .standard) {
        save(spec, key: launcherKey, defaults)
    }

    static func load(key: String, fallback: HotKeySpec, _ defaults: UserDefaults = .standard) -> HotKeySpec? {
        if defaults.bool(forKey: key + ".off") { return nil }
        guard let data = defaults.data(forKey: key),
              let spec = try? JSONDecoder().decode(HotKeySpec.self, from: data),
              !spec.modifiers.isEmpty
        else { return fallback }
        return spec
    }

    /// nil = 끄기
    static func save(_ spec: HotKeySpec?, key: String, _ defaults: UserDefaults = .standard) {
        guard let spec else {
            defaults.set(true, forKey: key + ".off")
            return
        }
        defaults.set(false, forKey: key + ".off")
        if let data = try? JSONEncoder().encode(spec) { defaults.set(data, forKey: key) }
    }

    static func load(_ slot: HotKeyCenter.Slot, _ defaults: UserDefaults = .standard) -> HotKeySpec? {
        if slot == .launcher { return load(defaults) }
        if slot == .clipboard { return load(key: clipboardKey, fallback: .clipboardDefault, defaults) }
        if let a = slot.windowAction { return load(key: "windowHotKey." + a.rawValue, fallback: a.defaultHotKey, defaults) }
        return nil
    }

    static func save(_ spec: HotKeySpec?, for slot: HotKeyCenter.Slot, _ defaults: UserDefaults = .standard) {
        if slot == .launcher { if let spec { save(spec, defaults) }; return }     // 런처 단축키는 끌 수 없다
        if slot == .clipboard { save(spec, key: clipboardKey, defaults); return }
        if let a = slot.windowAction { save(spec, key: "windowHotKey." + a.rawValue, defaults) }
    }
}
