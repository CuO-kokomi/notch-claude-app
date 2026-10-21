import XCTest
@testable import NotchClaudeApp

final class UsageLogicTests: XCTestCase {
    func testExpiredWindowResetsToZero() {
        let now = Date()
        let window = RateWindow(usedPercent: 73, resetsAt: now.addingTimeInterval(-5))
        XCTAssertEqual(window.percent(now: now), 0)
        XCTAssertEqual(window.resetText(now: now), "已重置")
    }

    func testResetText() {
        let now = Date()
        XCTAssertEqual(RateWindow(usedPercent: 10, resetsAt: now.addingTimeInterval(25 * 60 + 5)).resetText(now: now), "25分后重置")
        XCTAssertEqual(RateWindow(usedPercent: 10, resetsAt: now.addingTimeInterval(2 * 3600 + 13 * 60 + 5)).resetText(now: now), "2时13分后")
        XCTAssertEqual(RateWindow(usedPercent: 10, resetsAt: now.addingTimeInterval(3 * 86400 + 4 * 3600 + 5)).resetText(now: now), "3天4时后")
        XCTAssertEqual(RateWindow(usedPercent: 10, resetsAt: nil).resetText(now: now), "—")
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

    func testSingleWord() {
        XCTAssertTrue(DictionaryLookup.isSingleWord("serendipity"))
        XCTAssertTrue(DictionaryLookup.isSingleWord("  well-known "))
        XCTAssertFalse(DictionaryLookup.isSingleWord("two words"))
        XCTAssertFalse(DictionaryLookup.isSingleWord("中文"))
        XCTAssertFalse(DictionaryLookup.isSingleWord(""))
    }

    // claude -p 会注入环境上下文：即使模型带出来了也要剥掉。
    func testCleanStripsInjectedContext() {
        let raw = "<system-reminder>\n用户邮箱 a@b.c\n</system-reminder>\n\n上下文快满了。"
        XCTAssertEqual(TranslationPrompt.clean(raw), "上下文快满了。")
        XCTAssertEqual(TranslationPrompt.clean("<source>你好</source>"), "你好")
    }
}
