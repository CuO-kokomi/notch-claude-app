import SwiftUI
import Combine

// 一个额度窗口（5 小时 / 7 天）的快照，来自 statusline 输入的 rate_limits。
struct RateWindow: Equatable {
    var usedPercent: Double
    var resetsAt: Date?

    // 重置时间已过 = 新窗口开始，旧百分比作废。
    func percent(now: Date = Date()) -> Double {
        if let resetsAt, resetsAt <= now { return 0 }
        return usedPercent
    }

    // 剩余额度百分比（0...100）；重置时间已过视作满额 100%。
    func remainingPercent(now: Date = Date()) -> Double {
        min(100, max(0, 100 - percent(now: now)))
    }

    func resetText(now: Date = Date()) -> String {
        guard let resetsAt else { return "—" }
        let seconds = Int(resetsAt.timeIntervalSince(now))
        if seconds <= 0 { return "已重置" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(max(1, minutes))分后重置" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)时\(minutes % 60)分后" }
        return "\(hours / 24)天\(hours % 24)时后"
    }
}

// 单个会话的实时上下文，statusline 每次刷新都会给（比任务结束时解析 transcript 更准更及时）。
struct LiveContext: Equatable {
    var percent: Int
    var windowSize: Int?
    var model: String?
    var updatedAt: Date
}

// 读 statusline 桥（install-statusline.sh）存下的每会话 stdin 快照，
// 并聚合 Codex（被动 rollout + 可选 wham/usage）与 Antigravity（被动 agy statusline）额度。
@MainActor
final class UsageProvider: ObservableObject {
    @Published private(set) var fiveHour: RateWindow?
    @Published private(set) var sevenDay: RateWindow?
    @Published private(set) var rateUpdatedAt: Date?
    @Published private(set) var contexts: [String: LiveContext] = [:]
    @Published private(set) var fallbackStatus: FallbackStatus = .idle

    // 多 Agent 额度状态与切换
    @Published var selectedAgent: AIAgentKind {
        didSet {
            UserDefaults.standard.set(selectedAgent.rawValue, forKey: Self.selectedAgentKey)
            if selectedAgent == .codex {
                runCodexOnlineIfNeeded(force: false)
            } else if selectedAgent == .antigravity {
                runAntigravityDesktopIfNeeded(force: false)
            }
        }
    }
    @Published private(set) var codexQuota: AgentQuotaSnapshot?
    @Published private(set) var antigravityQuota: AgentQuotaSnapshot?
    @Published var codexOnlineRefreshEnabled: Bool {
        didSet {
            UserDefaults.standard.set(codexOnlineRefreshEnabled, forKey: Self.codexOnlineRefreshKey)
            if codexOnlineRefreshEnabled {
                runCodexOnlineIfNeeded(force: true)
            }
        }
    }
    @Published private(set) var codexStatusNote: String?
    @Published private(set) var codexRefreshing = false

    @Published var antigravityDesktopSyncEnabled: Bool {
        didSet {
            UserDefaults.standard.set(antigravityDesktopSyncEnabled, forKey: Self.antigravityDesktopSyncKey)
            if antigravityDesktopSyncEnabled {
                runAntigravityDesktopIfNeeded(force: true)
            }
        }
    }
    @Published private(set) var antigravityStatusNote: String?
    @Published private(set) var antigravityRefreshing = false

    enum FallbackStatus: Equatable {
        case idle, loading, needsLogin, failed(String)
    }

    nonisolated static let bridgeEnabledKey = "usageBridgeEnabled"
    nonisolated static let selectedAgentKey = "usageSelectedAgent"
    nonisolated static let codexOnlineRefreshKey = "usageCodexOnlineRefresh"
    nonisolated static let antigravityDesktopSyncKey = "usageAntigravityDesktopSync"
    nonisolated static let dir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude-code-notch/statusline")

    // 5 小时额度越过阈值时回调一次（每个重置周期只提醒一次）。
    var onFiveHourThreshold: ((Int) -> Void)?
    private var notifiedResetAt: Date?
    private static let warnThreshold = 90.0

    private var timer: Timer?
    private let directory: URL

    // statusline 读数超过 5 分钟没更新（只用桌面版、或终端会话都关了）时，展开面板才跑一次
    // `claude -p "/usage"` 兜底：官方客户端自己查额度，0 token、不调模型，约 9 秒。
    // 不全天后台轮询：每次拉起 claude 都可能赶上令牌刷新，次数越少越稳。
    private var statusline = Snapshot()
    private var cliReading: UsageCommand.Reading?
    private var cliLastAttempt: Date?
    private var cliRunning = false
    private static let fallbackInterval: TimeInterval = 300

    // 多 Agent 被动扫描节流与在线缓存
    private var codexRolloutQuota: AgentQuotaSnapshot?
    private var codexOnlineQuota: AgentQuotaSnapshot?
    private var lastCodexRolloutScan: Date = .distantPast
    private var codexOnlineLastAttempt: Date?
    private var antigravityStatuslineQuota: AgentQuotaSnapshot?
    private var antigravityDesktopQuota: AgentQuotaSnapshot?
    private var antigravityDesktopLastAttempt: Date?
    private static let codexRolloutInterval: TimeInterval = 10

    init(directory: URL = UsageProvider.dir) {
        self.directory = directory
        let savedAgent = UserDefaults.standard.string(forKey: Self.selectedAgentKey)
        self.selectedAgent = AIAgentKind(looseRawValue: savedAgent) ?? .claude
        self.codexOnlineRefreshEnabled = UserDefaults.standard.bool(forKey: Self.codexOnlineRefreshKey)
        if UserDefaults.standard.object(forKey: Self.antigravityDesktopSyncKey) == nil {
            self.antigravityDesktopSyncEnabled = true
        } else {
            self.antigravityDesktopSyncEnabled = UserDefaults.standard.bool(forKey: Self.antigravityDesktopSyncKey)
        }
        // 不在 init 里做 IO：lazy provider 首次被 SwiftUI 访问时可能正处在视图图更新中。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.refresh()
            self?.timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
        }
    }

    var bridgeEnabled: Bool { UserDefaults.standard.bool(forKey: Self.bridgeEnabledKey) }

    func contextPercent(for sessionID: String) -> Int? {
        contexts[sessionID]?.percent
    }

    // 判断某个 Agent 是否有有效额度数据（用于在切换条上展示小圆点提示）。
    func hasFreshQuota(for agent: AIAgentKind) -> Bool {
        switch agent {
        case .claude:
            return fiveHour != nil || sevenDay != nil
        case .codex:
            return codexQuota?.hasRates ?? false
        case .antigravity:
            return antigravityQuota?.hasRates ?? false
        }
    }

    // 手动刷新当前选中的 Agent（被动立即重扫 + Claude `/usage` 或 Codex `wham/usage`）。
    func refreshSelectedAgentNow() {
        switch selectedAgent {
        case .claude:
            refresh(forceCodexRollout: false)
            runClaudeFallback(force: true)
        case .codex:
            refresh(forceCodexRollout: true)
            runCodexOnlineIfNeeded(force: true, bypassToggle: true)
        case .antigravity:
            refresh(forceCodexRollout: false)
            runAntigravityDesktopIfNeeded(force: true, bypassToggle: true)
        }
    }

    func refresh() {
        refresh(forceCodexRollout: false)
    }

    private func refresh(forceCodexRollout: Bool) {
        let directory = directory
        let now = Date()
        let shouldScanCodex = forceCodexRollout || now.timeIntervalSince(lastCodexRolloutScan) >= Self.codexRolloutInterval
        if shouldScanCodex {
            lastCodexRolloutScan = now
        }
        Task.detached(priority: .utility) {
            var mergedSnapshot = Self.scan(directory)
            let agyContexts = AntigravityQuotaReader.readStatuslineContexts()
            for (sid, ctx) in agyContexts {
                mergedSnapshot.contexts[sid] = ctx
            }
            let snapshot = mergedSnapshot
            let agy = AntigravityQuotaReader.readFromStatusline()
            let codex: AgentQuotaSnapshot? = shouldScanCodex ? CodexQuotaReader.readFromRollouts() : nil
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.apply(snapshot)
                self.antigravityStatuslineQuota = agy
                self.publishAntigravityQuota()
                if shouldScanCodex {
                    self.codexRolloutQuota = codex
                    self.publishCodexQuota()
                }
                self.runCodexOnlineIfNeeded(force: false)
                self.runAntigravityDesktopIfNeeded(force: false)
            }
        }
    }

    private func apply(_ snapshot: Snapshot) {
        statusline = snapshot
        publishRates()
        if contexts != snapshot.contexts { contexts = snapshot.contexts }
        runFallbackIfStale()
    }

    // 合并 Antigravity CLI statusLine 与桌面版 Cloud Code API 两份来源，取较新一份并保留上下文/套餐元数据。
    private func publishAntigravityQuota() {
        let passive = antigravityStatuslineQuota
        let desktop = antigravityDesktopQuota

        var merged: AgentQuotaSnapshot?
        switch (passive, desktop) {
        case (nil, nil):
            merged = nil
        case let (p?, nil):
            merged = p
        case let (nil, d?):
            merged = d
        case let (p?, d?):
            let passiveFresh = Date().timeIntervalSince(p.updatedAt) <= 30 * 60
            if d.hasRates && (!p.hasRates || d.updatedAt >= p.updatedAt) {
                var combined = d
                if passiveFresh {
                    if combined.contextPercent == nil { combined.contextPercent = p.contextPercent }
                    if combined.modelName == nil { combined.modelName = p.modelName }
                }
                merged = combined
            } else {
                var combined = p
                if !passiveFresh { combined.contextPercent = nil }
                if combined.planName == nil { combined.planName = d.planName }
                merged = combined
            }
        }

        if antigravityQuota != merged {
            antigravityQuota = merged
        }
        if !antigravityRefreshing, let note = merged?.sourceNote, antigravityStatusNote == nil {
            antigravityStatusNote = note
        }
    }

    // 合并 Codex 被动 rollout 与在线 wham/usage 两份来源，取较新的一份并保留上下文/模型元数据。
    private func publishCodexQuota() {
        let passive = codexRolloutQuota
        let online = codexOnlineQuota

        var merged: AgentQuotaSnapshot?
        switch (passive, online) {
        case (nil, nil):
            merged = nil
        case let (p?, nil):
            merged = p
        case let (nil, o?):
            merged = o
        case let (p?, o?):
            let passiveFresh = Date().timeIntervalSince(p.updatedAt) <= 30 * 60
            if o.hasRates && (!p.hasRates || o.updatedAt >= p.updatedAt) {
                var combined = o
                if passiveFresh {
                    if combined.contextPercent == nil { combined.contextPercent = p.contextPercent }
                    if combined.modelName == nil { combined.modelName = p.modelName }
                }
                if combined.planName == nil { combined.planName = p.planName }
                merged = combined
            } else {
                var combined = p
                if !passiveFresh { combined.contextPercent = nil }
                if combined.planName == nil { combined.planName = o.planName }
                merged = combined
            }
        }

        if codexQuota != merged {
            codexQuota = merged
        }
        if !codexRefreshing, let note = merged?.sourceNote, codexStatusNote == nil {
            codexStatusNote = note
        }
    }

    // 两个来源取较新的一份。
    private func publishRates() {
        var five = statusline.fiveHour
        var seven = statusline.sevenDay
        var updated = statusline.rateUpdatedAt
        if let cli = cliReading, cli.fetchedAt > (updated ?? .distantPast) {
            five = cli.fiveHour
            seven = cli.sevenDay
            updated = cli.fetchedAt
        }
        if fiveHour != five { fiveHour = five }
        if sevenDay != seven { sevenDay = seven }
        if rateUpdatedAt != updated { rateUpdatedAt = updated }

        if let window = fiveHour, window.percent() >= Self.warnThreshold,
           notifiedResetAt != window.resetsAt {
            notifiedResetAt = window.resetsAt
            onFiveHourThreshold?(Int(window.remainingPercent().rounded()))
        }
    }

    private var isPanelExpanded = false

    func setPanelExpanded(_ expanded: Bool) {
        isPanelExpanded = expanded
        if expanded {
            runFallbackIfStale()
            runCodexOnlineIfNeeded(force: false)
            runAntigravityDesktopIfNeeded(force: false)
        }
    }

    private var isWidgetActive: Bool {
        UserDefaults.standard.stringArray(forKey: "activeWidgetIDs")?.contains("usage") ?? false
    }

    private func runFallbackIfStale() {
        runClaudeFallback(force: false)
    }

    private func runClaudeFallback(force: Bool) {
        guard !cliRunning else { return }
        if !force {
            guard isPanelExpanded, isWidgetActive else { return }
            let now = Date()
            if let updated = rateUpdatedAt, now.timeIntervalSince(updated) < Self.fallbackInterval { return }
            if let last = cliLastAttempt, now.timeIntervalSince(last) < Self.fallbackInterval { return }
        }
        cliRunning = true
        cliLastAttempt = Date()
        if rateUpdatedAt == nil || force { fallbackStatus = .loading }
        Task.detached(priority: .utility) {
            let result = UsageCommand.fetch()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.cliRunning = false
                switch result {
                case .success(let reading):
                    self.cliReading = reading
                    self.fallbackStatus = .idle
                    self.publishRates()
                case .failure(let error):
                    self.fallbackStatus = error.needsLogin ? .needsLogin : .failed(error.message)
                }
            }
        }
    }

    // 仅在用户显式开启「Codex 在线刷新」或点击手动刷新按钮时才调用 wham/usage 接口。
    private func runCodexOnlineIfNeeded(force: Bool, bypassToggle: Bool = false) {
        guard !codexRefreshing else { return }
        if !bypassToggle && !codexOnlineRefreshEnabled { return }
        if !force {
            guard isPanelExpanded, isWidgetActive, selectedAgent == .codex else { return }
            let now = Date()
            if let quota = codexQuota, quota.hasRates, now.timeIntervalSince(quota.updatedAt) < Self.fallbackInterval {
                return
            }
            if let last = codexOnlineLastAttempt, now.timeIntervalSince(last) < Self.fallbackInterval {
                return
            }
        }
        codexRefreshing = true
        codexOnlineLastAttempt = Date()
        codexStatusNote = "正在在线刷新 Codex…"
        Task.detached(priority: .utility) {
            let result = await CodexQuotaReader.fetchFromWhamAPI()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.codexRefreshing = false
                switch result {
                case .success(let snapshot):
                    self.codexOnlineQuota = snapshot
                    self.codexStatusNote = snapshot.sourceNote
                    self.publishCodexQuota()
                case .failure(let error):
                    self.codexStatusNote = error.displayMessage
                }
            }
        }
    }

    // 桌面版 Antigravity 额度同步：当 CLI statusLine 无新鲜数据时，按需只读本机凭据查 Cloud Code 配额。
    private func runAntigravityDesktopIfNeeded(force: Bool, bypassToggle: Bool = false) {
        guard !antigravityRefreshing else { return }
        if !bypassToggle && !antigravityDesktopSyncEnabled { return }
        if !force {
            guard isPanelExpanded, isWidgetActive, selectedAgent == .antigravity else { return }
            let now = Date()
            if let quota = antigravityQuota, quota.hasRates, now.timeIntervalSince(quota.updatedAt) < Self.fallbackInterval {
                return
            }
            if let last = antigravityDesktopLastAttempt, now.timeIntervalSince(last) < Self.fallbackInterval {
                return
            }
        }
        antigravityRefreshing = true
        antigravityDesktopLastAttempt = Date()
        antigravityStatusNote = "正在读取 Antigravity 额度…"
        Task.detached(priority: .utility) {
            let result = await AntigravityQuotaReader.fetchFromDesktopAPI()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.antigravityRefreshing = false
                switch result {
                case .success(let snapshot):
                    self.antigravityDesktopQuota = snapshot
                    self.antigravityStatusNote = snapshot.sourceNote
                    self.publishAntigravityQuota()
                case .failure(let error):
                    self.antigravityStatusNote = error.displayMessage
                }
            }
        }
    }

    // MARK: - 扫描

    private struct Snapshot {
        var contexts: [String: LiveContext] = [:]
        var fiveHour: RateWindow?
        var sevenDay: RateWindow?
        var rateUpdatedAt: Date?
    }

    private nonisolated static func scan(_ dir: URL) -> Snapshot {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return Snapshot() }

        var files: [(url: URL, mtime: Date)] = urls
            .filter { $0.pathExtension == "json" }
            .map { url in
                let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                return (url, mtime)
            }
        files.sort { $0.mtime > $1.mtime }

        var snapshot = Snapshot()
        for (index, file) in files.enumerated() {
            // 一天没刷新的会话文件清掉，但最新一份留着（额度是账号级的，留作最近读数）。
            if index > 0 && Date().timeIntervalSince(file.mtime) > 24 * 3600 {
                try? fm.removeItem(at: file.url)
                continue
            }
            guard let data = try? Data(contentsOf: file.url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

            let sessionID = json["session_id"] as? String ?? file.url.deletingPathExtension().lastPathComponent
            if let window = json["context_window"] as? [String: Any],
               let used = number(window["used_percentage"]) {
                let model = (json["model"] as? [String: Any])?["display_name"] as? String
                snapshot.contexts[sessionID] = LiveContext(
                    percent: Int(used.rounded()),
                    windowSize: number(window["context_window_size"]).map { Int($0) },
                    model: model,
                    updatedAt: file.mtime
                )
            }
            // 文件按新到旧遍历，第一份带额度的就是最新读数。
            if snapshot.rateUpdatedAt == nil, let limits = json["rate_limits"] as? [String: Any] {
                let five = rateWindow(limits["five_hour"])
                let seven = rateWindow(limits["seven_day"])
                if five != nil || seven != nil {
                    snapshot.fiveHour = five
                    snapshot.sevenDay = seven
                    snapshot.rateUpdatedAt = file.mtime
                }
            }
        }
        return snapshot
    }

    private nonisolated static func rateWindow(_ raw: Any?) -> RateWindow? {
        guard let dict = raw as? [String: Any], let used = number(dict["used_percentage"]) else { return nil }
        return RateWindow(usedPercent: min(100, max(0, used)), resetsAt: date(dict["resets_at"]))
    }

    private nonisolated static func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s) }
        return nil
    }

    // resets_at 目前是 Unix 秒；兼容毫秒与 ISO8601 字符串，免得上游换格式就失效。
    private nonisolated static func date(_ value: Any?) -> Date? {
        if let n = number(value), n > 0 {
            return Date(timeIntervalSince1970: n > 1e12 ? n / 1000 : n)
        }
        if let s = value as? String {
            return ISO8601DateFormatter().date(from: s)
        }
        return nil
    }
}

// 跑官方客户端的 `/usage` 并解析给人看的文字（没有结构化输出）。措辞变了就解析失败，
// 卡片退回「等待刷新」，不会显示错数。
enum UsageCommand {
    struct Reading: Equatable {
        var fiveHour: RateWindow?
        var sevenDay: RateWindow?
        var fetchedAt: Date
    }

    struct Failure: Error {
        let message: String
        var needsLogin = false
    }

    static let workDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude-code-notch/usage")

    static func fetch() -> Result<Reading, Failure> {
        guard let executable = ClaudeCLITranslator.executable else {
            return .failure(Failure(message: "没找到 claude 命令"))
        }
        try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.currentDirectoryURL = workDir
        // 关 hook（否则刘海里会多出一个会话）、不落会话记录、不加载 MCP 和用户设置（启动快）。
        process.arguments = [
            "-p", "/usage", "--no-session-persistence", "--strict-mcp-config",
            "--setting-sources", "project", "--settings", #"{"disableAllHooks":true}"#,
        ]
        var env = ShellEnvironment.forCLI
        // 实测缺 USER 时 claude 认不出订阅登录，/usage 会退化成费用统计。
        if env["USER"] == nil { env["USER"] = NSUserName() }
        process.environment = env
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        process.standardInput = FileHandle.nullDevice

        guard (try? process.run()) != nil else { return .failure(Failure(message: "claude 启动失败")) }
        // 不设超时强杀：claude 可能正在轮换登录令牌，中途被杀会把终端版登出（见 ClaudeCLITranslator）。
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let text = String(data: data, encoding: .utf8) ?? ""
        if let reading = parse(text) { return .success(reading) }
        // 没有订阅登录时 /usage 会退化成 /cost 式的费用统计。
        if text.contains("Total cost:") || ClaudeLogin.isLoginError(text) {
            return .failure(Failure(message: ClaudeLogin.hint, needsLogin: true))
        }
        let firstLine = text.split(separator: "\n").first.map(String.init) ?? "没有输出"
        return .failure(Failure(message: String(firstLine.prefix(40))))
    }

    // 形如：
    //   Current session: 60% used · resets Oct 22 at 4:29am (Asia/Singapore)
    //   Current week (all models): 11% used · resets Oct 27 at 4:59pm (Asia/Singapore)
    static func parse(_ text: String, now: Date = Date()) -> Reading? {
        var five: RateWindow?
        var seven: RateWindow?
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Current session") {
                five = window(line, now: now)
            } else if line.hasPrefix("Current week (all models)") || line.hasPrefix("Current week:") {
                seven = window(line, now: now)
            }
        }
        guard five != nil || seven != nil else { return nil }
        return Reading(fiveHour: five, sevenDay: seven, fetchedAt: now)
    }

    private static func window(_ line: String, now: Date) -> RateWindow? {
        guard let match = line.range(of: #"(\d+(\.\d+)?)%\s*used"#, options: .regularExpression),
              let percent = Double(line[match].prefix { $0.isNumber || $0 == "." }) else { return nil }
        var resetsAt: Date?
        if let resets = line.range(of: "resets ") {
            resetsAt = resetDate(String(line[resets.upperBound...]), now: now)
        }
        return RateWindow(usedPercent: min(100, max(0, percent)), resetsAt: resetsAt)
    }

    // 「Oct 22 at 4:29am (Asia/Singapore)」/「4:29am」：不带年份，取离现在最近的将来。
    static func resetDate(_ raw: String, now: Date) -> Date? {
        var text = raw.trimmingCharacters(in: .whitespaces)
        var timeZone = TimeZone.current
        if let open = text.lastIndex(of: "("), let close = text.lastIndex(of: ")"), open < close {
            let id = String(text[text.index(after: open)..<close])
            timeZone = TimeZone(identifier: id) ?? TimeZone(abbreviation: id) ?? timeZone
            text = text[..<open].trimmingCharacters(in: .whitespaces)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.amSymbol = "am"
        formatter.pmSymbol = "pm"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        for (format, hasDate) in [("MMM d 'at' h:mma", true), ("MMM d 'at' ha", true),
                                  ("MMM d, h:mma", true), ("MMM d", true),
                                  ("h:mma", false), ("ha", false)] {
            formatter.dateFormat = format
            guard let parsed = formatter.date(from: text) else { continue }
            let parts = calendar.dateComponents([.month, .day, .hour, .minute], from: parsed)
            var target = calendar.dateComponents([.year, .month, .day], from: now)
            if hasDate {
                target.month = parts.month
                target.day = parts.day
            }
            target.hour = parts.hour
            target.minute = parts.minute
            guard var date = calendar.date(from: target) else { continue }
            // 已经过去了：只有时间的往后推一天，带日期的（12 月看 1 月）往后推一年。
            if date < now.addingTimeInterval(-3600) {
                date = calendar.date(byAdding: hasDate ? .year : .day, value: 1, to: date) ?? date
            }
            return date
        }
        return nil
    }
}

// statusline 桥的安装 / 卸载：运行 app 内置的 install-statusline.sh（jq 合并，保留原 statusLine）。
enum StatuslineBridge {
    private static var script: URL? {
        Bundle.main.url(forResource: "install-statusline", withExtension: "sh")
    }

    private static var isInstalled: Bool {
        let settings = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/settings.json")
        guard let data = try? Data(contentsOf: settings),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let line = json["statusLine"] as? [String: Any],
              let command = line["command"] as? String else { return false }
        return command.contains("notch-statusline.sh")
    }

    // 启动时调用：开关开着但桥不在（比如被 claude-hud 的 setup 覆盖）就重新接上，
    // 安装脚本会把当时的 statusLine 当作新的原命令备份，不会丢掉用户的显示。
    static func ensureState() {
        let enabled = UserDefaults.standard.bool(forKey: UsageProvider.bridgeEnabledKey)
        guard enabled != isInstalled else { return }
        run(enabled ? "install" : "uninstall", completion: nil)
    }

    static func setEnabled(_ enabled: Bool, completion: ((Bool, String) -> Void)? = nil) {
        UserDefaults.standard.set(enabled, forKey: UsageProvider.bridgeEnabledKey)
        run(enabled ? "install" : "uninstall", completion: completion)
    }

    private static func run(_ mode: String, completion: ((Bool, String) -> Void)?) {
        guard let script else {
            completion?(false, "找不到内置脚本 install-statusline.sh。")
            return
        }
        SettingsScript.run(script, arguments: [mode], completion: completion)
    }
}
