import Foundation
import SwiftUI
import Darwin
import SQLite3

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
        case .claude: "sparkle"
        case .codex: "terminal.fill"
        case .antigravity: "sparkles"
        }
    }

    var tint: Color {
        switch self {
        case .claude: Color(red: 0.85, green: 0.47, blue: 0.34)
        case .codex: Color(red: 0.78, green: 0.83, blue: 0.94)
        case .antigravity: Color(red: 0.36, green: 0.64, blue: 1.0)
        }
    }

    var iconResourceName: String {
        switch self {
        case .claude: "agent-claude"
        case .codex: "agent-codex"
        case .antigravity: "agent-antigravity"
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

private enum AIAgentIconCache {
    private static var cache: [String: NSImage] = [:]
    private static let lock = NSLock()

    static func image(for agent: AIAgentKind) -> NSImage? {
        let name = agent.iconResourceName
        lock.lock()
        if let hit = cache[name] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        let url: URL? = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "icons")
            ?? Bundle.main.url(forResource: name, withExtension: "png")
            ?? devResourceURL(name: name)

        guard let url, let img = NSImage(contentsOf: url) else { return nil }
        lock.lock()
        cache[name] = img
        lock.unlock()
        return img
    }

    private static func devResourceURL(name: String) -> URL? {
        let sourceDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let repoRoot = sourceDir.deletingLastPathComponent().deletingLastPathComponent()
        let candidate = repoRoot.appendingPathComponent("Resources/icons/\(name).png")
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }
}

// 统一的 AI 品牌图标（使用真实矢量渲染 PNG：Claude 珊瑚放射星、OpenAI Codex 编织花结、Antigravity 四色拱形 A）。
struct AIAgentIconView: View {
    let agent: AIAgentKind
    var size: CGFloat = 14
    var dimmed: Bool = false

    var body: some View {
        Group {
            if let nsImage = AIAgentIconCache.image(for: agent) {
                Image(nsImage: nsImage)
                    .interpolation(.high)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: agent.symbolName)
                    .font(.system(size: size * 0.85, weight: .bold))
                    .foregroundStyle(agent.tint)
            }
        }
        .frame(width: size, height: size)
        .opacity(dimmed ? 0.52 : 1.0)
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
           let windowSize = QuotaJSON.number(info["model_context_window"]), windowSize > 0,
           let lastUsage = info["last_token_usage"] as? [String: Any] {
            // 只取 last_token_usage（当轮上下文），绝不回退到 total_token_usage（跨轮累计 token）。
            let used = QuotaJSON.number(lastUsage["total_tokens"])
                ?? QuotaJSON.number(lastUsage["input_tokens"])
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

// MARK: - Antigravity (AGY) 额度读取（被动 CLI statusLine + 桌面版 Cloud Code API）

enum AntigravityQuotaReader {
    static let defaultDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude-code-notch/agy-statusline")

    // 可选本机环境变量配置 OAuth 客户端（不在源码中硬编码密钥）；未配置时直接复用桌面版维护的 access_token。
    private static var oauthClientID: String? {
        let value = ProcessInfo.processInfo.environment["ANTIGRAVITY_OAUTH_CLIENT_ID"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (value?.isEmpty == false) ? value : nil
    }
    private static var oauthClientSecret: String? {
        let value = ProcessInfo.processInfo.environment["ANTIGRAVITY_OAUTH_CLIENT_SECRET"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (value?.isEmpty == false) ? value : nil
    }
    private static let oauthTokenURL = "https://oauth2.googleapis.com/token"
    private static let oauthUserAgent = "vscode/1.X.X (Antigravity/4.3.0)"
    private static let cloudCodeDailyBaseURL = "https://daily-cloudcode-pa.googleapis.com"
    private static let cloudCodeProdBaseURL = "https://cloudcode-pa.googleapis.com"
    private static let ideVersion = "2.25.0"

    struct StoredCredential: Equatable {
        var accessToken: String?
        var refreshToken: String?
        var expiry: Date?
    }

    enum DesktopError: Error, Equatable {
        case missingCredential
        case keychainDenied
        case oauthFailed(String)
        case httpError(Int)
        case network(String)
        case emptyQuota

        var displayMessage: String {
            switch self {
            case .missingCredential: "未检测到 Antigravity 登录凭据"
            case .keychainDenied: "未授权读取钥匙串凭据"
            case .oauthFailed(let msg): "Antigravity 登录刷新失败：\(msg)"
            case .httpError(let code):
                code == 401 || code == 403 ? "请打开 Antigravity 桌面版刷新登录" : "Antigravity API HTTP \(code)"
            case .network(let msg): "网络错误：\(msg)"
            case .emptyQuota: "暂无可用的 Antigravity 配额数据"
            }
        }
    }

    private actor TokenCache {
        var accessToken: String?
        var expiry: Date?
        var refreshToken: String?

        func validToken(now: Date = Date()) -> String? {
            guard let token = accessToken, !token.isEmpty,
                  let expiry, expiry.timeIntervalSince(now) > 300 else {
                return nil
            }
            return token
        }

        func store(accessToken: String, expiry: Date, refreshToken: String?) {
            self.accessToken = accessToken
            self.expiry = expiry
            if let refreshToken, !refreshToken.isEmpty {
                self.refreshToken = refreshToken
            }
        }

        func invalidateAccessToken() {
            accessToken = nil
            expiry = nil
        }

        func cachedRefreshToken() -> String? {
            refreshToken
        }
    }

    private static let tokenCache = TokenCache()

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
            extraPrimaryLabel: thirdParty5h != nil ? "Claude 5h" : nil,
            extraPrimary: thirdParty5h,
            extraSecondaryLabel: thirdPartyWeekly != nil ? "Claude 周" : nil,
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
        if let remaining = QuotaJSON.number(dict["remaining_fraction"]) ?? QuotaJSON.number(dict["remainingFraction"]) {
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
            resetsAt = QuotaJSON.date(dict["resets_at"])
                ?? QuotaJSON.date(dict["reset_at"])
                ?? QuotaJSON.date(dict["resetTime"])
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
                  var snapshot = parseStatuslineJSON(data, mtime: file.mtime) else { continue }
            // 超过 30 分钟未更新的 statusline 文件不携带历史会话上下文，避免旧 CLI 读数污染桌面会话。
            if now.timeIntervalSince(file.mtime) > 30 * 60 {
                snapshot.contextPercent = nil
            }
            if snapshot.hasRates {
                return snapshot
            }
            if fallbackMeta == nil {
                fallbackMeta = snapshot
            }
        }
        return fallbackMeta
    }

    // 按会话维度提取近期（默认 30 分钟内）agy statusLine 上下文，键与 hook 写入的 `agy-<conversation_id>` 对齐。
    static func readStatuslineContexts(
        dir: URL = defaultDir,
        maxAge: TimeInterval = 30 * 60,
        now: Date = Date()
    ) -> [String: LiveContext] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return [:] }

        var contexts: [String: LiveContext] = [:]
        for url in urls where url.pathExtension == "json" {
            let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            guard now.timeIntervalSince(mtime) <= maxAge else { continue }
            guard let data = try? Data(contentsOf: url),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

            let rawCID = ((root["conversation_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines))
                .flatMap { $0.isEmpty ? nil : $0 }
                ?? ((root["session_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines))
                    .flatMap { $0.isEmpty ? nil : $0 }
            guard let rawCID else { continue }

            guard let ctxWindow = root["context_window"] as? [String: Any],
                  let used = QuotaJSON.number(ctxWindow["used_percentage"]) else { continue }

            let sanitized = rawCID.replacingOccurrences(of: #"[^a-zA-Z0-9._-]"#, with: "_", options: .regularExpression)
            let sessionKey = sanitized.hasPrefix("agy-") ? sanitized : "agy-\(sanitized)"
            let model: String? = {
                if let dict = root["model"] as? [String: Any] {
                    return (dict["display_name"] as? String) ?? (dict["id"] as? String)
                }
                return root["model"] as? String
            }()

            let entry = LiveContext(
                percent: min(100, max(0, Int(used.rounded()))),
                windowSize: QuotaJSON.intValue(ctxWindow["context_window_size"]),
                model: model,
                updatedAt: mtime
            )
            if let existing = contexts[sessionKey], existing.updatedAt > mtime {
                continue
            }
            contexts[sessionKey] = entry
        }
        return contexts
    }

    // MARK: - 桌面版凭据与 Cloud Code API 解析（纯函数，便于单测）

    static func parseCredentialSecret(_ rawSecret: String) -> StoredCredential? {
        let trimmed = rawSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let jsonString: String
        if trimmed.hasPrefix("go-keyring-base64:") {
            let b64 = String(trimmed.dropFirst("go-keyring-base64:".count))
            guard let decoded = Data(base64Encoded: b64),
                  let text = String(data: decoded, encoding: .utf8) else {
                return nil
            }
            jsonString = text
        } else {
            jsonString = trimmed
        }

        guard let data = jsonString.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let tokenObj = (root["token"] as? [String: Any]) ?? root
        let access = (tokenObj["access_token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let refresh = (tokenObj["refresh_token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let expiry = QuotaJSON.date(tokenObj["expiry"]) ?? QuotaJSON.date(tokenObj["expiry_timestamp"])

        let validAccess = (access?.isEmpty == false) ? access : nil
        let validRefresh = (refresh?.isEmpty == false) ? refresh : nil
        guard validAccess != nil || validRefresh != nil else { return nil }
        return StoredCredential(accessToken: validAccess, refreshToken: validRefresh, expiry: expiry)
    }

    static func parseQuotaSummaryJSON(
        _ data: Data,
        planName: String? = nil,
        now: Date = Date()
    ) -> AgentQuotaSnapshot? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let groups = root["groups"] as? [[String: Any]] else {
            return nil
        }

        var gemini5h: RateWindow?
        var geminiWeekly: RateWindow?
        var thirdParty5h: RateWindow?
        var thirdPartyWeekly: RateWindow?

        for group in groups {
            guard let buckets = group["buckets"] as? [[String: Any]] else { continue }
            for bucket in buckets {
                guard let id = (bucket["bucketId"] as? String)?.lowercased(),
                      let window = parseAgyBucket(bucket, mtime: now) else { continue }
                switch id {
                case "gemini-5h", "gemini:5h":
                    gemini5h = window
                case "gemini-weekly", "gemini:weekly":
                    geminiWeekly = window
                case "3p-5h", "claude:5h":
                    thirdParty5h = window
                case "3p-weekly", "claude:weekly":
                    thirdPartyWeekly = window
                default:
                    break
                }
            }
        }

        guard gemini5h != nil || geminiWeekly != nil || thirdParty5h != nil || thirdPartyWeekly != nil else {
            return nil
        }

        return AgentQuotaSnapshot(
            agent: .antigravity,
            primaryLabel: "Gemini 5h",
            primary: gemini5h,
            secondaryLabel: "Gemini 周",
            secondary: geminiWeekly,
            extraPrimaryLabel: thirdParty5h != nil ? "Claude 5h" : nil,
            extraPrimary: thirdParty5h,
            extraSecondaryLabel: thirdPartyWeekly != nil ? "Claude 周" : nil,
            extraSecondary: thirdPartyWeekly,
            planName: planName,
            sourceNote: "Antigravity 桌面同步",
            updatedAt: now
        )
    }

    static func parseAvailableModelsJSON(
        _ data: Data,
        planName: String? = nil,
        now: Date = Date()
    ) -> AgentQuotaSnapshot? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = root["models"] as? [String: Any] else {
            return nil
        }

        var worstGemini: RateWindow?
        var worstThirdParty: RateWindow?

        for (name, rawInfo) in models {
            guard let info = rawInfo as? [String: Any],
                  let quotaInfo = info["quotaInfo"] as? [String: Any],
                  let window = parseAgyBucket(quotaInfo, mtime: now) else { continue }
            let lower = name.lowercased()
            if lower.contains("gemini") {
                if worstGemini == nil || window.usedPercent > worstGemini!.usedPercent {
                    worstGemini = window
                }
            } else if lower.contains("claude") || lower.contains("gpt") {
                if worstThirdParty == nil || window.usedPercent > worstThirdParty!.usedPercent {
                    worstThirdParty = window
                }
            }
        }

        guard worstGemini != nil || worstThirdParty != nil else { return nil }

        return AgentQuotaSnapshot(
            agent: .antigravity,
            primaryLabel: "Gemini",
            primary: worstGemini,
            secondaryLabel: "Claude",
            secondary: worstThirdParty,
            planName: planName,
            sourceNote: "Antigravity 桌面同步",
            updatedAt: now
        )
    }

    private static func formatTierName(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let lower = raw.lowercased()
        if lower.contains("ultra") { return "Ultra" }
        if lower.contains("pro") { return "Pro" }
        if lower.contains("enterprise") { return "Enterprise" }
        if lower.contains("standard") { return "Standard" }
        if lower.contains("free") { return "Free" }
        return raw
    }

    // MARK: - 本机桌面凭据读取（只读：回退文件 → Keychain → 旧版 state.vscdb）

    private static func loadDesktopCredential() -> Result<StoredCredential, DesktopError> {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let plainCandidates = [
            home.appendingPathComponent(".gemini/jetski-standalone-oauth-token"),
            home.appendingPathComponent(".gemini/antigravity-cli/antigravity-oauth-token"),
        ]
        for url in plainCandidates {
            if let text = try? String(contentsOf: url, encoding: .utf8),
               let cred = parseCredentialSecret(text) {
                return .success(cred)
            }
        }

        switch readKeychainCredential() {
        case .success(let cred):
            return .success(cred)
        case .failure(.keychainDenied):
            // 钥匙串被拒绝时再试旧版 IDE 数据库，若也没有就明确回报钥匙串未授权。
            if let legacy = readLegacyStateVscdbCredential() {
                return .success(legacy)
            }
            return .failure(.keychainDenied)
        case .failure:
            if let legacy = readLegacyStateVscdbCredential() {
                return .success(legacy)
            }
            return .failure(.missingCredential)
        }
    }

    private static func readKeychainCredential() -> Result<StoredCredential, DesktopError> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", "gemini", "-a", "antigravity", "-w"]
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return .failure(.missingCredential)
        }

        let deadline = Date().addingTimeInterval(10)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            return .failure(.keychainDenied)
        }

        let status = process.terminationStatus
        guard status == 0 else {
            // 44 = errSecItemNotFound；128/36 等多为用户取消授权。
            if status == 44 { return .failure(.missingCredential) }
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            if errText.localizedCaseInsensitiveContains("could not be found") {
                return .failure(.missingCredential)
            }
            return .failure(.keychainDenied)
        }

        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        guard let raw = String(data: data, encoding: .utf8),
              let cred = parseCredentialSecret(raw) else {
            return .failure(.missingCredential)
        }
        return .success(cred)
    }

    // 兼容旧版 Antigravity IDE (<2.6)：只读查询 state.vscdb 中 oauthToken 里的 Google OAuth token。
    private static func readLegacyStateVscdbCredential() -> StoredCredential? {
        let appSupport = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support")
        let candidates = [
            appSupport.appendingPathComponent("Antigravity IDE/User/globalStorage/state.vscdb"),
            appSupport.appendingPathComponent("Antigravity/User/globalStorage/state.vscdb"),
        ]
        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            var db: OpaquePointer?
            guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
                if let db { sqlite3_close(db) }
                continue
            }
            defer { sqlite3_close(db) }

            let sql = "SELECT value FROM ItemTable WHERE key = 'antigravityUnifiedStateSync.oauthToken' LIMIT 1;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { continue }
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_step(stmt) == SQLITE_ROW, let cStr = sqlite3_column_text(stmt, 0) else { continue }

            let rawValue = String(cString: cStr)
            if let cred = extractOAuthTokensFromLegacyBlob(rawValue) {
                return cred
            }
        }
        return nil
    }

    private static func extractOAuthTokensFromLegacyBlob(_ rawValue: String) -> StoredCredential? {
        // 先尝试直接按 JSON 解析；否则做一次或两次 base64 解码后提取 ASCII 中的 refresh/access token。
        if let direct = parseCredentialSecret(rawValue) { return direct }
        var blobs: [Data] = [Data(rawValue.utf8)]
        if let decoded1 = Data(base64Encoded: rawValue.trimmingCharacters(in: .whitespacesAndNewlines)) {
            blobs.append(decoded1)
            // protobuf 内嵌的哨兵字段本身也可能再包一层 base64。
            let ascii = String(decoding: decoded1, as: UTF8.self)
            for token in ascii.components(separatedBy: CharacterSet.whitespacesAndNewlines) where token.count > 40 {
                if let nested = Data(base64Encoded: token) {
                    blobs.append(nested)
                }
            }
        }

        var accessToken: String?
        var refreshToken: String?
        let accessRegex = try? NSRegularExpression(pattern: #"ya29\.[A-Za-z0-9._\-]{20,}"#)
        let refreshRegex = try? NSRegularExpression(pattern: #"1//[A-Za-z0-9._\-]{20,}"#)

        for blob in blobs {
            let text = String(decoding: blob, as: UTF8.self)
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            if refreshToken == nil,
               let m = refreshRegex?.firstMatch(in: text, range: range),
               let r = Range(m.range, in: text) {
                refreshToken = String(text[r])
            }
            if accessToken == nil,
               let m = accessRegex?.firstMatch(in: text, range: range),
               let r = Range(m.range, in: text) {
                accessToken = String(text[r])
            }
        }
        guard accessToken != nil || refreshToken != nil else { return nil }
        return StoredCredential(accessToken: accessToken, refreshToken: refreshToken, expiry: nil)
    }

    // MARK: - 桌面版配额拉取（loadCodeAssist → retrieveUserQuotaSummary → fetchAvailableModels 兜底）

    static func fetchFromDesktopAPI() async -> Result<AgentQuotaSnapshot, DesktopError> {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 14
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        let now = Date()
        var accessToken = await tokenCache.validToken(now: now)
        var refreshToken = await tokenCache.cachedRefreshToken()
        var freshlyRefreshed = false

        if accessToken == nil {
            switch loadDesktopCredential() {
            case .failure(let err):
                return .failure(err)
            case .success(let cred):
                refreshToken = cred.refreshToken ?? refreshToken
                if let tok = cred.accessToken, !tok.isEmpty,
                   let exp = cred.expiry, exp.timeIntervalSince(now) > 300 {
                    accessToken = tok
                    await tokenCache.store(accessToken: tok, expiry: exp, refreshToken: refreshToken)
                } else if let rt = refreshToken, !rt.isEmpty {
                    switch await refreshOAuthAccessToken(refreshToken: rt, session: session) {
                    case .success(let refreshed):
                        accessToken = refreshed.accessToken
                        freshlyRefreshed = true
                        await tokenCache.store(accessToken: refreshed.accessToken, expiry: refreshed.expiry, refreshToken: rt)
                    case .failure(let err):
                        if let fallbackTok = cred.accessToken, !fallbackTok.isEmpty {
                            accessToken = fallbackTok
                        } else {
                            return .failure(err)
                        }
                    }
                } else if let tok = cred.accessToken, !tok.isEmpty {
                    accessToken = tok
                } else {
                    return .failure(.missingCredential)
                }
            }
        }

        guard var token = accessToken else {
            return .failure(.missingCredential)
        }

        let firstTry = await fetchQuotaWithToken(token, session: session)
        if case .failure(.httpError(let code)) = firstTry,
           code == 401, !freshlyRefreshed,
           let rt = refreshToken, !rt.isEmpty {
            await tokenCache.invalidateAccessToken()
            if case .success(let refreshed) = await refreshOAuthAccessToken(refreshToken: rt, session: session) {
                token = refreshed.accessToken
                await tokenCache.store(accessToken: token, expiry: refreshed.expiry, refreshToken: rt)
                return await fetchQuotaWithToken(token, session: session)
            }
        }
        return firstTry
    }

    private static func refreshOAuthAccessToken(
        refreshToken: String,
        session: URLSession
    ) async -> Result<(accessToken: String, expiry: Date), DesktopError> {
        guard let clientID = oauthClientID, let clientSecret = oauthClientSecret else {
            return .failure(.oauthFailed("请先打开 Antigravity 桌面版刷新登录"))
        }
        guard let url = URL(string: oauthTokenURL) else {
            return .failure(.oauthFailed("无效地址"))
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 14)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(oauthUserAgent, forHTTPHeaderField: "User-Agent")

        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "client_secret", value: clientSecret),
            URLQueryItem(name: "refresh_token", value: refreshToken),
            URLQueryItem(name: "grant_type", value: "refresh_token"),
        ]
        request.httpBody = components.percentEncodedQuery?.data(using: .utf8)

        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return .failure(.oauthFailed("HTTP \(http.statusCode)"))
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let access = json["access_token"] as? String, !access.isEmpty else {
                return .failure(.oauthFailed("响应缺少 access_token"))
            }
            let expiresIn = QuotaJSON.number(json["expires_in"]) ?? 3600
            return .success((access, Date().addingTimeInterval(expiresIn)))
        } catch {
            return .failure(.network(error.localizedDescription))
        }
    }

    private static var hostArch: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "amd64"
        #endif
    }

    private static var hostPlatform: String {
        #if arch(arm64)
        return "DARWIN_ARM64"
        #else
        return "DARWIN_AMD64"
        #endif
    }

    private static func fetchQuotaWithToken(
        _ accessToken: String,
        session: URLSession
    ) async -> Result<AgentQuotaSnapshot, DesktopError> {
        let loadUA = "antigravity/\(ideVersion) darwin/\(hostArch) google-api-nodejs-client/10.3.0"
        let cloudCodeUA = "antigravity/\(ideVersion) (aidev_client; os_type=darwin; arch=\(hostArch); cl=1003475615)"

        var projectID: String?
        var isGcpTos = false
        var planName: String?

        // Step 1: loadCodeAssist 发现项目 ID、套餐等级与路由主机
        if let loadURL = URL(string: "\(cloudCodeDailyBaseURL)/v1internal:loadCodeAssist") {
            var req = URLRequest(url: loadURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 14)
            req.httpMethod = "POST"
            req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(loadUA, forHTTPHeaderField: "User-Agent")
            req.setValue("gl-node/22.21.1", forHTTPHeaderField: "x-goog-api-client")
            let body: [String: Any] = [
                "metadata": [
                    "ideName": "antigravity",
                    "ideType": "ANTIGRAVITY",
                    "ideVersion": ideVersion,
                    "platform": hostPlatform,
                    "updateChannel": "stable",
                    "pluginType": "GEMINI",
                ],
                "mode": "FULL_ELIGIBILITY_CHECK",
            ]
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)

            do {
                let (data, response) = try await session.data(for: req)
                if let http = response as? HTTPURLResponse {
                    if http.statusCode == 401 || http.statusCode == 403 {
                        return .failure(.httpError(http.statusCode))
                    }
                    if (200..<300).contains(http.statusCode),
                       let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        if let proj = root["cloudaicompanionProject"] as? String,
                           !proj.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                           proj != "aicode-consumers" {
                            projectID = proj
                        } else if let projObj = root["cloudaicompanionProject"] as? [String: Any],
                                  let id = projObj["id"] as? String,
                                  !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                                  id != "aicode-consumers" {
                            projectID = id
                        }
                        let paidTier = root["paidTier"] as? [String: Any]
                        let currentTier = root["currentTier"] as? [String: Any]
                        planName = formatTierName((paidTier?["id"] as? String) ?? (currentTier?["id"] as? String))
                        if let gcp = currentTier?["usesGcpTos"] as? Bool {
                            isGcpTos = gcp
                        } else if let cid = currentTier?["id"] as? String,
                                  let allowed = root["allowedTiers"] as? [[String: Any]],
                                  let matched = allowed.first(where: { ($0["id"] as? String) == cid }),
                                  let gcp = matched["usesGcpTos"] as? Bool {
                            isGcpTos = gcp
                        }
                    }
                }
            } catch {
                return .failure(.network(error.localizedDescription))
            }
        }

        let baseURL = (isGcpTos && projectID != nil) ? cloudCodeProdBaseURL : cloudCodeDailyBaseURL
        let queryBody: [String: Any] = projectID.map { ["project": $0] } ?? [:]
        let queryBodyData = try? JSONSerialization.data(withJSONObject: queryBody)

        // Step 2: retrieveUserQuotaSummary（5 小时 & 每周 Gemini / 3P 分桶配额）
        if let summaryURL = URL(string: "\(baseURL)/v1internal:retrieveUserQuotaSummary") {
            var req = URLRequest(url: summaryURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 14)
            req.httpMethod = "POST"
            req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(cloudCodeUA, forHTTPHeaderField: "User-Agent")
            req.httpBody = queryBodyData
            if let (data, response) = try? await session.data(for: req),
               let http = response as? HTTPURLResponse {
                if http.statusCode == 401 {
                    return .failure(.httpError(401))
                }
                if (200..<300).contains(http.statusCode),
                   let snapshot = parseQuotaSummaryJSON(data, planName: planName, now: Date()) {
                    return .success(snapshot)
                }
            }
        }

        // Step 3: fetchAvailableModels 兜底（按模型剩余比例聚合 Gemini / Claude）
        if let modelsURL = URL(string: "\(baseURL)/v1internal:fetchAvailableModels") {
            var req = URLRequest(url: modelsURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 14)
            req.httpMethod = "POST"
            req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(cloudCodeUA, forHTTPHeaderField: "User-Agent")
            req.httpBody = queryBodyData
            do {
                let (data, response) = try await session.data(for: req)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    return .failure(.httpError(http.statusCode))
                }
                if let snapshot = parseAvailableModelsJSON(data, planName: planName, now: Date()) {
                    return .success(snapshot)
                }
            } catch {
                return .failure(.network(error.localizedDescription))
            }
        }

        return .failure(.emptyQuota)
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
