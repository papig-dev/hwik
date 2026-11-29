import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// 기록 항목을 클립보드에 다시 넣고, 앞 앱에 ⌘V를 보낸다.
enum Paster {
    /// 클립보드에 쓴다. 감시기가 다시 기록하지 않도록 휙 표시를 같이 붙인다.
    static func write(_ clip: ClipStore.Clip, store: ClipStore, to pb: NSPasteboard = .general) {
        pb.clearContents()
        switch clip.kind {
        case .text:
            pb.setString(clip.text, forType: .string)
        case .files:
            let urls = clip.filePaths.map { URL(fileURLWithPath: $0) as NSURL }
            pb.writeObjects(urls)
        case .image:
            if let url = store.imageURL(clip), let data = try? Data(contentsOf: url) {
                pb.setData(data, forType: .png)
                if let tiff = NSBitmapImageRep(data: data)?.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
            }
        }
        pb.setData(Data(), forType: ClipboardMonitor.internalType)
    }

    static var canPaste: Bool { AXIsProcessTrusted() }

    /// 손쉬운 사용 권한 요청(시스템 대화상자). 이미 있으면 아무 일도 없다.
    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// 앞 앱에 ⌘V. 권한이 없으면 false(이 경우 클립보드에 넣는 데까지만 됨).
    @discardableResult
    static func sendCommandV() -> Bool {
        guard canPaste else { return false }
        let src = CGEventSource(stateID: .combinedSessionState)
        let v = CGKeyCode(kVK_ANSI_V)
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: false) else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }

    /// 앞 앱에 ←를 n번(스니펫 {cursor} 자리로). ⌘V 바로 뒤에 보내면 순서대로 처리된다.
    static func sendLeftArrow(count: Int) {
        guard canPaste, count > 0 else { return }
        let src = CGEventSource(stateID: .combinedSessionState)
        let key = CGKeyCode(kVK_LeftArrow)
        for _ in 0..<min(count, 2000) {
            guard let down = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: true),
                  let up = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: false) else { return }
            down.flags = []
            up.flags = []
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
    }
}
