import XCTest
import SwiftUI
@testable import NotchClaudeApp

// 中文输入法组字期间界面刷新，不能把 marked text 冲掉；上屏后绑定拿到上屏的文字。
@MainActor
final class IMETextViewTests: XCTestCase {
    private final class Model: ObservableObject {
        @Published var text = ""
        @Published var tick = 0   // 模拟翻译结果等其它数据刷新界面
    }

    private struct Host: View {
        @ObservedObject var model: Model
        var body: some View {
            VStack {
                Text("\(model.tick)")
                IMETextView(text: $model.text)
            }
        }
    }

    func testMarkedTextSurvivesRefreshAndCommits() throws {
        let model = Model()
        let host = NSHostingView(rootView: Host(model: model))
        host.frame = CGRect(x: 0, y: 0, width: 300, height: 120)
        let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        let textView = try XCTUnwrap(findTextView(in: host))
        window.makeFirstResponder(textView)

        // 拼音组字中：binding 不应收到半成品。
        textView.setMarkedText("ni hao", selectedRange: NSRange(location: 6, length: 0),
                               replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(textView.hasMarkedText())
        XCTAssertEqual(model.text, "")

        // 组字期间别的数据刷新界面，组字内容要还在。
        for _ in 0..<3 {
            model.tick += 1
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertTrue(textView.hasMarkedText())
        XCTAssertEqual(textView.string, "ni hao")

        // 按回车上屏英文（输入法以 insertText 提交原文字母）。
        textView.insertText("nihao", replacementRange: NSRange(location: NSNotFound, length: 0))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertFalse(textView.hasMarkedText())
        XCTAssertEqual(model.text, "nihao")
        XCTAssertEqual(textView.string, "nihao")
    }

    private func findTextView(in view: NSView) -> NSTextView? {
        if let tv = view as? NSTextView { return tv }
        for sub in view.subviews { if let tv = findTextView(in: sub) { return tv } }
        return nil
    }
}
