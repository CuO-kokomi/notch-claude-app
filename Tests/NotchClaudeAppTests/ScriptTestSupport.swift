import Foundation
import XCTest

// 在临时 HOME 里跑仓库自带的安装脚本 / hook，绝不碰真实的 ~/.claude。
final class ScriptSandbox {
    let home: URL
    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    init() throws {
        home = FileManager.default.temporaryDirectory
            .appendingPathComponent("notch-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: home) }

    var settingsURL: URL { home.appendingPathComponent(".claude/settings.json") }
    var hookPath: String { home.appendingPathComponent(".claude/hooks/notch-status.sh").path }

    func writeSettings(_ json: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted])
        try data.write(to: settingsURL)
    }

    func settings() throws -> [String: Any] {
        let data = try Data(contentsOf: settingsURL)
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    @discardableResult
    func run(_ executable: String, _ arguments: [String] = [], stdin: String = "") throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        env["HOME"] = home.path
        process.environment = env
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
        try process.run()
        input.fileHandleForWriting.write(Data(stdin.utf8))
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    func runScript(_ name: String, _ arguments: [String] = []) throws -> String {
        let script = Self.repoRoot.appendingPathComponent(name).path
        let result = try run("/bin/zsh", [script] + arguments)
        XCTAssertEqual(result.status, 0, result.output)
        return result.output
    }

    // 模拟一次 Claude Code hook 事件，返回写出的会话状态（会话文件被删则为 nil）。
    @discardableResult
    func hook(_ event: String, session: String = "t1", _ payload: [String: Any] = [:]) throws -> [String: Any]? {
        var body = payload
        body["session_id"] = session
        body["cwd"] = body["cwd"] ?? "/tmp/proj"
        let data = try JSONSerialization.data(withJSONObject: body)
        try run(hookPath, [event], stdin: String(data: data, encoding: .utf8)!)
        return sessionState(session)
    }

    func sessionState(_ session: String = "t1") -> [String: Any]? {
        let url = home.appendingPathComponent(".claude-code-notch/sessions/\(session).json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    func agentCount(_ session: String = "t1") -> Int {
        let dir = home.appendingPathComponent(".claude-code-notch/sessions/\(session).agents")
        return (try? FileManager.default.contentsOfDirectory(atPath: dir.path).count) ?? 0
    }
}
