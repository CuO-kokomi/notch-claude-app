import SwiftUI
import Combine
import Carbon.HIToolbox

// 极速录词跨「居中浮窗 ↔ 刘海内」切换时保留输入草稿，避免切位置丢字。
@MainActor
final class VocabQuickCaptureDraft {
    var inputWord: String = ""
    var customNote: String = ""
    var showNoteField: Bool = false

    func reset() {
        inputWord = ""
        customNote = ""
        showNoteField = false
    }
}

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
    // 生词本数据库（原位复用已有本机词库），与翻译卡实时联动（重逢预警 / 一键收词 / ⌥Space 极速录词）。
    let vocab = VocabDatabaseManager.shared
    let quickCaptureDraft = VocabQuickCaptureDraft()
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
    static let vocabHotKeyID: UInt32 = 4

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
        usage.onFiveHourThreshold = { [weak self] remaining in
            self?.notifications.notifyUsage(remainingPercent: remaining)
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

        // 注入最近翻译语境供独立工作台与录词浮窗一键带入笔记。
        VocabWorkbenchController.shared.latestTranslationContext = { [weak self] in
            self?.latestTranslationContext()
        }
        // 启动后注册 ⌥Space 极速录词快捷键，并在后台补全空白释义。
        DispatchQueue.main.async {
            HotKeyCenter.shared.register(
                id: Self.vocabHotKeyID,
                keyCode: UInt32(kVK_Space),
                modifiers: UInt32(optionKey)
            ) {
                NotificationCenter.default.post(name: .notchOpenQuickCapture, object: nil)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            VocabDictionaryLookup.shared.healMissingDefinitions(on: self.vocab)
        }
    }

    /// 提取最近一次非单词翻译作为生词语境笔记（格式：「原文 — 译文」）。
    func latestTranslationContext() -> String? {
        guard let latest = translator.latest else { return nil }
        let src = latest.source.trimmingCharacters(in: .whitespacesAndNewlines)
        let dst = latest.best.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !src.isEmpty, !dst.isEmpty, !DictionaryLookup.isSingleWord(src) else { return nil }
        let shortSrc = src.count > 120 ? String(src.prefix(119)) + "…" : src
        let shortDst = dst.count > 120 ? String(dst.prefix(119)) + "…" : dst
        return "\(shortSrc) — \(shortDst)"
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
