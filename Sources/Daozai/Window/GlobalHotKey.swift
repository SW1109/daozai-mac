import Carbon
import Foundation

/// 小岛全局呼出/收起热键选项（使用 Carbon RegisterEventHotKey，无需额外辅助功能权限）。
enum IslandHotKey: String, CaseIterable, Identifiable {
    case off
    case optionSpace
    case controlOptionSpace
    case optionD
    case controlShiftSpace

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "关闭"
        case .optionSpace: return "⌥ Space"
        case .controlOptionSpace: return "⌃ ⌥ Space"
        case .optionD: return "⌥ D"
        case .controlShiftSpace: return "⌃ ⇧ Space"
        }
    }

    var keyCode: UInt32? {
        switch self {
        case .off: return nil
        case .optionSpace, .controlOptionSpace, .controlShiftSpace: return UInt32(kVK_Space)
        case .optionD: return UInt32(kVK_ANSI_D)
        }
    }

    var carbonModifiers: UInt32 {
        switch self {
        case .off: return 0
        case .optionSpace, .optionD: return UInt32(optionKey)
        case .controlOptionSpace: return UInt32(controlKey | optionKey)
        case .controlShiftSpace: return UInt32(controlKey | shiftKey)
        }
    }
}

private func islandHotKeyEventHandler(nextHandler: EventHandlerCallRef?, event: EventRef?, userData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let userData, let event else { return noErr }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr, hotKeyID.signature == GlobalHotKeyManager.signature else { return noErr }
    let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
    DispatchQueue.main.async {
        MainActor.assumeIsolated { manager.handleTriggered() }
    }
    return noErr
}

/// 全局热键注册管理：负责向系统注册/注销呼出热键并在触发时通知主线程回调。
@MainActor
final class GlobalHotKeyManager {
    nonisolated fileprivate static let signature: OSType = 0x445A_484B // 'DZHK'
    private static let hotKeyIdentifier: UInt32 = 1

    var onTrigger: (() -> Void)?

    private nonisolated(unsafe) var hotKeyRef: EventHotKeyRef?
    private nonisolated(unsafe) var handlerRef: EventHandlerRef?

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }

    func register(_ hotKey: IslandHotKey) {
        unregister()
        guard let keyCode = hotKey.keyCode else { return }

        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        var installedHandler: EventHandlerRef?
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            islandHotKeyEventHandler,
            1,
            &spec,
            selfPointer,
            &installedHandler
        )
        guard installStatus == noErr, let installedHandler else { return }
        handlerRef = installedHandler

        let id = EventHotKeyID(signature: Self.signature, id: Self.hotKeyIdentifier)
        var registeredRef: EventHotKeyRef?
        let regStatus = RegisterEventHotKey(keyCode, hotKey.carbonModifiers, id, GetApplicationEventTarget(), 0, &registeredRef)
        if regStatus == noErr, let registeredRef {
            hotKeyRef = registeredRef
        } else {
            RemoveEventHandler(installedHandler)
            handlerRef = nil
        }
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
    }

    fileprivate func handleTriggered() {
        onTrigger?()
    }
}
