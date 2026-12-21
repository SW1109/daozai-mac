import Carbon
import Foundation

/// 小岛全局呼出/收起热键选项（使用 Carbon RegisterEventHotKey，无需额外辅助功能权限）。
enum IslandHotKey: String, CaseIterable, Identifiable {
    case off
    case optionSpace
    case controlOptionSpace
    case optionD
    case optionM
    case controlOptionM
    case controlShiftSpace

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "关闭"
        case .optionSpace: return "⌥ Space"
        case .controlOptionSpace: return "⌃ ⌥ Space"
        case .optionD: return "⌥ D"
        case .optionM: return "⌥ M"
        case .controlOptionM: return "⌃ ⌥ M"
        case .controlShiftSpace: return "⌃ ⇧ Space"
        }
    }

    var keyCode: UInt32? {
        switch self {
        case .off: return nil
        case .optionSpace, .controlOptionSpace, .controlShiftSpace: return UInt32(kVK_Space)
        case .optionD: return UInt32(kVK_ANSI_D)
        case .optionM, .controlOptionM: return UInt32(kVK_ANSI_M)
        }
    }

    var carbonModifiers: UInt32 {
        switch self {
        case .off: return 0
        case .optionSpace, .optionD, .optionM: return UInt32(optionKey)
        case .controlOptionSpace, .controlOptionM: return UInt32(controlKey | optionKey)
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
    let id = hotKeyID.id
    let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
    DispatchQueue.main.async {
        MainActor.assumeIsolated { manager.handleTriggered(id: id) }
    }
    return noErr
}

/// 全局热键注册管理：负责向系统注册/注销呼出热键（id=1）和极简细线热键（id=2）并在触发时通知主线程回调。
@MainActor
final class GlobalHotKeyManager {
    nonisolated fileprivate static let signature: OSType = 0x445A_484B // 'DZHK'
    private static let toggleHotKeyID: UInt32 = 1
    private static let minimalHotKeyID: UInt32 = 2

    var onTrigger: (() -> Void)?
    var onToggleMinimal: (() -> Void)?

    private nonisolated(unsafe) var toggleHotKeyRef: EventHotKeyRef?
    private nonisolated(unsafe) var minimalHotKeyRef: EventHotKeyRef?
    private nonisolated(unsafe) var handlerRef: EventHandlerRef?

    deinit {
        if let toggleHotKeyRef { UnregisterEventHotKey(toggleHotKeyRef) }
        if let minimalHotKeyRef { UnregisterEventHotKey(minimalHotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }

    private func ensureHandlerInstalled() -> Bool {
        if handlerRef != nil { return true }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        var installedHandler: EventHandlerRef?
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            islandHotKeyEventHandler,
            1,
            &spec,
            selfPointer,
            &installedHandler
        )
        guard status == noErr, let installedHandler else { return false }
        handlerRef = installedHandler
        return true
    }

    private func cleanupHandlerIfIdle() {
        if toggleHotKeyRef == nil && minimalHotKeyRef == nil, let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
    }

    func register(_ hotKey: IslandHotKey) {
        if let toggleHotKeyRef {
            UnregisterEventHotKey(toggleHotKeyRef)
            self.toggleHotKeyRef = nil
        }
        guard let keyCode = hotKey.keyCode, ensureHandlerInstalled() else {
            cleanupHandlerIfIdle()
            return
        }
        let id = EventHotKeyID(signature: Self.signature, id: Self.toggleHotKeyID)
        var registeredRef: EventHotKeyRef?
        if RegisterEventHotKey(keyCode, hotKey.carbonModifiers, id, GetApplicationEventTarget(), 0, &registeredRef) == noErr {
            toggleHotKeyRef = registeredRef
        }
        cleanupHandlerIfIdle()
    }

    func registerMinimal(_ hotKey: IslandHotKey) {
        if let minimalHotKeyRef {
            UnregisterEventHotKey(minimalHotKeyRef)
            self.minimalHotKeyRef = nil
        }
        guard let keyCode = hotKey.keyCode, ensureHandlerInstalled() else {
            cleanupHandlerIfIdle()
            return
        }
        let id = EventHotKeyID(signature: Self.signature, id: Self.minimalHotKeyID)
        var registeredRef: EventHotKeyRef?
        if RegisterEventHotKey(keyCode, hotKey.carbonModifiers, id, GetApplicationEventTarget(), 0, &registeredRef) == noErr {
            minimalHotKeyRef = registeredRef
        }
        cleanupHandlerIfIdle()
    }

    func unregister() {
        if let toggleHotKeyRef {
            UnregisterEventHotKey(toggleHotKeyRef)
            self.toggleHotKeyRef = nil
        }
        if let minimalHotKeyRef {
            UnregisterEventHotKey(minimalHotKeyRef)
            self.minimalHotKeyRef = nil
        }
        cleanupHandlerIfIdle()
    }

    fileprivate func handleTriggered(id: UInt32) {
        switch id {
        case Self.toggleHotKeyID: onTrigger?()
        case Self.minimalHotKeyID: onToggleMinimal?()
        default: break
        }
    }
}
