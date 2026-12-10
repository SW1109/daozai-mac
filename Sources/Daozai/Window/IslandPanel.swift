import AppKit
import SwiftUI

/// 承载小岛的透明面板：无边框、不激活应用、浮在菜单栏之上、出现在所有桌面和全屏应用里。
final class IslandPanel: NSPanel {
    init(contentRect: CGRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        // 菜单栏之上，才能盖住刘海所在的菜单栏区域。
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isMovable = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        animationBehavior = .none
        // 默认点击穿透；指针进入岛体时由 IslandWindowController 打开。
        ignoresMouseEvents = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// 不让系统把窗口挤到菜单栏下面。
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    /// 映射标准编辑快捷键（⌘A / ⌘C / ⌘V / ⌘X / ⌘Z / ⇧⌘Z），
    /// 让非激活悬浮面板中的输入框也能完整执行复制、纯文本粘贴、剪切、全选与撤销重做。
    static func editAction(for characters: String, modifiers: NSEvent.ModifierFlags) -> Selector? {
        let flags = modifiers.intersection([.command, .option, .control, .shift])
        let key = characters.lowercased()
        if flags == .command {
            switch key {
            case "a": return #selector(NSText.selectAll(_:))
            case "c": return #selector(NSText.copy(_:))
            case "v": return #selector(NSTextView.pasteAsPlainText(_:))
            case "x": return #selector(NSText.cut(_:))
            case "z": return Selector(("undo:"))
            default: return nil
            }
        }
        if flags == [.command, .shift], key == "z" {
            return Selector(("redo:"))
        }
        return nil
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown,
              let responder = firstResponder,
              responder is NSText,
              let action = Self.editAction(for: event.charactersIgnoringModifiers ?? "", modifiers: event.modifierFlags) else {
            return super.performKeyEquivalent(with: event)
        }
        if action == Selector(("undo:")) {
            (responder as? NSTextView)?.undoManager?.undo()
            return true
        }
        if action == Selector(("redo:")) {
            (responder as? NSTextView)?.undoManager?.redo()
            return true
        }
        if action == #selector(NSTextView.pasteAsPlainText(_:)) {
            if NSApp.sendAction(#selector(NSTextView.pasteAsPlainText(_:)), to: responder, from: self) {
                return true
            }
            return NSApp.sendAction(#selector(NSText.paste(_:)), to: responder, from: self)
        }
        return NSApp.sendAction(action, to: responder, from: self)
    }
}

/// 面板不是前台窗口时，第一下点击也直接交给按钮，而不是先用来激活窗口。
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
