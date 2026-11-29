import Carbon.HIToolbox
import XCTest
@testable import Hwik

final class HotKeySpecTests: XCTestCase {
    func testDefaultIsOptionSpace() {
        XCTAssertEqual(HotKeySpec.default, .optionSpace)
        XCTAssertEqual(HotKeySpec.default.display, "⌥Space")
    }

    func testDisplayOrderFollowsMacConvention() {
        let spec = HotKeySpec(keyCode: kVK_ANSI_K, modifiers: [.command, .shift, .option, .control])
        XCTAssertEqual(spec.display, "⌃⌥⇧⌘K")
    }

    func testCarbonModifiers() {
        XCTAssertEqual(HotKeySpec.optionSpace.carbonModifiers, UInt32(optionKey))
        XCTAssertEqual(HotKeySpec.optionCommandSpace.carbonModifiers, UInt32(optionKey | cmdKey))
    }

    func testIrrelevantFlagsAreDropped() {
        let spec = HotKeySpec(keyCode: kVK_Space, modifiers: [.option, .capsLock, .function])
        XCTAssertEqual(spec, .optionSpace)
    }

    func testPreferencesRoundTripAndFallback() throws {
        let suite = "dev.papig.hwik.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(HotKeyPreferences.load(defaults), .default, "비어 있으면 기본값")
        HotKeyPreferences.save(.commandSpace, defaults)
        XCTAssertEqual(HotKeyPreferences.load(defaults), .commandSpace)

        defaults.set(Data("garbage".utf8), forKey: "hotKey")
        XCTAssertEqual(HotKeyPreferences.load(defaults), .default, "깨진 값이면 기본값")

        // 수식키 없는 단축키(그냥 Space)는 타이핑을 막으므로 거부
        let bare = HotKeySpec(keyCode: kVK_Space, modifiers: [])
        defaults.set(try JSONEncoder().encode(bare), forKey: "hotKey")
        XCTAssertEqual(HotKeyPreferences.load(defaults), .default)
    }

    func testSpotlightDetection() {
        XCTAssertTrue(SystemShortcuts.isSymbolicHotKeyEnabled(64, in: nil), "항목 없음 = 켜짐")
        XCTAssertFalse(SystemShortcuts.isSymbolicHotKeyEnabled(64, in: ["64": ["enabled": false]]))
        XCTAssertFalse(SystemShortcuts.isSymbolicHotKeyEnabled(64, in: ["64": ["enabled": NSNumber(value: 0)]]))
        XCTAssertTrue(SystemShortcuts.isSymbolicHotKeyEnabled(64, in: ["64": ["enabled": true]]))
    }

    func testDisabledSystemShortcutDetection() {
        let cmd = NSEvent.ModifierFlags.command.rawValue
        let off: [String: Any] = ["64": ["enabled": false, "value": ["parameters": [32, 49, cmd], "type": "standard"]]]
        let on: [String: Any] = ["64": ["enabled": true, "value": ["parameters": [32, 49, cmd], "type": "standard"]]]
        XCTAssertTrue(SystemShortcuts.isDisabledSystemShortcut(.commandSpace, in: off), "꺼진 Spotlight ⌘Space")
        XCTAssertFalse(SystemShortcuts.isDisabledSystemShortcut(.commandSpace, in: on), "켜져 있으면 공유 등록 안 함")
        XCTAssertFalse(SystemShortcuts.isDisabledSystemShortcut(.commandSpace, in: [:]), "항목 없음 = 기본값 켜짐")
        XCTAssertFalse(SystemShortcuts.isDisabledSystemShortcut(.optionSpace, in: off), "다른 조합")
        // 시스템 값에는 다른 비트(예: 0x800000 기능키)가 섞일 수 있다
        let noisy: [String: Any] = ["64": ["enabled": 0 as NSNumber, "value": ["parameters": [65535, 49, cmd | 0x800000]]]]
        XCTAssertTrue(SystemShortcuts.isDisabledSystemShortcut(.commandSpace, in: noisy))
    }
}
