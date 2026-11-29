import AppKit
import Carbon.HIToolbox
import SwiftUI

/// 단축키 녹화 칸. 누르면 녹화 → 다음 키 조합을 받는다. Esc 취소, ⌫ 지우기(끌 수 있는 단축키만).
/// 녹화하는 동안 휙 단축키는 모두 풀려 있다(`onRecording`).
struct HotKeyRecorder: View {
    let spec: HotKeySpec?
    var allowClear = false
    let onRecording: (Bool) -> Void
    let onChange: (HotKeySpec?) -> Void

    @StateObject private var rec = RecorderState()

    var body: some View {
        HStack(spacing: 6) {
            Button { rec.isRecording ? rec.stop() : start() } label: {
                Text(label)
                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(rec.isRecording ? Color.accentColor : (spec == nil ? .secondary : .primary))
                    .frame(minWidth: 110)
                    .padding(.vertical, 3)
                    .padding(.horizontal, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(rec.isRecording ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(rec.isRecording ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.10))
                    )
            }
            .buttonStyle(.plain)
            .help(rec.isRecording ? L(allowClear ? "recorder.recording_help_clear" : "recorder.recording_help") : L("recorder.click_to_change"))
            if allowClear, spec != nil, !rec.isRecording {
                Button { onChange(nil) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tertiary)
                    .help(L("recorder.turn_off"))
            }
        }
        .onDisappear { rec.stop() }
    }

    private var label: String {
        if rec.isRecording {
            let m = HotKeySpec.modifierSymbols(rec.liveModifiers)
            return m.isEmpty ? L("recorder.press_keys") : m + "…"
        }
        return spec?.display ?? L("recorder.none")
    }

    private func start() {
        rec.start(allowClear: allowClear, onRecording: onRecording) { result in
            switch result {
            case .spec(let s): onChange(s)
            case .clear: onChange(nil)
            case .cancel: break
            }
        }
    }
}

/// 녹화 상태와 키 감시기. 한 번에 하나만 녹화한다(다른 칸을 누르면 앞의 녹화는 취소).
final class RecorderState: ObservableObject {
    enum Result { case spec(HotKeySpec), clear, cancel }

    @Published private(set) var isRecording = false
    @Published private(set) var liveModifiers: NSEvent.ModifierFlags = []
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var finish: ((Result) -> Void)?
    private var onRecording: ((Bool) -> Void)?
    private static weak var active: RecorderState?

    func start(allowClear: Bool, onRecording: @escaping (Bool) -> Void, finish: @escaping (Result) -> Void) {
        Self.active?.stop()
        Self.active = self
        self.finish = finish
        self.onRecording = onRecording
        isRecording = true
        liveModifiers = []
        onRecording(true)
        // 녹화 중에 다른 앱·창으로 가면 취소(안 그러면 휙 단축키가 풀린 채로 남는다)
        let nc = NotificationCenter.default
        for name in [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.stop() })
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] e in
            guard let self else { return e }
            let mods = e.modifierFlags.intersection(HotKeySpec.relevant)
            if e.type == .flagsChanged {
                self.liveModifiers = mods
                return e
            }
            let code = Int(e.keyCode)
            if mods.isEmpty && code == kVK_Escape { self.end(.cancel); return nil }
            if mods.isEmpty && (code == kVK_Delete || code == kVK_ForwardDelete) {
                self.end(allowClear ? .clear : .cancel)
                return nil
            }
            guard HotKeySpec.isAcceptable(keyCode: code, modifiers: mods) else {
                NSSound.beep()          // ⌃⌥⌘ 중 하나는 있어야 한다
                return nil
            }
            self.end(.spec(HotKeySpec(keyCode: code, modifiers: mods)))
            return nil
        }
    }

    func stop() { if isRecording { end(.cancel) } }

    /// 감시기를 먼저 풀고, 휙 단축키를 되살린 다음 결과를 적용한다(적용이 등록을 하므로 순서가 중요)
    private func end(_ r: Result) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        isRecording = false
        liveModifiers = []
        onRecording?(false)
        let f = finish
        finish = nil
        if Self.active === self { Self.active = nil }
        f?(r)
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        observers.forEach(NotificationCenter.default.removeObserver)
    }
}

extension HotKeySpec {
    static func modifierSymbols(_ m: NSEvent.ModifierFlags) -> String {
        var s = ""
        if m.contains(.control) { s += "⌃" }
        if m.contains(.option) { s += "⌥" }
        if m.contains(.shift) { s += "⇧" }
        if m.contains(.command) { s += "⌘" }
        return s
    }
}
