import Foundation

// 解析 Claude Code transcript（JSONL）尾部，提取任务交回时刻需要的三样信息：
// 当轮 API 错误、最后一条回复摘要、上下文窗口用量。只在会话跃迁到 waiting 时调用一次。
enum TranscriptParser {
    struct Result {
        var apiError: String?
        var lastAssistantText: String?
        // 上下文用量 tokens；窗口大小 hook 拿不到，只能给出"是否像 1M 窗口"的推断。
        var contextUsedTokens: Int?
        var contextInferred1M = false
    }

    // 只读尾部 256KB：transcript 可能很大，且需要的信息都在最近几条。
    private static let tailBytes = 256 * 1024
    private static let resultMaxLength = 300

    static func parse(path: String, sessionId: String) -> Result {
        let entries = tailEntries(path: path)
        guard !entries.isEmpty else { return Result() }
        let usage = contextUsage(entries: entries, sessionId: sessionId)
        return Result(
            apiError: currentTurnApiError(entries: entries, sessionId: sessionId),
            lastAssistantText: lastAssistantText(entries: entries, sessionId: sessionId),
            contextUsedTokens: usage?.used,
            contextInferred1M: usage?.inferred1M ?? false
        )
    }

    // MARK: - JSONL 尾部读取

    private static func tailEntries(path: String, maxBytes: Int = tailBytes) -> [[String: Any]] {
        guard let handle = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size > 0 else { return [] }

        let readLength = min(Int(size), maxBytes)
        let truncated = Int(size) > readLength
        try? handle.seek(toOffset: UInt64(Int(size) - readLength))
        guard let data = try? handle.read(upToCount: readLength),
              let text = String(data: data, encoding: .utf8) else { return [] }

        var lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        // 尾部截断读取时第一行多半是被切坏的半行，丢弃。
        if truncated && !lines.isEmpty { lines.removeFirst() }

        var entries: [[String: Any]] = []
        entries.reserveCapacity(lines.count)
        for line in lines {
            guard let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { continue }
            entries.append(obj)
        }
        return entries
    }

    // MARK: - 条目判定

    private static func matchesSession(_ entry: [String: Any], _ sessionId: String) -> Bool {
        guard let sid = entry["sessionId"] as? String else { return true }
        return sid == sessionId
    }

    private static func isSubagent(_ entry: [String: Any]) -> Bool {
        for key in ["isSidechain", "isSubagent", "is_subagent", "subagent"] {
            if entry[key] as? Bool == true { return true }
        }
        return false
    }

    // MARK: - 当轮 API 错误

    // Claude Code 把 API 错误合成为 isApiErrorMessage:true 的假 assistant 条目并发普通 Stop。
    // 只认"当轮"错误：错误之后出现 user 条目（用户重新输入）或正常 assistant 条目（已恢复）即视为过期。
    private static func currentTurnApiError(entries: [[String: Any]], sessionId: String) -> String? {
        var errorIndex: Int?
        for i in stride(from: entries.count - 1, through: 0, by: -1) {
            let entry = entries[i]
            guard entry["isApiErrorMessage"] as? Bool == true,
                  entry["sessionId"] as? String == sessionId else { continue }
            errorIndex = i
            break
        }
        guard let errorIndex else { return nil }

        for i in (errorIndex + 1)..<entries.count {
            let type = entries[i]["type"] as? String ?? ""
            if type == "user" { return nil }
            if type == "assistant" && entries[i]["isApiErrorMessage"] as? Bool != true { return nil }
        }
        return entries[errorIndex]["error"] as? String ?? "unknown"
    }

    // MARK: - 最后一条回复

    private static func lastAssistantText(entries: [[String: Any]], sessionId: String) -> String? {
        for entry in entries.reversed() {
            let type = entry["type"] as? String ?? ""
            // 撞到本会话的 user 条目说明已越过本轮边界。
            if type == "user" && matchesSession(entry, sessionId) { return nil }
            guard type == "assistant",
                  entry["isApiErrorMessage"] as? Bool != true,
                  matchesSession(entry, sessionId),
                  !isSubagent(entry) else { continue }
            let text = assistantText(from: entry)
            if !text.isEmpty { return clamp(text) }
        }
        return nil
    }

    private static func assistantText(from entry: [String: Any]) -> String {
        let content = (entry["message"] as? [String: Any])?["content"] ?? entry["content"] as Any
        var parts: [String] = []
        if let str = content as? String {
            parts.append(str)
        } else if let blocks = content as? [Any] {
            for block in blocks {
                if let str = block as? String {
                    parts.append(str)
                } else if let dict = block as? [String: Any],
                          let type = dict["type"] as? String,
                          type == "text" || type == "output_text",
                          let text = dict["text"] as? String {
                    parts.append(text)
                }
            }
        }
        return normalize(parts.joined(separator: "\n"))
    }

    private static func normalize(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: .controlCharacters.subtracting(.newlines))
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func clamp(_ text: String) -> String {
        guard text.count > resultMaxLength else { return text }
        return String(text.prefix(resultMaxLength - 1)) + "…"
    }

    // MARK: - 上下文用量

    // 当前用量取最近一条有效 assistant 条目；1M 推断：模型名带 "1m"，
    // 或本会话用量水位曾超过 200k（200k 窗口在 ~92% 就会自动压缩，超过即说明是 1M）。
    private static func contextUsage(entries: [[String: Any]], sessionId: String) -> (used: Int, inferred1M: Bool)? {
        var current: Int?
        var watermark = 0
        var modelHints1M = false
        for entry in entries.reversed() {
            guard entry["type"] as? String == "assistant",
                  entry["isApiErrorMessage"] as? Bool != true,
                  matchesSession(entry, sessionId),
                  !isSubagent(entry),
                  let message = entry["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any] else { continue }

            let used = intValue(usage["input_tokens"])
                + intValue(usage["cache_read_input_tokens"])
                + intValue(usage["cache_creation_input_tokens"])
            guard used > 0 else { continue }

            if current == nil { current = used }
            watermark = max(watermark, used)
            if (message["model"] as? String ?? "").lowercased().contains("1m") {
                modelHints1M = true
            }
        }
        guard let current else { return nil }
        return (current, modelHints1M || watermark > 200_000)
    }

    // MARK: - Antigravity transcript 上下文用量

    // 解析 Antigravity `transcript.jsonl` / `transcript_full.jsonl` 中最近一条带 token 统计的
    // `PLANNER_RESPONSE`（input_tokens + cache_read_tokens + output_tokens = 当轮结束后的上下文长度）。
    // 模型窗口：Antigravity 桌面版 Gemini 4 实际可用上下文上限为 512K（524,288，超过该水位则自动升至 1M = 1,048,576），
    // 其余模型若带 1m 或水位曾超 200k 按 1M，否则按 200k。
    static func antigravityContextUsage(entries: [[String: Any]]) -> (used: Int, limit: Int, percent: Int)? {
        var currentUsed: Int?
        var currentModel: String?
        var watermark = 0

        for entry in entries.reversed() {
            let input = intValue(entry["input_tokens"])
            let cacheRead = intValue(entry["cache_read_tokens"])
            let output = intValue(entry["output_tokens"])
            let promptUsed = input + cacheRead
            guard promptUsed > 0 else { continue }
            let used = promptUsed + output

            if currentUsed == nil {
                currentUsed = used
                currentModel = entry["model"] as? String
            }
            watermark = max(watermark, used)
        }

        guard let currentUsed else { return nil }
        let lowerModel = (currentModel ?? "").lowercased()
        let limit: Int
        if lowerModel.contains("gemini") {
            limit = watermark > 524_288 ? 1_048_576 : 524_288
        } else if lowerModel.contains("1m") || watermark > 200_000 {
            limit = 1_000_000
        } else {
            limit = 200_000
        }
        let percent = min(100, max(0, Int((Double(currentUsed) / Double(limit) * 100.0).rounded())))
        return (currentUsed, limit, percent)
    }

    // Antigravity 的 `transcript_full.jsonl` 体积较大，同目录的紧凑版 `transcript.jsonl`
    // 保留了完全相同的 token 字段且体积小 2–5 倍，优先读紧凑版尾部 64KB，缺失时回退原路径。
    static func preferredAntigravityTranscriptPath(_ path: String) -> String {
        let url = URL(fileURLWithPath: path)
        if url.lastPathComponent == "transcript_full.jsonl" {
            let compact = url.deletingLastPathComponent().appendingPathComponent("transcript.jsonl").path
            if FileManager.default.fileExists(atPath: compact) {
                return compact
            }
        }
        return path
    }

    static func antigravityContextPercent(path: String) -> Int? {
        let preferred = preferredAntigravityTranscriptPath(path)
        let preferredBytes = preferred == path ? tailBytes : 64 * 1024
        if let hit = antigravityContextUsage(entries: tailEntries(path: preferred, maxBytes: preferredBytes)) {
            return hit.percent
        }
        if preferred != path,
           let fallback = antigravityContextUsage(entries: tailEntries(path: path, maxBytes: tailBytes)) {
            return fallback.percent
        }
        return nil
    }

    // MARK: - 按文件 mtime 缓存的实时上下文读取

    final class ContextCache {
        private struct Entry {
            var mtime: Date
            var force1M: Bool
            var percent: Int?
        }

        private var cache: [String: Entry] = [:]

        func contextPercent(path: String, sessionId: String, agent: AIAgentKind, force1M: Bool) -> Int? {
            let effectivePath = agent == .antigravity ? TranscriptParser.preferredAntigravityTranscriptPath(path) : path
            let attrs = try? FileManager.default.attributesOfItem(atPath: effectivePath)
            guard let mtime = attrs?[.modificationDate] as? Date else { return nil }

            let key = "\(agent.rawValue)|\(sessionId)|\(effectivePath)"
            if let hit = cache[key], hit.mtime == mtime, hit.force1M == force1M {
                return hit.percent
            }

            let percent: Int?
            switch agent {
            case .antigravity:
                percent = TranscriptParser.antigravityContextPercent(path: path)
            case .claude:
                let entries = TranscriptParser.tailEntries(path: path)
                if let usage = TranscriptParser.contextUsage(entries: entries, sessionId: sessionId) {
                    let limit = (usage.inferred1M || force1M) ? 1_000_000.0 : 200_000.0
                    percent = min(100, max(0, Int((Double(usage.used) / limit * 100.0).rounded())))
                } else {
                    percent = nil
                }
            case .codex:
                percent = nil
            }

            cache[key] = Entry(mtime: mtime, force1M: force1M, percent: percent)
            if cache.count > 32 {
                cache = [key: Entry(mtime: mtime, force1M: force1M, percent: percent)]
            }
            return percent
        }
    }

    // MARK: - 打断检测

    // 用户在思考/输出中途按 Esc：没有任何 hook 触发，transcript 末尾会多一条
    // "[Request interrupted by user]" 的 user 条目。每秒轮询调用，按文件 mtime 缓存结论。
    final class InterruptDetector {
        private var cache: [String: (mtime: Date, interrupted: Bool)] = [:]

        func endsWithInterrupt(path: String) -> Bool {
            let attrs = try? FileManager.default.attributesOfItem(atPath: path)
            guard let mtime = attrs?[.modificationDate] as? Date else { return false }
            if let hit = cache[path], hit.mtime == mtime { return hit.interrupted }
            let result = TranscriptParser.lastTurnEntryIsInterrupt(path: path)
            cache[path] = (mtime, result)
            if cache.count > 32 { cache = [path: (mtime, result)] }
            return result
        }
    }

    fileprivate static func lastTurnEntryIsInterrupt(path: String) -> Bool {
        // 打断标记一定是最近几条之一，读 64KB 足够。
        for entry in tailEntries(path: path, maxBytes: 64 * 1024).reversed() {
            let type = entry["type"] as? String ?? ""
            if type == "assistant" { return false }
            guard type == "user", entry["isSidechain"] as? Bool != true else { continue }
            let content = (entry["message"] as? [String: Any])?["content"]
            let text: String
            if let str = content as? String {
                text = str
            } else if let blocks = content as? [[String: Any]] {
                text = blocks.compactMap { $0["text"] as? String }.joined()
            } else {
                text = ""
            }
            return text.hasPrefix("[Request interrupted by user")
        }
        return false
    }

    private static func intValue(_ value: Any?) -> Int {
        if let n = value as? Int { return n }
        if let n = value as? Double { return Int(n) }
        return 0
    }
}
