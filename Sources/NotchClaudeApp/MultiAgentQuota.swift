import Foundation
import SwiftUI
import Darwin

// 支持的多 Agent 类型：Claude Code、Codex、Antigravity。
enum AIAgentKind: String, CaseIterable, Identifiable, Codable {
    case claude
    case codex
    case antigravity

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        }
    }

    var shortName: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .antigravity: "AGY"
        }
    }

    var badgeLetter: String {
        switch self {
        case .claude: "C"
        case .codex: "X"
        case .antigravity: "A"
        }
    }

    var symbolName: String {
        switch self {
        case .claude: "brain.head.profile"
        case .codex: "terminal.fill"
        case .antigravity: "sparkles"
        }
    }

    var tint: Color {
        switch self {
        case .claude: Color(red: 0.85, green: 0.47, blue: 0.34)
        case .codex: Color(red: 0.25, green: 0.82, blue: 0.62)
        case .antigravity: Color(red: 0.45, green: 0.68, blue: 1.0)
        }
    }

    init?(looseRawValue: String?) {
        guard let raw = looseRawValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else { return nil }
        switch raw {
        case "claude", "claude-code", "claudecode": self = .claude
        case "codex", "openai-codex": self = .codex
        case "antigravity", "agy", "gemini": self = .antigravity
        default: return nil
        }
    }
}

// 统一的 Agent 额度快照（支持主/副双窗口 + Antigravity 的 3P 扩展双窗口）。
struct AgentQuotaSnapshot: Equatable {
    var agent: AIAgentKind
    var primaryLabel: String
    var primary: RateWindow?
    var secondaryLabel: String
    var secondary: RateWindow?
    var extraPrimaryLabel: String? = nil
    var extraPrimary: RateWindow? = nil
    var extraSecondaryLabel: String? = nil
    var extraSecondary: RateWindow? = nil
    var contextPercent: Int? = nil
    var modelName: String? = nil
    var planName: String? = nil
    var sourceNote: String? = nil
    var updatedAt: Date

    var hasPrimaryOrSecondary: Bool {
        primary != nil || secondary != nil
    }

    var hasExtraRates: Bool {
        extraPrimary != nil || extraSecondary != nil
    }

    var hasRates: Bool {
        hasPrimaryOrSecondary || hasExtraRates
    }
}

// MARK: - 通用解析辅助

private enum QuotaJSON {
    static func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber {
            // 避免把 Bool 当作 0/1。
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return n.doubleValue
        }
        if let s = value as? String { return Double(s) }
        return nil
    }

    static func intValue(_ value: Any?) -> Int? {
        number(value).map { Int($0.rounded()) }
    }

    static func date(_ value: Any?) -> Date? {
        if let n = number(value), n > 0 {
            return Date(timeIntervalSince1970: n > 1e12 ? n / 1000 : n)
        }
        if let s = value as? String {
            return isoDate(s)
        }
        return nil
    }

    static func isoDate(_ raw: String) -> Date? {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: raw) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }

    static func windowLabel(minutes: Int?, fallback: String) -> String {
        guard let minutes, minutes > 0 else { return fallback }
        if minutes % (24 * 60) == 0 {
            return "\(minutes / (24 * 60)) 天"
        }
        if minutes % 60 == 0 {
            return "\(minutes / 60) 小时"
        }
        return "\(minutes) 分钟"
    }

    static func readTailLines(of url: URL, maxBytes: Int = 256 * 1024) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let startOffset = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        if startOffset > 0 {
            try? handle.seek(toOffset: startOffset)
        } else {
            try? handle.seek(toOffset: 0)
        }
        guard let data = try? handle.readToEnd(), !data.isEmpty,
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return []
        }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        // 从文件中间起读时丢弃第一行可能被截断的片段。
        if startOffset > 0, !lines.isEmpty {
            lines.removeFirst()
        }
        return lines
    }

    static func findRecentRollouts(in sessionsDir: URL, maxCount: Int, maxAge: TimeInterval? = nil, now: Date = Date()) -> [(url: URL, mtime: Date)] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sessionsDir.path),
              let enumerator = fm.enumerator(
                at: sessionsDir,
                includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
              ) else { return [] }

        var matches: [(url: URL, mtime: Date)] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            guard name.hasPrefix("rollout-"), name.hasSuffix(".jsonl") else { continue }
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  values.isRegularFile == true else { continue }
            let mtime = values.contentModificationDate ?? .distantPast
            if let maxAge, now.timeIntervalSince(mtime) > maxAge { continue }
            matches.append((url, mtime))
        }
        matches.sort { $0.mtime > $1.mtime }
        if matches.count > maxCount {
            return Array(matches.prefix(maxCount))
        }
        return matches
    }
}

// MARK: - Codex 额度读取（被动 rollout 解析 + 可选 wham/usage 在线刷新）

enum CodexQuotaReader {
    static let defaultSessionsDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".codex/sessions")
    static let defaultAuthFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".codex/auth.json")

    struct RolloutLineResult: Equatable {
        var primary: RateWindow?
        var secondary: RateWindow?
        var primaryWindowMinutes: Int?
        var secondaryWindowMinutes: Int?
        var contextPercent: Int?
        var modelName: String?
        var planName: String?
        var timestamp: Date?
    }

    enum WhamError: Error, Equatable {
        case missingAuth
        case invalidToken
        case httpError(Int)
        case network(String)
        case parseFailed

        var displayMessage: String {
            switch self {
            case .missingAuth: "未找到 ~/.codex/auth.json"
            case .invalidToken: "Codex 登录凭据无效"
            case .httpError(let code):
                code == 401 || code == 403 ? "Codex 登录已过期" : "Codex API HTTP \(code)"
            case .network(let msg): "网络错误：\(msg)"
            case .parseFailed: "无法解析 Codex 配额响应"
            }
        }
    }

    // 纯函数：解析单行 Codex rollout JSONL（供单元测试直接调用）。
    static func parseRolloutLine(_ line: String, now: Date = Date()) -> RolloutLineResult? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = root["type"] as? String else { return nil }

        let lineTimestamp = (root["timestamp"] as? String).flatMap(QuotaJSON.isoDate)
        let baseDate = lineTimestamp ?? now
        let payload = root["payload"] as? [String: Any] ?? [:]

        if type == "turn_context" {
            let model = (payload["model"] as? String)
                ?? ((payload["collaboration_mode"] as? [String: Any])?["settings"] as? [String: Any])?["model"] as? String
            guard let model, !model.isEmpty else { return nil }
            return RolloutLineResult(modelName: model, timestamp: lineTimestamp)
        }

        guard type == "event_msg", let payloadType = payload["type"] as? String else { return nil }

        if payloadType == "thread_settings_applied" {
            let model = (payload["thread_settings"] as? [String: Any])?["model"] as? String
            guard let model, !model.isEmpty else { return nil }
            return RolloutLineResult(modelName: model, timestamp: lineTimestamp)
        }

        guard payloadType == "token_count" else { return nil }

        var result = RolloutLineResult(timestamp: lineTimestamp)
        var hasUsefulField = false

        if let rateLimits = payload["rate_limits"] as? [String: Any] {
            if let plan = rateLimits["plan_type"] as? String, !plan.isEmpty {
                result.planName = formatPlanName(plan)
                hasUsefulField = true
            }
            if let (window, mins) = parseRateBucket(rateLimits["primary"], baseDate: baseDate) {
                result.primary = window
                result.primaryWindowMinutes = mins
                hasUsefulField = true
            }
            if let (window, mins) = parseRateBucket(rateLimits["secondary"], baseDate: baseDate) {
                result.secondary = window
                result.secondaryWindowMinutes = mins
                hasUsefulField = true
            }
        }

        if let info = payload["info"] as? [String: Any],
           let windowSize = QuotaJSON.number(info["model_context_window"]), windowSize > 0 {
            let lastUsage = info["last_token_usage"] as? [String: Any]
            let totalUsage = info["total_token_usage"] as? [String: Any]
            let used = QuotaJSON.number(lastUsage?["total_tokens"])
                ?? QuotaJSON.number(lastUsage?["input_tokens"])
                ?? QuotaJSON.number(totalUsage?["total_tokens"])
                ?? QuotaJSON.number(totalUsage?["input_tokens"])
            if let used, used >= 0 {
                result.contextPercent = min(100, max(0, Int((used / windowSize * 100.0).rounded())))
                hasUsefulField = true
            }
        }

        return hasUsefulField ? result : nil
    }

    private static func parseRateBucket(_ raw: Any?, baseDate: Date) -> (RateWindow, Int?)? {
        guard let dict = raw as? [String: Any],
              let used = QuotaJSON.number(dict["used_percent"]) ?? QuotaJSON.number(dict["used_percentage"]) else {
            return nil
        }
        let clamped = min(100, max(0, used))
        var resetsAt = QuotaJSON.date(dict["resets_at"]) ?? QuotaJSON.date(dict["reset_at"])
        if resetsAt == nil,
           let seconds = QuotaJSON.number(dict["resets_in_seconds"]) ?? QuotaJSON.number(dict["reset_after_seconds"]),
           seconds > 0 {
            resetsAt = baseDate.addingTimeInterval(seconds)
        }
        var windowMinutes = QuotaJSON.intValue(dict["window_minutes"])
        if windowMinutes == nil,
           let windowSeconds = QuotaJSON.intValue(dict["limit_window_seconds"]), windowSeconds > 0 {
            windowMinutes = max(1, windowSeconds / 60)
        }
        return (RateWindow(usedPercent: clamped, resetsAt: resetsAt), windowMinutes)
    }

    private static func formatPlanName(_ raw: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "plus": return "Plus"
        case "pro": return "Pro"
        case "team": return "Team"
        case "enterprise": return "Enterprise"
        case "free": return "Free"
        default: return raw.prefix(1).uppercased() + raw.dropFirst()
        }
    }

    // 被动扫描：读最近修改的最多 8 个 rollout-*.jsonl 尾部 256KB，零网络、零 token。
    static func readFromRollouts(sessionsDir: URL = defaultSessionsDir, now: Date = Date()) -> AgentQuotaSnapshot? {
        let files = QuotaJSON.findRecentRollouts(in: sessionsDir, maxCount: 8, now: now)
        guard !files.isEmpty else { return nil }

        var bestPrimary: RateWindow?
        var bestSecondary: RateWindow?
        var primaryMinutes: Int?
        var secondaryMinutes: Int?
        var bestPlan: String?
        var bestRatesAt: Date?

        var latestContext: Int?
        var latestModel: String?
        var latestMetaAt: Date?

        for file in files {
            let lines = QuotaJSON.readTailLines(of: file.url, maxBytes: 256 * 1024)
            guard !lines.isEmpty else { continue }

            for line in lines.reversed() {
                guard let parsed = parseRolloutLine(line, now: file.mtime) else { continue }
                let eventDate = parsed.timestamp ?? file.mtime

                if latestContext == nil, let ctx = parsed.contextPercent {
                    latestContext = ctx
                    if latestMetaAt == nil { latestMetaAt = eventDate }
                }
                if latestModel == nil, let model = parsed.modelName {
                    latestModel = model
                    if latestMetaAt == nil { latestMetaAt = eventDate }
                }
                if bestPlan == nil, let plan = parsed.planName {
                    bestPlan = plan
                }
                if bestPrimary == nil && bestSecondary == nil,
                   (parsed.primary != nil || parsed.secondary != nil) {
                    bestPrimary = parsed.primary
                    bestSecondary = parsed.secondary
                    primaryMinutes = parsed.primaryWindowMinutes
                    secondaryMinutes = parsed.secondaryWindowMinutes
                    bestRatesAt = eventDate
                }
                if bestPrimary != nil && latestContext != nil && latestModel != nil {
                    break
                }
            }
            if bestPrimary != nil && latestContext != nil && latestModel != nil {
                break
            }
        }

        guard bestPrimary != nil || bestSecondary != nil || latestContext != nil || latestModel != nil else {
            return nil
        }

        return AgentQuotaSnapshot(
            agent: .codex,
            primaryLabel: QuotaJSON.windowLabel(minutes: primaryMinutes, fallback: "5 小时"),
            primary: bestPrimary,
            secondaryLabel: QuotaJSON.windowLabel(minutes: secondaryMinutes, fallback: "7 天"),
            secondary: bestSecondary,
            contextPercent: latestContext,
            modelName: latestModel,
            planName: bestPlan,
            sourceNote: bestPrimary != nil || bestSecondary != nil ? "本地会话同步" : "本地会话无配额字段",
            updatedAt: bestRatesAt ?? latestMetaAt ?? now
        )
    }

    // 纯函数：解析 ChatGPT wham/usage 接口返回的 JSON（供单元测试直接调用）。
    static func parseWhamUsageJSON(_ data: Data, now: Date = Date()) -> AgentQuotaSnapshot? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let planRaw = root["plan_type"] as? String
        let planName = planRaw.map(formatPlanName)

        let rateLimit = (root["rate_limit"] as? [String: Any])
            ?? (root["rate_limits"] as? [String: Any])
            ?? root

        let primaryParsed = parseRateBucket(rateLimit["primary_window"] ?? rateLimit["primary"], baseDate: now)
        let secondaryParsed = parseRateBucket(rateLimit["secondary_window"] ?? rateLimit["secondary"], baseDate: now)

        guard primaryParsed != nil || secondaryParsed != nil else { return nil }

        return AgentQuotaSnapshot(
            agent: .codex,
            primaryLabel: QuotaJSON.windowLabel(minutes: primaryParsed?.1, fallback: "5 小时"),
            primary: primaryParsed?.0,
            secondaryLabel: QuotaJSON.windowLabel(minutes: secondaryParsed?.1, fallback: "7 天"),
            secondary: secondaryParsed?.0,
            planName: planName,
            sourceNote: "Codex 在线刷新",
            updatedAt: now
        )
    }

    // 主动在线刷新：仅在用户显式开启「Codex 在线刷新」或手动点刷新按钮时调用。
    static func fetchFromWhamAPI(authFile: URL = defaultAuthFile) async -> Result<AgentQuotaSnapshot, WhamError> {
        guard let (token, accountID) = loadAuthCredentials(from: authFile) else {
            return .failure(FileManager.default.fileExists(atPath: authFile.path) ? .invalidToken : .missingAuth)
        }
        guard let url = URL(string: "https://chatgpt.com/backend-api/wham/usage") else {
            return .failure(.parseFailed)
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let accountID, !accountID.isEmpty {
            request.setValue(accountID, forHTTPHeaderField: "ChatGPT-Account-Id")
        }
        request.setValue("Codex Desktop", forHTTPHeaderField: "originator")
        request.setValue("Codex Desktop/1.0 (Mac OS; arm64)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return .failure(.httpError(http.statusCode))
            }
            guard let snapshot = parseWhamUsageJSON(data, now: Date()) else {
                return .failure(.parseFailed)
            }
            return .success(snapshot)
        } catch {
            return .failure(.network(error.localizedDescription))
        }
    }

    private static func loadAuthCredentials(from authFile: URL) -> (token: String, accountID: String?)? {
        guard let data = try? Data(contentsOf: authFile),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let tokens = json["tokens"] as? [String: Any]
        let accessToken = (tokens?["access_token"] as? String)
            ?? (json["access_token"] as? String)
        guard let token = accessToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else {
            return nil
        }
        var accountID = (tokens?["account_id"] as? String)
            ?? (json["account_id"] as? String)
        if accountID == nil || accountID?.isEmpty == true {
            accountID = extractAccountIDFromJWT(token)
        }
        return (token, accountID)
    }

    static func extractAccountIDFromJWT(_ jwt: String) -> String? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var base64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder != 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        guard let payloadData = Data(base64Encoded: base64),
              let payload = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any] else {
            return nil
        }
        if let authClaim = payload["https://api.openai.com/auth"] as? [String: Any],
           let id = authClaim["chatgpt_account_id"] as? String, !id.isEmpty {
            return id
        }
        if let id = payload["https://api.openai.com/auth.chatgpt_account_id"] as? String, !id.isEmpty {
            return id
        }
        return nil
    }
}

// MARK: - Antigravity (agy) 额度读取（被动 statusLine 桥快照）

enum AntigravityQuotaReader {
    static let defaultDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude-code-notch/agy-statusline")

    // 纯函数：解析 agy statusLine 写入的 JSON（供单元测试直接调用）。
    static func parseStatuslineJSON(_ data: Data, mtime: Date = Date()) -> AgentQuotaSnapshot? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let quota = root["quota"] as? [String: Any] ?? [:]
        let gemini5h = parseAgyBucket(quota["gemini-5h"], mtime: mtime)
        let geminiWeekly = parseAgyBucket(quota["gemini-weekly"], mtime: mtime)
        let thirdParty5h = parseAgyBucket(quota["3p-5h"], mtime: mtime)
        let thirdPartyWeekly = parseAgyBucket(quota["3p-weekly"], mtime: mtime)

        var contextPercent: Int?
        if let ctxWindow = root["context_window"] as? [String: Any],
           let used = QuotaJSON.number(ctxWindow["used_percentage"]) {
            contextPercent = min(100, max(0, Int(used.rounded())))
        }

        var modelName: String?
        if let modelDict = root["model"] as? [String: Any] {
            modelName = (modelDict["display_name"] as? String) ?? (modelDict["id"] as? String)
        } else if let modelString = root["model"] as? String, !modelString.isEmpty {
            modelName = modelString
        }

        let hasAny = gemini5h != nil || geminiWeekly != nil || thirdParty5h != nil || thirdPartyWeekly != nil
            || contextPercent != nil || modelName != nil
        guard hasAny else { return nil }

        return AgentQuotaSnapshot(
            agent: .antigravity,
            primaryLabel: "Gemini 5h",
            primary: gemini5h,
            secondaryLabel: "Gemini 周",
            secondary: geminiWeekly,
            extraPrimaryLabel: thirdParty5h != nil ? "3P 5h" : nil,
            extraPrimary: thirdParty5h,
            extraSecondaryLabel: thirdPartyWeekly != nil ? "3P 周" : nil,
            extraSecondary: thirdPartyWeekly,
            contextPercent: contextPercent,
            modelName: modelName,
            sourceNote: "agy 状态栏同步",
            updatedAt: mtime
        )
    }

    private static func parseAgyBucket(_ raw: Any?, mtime: Date) -> RateWindow? {
        guard let dict = raw as? [String: Any] else { return nil }
        let usedPercent: Double
        if let remaining = QuotaJSON.number(dict["remaining_fraction"]) {
            usedPercent = min(100, max(0, (1.0 - remaining) * 100.0))
        } else if let used = QuotaJSON.number(dict["used_percentage"]) ?? QuotaJSON.number(dict["used_percent"]) {
            usedPercent = min(100, max(0, used))
        } else {
            return nil
        }

        var resetsAt: Date?
        if let resetIn = QuotaJSON.number(dict["reset_in_seconds"]), resetIn > 0 {
            resetsAt = mtime.addingTimeInterval(resetIn)
        } else {
            resetsAt = QuotaJSON.date(dict["resets_at"]) ?? QuotaJSON.date(dict["reset_at"])
        }
        return RateWindow(usedPercent: usedPercent, resetsAt: resetsAt)
    }

    static func readFromStatusline(dir: URL = defaultDir, now: Date = Date()) -> AgentQuotaSnapshot? {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return nil }

        var files: [(url: URL, mtime: Date)] = urls
            .filter { $0.pathExtension == "json" }
            .map { url in
                let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                return (url, mtime)
            }
        files.sort { $0.mtime > $1.mtime }

        var fallbackMeta: AgentQuotaSnapshot?
        for (index, file) in files.enumerated() {
            if index > 0 && now.timeIntervalSince(file.mtime) > 24 * 3600 {
                try? fm.removeItem(at: file.url)
                continue
            }
            guard let data = try? Data(contentsOf: file.url),
                  let snapshot = parseStatuslineJSON(data, mtime: file.mtime) else { continue }
            if snapshot.hasRates {
                return snapshot
            }
            if fallbackMeta == nil {
                fallbackMeta = snapshot
            }
        }
        return fallbackMeta
    }
}

// MARK: - Codex 被动会话状态扫描（rollout JSONL 兜底）

enum CodexRolloutStatusReader {
    static let defaultSessionsDir = CodexQuotaReader.defaultSessionsDir

    // 纯函数：解析 rollout 尾部行推导 Codex 会话状态（供单元测试直接调用）。
    static func parseRolloutStatus(lines: [String], sessionId: String, mtime: Date) -> ClaudeSession? {
        guard !lines.isEmpty else { return nil }

        var resolvedID = sessionId
        var cwd: String?
        var status: ClaudeStatus = .idle
        var tool: String?
        var detail: String?
        var toolStartedAt: Date?
        var lastTimestamp: Date?
        var lastAssistant: String?
        var contextPercent: Int?
        var sawRelevantEvent = false

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  let data = trimmed.data(using: .utf8),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = root["type"] as? String else { continue }

            let ts = (root["timestamp"] as? String).flatMap(QuotaJSON.isoDate)
            if let ts { lastTimestamp = ts }
            let payload = root["payload"] as? [String: Any] ?? [:]

            switch type {
            case "session_meta":
                if let id = (payload["session_id"] as? String) ?? (payload["id"] as? String), !id.isEmpty {
                    resolvedID = id
                }
                if let path = payload["cwd"] as? String, !path.isEmpty {
                    cwd = path
                }
                sawRelevantEvent = true

            case "event_msg":
                guard let payloadType = payload["type"] as? String else { continue }
                switch payloadType {
                case "task_started", "user_message":
                    status = .thinking
                    tool = nil
                    detail = nil
                    toolStartedAt = nil
                    sawRelevantEvent = true
                case "context_compacted":
                    status = .thinking
                    tool = nil
                    detail = nil
                    sawRelevantEvent = true
                case "task_complete":
                    status = .waiting
                    tool = nil
                    detail = nil
                    toolStartedAt = nil
                    if let msg = (payload["last_agent_message"] as? String)
                        ?? (payload["last_assistant_message"] as? String)
                        ?? (payload["message"] as? String),
                       !msg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        lastAssistant = String(msg.prefix(400))
                    }
                    sawRelevantEvent = true
                case "turn_aborted":
                    status = .idle
                    tool = nil
                    detail = nil
                    toolStartedAt = nil
                    sawRelevantEvent = true
                case "token_count":
                    if let parsed = CodexQuotaReader.parseRolloutLine(trimmed, now: mtime),
                       let pct = parsed.contextPercent {
                        contextPercent = pct
                    }
                default:
                    break
                }

            case "response_item":
                guard let payloadType = payload["type"] as? String else { continue }
                switch payloadType {
                case "function_call", "custom_tool_call":
                    status = .running
                    let name = payload["name"] as? String
                    tool = name
                    detail = extractToolDetail(payload: payload, toolName: name)
                    toolStartedAt = ts ?? mtime
                    sawRelevantEvent = true
                case "function_call_output", "custom_tool_call_output":
                    if status == .running {
                        status = .thinking
                        tool = nil
                        detail = nil
                        toolStartedAt = nil
                    }
                    sawRelevantEvent = true
                case "message":
                    if (payload["role"] as? String) == "assistant",
                       let content = payload["content"] as? [[String: Any]] {
                        let text = content.compactMap { part -> String? in
                            guard let t = part["text"] as? String, !t.isEmpty else { return nil }
                            return t
                        }.joined(separator: " ")
                        if !text.isEmpty {
                            lastAssistant = String(text.prefix(400))
                        }
                    }
                default:
                    break
                }

            default:
                break
            }
        }

        guard sawRelevantEvent else { return nil }

        let sanitizedID = resolvedID.hasPrefix("codex-") ? resolvedID : "codex-\(resolvedID)"
        return ClaudeSession(
            id: sanitizedID,
            status: status,
            tool: tool,
            detail: detail,
            projectName: cwd.flatMap { URL(fileURLWithPath: $0).lastPathComponent },
            pid: nil,
            transcriptPath: nil,
            toolStartedAt: toolStartedAt,
            updatedAt: lastTimestamp ?? mtime,
            hookResult: lastAssistant,
            lastResult: nil,
            contextPercent: contextPercent,
            cwd: cwd,
            agent: .codex
        )
    }

    private static func extractToolDetail(payload: [String: Any], toolName: String?) -> String? {
        var argsDict: [String: Any]?
        if let dict = payload["arguments"] as? [String: Any] {
            argsDict = dict
        } else if let str = payload["arguments"] as? String,
                  let data = str.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            argsDict = parsed
        } else if let dict = payload["input"] as? [String: Any] {
            argsDict = dict
        }

        var raw: String?
        if let args = argsDict {
            raw = (args["cmd"] as? String)
                ?? (args["command"] as? String)
                ?? (args["file_path"] as? String)
                ?? (args["path"] as? String)
                ?? (args["pattern"] as? String)
                ?? (args["query"] as? String)
                ?? (args["url"] as? String)
        } else if let inputStr = payload["input"] as? String, !inputStr.isEmpty {
            raw = inputStr
        }
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        let lowerTool = toolName?.lowercased() ?? ""
        if text.hasPrefix("/") && !lowerTool.contains("shell") && !lowerTool.contains("exec") && !lowerTool.contains("bash") {
            text = URL(fileURLWithPath: text).lastPathComponent
        }
        let collapsed = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return collapsed.count > 56 ? String(collapsed.prefix(56)) : collapsed
    }

    // 扫描最近 10 分钟内更新的 rollout；仅当 codex 进程存活或 rollout 在 3 分钟内更新过才纳入。
    static func scan(
        sessionsDir: URL = defaultSessionsDir,
        maxAge: TimeInterval = 10 * 60,
        activeWindowWithoutProcess: TimeInterval = 3 * 60,
        now: Date = Date()
    ) -> [ClaudeSession] {
        let files = QuotaJSON.findRecentRollouts(in: sessionsDir, maxCount: 6, maxAge: maxAge, now: now)
        guard !files.isEmpty else { return [] }

        let codexAlive = isCodexProcessRunning()
        var results: [ClaudeSession] = []

        for file in files {
            let age = now.timeIntervalSince(file.mtime)
            guard codexAlive || age <= activeWindowWithoutProcess else { continue }

            // 同时读文件开头一行拿 session_meta（cwd / session_id），再拼尾部 64KB 拿最新状态。
            var lines: [String] = []
            if let head = readFirstSessionMetaLine(of: file.url) {
                lines.append(head)
            }
            lines.append(contentsOf: QuotaJSON.readTailLines(of: file.url, maxBytes: 64 * 1024))

            let fallbackID = extractSessionID(from: file.url.lastPathComponent)
            guard var session = parseRolloutStatus(lines: lines, sessionId: fallbackID, mtime: file.mtime) else {
                continue
            }
            // 无存活 codex 进程且文件超过 60 秒未写入时，避免永远卡在 running/thinking。
            if !codexAlive && session.status.isActive && age > 60 {
                session.status = .idle
                session.tool = nil
                session.detail = nil
                session.toolStartedAt = nil
            }
            results.append(session)
        }
        return results
    }

    private static func readFirstSessionMetaLine(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 8192),
              let text = String(data: data, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n", omittingEmptySubsequences: true).prefix(5) {
            if line.contains("\"session_meta\"") {
                return String(line)
            }
        }
        return nil
    }

    private static func extractSessionID(from filename: String) -> String {
        if let range = filename.range(
            of: #"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"#,
            options: .regularExpression
        ) {
            return String(filename[range])
        }
        return (filename as NSString).deletingPathExtension
    }

    // 轻量检测是否有 codex 进程在跑（直接调用 libproc，不派生子进程）。
    static func isCodexProcessRunning() -> Bool {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return false }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let bytes = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard bytes > 0 else { return false }
        let actualCount = Int(bytes) / MemoryLayout<pid_t>.size
        var nameBuf = [CChar](repeating: 0, count: 64)
        for i in 0..<actualCount {
            let pid = pids[i]
            guard pid > 0 else { continue }
            let len = proc_name(pid, &nameBuf, UInt32(nameBuf.count))
            if len > 0 {
                let name = String(cString: nameBuf).lowercased()
                if name == "codex" || name.hasPrefix("codex-") {
                    return true
                }
            }
        }
        return false
    }
}

// MARK: - 多 Agent Hook 自动安装 / 升级检查

enum MultiAgentHookInstaller {
    private static var codexDir: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    }

    private static var codexHookURL: URL {
        codexDir.appendingPathComponent("hooks/notch-codex-status.sh")
    }

    private static var geminiDir: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini")
    }

    private static var agyHookURL: URL {
        geminiDir.appendingPathComponent("hooks/notch-agy-status.sh")
    }

    private static var bundledScript: URL? {
        Bundle.main.url(forResource: "install-agent-hooks", withExtension: "sh")
    }

    static func ensureInstalled() {
        guard let bundled = bundledVersion(), let script = bundledScript else { return }
        let fm = FileManager.default
        let hasCodex = fm.fileExists(atPath: codexDir.path)
        let hasGemini = fm.fileExists(atPath: geminiDir.path)
        guard hasCodex || hasGemini else { return }

        let codexNeedsInstall = hasCodex && installedVersion(at: codexHookURL) != bundled
        let agyNeedsInstall = hasGemini && installedVersion(at: agyHookURL) != bundled
        guard codexNeedsInstall || agyNeedsInstall else { return }

        SettingsScript.run(script)
    }

    static func install(completion: @escaping (Bool, String) -> Void) {
        guard let script = bundledScript else {
            completion(false, "找不到内置安装脚本，请从源码目录运行 ./install-agent-hooks.sh。")
            return
        }
        SettingsScript.run(script) { ok, output in
            completion(ok, output.isEmpty ? (ok ? "多 Agent hook 已安装 / 升级。" : "安装脚本无输出。") : output)
        }
    }

    static func bundledVersion() -> Int? {
        guard let bundledScript else { return nil }
        return firstNumber(after: "AGENT_HOOK_VERSION=", in: bundledScript, scanLines: 30)
    }

    private static func installedVersion(at url: URL) -> Int? {
        firstNumber(after: "notch-agent-hook-version:", in: url, scanLines: 5)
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
}
