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

// 读 statusline 桥（install-statusline.sh）存下的每会话 stdin 快照：
// 账号级额度取最新的一份，上下文按会话分别给。
@MainActor
final class UsageProvider: ObservableObject {
    @Published private(set) var fiveHour: RateWindow?
    @Published private(set) var sevenDay: RateWindow?
    @Published private(set) var rateUpdatedAt: Date?
    @Published private(set) var contexts: [String: LiveContext] = [:]

    nonisolated static let bridgeEnabledKey = "usageBridgeEnabled"
    nonisolated static let dir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude-code-notch/statusline")

    // 5 小时额度越过阈值时回调一次（每个重置周期只提醒一次）。
    var onFiveHourThreshold: ((Int) -> Void)?
    private var notifiedResetAt: Date?
    private static let warnThreshold = 90.0

    private var timer: Timer?
    private let directory: URL

    init(directory: URL = UsageProvider.dir) {
        self.directory = directory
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

    func refresh() {
        let directory = directory
        Task.detached(priority: .utility) {
            let snapshot = Self.scan(directory)
            await MainActor.run { [weak self] in self?.apply(snapshot) }
        }
    }

    private func apply(_ snapshot: Snapshot) {
        if contexts != snapshot.contexts { contexts = snapshot.contexts }
        if fiveHour != snapshot.fiveHour { fiveHour = snapshot.fiveHour }
        if sevenDay != snapshot.sevenDay { sevenDay = snapshot.sevenDay }
        if rateUpdatedAt != snapshot.rateUpdatedAt { rateUpdatedAt = snapshot.rateUpdatedAt }

        if let window = fiveHour, window.percent() >= Self.warnThreshold,
           notifiedResetAt != window.resetsAt {
            notifiedResetAt = window.resetsAt
            onFiveHourThreshold?(Int(window.percent().rounded()))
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
