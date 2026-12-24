import AppKit
import SwiftUI

struct ReplyField: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let color: Color
    let label: String
    let send: () -> Void

    private static let font = NSFont.systemFont(ofSize: 14)
    private static let maximumLines: CGFloat = 5

    static func height(of text: String, width: CGFloat) -> CGFloat {
        let line = ceil(NSLayoutManager().defaultLineHeight(for: font))
        let measured = text.isEmpty || text.hasSuffix("\n") ? text + " " : text
        let bounds = (measured as NSString).boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                                                         options: [.usesLineFragmentOrigin], attributes: [.font: font])
        let lines = max(1, (bounds.height / line).rounded())
        return line * min(lines, maximumLines)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let editor = ReplyTextView(frame: .zero)
        editor.delegate = context.coordinator
        editor.onFocus = { [weak coordinator = context.coordinator] in coordinator?.focusChanged(to: true) }
        editor.isRichText = false
        editor.allowsUndo = true
        editor.drawsBackground = false
        editor.font = Self.font
        editor.textContainerInset = .zero
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = true
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.setAccessibilityLabel(label)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? ReplyTextView else { return }
        context.coordinator.field = self
        if editor.string != text { editor.string = text }
        editor.textColor = NSColor(color)
        editor.insertionPointColor = NSColor(color)
        editor.wantsFocus = isFocused
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        return CGSize(width: width, height: Self.height(of: text, width: width))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var field: ReplyField

        init(_ field: ReplyField) { self.field = field }

        func focusChanged(to isFocused: Bool) {
            DispatchQueue.main.async { if self.field.isFocused != isFocused { self.field.isFocused = isFocused } }
        }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            field.text = editor.string
        }

        func textDidEndEditing(_ notification: Notification) { focusChanged(to: false) }

        func textView(_ textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard command == #selector(NSResponder.insertNewline(_:)) else { return false }
            field.send()
            return true
        }
    }
}

final class ReplyTextView: NSTextView {
    var onFocus: () -> Void = {}
    var wantsFocus = false {
        didSet { if wantsFocus != oldValue { takeFocus() } }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        takeFocus()
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus() }
        return accepted
    }

    private func takeFocus() {
        guard wantsFocus, let window, window.firstResponder !== self else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.wantsFocus else { return }
            self.window?.makeFirstResponder(self)
        }
    }
}
