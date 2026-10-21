import XCTest

// hook v6 状态机回归：每个用例都在临时 HOME 里装一遍真脚本，再喂模拟事件。
final class HookScriptTests: XCTestCase {
    private var box: ScriptSandbox!

    override func setUpWithError() throws {
        box = try ScriptSandbox()
        try box.writeSettings([
            "theme": "dark",
            "hooks": ["Stop": [["hooks": [["type": "command", "command": "other-tool stop"]]]]],
        ])
        _ = try box.runScript("install-claude-hooks.sh")
    }

    private func status(_ state: [String: Any]?) -> String? { state?["status"] as? String }

    func testInstallMergesAndKeepsOtherTools() throws {
        let settings = try box.settings()
        XCTAssertEqual(settings["theme"] as? String, "dark")
        let hooks = try XCTUnwrap(settings["hooks"] as? [String: [[String: Any]]])
        for event in ["SessionStart", "PreToolUse", "StopFailure", "PreCompact", "PostCompact",
                      "SubagentStart", "SubagentStop", "PermissionRequest"] {
            XCTAssertNotNil(hooks[event], "missing \(event)")
        }
        // 其它工具的 Stop hook 保留，notch 的追加在后面。
        XCTAssertEqual(hooks["Stop"]?.count, 2)
        // 工具类事件匹配全部工具。
        XCTAssertEqual(hooks["PreToolUse"]?.first?["matcher"] as? String, "")
        // 重复安装不叠加。
        _ = try box.runScript("install-claude-hooks.sh")
        let again = try XCTUnwrap(try box.settings()["hooks"] as? [String: [[String: Any]]])
        XCTAssertEqual(again["Stop"]?.count, 2)
        let hook = try String(contentsOfFile: box.hookPath, encoding: .utf8)
        XCTAssertTrue(hook.contains("notch-hook-version: 6"))
    }

    // Issue #1：新开会话 / /clear / 手动压缩之后不能卡在 Thinking。
    func testSessionStartIsIdleNotThinking() throws {
        XCTAssertEqual(status(try box.hook("session_start", ["source": "startup"])), "idle")
        XCTAssertEqual(status(try box.hook("session_start", ["source": "clear"])), "idle")
        XCTAssertEqual(status(try box.hook("prompt")), "thinking")
    }

    func testManualCompactReturnsToIdle() throws {
        XCTAssertEqual(status(try box.hook("pre_compact", ["trigger": "manual"])), "compacting")
        XCTAssertEqual(status(try box.hook("session_start", ["source": "compact"])), "idle")
        XCTAssertEqual(status(try box.hook("post_compact", ["trigger": "manual"])), "idle")
    }

    func testAutoCompactKeepsWorking() throws {
        try box.hook("prompt")
        XCTAssertEqual(status(try box.hook("pre_compact", ["trigger": "auto"])), "compacting")
        // SessionStart(compact) 不带 trigger：从上一次写入的 compactTrigger 推断。
        XCTAssertEqual(status(try box.hook("session_start", ["source": "compact"])), "thinking")
        XCTAssertEqual(status(try box.hook("post_compact", ["trigger": "auto"])), "thinking")
    }

    func testToolDetails() throws {
        let grep = try box.hook("pre_tool", ["tool_name": "Grep", "tool_input": ["pattern": "TODO"]])
        XCTAssertEqual(status(grep), "running")
        XCTAssertEqual(grep?["detail"] as? String, "TODO")
        let mcp = try box.hook("pre_tool", ["tool_name": "mcp__claude-in-chrome__computer", "tool_input": [:]])
        XCTAssertEqual(mcp?["tool"] as? String, "claude-in-chrome")
        XCTAssertEqual(mcp?["detail"] as? String, "computer")
        let ask = try box.hook("pre_tool", ["tool_name": "AskUserQuestion",
                                            "tool_input": ["questions": [["question": "用哪个方案？"]]]])
        XCTAssertEqual(status(ask), "question")
        XCTAssertEqual(ask?["detail"] as? String, "用哪个方案？")
        XCTAssertNil(ask?["toolStartedAt"])
    }

    func testToolFailureIsNotAnErrorButInterruptIsIdle() throws {
        try box.hook("pre_tool", ["tool_name": "Bash", "tool_input": ["command": "false"]])
        XCTAssertEqual(status(try box.hook("failure", ["tool_name": "Bash", "is_interrupt": false])), "thinking")
        XCTAssertEqual(status(try box.hook("failure", ["tool_name": "Bash", "is_interrupt": true])), "idle")
    }

    func testStopFailureSurvivesFollowingStop() throws {
        try box.hook("prompt")
        let failed = try box.hook("stop_failure", ["error": "rate_limit", "error_details": "429"])
        XCTAssertEqual(status(failed), "error")
        XCTAssertEqual(failed?["errorType"] as? String, "rate_limit")
        XCTAssertEqual(status(try box.hook("stop", ["last_assistant_message": "hi"])), "error")
        try box.hook("prompt")
        let done = try box.hook("stop", ["last_assistant_message": "改完了"])
        XCTAssertEqual(status(done), "waiting")
        XCTAssertEqual(done?["result"] as? String, "改完了")
    }

    func testStopGatedByBackgroundTasks() throws {
        try box.hook("prompt")
        XCTAssertEqual(status(try box.hook("stop", ["background_tasks": [["type": "subagent"]]])), "thinking")
    }

    func testNotificationTypes() throws {
        try box.hook("prompt")
        // 与 Claude 在干什么无关的通知不改状态。
        XCTAssertEqual(status(try box.hook("notification", ["notification_type": "computer_use_enter"])), "thinking")
        XCTAssertEqual(status(try box.hook("notification", ["notification_type": "permission_prompt"])), "allow")
        try box.hook("prompt")
        // 活跃态等到了空闲提醒 = 中途被打断：回空闲而不是"等待你"（后者会误报完成）。
        XCTAssertEqual(status(try box.hook("notification", ["notification_type": "idle_prompt"])), "idle")
        XCTAssertEqual(status(try box.hook("notification", ["notification_type": "elicitation_dialog"])), "question")
    }

    // 选项框弹出几秒后 Claude Code 会补发 permission_prompt 通知：等你回答期间不能被改写成需授权。
    func testPermissionNotificationDoesNotOverrideQuestion() throws {
        try box.hook("pre_tool", ["tool_name": "AskUserQuestion", "tool_input": ["questions": [["question": "选哪个？"]]]])
        let after = try box.hook("notification", ["notification_type": "permission_prompt",
                                                  "message": "Claude needs your permission to use AskUserQuestion"])
        XCTAssertEqual(status(after), "question")
        XCTAssertEqual(after?["detail"] as? String, "选哪个？")
        try box.hook("post_tool")
        XCTAssertEqual(status(try box.hook("notification", ["notification_type": "permission_prompt"])), "allow")
    }

    func testSubagentMarkersAndSessionEnd() throws {
        try box.hook("prompt")
        try box.hook("subagent_start", ["agent_id": "a1"])
        try box.hook("subagent_start", ["agent_id": "a2"])
        try box.hook("subagent_stop", ["agent_id": "a1"])
        XCTAssertEqual(box.agentCount(), 1)
        XCTAssertEqual(status(box.sessionState()), "thinking")
        XCTAssertNil(try box.hook("session_end"))
        XCTAssertEqual(box.agentCount(), 0)
    }
}

// statusline 桥：输出必须与原命令逐字节一致，卸载后原配置原样还原。
final class StatuslineBridgeTests: XCTestCase {
    func testBridgePassesThroughAndRestores() throws {
        let box = try ScriptSandbox()
        let original: [String: Any] = ["type": "command", "command": "cat > /dev/null; printf 'HUD-%s' ok", "padding": 1]
        try box.writeSettings(["statusLine": original, "model": "opus"])

        _ = try box.runScript("install-statusline.sh", ["install"])
        let line = try XCTUnwrap(try box.settings()["statusLine"] as? [String: Any])
        let bridge = try XCTUnwrap(line["command"] as? String)
        XCTAssertTrue(bridge.hasSuffix("notch-statusline.sh"))
        XCTAssertEqual(line["padding"] as? Int, 1)

        let payload = #"{"session_id":"s-1","context_window":{"used_percentage":23},"rate_limits":{"five_hour":{"used_percentage":41,"resets_at":1761100000}}}"#
        let result = try box.run("/bin/sh", [bridge], stdin: payload)
        XCTAssertEqual(result.output, "HUD-ok")
        let saved = box.home.appendingPathComponent(".claude-code-notch/statusline/s-1.json")
        XCTAssertEqual(try String(contentsOf: saved, encoding: .utf8), payload)

        // 再装一次是幂等的，不会把桥自己当成原命令备份。
        _ = try box.runScript("install-statusline.sh", ["install"])
        _ = try box.runScript("install-statusline.sh", ["uninstall"])
        let restored = try XCTUnwrap(try box.settings()["statusLine"] as? [String: Any])
        XCTAssertEqual(restored["command"] as? String, original["command"] as? String)
        XCTAssertEqual(try box.settings()["model"] as? String, "opus")
    }

    func testUninstallWithoutOriginalRemovesKey() throws {
        let box = try ScriptSandbox()
        try box.writeSettings([:])
        _ = try box.runScript("install-statusline.sh", ["install"])
        _ = try box.runScript("install-statusline.sh", ["uninstall"])
        XCTAssertNil(try box.settings()["statusLine"])
    }
}
