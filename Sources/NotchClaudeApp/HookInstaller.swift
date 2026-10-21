import Foundation

// 启动时确保 Claude Code hook 已安装且为当前版本：
// 缺失或版本过旧时，后台运行 app 内置的安装脚本（合并式，保留其它工具的 hook）。
enum HookInstaller {
    private static var hookURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/hooks/notch-status.sh")
    }

    private static var bundledScript: URL? {
        Bundle.main.url(forResource: "install-claude-hooks", withExtension: "sh")
    }

    static func ensureInstalled() {
        // 已是当前版本则跳过，避免每次启动重写全局 settings。
        guard let bundled = bundledVersion() else { return }
        if installedVersion() == bundled { return }
        runInstaller()
    }

    // 版本号唯一来源是内置安装脚本的 HOOK_VERSION=N，这里直接读它，不在 Swift 里重复维护。
    private static func bundledVersion() -> Int? {
        guard let bundledScript else { return nil }
        return firstNumber(after: "HOOK_VERSION=", in: bundledScript, scanLines: 40)
    }

    private static func installedVersion() -> Int? {
        firstNumber(after: "notch-hook-version:", in: hookURL, scanLines: 5)
    }

    private static func firstNumber(after marker: String, in url: URL, scanLines: Int) -> Int? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n").prefix(scanLines) {
            guard line.hasPrefix(marker) || line.contains("# \(marker)"),
                  let range = line.range(of: marker) else { continue }
            let digits = line[range.upperBound...]
                .drop { !$0.isNumber }
                .prefix { $0.isNumber }
            return Int(digits)
        }
        return nil
    }

    private static func runInstaller() {
        // 仅在打包为 .app 且能定位到内置脚本时执行；裸二进制(dev)运行时静默跳过。
        guard let script = bundledScript else { return }
        SettingsScript.run(script)
    }

    // 手动安装/升级（右键菜单触发），运行结束后在主线程回调结果与脚本输出。
    static func install(completion: @escaping (Bool, String) -> Void) {
        guard let script = bundledScript else {
            completion(false, "找不到内置安装脚本，请从源码目录运行 ./install-claude-hooks.sh。")
            return
        }
        SettingsScript.run(script) { ok, output in
            completion(ok, output.isEmpty ? (ok ? "hook 已安装 / 升级。" : "安装脚本无输出。") : output)
        }
    }
}

// 所有改写 ~/.claude/settings.json 的内置脚本都走这条串行队列：它们都是 jq 读改写整份文件，
// 并发跑会互相覆盖（启动时 hook 安装和 statusline 桥同时跑，实测丢过一次 statusLine 改动）。
enum SettingsScript {
    private static let queue = DispatchQueue(label: "local.notchclaude.settings-writer", qos: .utility)

    static func run(_ script: URL, arguments: [String] = [], completion: ((Bool, String) -> Void)? = nil) {
        queue.async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = [script.path] + arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            var ok = false
            var output = ""
            do {
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                ok = process.terminationStatus == 0
                output = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            } catch {
                output = "无法运行脚本：\(error.localizedDescription)"
            }
            DispatchQueue.main.async { completion?(ok, output) }
        }
    }
}
