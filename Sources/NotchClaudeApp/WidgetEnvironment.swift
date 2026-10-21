import SwiftUI
import Combine

@MainActor
final class WidgetEnvironment: ObservableObject {
    let claudeStatus = ClaudeStatusProvider()
    let notifications = NotificationManager()
    let permissions = PermissionServer()
    let timerModel = TimerViewModel()
    let systemStats = SystemStatsProvider()
    // Claude 卡片标题要用实时上下文，非 lazy；init 不做 IO，首读延后到下一轮 runloop。
    let usage = UsageProvider()
    // 翻译的快捷键与复制即译要常驻，不能等卡片被显示才创建。
    let translator = TranslationProvider()
    lazy var weather = WeatherProvider()
    lazy var battery = BatteryProvider()
    lazy var music = MusicProvider()
    lazy var gitStatus = GitStatusProvider()
    lazy var portMonitor = PortMonitorProvider()
    lazy var docker = DockerProvider()
    lazy var clipboard = ClipboardProvider()
    lazy var pomodoro = PomodoroProvider()
    lazy var volume = VolumeProvider()
    lazy var sessionHistory = SessionHistoryProvider()

    private var cancellables = Set<AnyCancellable>()

    init() {
        // 完成 / 需授权 / 出错时发通知 + 声音，并请求一次系统通知权限。
        notifications.observe(claudeStatus)
        notifications.requestAuthorizationIfNeeded()
        permissions.onNewRequest = { [weak self] request in
            self?.notifications.notifyPermissionRequest(request)
        }
        notifications.onActivateSession = { [weak self] id in
            self?.focusSession(id)
        }
        usage.onFiveHourThreshold = { [weak self] percent in
            self?.notifications.notifyUsage(percent: percent)
        }
        claudeStatus.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        // 会话状态每次刷新都对账一遍待审批请求：终端先回答的请求由状态推进兜底撤卡
        //（新版 Claude Code 不再断开挂起的 hook 连接，等不到对端关闭信号）。
        claudeStatus.$sessions.sink { [weak self] sessions in
            self?.permissions.dismissHandledElsewhere(sessions: sessions)
        }.store(in: &cancellables)
        permissions.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        timerModel.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
    }

    // 跳回会话所在终端（点通知 / 点 Claude 卡片里的会话）。
    @discardableResult
    func focusSession(_ id: String) -> Bool {
        guard let pid = claudeStatus.sessions.first(where: { $0.id == id })?.pid else { return false }
        return TerminalFocus.focus(pid: pid)
    }

    // 只预热面板上放着的组件：每个 provider 一创建就开始轮询（跑 lsof / docker / git / AppleScript），
    // 没放的不该在后台白跑。之后加上的组件首次渲染时由 lazy var 自己创建。
    func warmUp() {
        let active = Set(UserDefaults.standard.stringArray(forKey: "activeWidgetIDs") ?? [])
        if active.contains("weather") { _ = weather }
        if active.contains("battery") { _ = battery }
        if active.contains("music") { _ = music }
        if active.contains("git_status") { _ = gitStatus }
        if active.contains("port_monitor") { _ = portMonitor }
        if active.contains("docker") { _ = docker }
        if active.contains("clipboard") { _ = clipboard }
        if active.contains("pomodoro") { _ = pomodoro }
        if active.contains("volume") { _ = volume }
        if active.contains("session_history") { _ = sessionHistory }
    }
}
