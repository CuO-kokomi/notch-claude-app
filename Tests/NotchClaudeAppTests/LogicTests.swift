import XCTest
@testable import NotchClaudeApp

final class UsageLogicTests: XCTestCase {
    func testExpiredWindowResetsToZero() {
        let now = Date()
        let window = RateWindow(usedPercent: 73, resetsAt: now.addingTimeInterval(-5))
        XCTAssertEqual(window.percent(now: now), 0)
        XCTAssertEqual(window.remainingPercent(now: now), 100)
        XCTAssertEqual(window.resetText(now: now), "已重置")
    }

    func testRemainingPercentClampsAndReflectsUsage() {
        let now = Date()
        let future = now.addingTimeInterval(3600)
        XCTAssertEqual(RateWindow(usedPercent: 41, resetsAt: future).remainingPercent(now: now), 59)
        XCTAssertEqual(RateWindow(usedPercent: 0, resetsAt: future).remainingPercent(now: now), 100)
        XCTAssertEqual(RateWindow(usedPercent: 100, resetsAt: future).remainingPercent(now: now), 0)
        XCTAssertEqual(RateWindow(usedPercent: 120, resetsAt: future).remainingPercent(now: now), 0)
    }

    func testResetText() {
        let now = Date()
        XCTAssertEqual(RateWindow(usedPercent: 10, resetsAt: now.addingTimeInterval(25 * 60 + 5)).resetText(now: now), "25分后重置")
        XCTAssertEqual(RateWindow(usedPercent: 10, resetsAt: now.addingTimeInterval(2 * 3600 + 13 * 60 + 5)).resetText(now: now), "2时13分后")
        XCTAssertEqual(RateWindow(usedPercent: 10, resetsAt: now.addingTimeInterval(3 * 86400 + 4 * 3600 + 5)).resetText(now: now), "3天4时后")
        XCTAssertEqual(RateWindow(usedPercent: 10, resetsAt: nil).resetText(now: now), "—")
    }
}

// `claude -p "/usage"` 的原样输出（2.1.306）。
final class UsageCommandTests: XCTestCase {
    private let sample = """
    You are currently using your subscription to power your Claude Code usage

    Current session: 60% used · resets Oct 22 at 4:29am (Asia/Singapore)
    Current week (all models): 11% used · resets Oct 27 at 4:59pm (Asia/Singapore)

    What's contributing to your limits usage?
    Last 24h · 227 requests · 5 sessions
      87%  Start fresh when you switch tasks · run /clear
    """

    private func date(_ text: String, _ zone: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: zone)
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text)!
    }

    func testParsesUsageOutput() throws {
        let now = date("2026-10-22 01:11", "Asia/Singapore")
        let reading = try XCTUnwrap(UsageCommand.parse(sample, now: now))
        XCTAssertEqual(reading.fiveHour?.usedPercent, 60)
        XCTAssertEqual(reading.fiveHour?.resetsAt, date("2026-10-22 04:29", "Asia/Singapore"))
        XCTAssertEqual(reading.sevenDay?.usedPercent, 11)
        XCTAssertEqual(reading.sevenDay?.resetsAt, date("2026-10-27 16:59", "Asia/Singapore"))
    }

    func testResetDateRollsOver() {
        let now = date("2026-12-30 10:00", "UTC")
        XCTAssertEqual(UsageCommand.resetDate("Jan 2 at 9am (UTC)", now: now), date("2027-01-02 09:00", "UTC"))
        XCTAssertEqual(UsageCommand.resetDate("3:15pm (UTC)", now: now), date("2026-12-30 15:15", "UTC"))
        XCTAssertEqual(UsageCommand.resetDate("8am (UTC)", now: now), date("2026-12-31 08:00", "UTC"))
    }

    func testLoginErrorsGetActionableHint() {
        XCTAssertEqual(ClaudeLogin.explain("Failed to authenticate: OAuth session expired and could not be refreshed"),
                       ClaudeLogin.hint)
        XCTAssertEqual(ClaudeLogin.explain("Not logged in · Please run /login"), ClaudeLogin.hint)
        XCTAssertEqual(ClaudeLogin.explain("API Error: 529 Overloaded"), "API Error: 529 Overloaded")
    }

    func testRejectsOtherOutput() {
        XCTAssertNil(UsageCommand.parse("Total cost:            $0.0000\nUsage: 0 input, 0 output"))
        let noReset = UsageCommand.parse("Current session: 0% used")
        XCTAssertEqual(noReset?.fiveHour?.usedPercent, 0)
        XCTAssertNil(noReset?.fiveHour?.resetsAt)
    }
}

final class ExecutableLocatorTests: XCTestCase {
    // 启动时恰好没有（升级中）、后来装好了、再被换掉，都要跟得上，不能一直记着旧结果。
    func testFollowsInstallChanges() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = dir.appendingPathComponent("first").path
        let second = dir.appendingPathComponent("second").path
        let locator = ExecutableLocator {
            [first, second].first { FileManager.default.isExecutableFile(atPath: $0) }
        }
        let install: (String) -> Void = {
            FileManager.default.createFile(atPath: $0, contents: Data(), attributes: [.posixPermissions: 0o755])
        }

        XCTAssertNil(locator.path)
        install(first)
        XCTAssertEqual(locator.path, first)
        install(second)
        XCTAssertEqual(locator.path, first)
        try FileManager.default.removeItem(atPath: first)
        XCTAssertEqual(locator.path, second)
        try FileManager.default.removeItem(atPath: second)
        XCTAssertNil(locator.path)
    }
}

final class StatusLogicTests: XCTestCase {
    func testPriorityOrder() {
        let ordered: [ClaudeStatus] = [.allow, .question, .error, .running, .compacting, .thinking, .waiting, .idle, .disconnected]
        XCTAssertEqual(ordered.map(\.priority), ordered.map(\.priority).sorted(by: >))
        XCTAssertTrue(ClaudeStatus.compacting.isActive)
        XCTAssertFalse(ClaudeStatus.question.isActive)
    }

    func testAPIErrorDescriptions() {
        XCTAssertTrue(ClaudeStatus.describeAPIError("rate_limit").contains("限流"))
        XCTAssertEqual(ClaudeStatus.describeAPIError("something_new"), "未知错误")
    }
}

final class QuestionParsingTests: XCTestCase {
    func testParsesQuestions() throws {
        let input: [String: Any] = ["questions": [
            ["question": "引擎？", "header": "引擎", "multiSelect": false,
             "options": [["label": "Apple", "description": "离线"], ["label": "Claude"]]],
            ["question": "附加？", "multiSelect": true, "options": [["label": "复制"], ["label": "朗读"]]],
        ]]
        let questions = try XCTUnwrap(PermissionServer.parseQuestions(input))
        XCTAssertEqual(questions.count, 2)
        XCTAssertEqual(questions[0].options.map(\.label), ["Apple", "Claude"])
        XCTAssertEqual(questions[0].options[0].description, "离线")
        XCTAssertTrue(questions[1].multiSelect)
    }

    func testRejectsMalformed() {
        XCTAssertNil(PermissionServer.parseQuestions([:]))
        XCTAssertNil(PermissionServer.parseQuestions(["questions": [["question": "无选项"]]]))
        XCTAssertNil(PermissionServer.parseQuestions(["questions": [["question": "坏选项", "options": [["x": 1]]]]]))
    }
}

final class TranslationLogicTests: XCTestCase {
    func testAlternateDirection() {
        XCTAssertEqual(TranslateLanguage.zhHans.alternate(), .en)
        XCTAssertEqual(TranslateLanguage.zhHant.alternate(), .en)
        XCTAssertEqual(TranslateLanguage.ja.alternate(), .zhHans)
    }

    func testDetect() {
        XCTAssertEqual(TranslateLanguage.detect("The context window is almost full."), .en)
        XCTAssertEqual(TranslateLanguage.detect("上下文窗口快满了，先压缩一下。"), .zhHans)
        XCTAssertEqual(TranslateLanguage.detect("コンテキストがいっぱいです"), .ja)
    }

    // 拼写错误、中英混写、短词都不能把语言判歪。
    func testDetectTyposAndMixedScripts() {
        for typo in ["helo", "recieve", "teh contxt windwo", "gud morning", "sdfsdf", "pls fix ths bug"] {
            XCTAssertEqual(TranslateLanguage.detect(typo), .en, typo)
        }
        XCTAssertEqual(TranslateLanguage.detect("我想要git push一下"), .zhHans)
        XCTAssertEqual(TranslateLanguage.detect("API返回404"), .zhHans)
        XCTAssertEqual(TranslateLanguage.detect("你好"), .zhHans)
        XCTAssertEqual(TranslateLanguage.detect("這是繁體中文"), .zhHant)
        XCTAssertEqual(TranslateLanguage.detect("안녕하세요"), .ko)
        XCTAssertEqual(TranslateLanguage.detect("Привет, как дела?"), .ru)
        XCTAssertEqual(TranslateLanguage.detect("Bonjour, je suis fatigué"), .fr)
        XCTAssertEqual(TranslateLanguage.detect("Ich bin müde"), .de)
        XCTAssertEqual(TranslateLanguage.detect("¿Dónde está el baño?"), .es)
        XCTAssertEqual(TranslateLanguage.detect("hola amigo"), .es)
        XCTAssertNil(TranslateLanguage.detect("12345"))
    }

    func testTraditionalSourceBorrowsSimplifiedPack() {
        XCTAssertEqual(AppleTranslator.sourceCandidates(for: .zhHant, target: .en), [.zhHant, .zhHans])
        XCTAssertEqual(AppleTranslator.sourceCandidates(for: .zhHant, target: .zhHans), [.zhHant])
        XCTAssertEqual(AppleTranslator.sourceCandidates(for: .ja, target: .zhHans), [.ja])
    }

    func testMissingPackNamesThePair() {
        let message = TranslationFailure.needsLanguageDownload(from: .ja, to: .zhHans).localizedDescription
        XCTAssertTrue(message.contains(TranslateLanguage.ja.displayName))
        XCTAssertTrue(message.contains(TranslateLanguage.zhHans.displayName))
    }

    func testSingleWord() {
        XCTAssertTrue(DictionaryLookup.isSingleWord("serendipity"))
        XCTAssertTrue(DictionaryLookup.isSingleWord("  well-known "))
        XCTAssertFalse(DictionaryLookup.isSingleWord("two words"))
        XCTAssertFalse(DictionaryLookup.isSingleWord("中文"))
        XCTAssertFalse(DictionaryLookup.isSingleWord(""))
    }

    // 内置 ECDICT 子集：查词要带音标、词性、中文释义。
    func testBundledDictionaryReturnsStructuredEntry() throws {
        XCTAssertTrue(LocalDictionary.hasDatabase(), "Resources/dictionary.sqlite3 没有打包/找到")
        let entry = try XCTUnwrap(LocalDictionary.lookup("compromise"))
        XCTAssertEqual(entry.pos, "n./v.")
        XCTAssertTrue(entry.phonetic.contains("ˈ"))
        XCTAssertTrue(entry.definition.contains("妥协"))
    }

    func testBundledDictionaryKnowsDerivatives() throws {
        let entry = try XCTUnwrap(LocalDictionary.lookup("considerate"))
        XCTAssertEqual(entry.derivatives.first?.word, "consider")
        XCTAssertEqual(entry.derivatives.first?.pos, "v.")
    }

    // 词形还原：enacted → enact、compromising → compromise、makes → make。
    func testBundledDictionaryRestoresInflections() throws {
        XCTAssertEqual(try XCTUnwrap(LocalDictionary.lookup("enacted")).word, "enact")
        XCTAssertEqual(try XCTUnwrap(LocalDictionary.lookup("compromising")).word, "compromise")
        XCTAssertEqual(try XCTUnwrap(LocalDictionary.lookup("makes")).word, "make")
        XCTAssertEqual(LocalDictionary.candidateLemmas("happily").contains("happy"), true)
    }

    func testBundledDictionaryMissesUnknownWords() {
        XCTAssertNil(LocalDictionary.lookup("zzzqqqx"))
        XCTAssertNil(LocalDictionary.lookup(""))
    }

    // 面板尺寸与常驻窗口包络：任意模式（含翻译 / 会话管理 / 9 组件）的岛体必须完全落在窗口加回弹余量以内。
    func testNotchLayoutEnvelopeCoversAllModes() {
        let screenWidth: CGFloat = 1512
        XCTAssertEqual(WidgetConfigurationManager.maxWidgets, 9)
        for count in 2...9 {
            let win = NotchLayout.windowSize(widgetCount: count, screenWidth: screenWidth)
            let maxInnerW = win.width - NotchLayout.overshootMarginH * 2
            let maxInnerH = win.height - NotchLayout.overshootMarginB
            for mode in [NotchExpandedMode.normal, .add, .question, .translate, .session, .quickCapture, .vocabFlashcard, .vocabPK] {
                let island = NotchLayout.expandedSize(mode: mode, widgetCount: count, screenWidth: screenWidth)
                XCTAssertLessThanOrEqual(island.width, maxInnerW)
                XCTAssertLessThanOrEqual(island.height, maxInnerH)
            }
        }
        // 翻译更紧凑、会话管理留更多列表高度。
        let translate = NotchLayout.expandedSize(mode: .translate, widgetCount: 4, screenWidth: screenWidth)
        let session = NotchLayout.expandedSize(mode: .session, widgetCount: 4, screenWidth: screenWidth)
        XCTAssertEqual(translate, CGSize(width: 760, height: 260))
        XCTAssertEqual(session, CGSize(width: 860, height: 340))
    }

    // 词典扩展：内置 237 对形近词与前缀联想。
    func testDictionaryConfusablesAndPrefixSearch() {
        XCTAssertGreaterThan(LocalDictionary.confusablePairs().count, 200)
        let matches = LocalDictionary.searchPrefix("comprom", limit: 5)
        XCTAssertTrue(matches.contains { $0.word == "compromise" })
    }

    // 生词本数据库（隔离临时库）：录词、重逢升级死磕区、SRS 评分与统计、形近差异高亮。
    @MainActor
    func testVocabDatabaseReEncounterAndSRS() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("notch-vocab-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = VocabDatabaseManager(userDatabaseURL: dir.appendingPathComponent("test.sqlite3"))

        let (first, existed1) = db.insertOrEncounter(word: "compromise", phonetic: "", pos: "", definition: "", customNote: "note1", tags: "生词")
        XCTAssertFalse(existed1)
        XCTAssertEqual(first.state, .newCaptured)
        XCTAssertEqual(first.encounterCount, 1)
        XCTAssertTrue(first.definition.contains("妥协"))

        let (second, existed2) = db.insertOrEncounter(word: "Compromise", phonetic: "", pos: "", definition: "", customNote: "note2", tags: "生词")
        XCTAssertTrue(existed2)
        XCTAssertEqual(second.state, .stubborn)
        XCTAssertEqual(second.encounterCount, 2)
        XCTAssertTrue(second.customNote.contains("note2"))

        db.recordReview(id: second.id, rating: 4)
        let mastered = try XCTUnwrap(db.fetchWord(by: "compromise"))
        XCTAssertEqual(mastered.state, .mastered)
        XCTAssertEqual(db.studyStats.todayReviews, 1)

        XCTAssertTrue(VocabMorphology.areConfusable("adapt", "adopt"))
        let diff = VocabMorphology.computeDiffSegments(word: "compliment", compareTo: "complement")
        XCTAssertTrue(diff.contains { $0.isDifferent && $0.text == "i" })
    }

    // 自适应形近词 PK：17k 词典动态找形近双胞胎（过滤词形变化）+ 错题/死磕词置顶 + 熟题冷却。
    @MainActor
    func testSmartPKEngineDistractorsAndPriority() throws {
        let harassTwins = LocalDictionary.findConfusableDistractors(for: "harass", limit: 3)
        XCTAssertFalse(harassTwins.isEmpty)
        XCTAssertFalse(harassTwins.contains { $0.word.lowercased() == "harasses" || $0.word.lowercased() == "harassed" })

        let traitTwins = LocalDictionary.findConfusableDistractors(for: "trait", limit: 3)
        XCTAssertFalse(traitTwins.isEmpty)
        XCTAssertFalse(traitTwins.contains { $0.word.lowercased() == "traits" })

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("notch-pk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = VocabDatabaseManager(userDatabaseURL: dir.appendingPathComponent("pk.sqlite3"))

        // 连续两次录 harass 使其进入死磕区（不在内置 237 精选表里，必须靠 17k 词典动态配对）。
        db.insertOrEncounter(word: "harass")
        db.insertOrEncounter(word: "harass")
        db.insertOrEncounter(word: "trait")

        // 记录一对精选词答错，验证会以「错题回炉」排到前排。
        db.recordPKResult(wordA: "adapt", wordB: "adopt", correct: false)
        // 记录另一对精选词连对 2 次，进入冷却期。
        db.recordPKResult(wordA: "compliment", wordB: "complement", correct: true)
        db.recordPKResult(wordA: "compliment", wordB: "complement", correct: true)

        let smartQueue = db.buildPKQueue(mode: .smart)
        XCTAssertFalse(smartQueue.isEmpty)
        // 第一题必须是死磕词 harass（动态配对）或错题回炉。
        let first = try XCTUnwrap(smartQueue.first)
        XCTAssertTrue(first.origin == .stubborn || first.origin == .wrongRetry)
        XCTAssertTrue(smartQueue.prefix(4).contains { $0.anchorWordLower == "harass" && $0.isDynamicPair })
        XCTAssertTrue(smartQueue.prefix(4).contains { $0.pairKey == "adapt|adopt" && $0.origin == .wrongRetry })
        // 冷却中的 compliment|complement 不应该排在前面。
        if let coolIdx = smartQueue.firstIndex(where: { $0.pairKey == "complement|compliment" }) {
            XCTAssertGreaterThan(coolIdx, 50)
        }

        let userOnly = db.buildPKQueue(mode: .userVocab)
        XCTAssertEqual(userOnly.count, 2)
        XCTAssertEqual(userOnly.first?.anchorWordLower, "harass")
    }

    // 多 AI 额度与状态解析：Codex rollout / wham API / Antigravity statusline。
    func testCodexAndAntigravityParsers() throws {
        let now = Date(timeIntervalSince1970: 1_760_000_000)

        let rolloutLine = #"{"type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":42.5,"window_minutes":300,"resets_at":1760010800},"secondary":{"used_percent":18,"window_minutes":10080,"resets_at":1760500000}}}}"#
        let parsedRollout = try XCTUnwrap(CodexQuotaReader.parseRolloutLine(rolloutLine, now: now))
        XCTAssertEqual(parsedRollout.primary?.usedPercent ?? -1, 42.5, accuracy: 0.01)
        XCTAssertEqual(parsedRollout.secondary?.usedPercent ?? -1, 18.0, accuracy: 0.01)

        let whamJSON = Data(#"{"plan_type":"pro","rate_limit":{"primary_window":{"used_percent":35,"limit_window_seconds":18000,"reset_at":1760010800},"secondary_window":{"used_percent":12,"limit_window_seconds":604800,"reset_at":1760500000}}}"#.utf8)
        let wham = try XCTUnwrap(CodexQuotaReader.parseWhamUsageJSON(whamJSON, now: now))
        XCTAssertEqual(wham.planName, "Pro")
        XCTAssertEqual(wham.primary?.usedPercent ?? -1, 35, accuracy: 0.01)
        XCTAssertEqual(wham.secondary?.usedPercent ?? -1, 12, accuracy: 0.01)

        let agyJSON = Data(#"{"conversation_id":"c1","model":{"display_name":"Gemini 4 Neon"},"context_window":{"used_percentage":27},"quota":{"gemini-5h":{"remaining_fraction":0.7,"reset_in_seconds":3600},"gemini-weekly":{"remaining_fraction":0.85,"reset_in_seconds":86400},"3p-5h":{"remaining_fraction":0.6,"reset_in_seconds":1800}}}"#.utf8)
        let agy = try XCTUnwrap(AntigravityQuotaReader.parseStatuslineJSON(agyJSON, mtime: now))
        XCTAssertEqual(agy.primary?.usedPercent ?? -1, 30, accuracy: 0.01)
        XCTAssertEqual(agy.secondary?.usedPercent ?? -1, 15, accuracy: 0.01)
        XCTAssertEqual(agy.extraPrimary?.usedPercent ?? -1, 40, accuracy: 0.01)
        XCTAssertEqual(agy.contextPercent, 27)

        let codexLines = [
            #"{"type":"session_meta","payload":{"cwd":"/tmp/demo"}}"#,
            #"{"type":"event_msg","payload":{"type":"task_started"}}"#,
            #"{"type":"response_item","payload":{"type":"function_call","name":"exec_command","arguments":"{\"cmd\":\"swift test\"}"}}"#,
        ]
        let codexSession = try XCTUnwrap(CodexRolloutStatusReader.parseRolloutStatus(lines: codexLines, sessionId: "s1", mtime: now))
        XCTAssertEqual(codexSession.agent, .codex)
        XCTAssertEqual(codexSession.status, .running)
        XCTAssertEqual(codexSession.projectName, "demo")

        // Antigravity 桌面版 Keychain go-keyring-base64 凭据 + retrieveUserQuotaSummary + fetchAvailableModels 解析。
        let credJSON = #"{"token":{"access_token":"ya29.test_access","refresh_token":"1//test_refresh","expiry":"2026-12-01T00:00:00Z"},"auth_method":"consumer"}"#
        let encodedSecret = "go-keyring-base64:" + Data(credJSON.utf8).base64EncodedString()
        let cred = try XCTUnwrap(AntigravityQuotaReader.parseCredentialSecret(encodedSecret))
        XCTAssertEqual(cred.accessToken, "ya29.test_access")
        XCTAssertEqual(cred.refreshToken, "1//test_refresh")
        XCTAssertNotNil(cred.expiry)

        let summaryJSON = Data(#"{"groups":[{"displayName":"Gemini","buckets":[{"bucketId":"gemini-5h","remainingFraction":0.75,"resetTime":"2026-12-01T05:00:00Z"},{"bucketId":"gemini-weekly","remainingFraction":0.9,"resetTime":"2026-12-07T00:00:00Z"}]},{"displayName":"3P","buckets":[{"bucketId":"3p-5h","remainingFraction":0.5,"resetTime":"2026-12-01T03:00:00Z"}]}]}"#.utf8)
        let summary = try XCTUnwrap(AntigravityQuotaReader.parseQuotaSummaryJSON(summaryJSON, planName: "Pro", now: now))
        XCTAssertEqual(summary.planName, "Pro")
        XCTAssertEqual(summary.primary?.usedPercent ?? -1, 25, accuracy: 0.01)
        XCTAssertEqual(summary.secondary?.usedPercent ?? -1, 10, accuracy: 0.01)
        XCTAssertEqual(summary.extraPrimary?.usedPercent ?? -1, 50, accuracy: 0.01)

        let modelsJSON = Data(#"{"models":{"gemini-2.5-pro":{"quotaInfo":{"remainingFraction":0.6,"resetTime":"2026-12-01T05:00:00Z"}},"claude-sonnet-4":{"quotaInfo":{"remainingFraction":0.8,"resetTime":"2026-12-01T05:00:00Z"}}}}"#.utf8)
        let models = try XCTUnwrap(AntigravityQuotaReader.parseAvailableModelsJSON(modelsJSON, planName: "Ultra", now: now))
        XCTAssertEqual(models.primary?.usedPercent ?? -1, 40, accuracy: 0.01)
        XCTAssertEqual(models.secondary?.usedPercent ?? -1, 20, accuracy: 0.01)

        // Antigravity transcript 实时上下文计算：Gemini 桌面默认 512K（超 512K 自动升 1M），非 Gemini 200k。
        let agyGeminiEntries: [[String: Any]] = [
            ["type": "PLANNER_RESPONSE", "model": "gemini-4-neon-high", "input_tokens": 2590, "cache_read_tokens": 161_684, "output_tokens": 873],
        ]
        let geminiCtx = try XCTUnwrap(TranscriptParser.antigravityContextUsage(entries: agyGeminiEntries))
        XCTAssertEqual(geminiCtx.used, 165_147)
        XCTAssertEqual(geminiCtx.limit, 524_288)
        XCTAssertEqual(geminiCtx.percent, 31)

        let agyGemini1MEntries: [[String: Any]] = [
            ["type": "PLANNER_RESPONSE", "model": "gemini-4-neon-high", "input_tokens": 4000, "cache_read_tokens": 600_000, "output_tokens": 500],
        ]
        let gemini1MCtx = try XCTUnwrap(TranscriptParser.antigravityContextUsage(entries: agyGemini1MEntries))
        XCTAssertEqual(gemini1MCtx.limit, 1_048_576)
        XCTAssertEqual(gemini1MCtx.percent, 58)

        let agyClaudeEntries: [[String: Any]] = [
            ["type": "PLANNER_RESPONSE", "model": "claude-sonnet-4-5", "input_tokens": 10_000, "cache_read_tokens": 50_000],
        ]
        let claudeCtx = try XCTUnwrap(TranscriptParser.antigravityContextUsage(entries: agyClaudeEntries))
        XCTAssertEqual(claudeCtx.limit, 200_000)
        XCTAssertEqual(claudeCtx.percent, 30)

        // Codex rollout 缺少 last_token_usage 时不得回退到跨轮累计的 total_token_usage。
        let cumulativeOnlyLine = #"{"type":"event_msg","payload":{"type":"token_count","info":{"model_context_window":258400,"total_token_usage":{"total_tokens":184000000}}}}"#
        XCTAssertNil(CodexQuotaReader.parseRolloutLine(cumulativeOnlyLine, now: now)?.contextPercent)

        // Antigravity statusline 按会话匹配上下文并忽略过期文件。
        let tmpAgyDir = FileManager.default.temporaryDirectory.appendingPathComponent("agy-ctx-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpAgyDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpAgyDir) }
        let freshFile = tmpAgyDir.appendingPathComponent("fresh.json")
        let staleFile = tmpAgyDir.appendingPathComponent("stale.json")
        try Data(#"{"conversation_id":"abc-123","context_window":{"used_percentage":18.4,"context_window_size":1048576}}"#.utf8).write(to: freshFile)
        try Data(#"{"conversation_id":"old-999","context_window":{"used_percentage":2.0,"context_window_size":1048576}}"#.utf8).write(to: staleFile)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-3600)], ofItemAtPath: staleFile.path)
        let agyContexts = AntigravityQuotaReader.readStatuslineContexts(dir: tmpAgyDir, maxAge: 1800, now: now)
        XCTAssertEqual(agyContexts["agy-abc-123"]?.percent, 18)
        XCTAssertNil(agyContexts["agy-old-999"])
    }

    // claude -p 会注入环境上下文：即使模型带出来了也要剥掉。
    func testCleanStripsInjectedContext() {
        let raw = "<system-reminder>\n用户邮箱 a@b.c\n</system-reminder>\n\n上下文快满了。"
        XCTAssertEqual(TranslationPrompt.clean(raw), "上下文快满了。")
        XCTAssertEqual(TranslationPrompt.clean("<source>你好</source>"), "你好")
    }
}
