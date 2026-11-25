import XCTest
import SwiftUI
@testable import NotchClaudeApp

// 离屏渲染关键界面到 PNG，用来检查布局（不做像素比对）。
// 只在设置了 NOTCH_SNAPSHOT_DIR 时运行：NOTCH_SNAPSHOT_DIR=/tmp/shots swift test --filter SnapshotTests
@MainActor
final class SnapshotTests: XCTestCase {
    private var outDir: URL!

    override func setUp() async throws {
        guard let dir = ProcessInfo.processInfo.environment["NOTCH_SNAPSHOT_DIR"] else {
            throw XCTSkip("set NOTCH_SNAPSHOT_DIR to render snapshots")
        }
        outDir = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    }

    // 与展开态岛体一致：提问 890×188、翻译 760×260、会话管理 860×340，组件卡片约 158×168。
    private let wide = CGSize(width: 890, height: 188)
    private let translateSize = CGSize(width: NotchLayout.translateWidth, height: NotchLayout.translateHeight)
    private let sessionSize = CGSize(width: NotchLayout.sessionWidth, height: NotchLayout.sessionHeight)
    private let card = CGSize(width: 160, height: 168)

    func testQuestionThreeOptions() throws {
        let request = QuestionRequest(
            id: UUID(), sessionId: nil, receivedAt: Date(),
            questions: try XCTUnwrap(PermissionServer.parseQuestions(["questions": [
                ["question": "翻译引擎用哪个？", "header": "引擎", "multiSelect": false, "options": [
                    ["label": "Apple 秒出 + Claude 精翻", "description": "默认用系统翻译，离线免费；卡片上可一键用 Claude 精翻，更地道但要等几秒"],
                    ["label": "只用 Apple 系统翻译", "description": "完全离线、零成本、最快，质量中等"],
                    ["label": "只用 Claude", "description": "质量最好，但每次要等 3–8 秒并消耗额度"],
                ]],
                ["question": "附加功能？", "multiSelect": true, "options": [["label": "复制"], ["label": "朗读"]]],
            ]])),
            toolInput: [:]
        )
        try render(QuestionView(request: request, projectName: "灵动岛gpt", onAnswer: { _ in }, onDeferToTerminal: {}),
                   size: wide, name: "question-3")
    }

    func testQuestionFourOptionsMultiSelect() throws {
        let request = QuestionRequest(
            id: UUID(), sessionId: nil, receivedAt: Date(),
            questions: try XCTUnwrap(PermissionServer.parseQuestions(["questions": [
                ["question": "翻译卡片用什么方式触发？（可多选）", "header": "触发方式", "multiSelect": true, "options": [
                    ["label": "划词快捷键", "description": "选中文字按 ⌥D"],
                    ["label": "复制即译", "description": "复制外文后自动显示译文"],
                    ["label": "卡片内输入", "description": "在面板里直接打字"],
                    ["label": "截图 OCR 翻译", "description": "框选屏幕区域识别文字"],
                ]],
            ]])),
            toolInput: [:]
        )
        try render(QuestionView(request: request, projectName: "灵动岛gpt", onAnswer: { _ in }, onDeferToTerminal: {}),
                   size: wide, name: "question-4")
    }

    func testUsageWidget() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("notch-usage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let resets5h = Int(Date().addingTimeInterval(2 * 3600 + 13 * 60).timeIntervalSince1970)
        let resets7d = Int(Date().addingTimeInterval(3 * 86400 + 5 * 3600).timeIntervalSince1970)
        let json = #"{"session_id":"demo","model":{"display_name":"Opus 5.5"},"context_window":{"used_percentage":23},"rate_limits":{"five_hour":{"used_percentage":41,"resets_at":\#(resets5h)},"seven_day":{"used_percentage":76,"resets_at":\#(resets7d)}}}"#
        try json.write(to: dir.appendingPathComponent("demo.json"), atomically: true, encoding: .utf8)
        let usage = UsageProvider(directory: dir)
        try await Task.sleep(nanoseconds: 900_000_000)
        try render(UsageWidget(usage: usage, claude: ClaudeStatusProvider()), size: card, name: "usage")
    }

    func testTranslationView() throws {
        let provider = TranslationProvider()
        provider.load(TranslationRecord(
            source: "The context window is almost full; consider running /compact before continuing.",
            result: "上下文窗口几乎已满；请考虑在继续之前运行 /compact。",
            refined: "上下文快满了，继续之前建议先跑一下 /compact。",
            sourceLanguage: .en, targetLanguage: .zhHans
        ))
        try render(TranslationView(provider: provider, focusInputOnAppear: false, onClose: {}), size: wide, name: "translate")
        try render(TranslationWidget(provider: provider), size: card, name: "translate-card")
    }

    func testTranslationSettings() throws {
        let provider = TranslationProvider()
        provider.refineEngine = .openAI
        try render(TranslationView(provider: provider, focusInputOnAppear: false, startPage: .settings, onClose: {}),
                   size: wide, name: "translate-settings-openai")
        provider.refineEngine = .claude
        try render(TranslationView(provider: provider, focusInputOnAppear: false, startPage: .settings, onClose: {}),
                   size: wide, name: "translate-settings-claude")
    }

    func testTranslationWord() throws {
        let provider = TranslationProvider()
        provider.load(TranslationRecord(source: "serendipity", result: "意外发现", refined: nil,
                                        sourceLanguage: .en, targetLanguage: .zhHans))
        try render(TranslationView(provider: provider, focusInputOnAppear: false, onClose: {}), size: wide, name: "translate-word")
    }

    // 离线词典命中：结构化释义（音标 / 词性 / 派生），译文区不重复（760×260 比例）。
    func testTranslationDictionaryHit() throws {
        let provider = TranslationProvider()
        provider.translate("compromise")
        try render(TranslationView(provider: provider, focusInputOnAppear: false, onClose: {}), size: translateSize, name: "translate-dict-hit")
    }

    // 调优后的翻译空间（760×260）。
    func testTranslationViewTall() throws {
        let provider = TranslationProvider()
        provider.load(TranslationRecord(
            source: "The context window is almost full; consider running /compact before continuing.",
            result: "上下文窗口几乎已满；请考虑在继续之前运行 /compact。",
            refined: "上下文快满了，继续之前建议先跑一下 /compact。",
            sourceLanguage: .en, targetLanguage: .zhHans
        ))
        try render(TranslationView(provider: provider, focusInputOnAppear: false, onClose: {}), size: translateSize, name: "translate-tall")
    }

    // 会话管理（860×340 比例）。
    func testSessionManagerTall() throws {
        let provider = SessionHistoryProvider()
        try render(SessionManagerView(provider: provider, isSessionMode: .constant(true)), size: sessionSize, name: "session-manager-tall")
    }

    // 生词卡片 + 极速录词浮窗（600×360）。
    func testVocabWidgetAndQuickCapture() throws {
        try render(VocabWidget(db: .shared), size: card, name: "vocab-card")
        try render(VocabQuickCaptureView(db: .shared, onDismiss: {}), size: CGSize(width: 600, height: 360), name: "vocab-capture")
    }

    // MARK: - 渲染

    private func render<V: View>(_ view: V, size: CGSize, name: String) throws {
        let root = view
            .frame(width: size.width, height: size.height)
            .background(
                RoundedRectangle(cornerRadius: 34, style: .continuous).fill(Color(white: 0.1))
            )
            .environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: root)
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try data.write(to: outDir.appendingPathComponent("\(name).png"))
    }
}
