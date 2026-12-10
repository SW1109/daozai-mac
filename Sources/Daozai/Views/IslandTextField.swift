import AppKit
import SwiftUI

/// 岛上的单行输入框。小岛是不激活应用的面板，用 AppKit 输入框才能可靠地拿到焦点：
/// 回车提交、Esc 取消；`focusRequest` 每变一次就重新获得焦点。
struct IslandTextField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var focusRequest: Int
    var fontSize: CGFloat = 12.5
    var onSubmit: () -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: fontSize, weight: .medium)
        field.textColor = IslandPalette.current.inkNS
        field.lineBreakMode = .byTruncatingTail
        field.cell?.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: IslandPalette.current.inkNS.withAlphaComponent(0.35),
            .font: NSFont.systemFont(ofSize: fontSize, weight: .regular),
        ])
        field.delegate = context.coordinator
        field.stringValue = text
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        field.textColor = IslandPalette.current.inkNS
        if field.stringValue != text { field.stringValue = text }
        if focusRequest > 0, context.coordinator.lastFocus != focusRequest {
            context.coordinator.lastFocus = focusRequest
            DispatchQueue.main.async {
                guard let window = field.window else { return }
                window.makeKey()
                window.makeFirstResponder(field)
                field.currentEditor()?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: IslandTextField
        var lastFocus = Int.min

        init(_ parent: IslandTextField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            // 中文等输入法正在组字时不触发提交/取消。
            if textView.hasMarkedText() { return false }
            if selector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                parent.onCancel()
                return true
            }
            return false
        }
    }
}

/// 岛上多行折行纯文本视图：兜底转发剪贴板与撤销快捷键，并支持空态占位文字绘制。
final class IslandEditableTextView: NSTextView {
    var placeholderText: String = ""
    var placeholderColor: NSColor = NSColor.labelColor.withAlphaComponent(0.35)
    var placeholderFont: NSFont = .systemFont(ofSize: 13.5, weight: .regular)

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !hasMarkedText(), !placeholderText.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: placeholderColor,
            .font: placeholderFont,
        ]
        let origin = CGPoint(x: textContainerInset.width + (textContainer?.lineFragmentPadding ?? 5),
                             y: textContainerInset.height)
        let rect = CGRect(x: origin.x, y: origin.y, width: max(0, bounds.width - origin.x * 2), height: max(0, bounds.height - origin.y))
        placeholderText.draw(in: rect, withAttributes: attrs)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown,
           let action = IslandPanel.editAction(for: event.charactersIgnoringModifiers ?? "", modifiers: event.modifierFlags) {
            if action == Selector(("undo:")) {
                undoManager?.undo()
                return true
            }
            if action == Selector(("redo:")) {
                undoManager?.redo()
                return true
            }
            if action == #selector(NSTextView.pasteAsPlainText(_:)) {
                pasteAsPlainText(nil)
                return true
            }
            if NSApp.sendAction(action, to: self, from: self) {
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// 岛上的多行折行纯文本输入框：专供待办等长文编辑使用，完整支持 ⌘C/⌘V/⌘X/⌘A/⌘Z、光标定位、滚动与输入法保护。
struct IslandTextEditor: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var focusRequest: Int
    var fontSize: CGFloat = 13.5
    var onSubmit: () -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay

        let textView = IslandEditableTextView()
        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.usesFindBar = false
        textView.font = .systemFont(ofSize: fontSize, weight: .medium)
        textView.textColor = IslandPalette.current.inkNS
        textView.insertionPointColor = IslandPalette.current.inkNS
        textView.textContainerInset = NSSize(width: 6, height: 7)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.placeholderText = placeholder
        textView.placeholderColor = IslandPalette.current.inkNS.withAlphaComponent(0.36)
        textView.placeholderFont = .systemFont(ofSize: fontSize, weight: .regular)
        textView.string = text

        scroll.documentView = textView
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scroll.documentView as? IslandEditableTextView else { return }
        let ink = IslandPalette.current.inkNS
        textView.textColor = ink
        textView.insertionPointColor = ink
        textView.placeholderText = placeholder
        textView.placeholderColor = ink.withAlphaComponent(0.36)
        if textView.string != text {
            textView.string = text
            textView.needsDisplay = true
        }
        if focusRequest > 0, context.coordinator.lastFocus != focusRequest {
            context.coordinator.lastFocus = focusRequest
            DispatchQueue.main.async {
                guard let window = textView.window else { return }
                window.makeKey()
                window.makeFirstResponder(textView)
                let end = textView.string.utf16.count
                textView.setSelectedRange(NSRange(location: end, length: 0))
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: IslandTextEditor
        var lastFocus = Int.min

        init(_ parent: IslandTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            textView.needsDisplay = true
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if textView.hasMarkedText() { return false }
            if selector == #selector(NSResponder.insertNewline(_:)) {
                let flags = NSApp.currentEvent?.modifierFlags.intersection([.shift, .option, .control, .command]) ?? []
                if flags == .shift || flags == .option {
                    textView.insertNewlineIgnoringFieldEditor(nil)
                    return true
                }
                parent.onSubmit()
                return true
            }
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                parent.onCancel()
                return true
            }
            return false
        }
    }
}
