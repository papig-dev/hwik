import Carbon.HIToolbox
import Foundation

/// Carbon RegisterEventHotKey 기반 전역 단축키(여러 개). 손쉬운 사용·입력 모니터링 권한이 필요 없다.
final class HotKeyCenter {
    /// 단축키 자리. 1 = 런처, 2 = 클립보드, 100+ = 창 명령
    struct Slot: Hashable, CustomStringConvertible {
        let rawValue: UInt32
        static let launcher = Slot(rawValue: 1)
        static let clipboard = Slot(rawValue: 2)
        static func window(_ a: WindowAction) -> Slot {
            Slot(rawValue: 100 + UInt32(WindowAction.allCases.firstIndex(of: a)!))
        }
        var windowAction: WindowAction? {
            guard rawValue >= 100, Int(rawValue - 100) < WindowAction.allCases.count else { return nil }
            return WindowAction.allCases[Int(rawValue - 100)]
        }
        var description: String {
            switch rawValue {
            case 1: return "launcher"
            case 2: return "clipboard"
            default: return windowAction.map { "window.\($0.rawValue)" } ?? "slot\(rawValue)"
            }
        }
    }

    enum RegisterError: Error, Equatable {
        /// 다른 앱(또는 휙의 다른 단축키)이 같은 조합을 이미 쓰고 있음.
        case taken
        case failed(OSStatus)
    }

    var handlers: [Slot: () -> Void] = [:]
    private(set) var current: [Slot: HotKeySpec] = [:]

    private var refs: [Slot: EventHotKeyRef] = [:]
    /// 공유로 등록한 자리(꺼진 시스템 단축키) — 잠시 쉬었다 다시 걸 때 같은 방식으로
    private var sharedSlots: Set<Slot> = []
    /// 단축키 녹화 중: 걸어 둔 단축키를 모두 풀어 둔다(안 그러면 누른 조합이 녹화 대신 휙 명령으로 간다)
    private var suspended: [(Slot, HotKeySpec, Bool)]?
    var isSuspended: Bool { suspended != nil }
    private var handlerRef: EventHandlerRef?
    private static let signature: OSType = 0x4857_494B // 'HWIK'

    deinit {
        for slot in Array(refs.keys) { unregister(slot) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }

    /// exclusive가 기본. 꺼진 시스템 단축키(예: Spotlight의 ⌘Space)는 Carbon이 독점 등록을 거부하므로
    /// 호출하는 쪽이 확인한 뒤 shared로 다시 등록한다.
    @discardableResult
    func register(_ spec: HotKeySpec, for slot: Slot, shared: Bool = false) -> Result<Void, RegisterError> {
        installHandlerIfNeeded()
        // 휙의 다른 단축키와 겹치면 거절(Carbon은 같은 프로세스 안 중복을 막지 않는다)
        if current.contains(where: { $0.key != slot && $0.value == spec }) { return .failure(.taken) }
        unregister(slot)
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: slot.rawValue)
        let status = RegisterEventHotKey(
            spec.keyCode, spec.carbonModifiers, id,
            GetApplicationEventTarget(), OptionBits(shared ? 0 : kEventHotKeyExclusive), &ref
        )
        guard status == noErr, let ref else {
            return .failure(status == OSStatus(eventHotKeyExistsErr) ? .taken : .failed(status))
        }
        refs[slot] = ref
        current[slot] = spec
        if shared { sharedSlots.insert(slot) }
        return .success(())
    }

    /// 공유로 등록돼 있는지(꺼진 시스템 단축키). 실패한 뒤 이전 단축키를 같은 방식으로 되돌릴 때 쓴다.
    func isShared(_ slot: Slot) -> Bool { sharedSlots.contains(slot) }

    func unregister(_ slot: Slot) {
        if let ref = refs[slot] { UnregisterEventHotKey(ref) }
        refs[slot] = nil
        current[slot] = nil
        sharedSlots.remove(slot)
    }

    func suspendAll() {
        guard suspended == nil else { return }
        suspended = current.map { ($0.key, $0.value, sharedSlots.contains($0.key)) }
        for slot in Array(refs.keys) { unregister(slot) }
    }

    func resumeAll() {
        guard let list = suspended else { return }
        suspended = nil
        for (slot, spec, shared) in list where current[slot] == nil {
            register(spec, for: slot, shared: shared)
        }
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let err = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                        nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard err == noErr, id.signature == HotKeyCenter.signature else { return OSStatus(eventNotHandledErr) }
            let slot = Slot(rawValue: id.id)
            let center = Unmanaged<HotKeyCenter>.fromOpaque(userData).takeUnretainedValue()
            center.handlers[slot]?()
            return noErr
        }, 1, &type, me, &handlerRef)
    }
}
