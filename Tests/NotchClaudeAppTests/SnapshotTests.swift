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

    // v7.0 README / Release 展示图（2x Retina + 磨砂玻璃质感，纯演示数据不含隐私）。
    func testV7Showcase() async throws {
        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("notch-v7-showcase-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        // 1) 独立演示词库（4 个典型生词，含 2 个顽固词）
        let dbURL = tmpRoot.appendingPathComponent("demo_vocab.sqlite3")
        let vocabDB = VocabDatabaseManager(userDatabaseURL: dbURL)
        let demoWords: [(String, Int)] = [
            ("compromise", 3),
            ("alleviate", 2),
            ("deteriorate", 1),
            ("exaggerate", 1),
        ]
        for (word, hits) in demoWords {
            let dict = vocabDB.lookupDictionary(word: word)
            for _ in 0..<hits {
                _ = vocabDB.insertOrEncounter(
                    word: word,
                    phonetic: dict?.phonetic ?? "",
                    pos: dict?.pos ?? "",
                    definition: dict?.definition ?? ""
                )
            }
        }

        // 2) 独立演示 Claude 剩余额度（5h 剩 78% / 7d 剩 62%）与系统采样
        let stats = SystemStatsProvider()
        let usageDir = tmpRoot.appendingPathComponent("statusline")
        try FileManager.default.createDirectory(at: usageDir, withIntermediateDirectories: true)
        let resets5h = Int(Date().addingTimeInterval(2 * 3600 + 42 * 60).timeIntervalSince1970)
        let resets7d = Int(Date().addingTimeInterval(4 * 86400 + 6 * 3600).timeIntervalSince1970)
        let usageJSON = #"{"session_id":"demo","model":{"display_name":"Opus 4.6"},"context_window":{"used_percentage":28},"rate_limits":{"five_hour":{"used_percentage":22,"resets_at":\#(resets5h)},"seven_day":{"used_percentage":38,"resets_at":\#(resets7d)}}}"#
        try usageJSON.write(to: usageDir.appendingPathComponent("demo.json"), atomically: true, encoding: .utf8)
        let usage = UsageProvider(directory: usageDir)
        usage.selectedAgent = .claude
        try await Task.sleep(nanoseconds: 2_300_000_000)

        // 3) 独立演示翻译
        let translator = TranslationProvider()
        translator.load(TranslationRecord(
            source: "The context window is almost full; consider running /compact before continuing.",
            result: "上下文窗口几乎已满；请考虑在继续之前运行 /compact。",
            refined: "上下文快满了，继续之前建议先跑一下 /compact。",
            sourceLanguage: .en, targetLanguage: .zhHans
        ))

        // 图 1：展开态多组件总览（额度 + 翻译 + 生词本 + 日历 + 系统监控）
        let panelView = ZStack {
            HStack(spacing: 12) {
                UsageWidget(usage: usage, claude: ClaudeStatusProvider())
                TranslationWidget(provider: translator)
                VocabWidget(db: vocabDB)
                CalendarWidget()
                SystemStatsWidget(systemStats: stats)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        try await renderShowcase(panelView, size: CGSize(width: 890, height: 188), cornerRadius: 34, showGrabber: false, name: "v7-panel")

        // 图 2：居中浮窗 · 离线词典查词 + 同根派生 + 一键收词
        let dictProvider = TranslationProvider()
        dictProvider.translate("compromise")
        try await renderShowcase(
            TranslationView(provider: dictProvider, focusInputOnAppear: false, onClose: {}),
            size: translateSize,
            cornerRadius: 24,
            showGrabber: true,
            name: "v7-translate"
        )

        // 图 3：居中浮窗 · ⌥Space 极速录词（SF Rounded 圆润体 + 死磕区重逢预警 + 离线词典）
        let captureDraft = VocabQuickCaptureDraft()
        captureDraft.inputWord = "compromise"
        try await renderShowcase(
            VocabQuickCaptureView(db: vocabDB, draft: captureDraft, onDismiss: {}),
            size: CGSize(width: 600, height: 360),
            cornerRadius: 24,
            showGrabber: true,
            waitSeconds: 0.9,
            name: "v7-vocab-capture"
        )

        // 图 4：刘海内 · 自适应形近词 PK（760×258 紧凑无留白）
        try await renderShowcase(
            VocabNotchPKView(db: vocabDB, onClose: {}),
            size: CGSize(width: NotchLayout.vocabPKWidth, height: NotchLayout.vocabPKHeight),
            cornerRadius: 32,
            showGrabber: false,
            name: "v7-vocab-pk"
        )

        // 图 5：刘海内 · 直接答 Claude 选择题（AskUserQuestion）
        let questionReq = QuestionRequest(
            id: UUID(), sessionId: nil, receivedAt: Date(),
            questions: try XCTUnwrap(PermissionServer.parseQuestions(["questions": [
                ["question": "翻译引擎用哪个？", "header": "引擎", "multiSelect": false, "options": [
                    ["label": "Apple 秒出 + Claude 精翻", "description": "默认用系统翻译，离线免费；卡片上可一键用 Claude 精翻，更地道"],
                    ["label": "只用 Apple 系统翻译", "description": "完全离线、零成本、最快，质量中等"],
                    ["label": "OpenAI 兼容接口", "description": "DeepSeek / GLM / Kimi / Ollama 等，流式输出"],
                ]],
                ["question": "附加功能？", "multiSelect": true, "options": [["label": "复制"], ["label": "朗读"]]],
            ]])),
            toolInput: [:]
        )
        try await renderShowcase(
            QuestionView(request: questionReq, projectName: "notch-claude-app", onAnswer: { _ in }, onDeferToTerminal: {}),
            size: wide,
            cornerRadius: 34,
            showGrabber: false,
            name: "v7-question"
        )
    }

    // MARK: - 渲染

    // 2x Retina 磨砂玻璃质感渲染（模拟 macOS 暗色毛玻璃 + 壁纸柔光底衬，用于 README / Release 展示图）。
    private func renderShowcase<V: View>(
        _ view: V,
        size: CGSize,
        cornerRadius: CGFloat,
        showGrabber: Bool,
        waitSeconds: TimeInterval = 0.45,
        name: String
    ) async throws {
        let pad: CGFloat = 18
        let canvasSize = CGSize(width: size.width + pad * 2, height: size.height + pad * 2)

        let glassPanel = ZStack {
            // 模拟真实桌面暗色毛玻璃透出的柔和紫蓝暖色环境光
            LinearGradient(
                colors: [
                    Color(red: 0.24, green: 0.21, blue: 0.34),
                    Color(red: 0.16, green: 0.18, blue: 0.25),
                    Color(red: 0.22, green: 0.18, blue: 0.26),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Color(white: 0.09).opacity(0.68)
            RadialGradient(
                colors: [Color(red: 0.42, green: 0.34, blue: 0.65).opacity(0.24), .clear],
                center: .topLeading,
                startRadius: 20,
                endRadius: max(size.width, size.height) * 0.72
            )
            RadialGradient(
                colors: [Color(red: 0.85, green: 0.48, blue: 0.32).opacity(0.14), .clear],
                center: .bottomTrailing,
                startRadius: 10,
                endRadius: max(size.width, size.height) * 0.55
            )
            view
                .frame(width: size.width, height: size.height)
            if showGrabber {
                VStack {
                    Capsule()
                        .fill(Color.white.opacity(0.24))
                        .frame(width: 38, height: 3.5)
                        .padding(.top, 5)
                    Spacer()
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.26), .white.opacity(0.08)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: .black.opacity(0.45), radius: 12, x: 0, y: 6)

        let root = ZStack {
            Color.clear
            glassPanel
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .environment(\.colorScheme, .dark)

        let host = NSHostingView(rootView: root)
        host.frame = CGRect(origin: .zero, size: canvasSize)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: UInt64(waitSeconds * 1_000_000_000))
        host.layoutSubtreeIfNeeded()

        let scale = 2
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(canvasSize.width) * scale,
            pixelsHigh: Int(canvasSize.height) * scale,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        rep.size = canvasSize
        host.cacheDisplay(in: host.bounds, to: rep)
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try data.write(to: outDir.appendingPathComponent("\(name).png"))
    }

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
