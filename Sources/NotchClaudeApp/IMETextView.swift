import AppKit
import SwiftUI

// 输入法安全的多行输入框。SwiftUI TextEditor 绑在会频繁刷新的 @Published 上时，
// 刷新会把输入法正在组字的 marked text 冲掉：拼音打一半按回车上屏英文，结果只剩一个空行。
// 这里组字期间（hasMarkedText）既不回写绑定、也不接受外部覆盖，上屏后才同步。
struct IMETextView: NSViewRepresentable {
    @Binding var text: String
    var fontSize: CGFloat = 14
    // 值一变就把焦点给输入框（首次出现 / 点了清空）。
    var focusToken: Int = 0
    var onEscape: () -> Void = {}
    // 是否正在组字（用来藏占位文字，免得和拼音叠在一起）。
    var onComposingChanged: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        guard let textView = scroll.documentView as? NSTextView else { return scroll }
        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.font = .systemFont(ofSize: fontSize)
        textView.textColor = .white
        textView.insertionPointColor = .white
        textView.textContainerInset = NSSize(width: 0, height: 2)
        textView.string = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scroll.documentView as? NSTextView else { return }
        if !textView.hasMarkedText() && textView.string != text {
            textView.string = text
        }
        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            // 等入场 transition + 面板 makeKey 完成后再聚焦，过早聚焦装配不上 field editor。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                textView.window?.makeFirstResponder(textView)
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: IMETextView
        var lastFocusToken = 0

        init(_ parent: IMETextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            let composing = textView.hasMarkedText()
            parent.onComposingChanged(composing || !textView.string.isEmpty)
            guard !composing else { return }
            parent.text = textView.string
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            // 组字中的 Esc 交给输入法取消候选；没在组字才是关闭面板。
            if selector == #selector(NSResponder.cancelOperation(_:)) && !textView.hasMarkedText() {
                parent.onEscape()
                return true
            }
            return false
        }
    }
}
