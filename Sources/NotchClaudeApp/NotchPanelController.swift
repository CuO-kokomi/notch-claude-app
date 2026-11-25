import AppKit
import SwiftUI
import Combine

// 展开态所处的面板模式，决定岛体目标尺寸。
enum NotchExpandedMode: Equatable {
    case normal
    case add
    case session
    case question
    case translate
    case quickCapture
    case vocabFlashcard
    case vocabPK
}

// 刘海内生词子模式（极速录词 / 闪卡速刷 / 形近词 PK）。
enum NotchVocabMode: Equatable {
    case quickCapture
    case flashcards(stubbornOnly: Bool)
    case pk
}

// 面板与岛体的单一尺寸来源：控制器算常驻透明窗口与点击穿透矩形，视图算岛体形变目标，两边严丝合缝。
enum NotchLayout {
    static let collapsedWidth: CGFloat = 260
    static let collapsedBaseHeight: CGFloat = 42
    static let peekLineHeight: CGFloat = 26
    // 回弹余量：展开与模式切换弹簧带轻微过冲，窗口比岛体大一圈避免边界切平。
    static let overshootMarginH: CGFloat = 24
    static let overshootMarginB: CGFloat = 16

    static let widgetUnitWidth: CGFloat = 170
    static let horizontalPadding: CGFloat = 40

    // 各模式尺寸：按内容密度各自定比例，不再把不同模式硬绑成同一个方框。
    // - 普通组件 / 提问 / 组件管理：188 高，保持修长的灵动岛横向条比例
    // - 翻译：760 × 260（比 890×320 更收敛紧凑，单字词典不空洞，长句也能展 6–7 行）
    // - 会话管理：860 × 340（列表纵向多露几条，横向够放完整路径与分支）
    // - 极速录词（刘海内）：620 × 340；刘海闪卡 / PK：780 × 330
    static let normalHeight: CGFloat = 188
    static let translateWidth: CGFloat = 760
    static let translateHeight: CGFloat = 260
    static let sessionWidth: CGFloat = 860
    static let sessionHeight: CGFloat = 340
    static let quickCaptureWidth: CGFloat = 620
    static let quickCaptureHeight: CGFloat = 340
    static let vocabReviewWidth: CGFloat = 780
    static let vocabReviewHeight: CGFloat = 330
    static let vocabPKWidth: CGFloat = 760
    static let vocabPKHeight: CGFloat = 258
    static let questionWidth: CGFloat = 890
    static let addWidth: CGFloat = 3 * widgetUnitWidth + horizontalPadding // 550

    static let maxExpandedHeight: CGFloat = max(normalHeight, translateHeight, sessionHeight, quickCaptureHeight, vocabReviewHeight, vocabPKHeight)

    static func clampedWidth(_ preferred: CGFloat, screenWidth: CGFloat) -> CGFloat {
        let fitted = max(collapsedWidth, screenWidth - overshootMarginH * 2 - 16)
        return min(preferred, fitted)
    }

    // 最多 9 格（1570pt）；屏幕放不下时按屏宽收窄，卡片随之等比变窄。
    static func widgetsWidth(count: Int, screenWidth: CGFloat) -> CGFloat {
        let clampedCount = CGFloat(max(WidgetConfigurationManager.minWidgets,
                                       min(WidgetConfigurationManager.maxWidgets, count)))
        return clampedWidth(clampedCount * widgetUnitWidth + horizontalPadding, screenWidth: screenWidth)
    }

    static func expandedSize(mode: NotchExpandedMode, widgetCount: Int, screenWidth: CGFloat) -> CGSize {
        switch mode {
        case .normal:
            return CGSize(width: widgetsWidth(count: widgetCount, screenWidth: screenWidth), height: normalHeight)
        case .add:
            return CGSize(width: clampedWidth(addWidth, screenWidth: screenWidth), height: normalHeight)
        case .question:
            return CGSize(width: clampedWidth(questionWidth, screenWidth: screenWidth), height: normalHeight)
        case .translate:
            return CGSize(width: clampedWidth(translateWidth, screenWidth: screenWidth), height: translateHeight)
        case .session:
            return CGSize(width: clampedWidth(sessionWidth, screenWidth: screenWidth), height: sessionHeight)
        case .quickCapture:
            return CGSize(width: clampedWidth(quickCaptureWidth, screenWidth: screenWidth), height: quickCaptureHeight)
        case .vocabFlashcard:
            return CGSize(width: clampedWidth(vocabReviewWidth, screenWidth: screenWidth), height: vocabReviewHeight)
        case .vocabPK:
            return CGSize(width: clampedWidth(vocabPKWidth, screenWidth: screenWidth), height: vocabPKHeight)
        }
    }

    // 窗口常驻「所有模式与当前组件数的最大包络 + 回弹余量」：
    // 切换模式（188 ↔ 260 ↔ 340 / 宽度变化）全程在窗口内纯 SwiftUI 弹簧形变，绝不触发 setFrame。
    static func windowSize(widgetCount: Int, screenWidth: CGFloat) -> NSSize {
        let maxModeWidth = clampedWidth(max(questionWidth, sessionWidth, translateWidth, vocabReviewWidth, quickCaptureWidth), screenWidth: screenWidth)
        let width = max(widgetsWidth(count: widgetCount, screenWidth: screenWidth), maxModeWidth)
        return NSSize(width: width + overshootMarginH * 2, height: maxExpandedHeight + overshootMarginB)
    }
}

@MainActor
final class NotchPanelController: NSObject {
    // 窗口常驻最大包络尺寸，多余部分透明（鼠标监视器按当前可见岛体矩形精确点击穿透）；
    // 收起/展开/探出/模式切高度全部是岛体的纯 SwiftUI 弹簧形变，交互期间绝不 setFrame——
    // 既拿到丝滑弹性过渡，也彻底杜绝 NSHostingView 约束重入崩溃。
    static let overshootMarginH: CGFloat = NotchLayout.overshootMarginH
    static let overshootMarginB: CGFloat = NotchLayout.overshootMarginB

    let widgetEnv = WidgetEnvironment()
    private lazy var floatingOverlay = FloatingOverlayController(widgetEnv: widgetEnv)
    private let notchOpenRequest = PassthroughSubject<NotchOpenRequest, Never>()
    private var notificationObservers: [NSObjectProtocol] = []

    private var widgetCount: Int
    private var currentScreenWidth: CGFloat
    private var isInAddMode = false
    private var isInSessionMode = false
    private var isInQuestionMode = false
    private var isInTranslateMode = false
    private var activeVocabMode: NotchVocabMode? = nil
    private var panel: NSPanel!
    private var rootView: NotchPanelView!
    private var isExpanded = false
    private var flushToTop: Bool {
        UserDefaults.standard.bool(forKey: "flushToTop")
    }

    // 收起态可见岛体高度（42 + 探出行×26），由视图回传；窗口其余部分是透明死区。
    private var visibleCollapsedHeight: CGFloat = NotchLayout.collapsedBaseHeight
    private var mouseMonitors: [Any] = []
    // 鼠标是否落在当前可见岛体矩形内——驱动展开/收起。比 SwiftUI onHover 精确，
    // 死区（透明窗口的展开区范围）永远判 false，不会误展开。
    private let hoverInside = CurrentValueSubject<Bool, Never>(false)
    // 面板所在屏幕是否有物理刘海：没有刘海时主行文字本身可见，探出行会和它重复。
    private let screenHasNotch = CurrentValueSubject<Bool, Never>(true)
    private let screenWidthSubject: CurrentValueSubject<CGFloat, Never>

    private var currentExpandedMode: NotchExpandedMode {
        if isInAddMode { return .add }
        if isInSessionMode { return .session }
        if isInTranslateMode { return .translate }
        if let vocabMode = activeVocabMode {
            switch vocabMode {
            case .quickCapture: return .quickCapture
            case .flashcards: return .vocabFlashcard
            case .pk: return .vocabPK
            }
        }
        if isInQuestionMode { return .question }
        return .normal
    }

    private var activeExpandedSize: CGSize {
        NotchLayout.expandedSize(
            mode: currentExpandedMode,
            widgetCount: widgetCount,
            screenWidth: currentScreenWidth
        )
    }

    private var windowSize: NSSize {
        NotchLayout.windowSize(widgetCount: widgetCount, screenWidth: currentScreenWidth)
    }

    override init() {
        let initialScreen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
            ?? NSScreen.main ?? NSScreen.screens[0]
        self.widgetCount = UserDefaults.standard.stringArray(forKey: "activeWidgetIDs")?.count ?? 4
        self.currentScreenWidth = initialScreen.frame.width
        self.screenWidthSubject = CurrentValueSubject(initialScreen.frame.width)
        super.init()
        rootView = NotchPanelView(
            widgetEnv: widgetEnv,
            onExpandedChanged: { [weak self] isExpanded in
                self?.resize(expanded: isExpanded)
            },
            onWidgetCountChanged: { [weak self] count in
                self?.updateExpandedWidth(for: count)
            },
            onAddModeChanged: { [weak self] inAddMode in
                self?.handleAddModeChange(inAddMode)
            },
            onSessionModeChanged: { [weak self] inSessionMode in
                self?.handleSessionModeChange(inSessionMode)
            },
            onQuestionModeChanged: { [weak self] inQuestionMode in
                self?.isInQuestionMode = inQuestionMode
                self?.updateMouseIgnoring()
            },
            onTranslateModeChanged: { [weak self] inTranslateMode in
                self?.isInTranslateMode = inTranslateMode
                self?.updateMouseIgnoring()
                self?.updateKeyFocus()
            },
            onVocabModeChanged: { [weak self] mode in
                self?.activeVocabMode = mode
                self?.updateMouseIgnoring()
                self?.updateKeyFocus()
            },
            hoverInside: hoverInside.eraseToAnyPublisher(),
            hasNotch: screenHasNotch.eraseToAnyPublisher(),
            screenWidth: screenWidthSubject.eraseToAnyPublisher(),
            openRequest: notchOpenRequest.eraseToAnyPublisher(),
            onPeekChanged: { [weak self] lines in
                // 仅更新交互区域高度，绝不在这里 setFrame。
                self?.visibleCollapsedHeight = NotchLayout.collapsedBaseHeight + CGFloat(lines) * NotchLayout.peekLineHeight
                self?.updateMouseIgnoring()
            }
        )
        createPanel()
        installMouseMonitors()
        installOverlayObservers()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    // 统一路由翻译 / 会话管理 / 极速录词：按设置决定走屏幕居中浮窗，还是在刘海内弹簧展开。
    // 注意：收起刘海一律通过私有 notchOpenRequest.send(.collapse)，绝不发 .notchCollapseRequested，
    // 否则会误伤正在打开的居中浮窗（它监听 .notchCollapseRequested 以便操作完成后自动关闭）。
    private func installOverlayObservers() {
        let nc = NotificationCenter.default
        let translateObs = nc.addObserver(forName: .notchOpenTranslator, object: nil, queue: .main) { [weak self] note in
            let focusInput = note.userInfo?["focusInput"] as? Bool ?? false
            Task { @MainActor [weak self] in
                guard let self else { return }
                if OverlayPlacement.isTranslateCentered {
                    if self.isExpanded {
                        self.notchOpenRequest.send(.collapse)
                    }
                    self.floatingOverlay.show(.translate(focusInput: focusInput, startPage: .main))
                } else {
                    self.floatingOverlay.hide()
                    self.notchOpenRequest.send(.translate(focusInput: focusInput, startPage: .main))
                }
            }
        }
        let sessionObs = nc.addObserver(forName: .notchOpenSessionManager, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if OverlayPlacement.isSessionCentered {
                    if self.isExpanded {
                        self.notchOpenRequest.send(.collapse)
                    }
                    self.floatingOverlay.show(.sessionManager)
                } else {
                    self.floatingOverlay.hide()
                    self.notchOpenRequest.send(.sessionManager)
                }
            }
        }
        let captureObs = nc.addObserver(forName: .notchOpenQuickCapture, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if OverlayPlacement.isQuickCaptureCentered {
                    if self.isExpanded {
                        self.notchOpenRequest.send(.collapse)
                    }
                    self.floatingOverlay.show(.quickCapture)
                } else {
                    self.floatingOverlay.hide()
                    self.notchOpenRequest.send(.quickCapture)
                }
            }
        }
        // 即时切换「居中浮窗 ↔ 刘海内」：若该功能当前正打开，立刻平滑过渡过去，无需等下次进入。
        let placementSwitchObs = nc.addObserver(forName: OverlayPlacement.switchNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?["feature"] as? String,
                  let feature = OverlayFeature(rawValue: raw),
                  let centered = note.userInfo?["centered"] as? Bool else { return }
            let translatePage = note.userInfo?["translatePage"] as? TranslationView.Page ?? .main
            Task { @MainActor [weak self] in
                self?.applyPlacementSwitch(feature: feature, centered: centered, translateStartPage: translatePage)
            }
        }
        let flashcardObs = nc.addObserver(forName: .notchOpenVocabFlashcards, object: nil, queue: .main) { [weak self] note in
            let stubbornOnly = note.userInfo?["stubbornOnly"] as? Bool ?? false
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.floatingOverlay.hide()
                self.notchOpenRequest.send(.vocabFlashcards(stubbornOnly: stubbornOnly))
            }
        }
        let pkObs = nc.addObserver(forName: .notchOpenVocabPK, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.floatingOverlay.hide()
                self.notchOpenRequest.send(.vocabPK)
            }
        }
        let workbenchObs = nc.addObserver(forName: .notchOpenVocabWorkbench, object: nil, queue: .main) { [weak self] note in
            let tabRaw = note.userInfo?["tab"] as? String
            let tab = tabRaw.flatMap(VocabWorkbenchTab.init(rawValue:)) ?? .dashboard
            let stubbornOnly = note.userInfo?["stubbornOnly"] as? Bool ?? false
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.floatingOverlay.hide()
                if self.isExpanded {
                    self.notchOpenRequest.send(.collapse)
                }
                VocabWorkbenchController.shared.show(tab: tab, stubbornOnly: stubbornOnly)
            }
        }
        notificationObservers = [translateObs, sessionObs, captureObs, placementSwitchObs, flashcardObs, pkObs, workbenchObs]
    }

    private func isFeatureOpenInNotch(_ feature: OverlayFeature) -> Bool {
        guard isExpanded else { return false }
        switch feature {
        case .translate: return isInTranslateMode
        case .sessionManager: return isInSessionMode
        case .quickCapture: return activeVocabMode == .quickCapture
        }
    }

    private func notchIslandRect(for mode: NotchExpandedMode) -> NSRect {
        let screen = screenForPanel()
        let size = NotchLayout.expandedSize(mode: mode, widgetCount: widgetCount, screenWidth: screen.frame.width)
        let topY = panel?.frame.maxY ?? (screen.frame.maxY - (flushToTop ? -7 : 9))
        let midX = panel?.frame.midX ?? screen.frame.midX
        return NSRect(x: midX - size.width / 2, y: topY - size.height, width: size.width, height: size.height)
    }

    private func applyPlacementSwitch(
        feature: OverlayFeature,
        centered: Bool,
        translateStartPage: TranslationView.Page = .main
    ) {
        (panel?.contentView as? NotchHostingView)?.menu = contextMenu()
        if centered {
            // 当前正在刘海内开着这个功能：刘海收起的同时，居中浮窗从刘海位置滑出落位。
            guard isFeatureOpenInNotch(feature) else { return }
            let originRect = notchIslandRect(for: feature.notchMode)
            notchOpenRequest.send(.collapse)
            let kind: FloatingOverlayKind
            switch feature {
            case .translate:
                kind = .translate(focusInput: translateStartPage == .main, startPage: translateStartPage)
            case .sessionManager:
                kind = .sessionManager
            case .quickCapture:
                kind = .quickCapture
            }
            floatingOverlay.show(kind, fromNotchRect: originRect, toggleIfSameQuickCapture: false)
        } else {
            // 当前正在居中浮窗里开着这个功能：浮窗向刘海位置滑行收拢，60ms 后刘海弹簧展开承接。
            guard floatingOverlay.activeFeature == feature else { return }
            let destRect = notchIslandRect(for: feature.notchMode)
            floatingOverlay.transitionToNotch(targetRect: destRect)
            let request: NotchOpenRequest
            switch feature {
            case .translate:
                request = .translate(focusInput: translateStartPage == .main, startPage: translateStartPage)
            case .sessionManager:
                request = .sessionManager
            case .quickCapture:
                request = .quickCapture
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
                self?.notchOpenRequest.send(request)
            }
        }
    }

    func show() {
        positionWindow()
        panel.orderFrontRegardless()
    }

    private func createPanel() {
        panel = KeyablePanel(
            contentRect: NSRect(origin: .zero, size: windowSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = .statusBar
        // 允许面板跨桌面和全屏应用停留在顶部。
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = false
        let hostingView = NotchHostingView(rootView: rootView)
        // 窗口尺寸全程由 setFrame 手动控制；禁用 NSHostingView 的内容尺寸约束，
        // 否则探出伸缩时它在 updateConstraints 里重算 minSize 会触发约束重入崩溃。
        hostingView.sizingOptions = []
        hostingView.menu = contextMenu()
        panel.contentView = hostingView
    }

    // 非激活面板默认不能成为 key window；会话管理模式需要键盘（搜索框），
    // 用开关门控：只在该模式下允许成 key（Spotlight 式，成 key 但不激活 app），
    // 平时点组件按钮不抢用户当前 app 的键盘焦点。
    private final class KeyablePanel: NSPanel {
        var allowsKeyFocus = false
        override var canBecomeKey: Bool { allowsKeyFocus }
    }

    private final class NotchHostingView: NSHostingView<NotchPanelView> {
        // SwiftUI 承载视图默认右键菜单不稳定，这里直接拦截右键事件。
        override func rightMouseDown(with event: NSEvent) {
            guard let menu else { return }
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }
    }

    private func contextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "重置 Claude 状态", action: #selector(resetClaudeStatus), keyEquivalent: ""))
        menu.items.last?.target = self
        menu.addItem(NSMenuItem(title: "安装 / 升级 AI Hook（Claude · Codex · AGY）", action: #selector(installHook), keyEquivalent: ""))
        menu.items.last?.target = self
        let flushItem = NSMenuItem(title: "贴顶显示", action: #selector(toggleFlushToTop), keyEquivalent: "")
        flushItem.target = self
        flushItem.state = flushToTop ? .on : .off
        menu.addItem(flushItem)
        // 贴顶时文字变化向下探出一行提醒；不喜欢可以关掉。
        let peekItem = NSMenuItem(title: "探出提醒", action: #selector(togglePeek), keyEquivalent: "")
        peekItem.target = self
        peekItem.state = UserDefaults.standard.bool(forKey: "peekDisabled") ? .off : .on
        menu.addItem(peekItem)
        menu.addItem(.separator())

        let notifyItem = NSMenuItem(title: "完成通知", action: #selector(toggleNotify), keyEquivalent: "")
        notifyItem.target = self
        notifyItem.state = UserDefaults.standard.bool(forKey: NotificationManager.notifyKey) ? .on : .off
        menu.addItem(notifyItem)
        let soundItem = NSMenuItem(title: "提示声音", action: #selector(toggleSound), keyEquivalent: "")
        soundItem.target = self
        soundItem.state = UserDefaults.standard.bool(forKey: NotificationManager.soundKey) ? .on : .off
        menu.addItem(soundItem)
        // 上下文窗口大小 hook 无法可靠探测；1M 订阅用户勾上后百分比按 1M 计算。
        let context1MItem = NSMenuItem(title: "上下文按 1M 窗口计算", action: #selector(toggleContext1M), keyEquivalent: "")
        context1MItem.target = self
        context1MItem.state = UserDefaults.standard.bool(forKey: ClaudeStatusProvider.context1MKey) ? .on : .off
        menu.addItem(context1MItem)
        // 5 小时 / 7 天额度与实时上下文靠 statusline 桥；关掉即还原原来的 statusLine。
        let usageItem = NSMenuItem(title: "用量额度（桥接 statusline）", action: #selector(toggleUsageBridge), keyEquivalent: "")
        usageItem.target = self
        usageItem.state = UserDefaults.standard.bool(forKey: UsageProvider.bridgeEnabledKey) ? .on : .off
        menu.addItem(usageItem)
        menu.addItem(.separator())

        // 展开态玻璃质感：暗色玻璃 / 明亮 Liquid Glass 切换。
        let glassParent = NSMenuItem(title: "展开玻璃质感", action: nil, keyEquivalent: "")
        let glassSub = NSMenu()
        let current = GlassStyle.current
        for (style, title) in [(GlassStyle.deep, "厚玻璃"), (GlassStyle.sheer, "薄玻璃")] {
            let item = NSMenuItem(title: title, action: #selector(selectGlassStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = style.rawValue
            item.state = current == style ? .on : .off
            glassSub.addItem(item)
        }
        glassParent.submenu = glassSub
        menu.addItem(glassParent)

        // 浮窗弹出位置：默认居中浮窗，取消勾选即切回在刘海内展开。
        let placementParent = NSMenuItem(title: "居中浮窗（取消则放刘海内）", action: nil, keyEquivalent: "")
        let placementSub = NSMenu()
        for (title, key) in [
            ("极速录词（⌥Space）", OverlayPlacement.quickCaptureCenteredKey),
            ("翻译卡片", OverlayPlacement.translateCenteredKey),
            ("会话管理", OverlayPlacement.sessionCenteredKey),
        ] {
            let item = NSMenuItem(title: title, action: #selector(toggleOverlayPlacement(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = key
            item.state = UserDefaults.standard.bool(forKey: key) ? .on : .off
            placementSub.addItem(item)
        }
        placementParent.submenu = placementSub
        menu.addItem(placementParent)

        // 会话 resume 用哪个终端：只列已安装且 AppleScript 兼容 do script 的。
        let terminals = SessionHistoryProvider.availableTerminals()
        if terminals.count > 1 {
            let termParent = NSMenuItem(title: "会话打开终端", action: nil, keyEquivalent: "")
            let termSub = NSMenu()
            let preferred = SessionHistoryProvider.preferredTerminal
            for app in terminals {
                let item = NSMenuItem(title: app.displayName, action: #selector(selectResumeTerminal(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = app.rawValue
                item.state = preferred == app ? .on : .off
                termSub.addItem(item)
            }
            termParent.submenu = termSub
            menu.addItem(termParent)
        }
        menu.addItem(.separator())
        let captureItem = NSMenuItem(title: "极速录词（⌥Space）", action: #selector(openQuickCapture), keyEquivalent: "")
        captureItem.target = self
        menu.addItem(captureItem)
        let workbenchItem = NSMenuItem(title: "打开生词工作台", action: #selector(openVocabWorkbench), keyEquivalent: "")
        workbenchItem.target = self
        menu.addItem(workbenchItem)
        menu.addItem(.separator())
        let aboutItem = NSMenuItem(title: "关于灵动岛", action: #selector(showAbout), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "退出灵动岛", action: #selector(quitApp), keyEquivalent: "q"))
        menu.items.last?.target = self
        return menu
    }

    @objc private func resetClaudeStatus() {
        // v5 起状态按会话存放在 sessions/ 目录，连同 v4 的旧单文件一并清掉。
        let fm = FileManager.default
        try? fm.removeItem(at: ClaudeStatusProvider.sessionsDir)
        let legacyURL = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude-code-notch/status.json")
        try? fm.removeItem(at: legacyURL)
    }

    @objc private func installHook() {
        HookInstaller.install { [weak self] claudeOK, claudeMsg in
            MultiAgentHookInstaller.install { [weak self] multiOK, multiMsg in
                let ok = claudeOK && multiOK
                let combined = [claudeMsg, multiMsg].filter { !$0.isEmpty }.joined(separator: "\n\n")
                self?.presentHookResult(ok: ok, message: combined)
            }
        }
    }

    private func presentHookResult(ok: Bool, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = ok ? .informational : .warning
        alert.messageText = ok ? "Claude Code hook 已安装 / 升级" : "安装失败"
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    @objc private func toggleFlushToTop() {
        UserDefaults.standard.set(!flushToTop, forKey: "flushToTop")
        positionWindow()
        (panel.contentView as? NotchHostingView)?.menu = contextMenu()
    }

    @objc private func toggleNotify() {
        let key = NotificationManager.notifyKey
        UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: key), forKey: key)
        (panel.contentView as? NotchHostingView)?.menu = contextMenu()
    }

    @objc private func toggleSound() {
        let key = NotificationManager.soundKey
        UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: key), forKey: key)
        (panel.contentView as? NotchHostingView)?.menu = contextMenu()
    }

    @objc private func togglePeek() {
        let key = "peekDisabled"
        UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: key), forKey: key)
        (panel.contentView as? NotchHostingView)?.menu = contextMenu()
    }

    @objc private func toggleContext1M() {
        let key = ClaudeStatusProvider.context1MKey
        UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: key), forKey: key)
        (panel.contentView as? NotchHostingView)?.menu = contextMenu()
    }

    @objc private func toggleUsageBridge() {
        let enable = !UserDefaults.standard.bool(forKey: UsageProvider.bridgeEnabledKey)
        StatuslineBridge.setEnabled(enable) { [weak self] ok, message in
            guard let self else { return }
            (self.panel.contentView as? NotchHostingView)?.menu = self.contextMenu()
            if !ok { self.presentHookResult(ok: false, message: message) }
        }
    }

    @objc private func selectResumeTerminal(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? String else { return }
        UserDefaults.standard.set(app, forKey: SessionHistoryProvider.terminalAppKey)
        (panel.contentView as? NotchHostingView)?.menu = contextMenu()
    }

    @objc private func selectGlassStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        UserDefaults.standard.set(raw, forKey: GlassStyle.key)
        (panel.contentView as? NotchHostingView)?.menu = contextMenu()
    }

    @objc private func toggleOverlayPlacement(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        let next = !UserDefaults.standard.bool(forKey: key)
        if key == OverlayPlacement.translateCenteredKey {
            OverlayPlacement.setCentered(next, for: .translate)
        } else if key == OverlayPlacement.sessionCenteredKey {
            OverlayPlacement.setCentered(next, for: .sessionManager)
        } else if key == OverlayPlacement.quickCaptureCenteredKey {
            OverlayPlacement.setCentered(next, for: .quickCapture)
        } else {
            UserDefaults.standard.set(next, forKey: key)
            (panel.contentView as? NotchHostingView)?.menu = contextMenu()
        }
    }

    @objc private func openQuickCapture() {
        NotificationCenter.default.post(name: .notchOpenQuickCapture, object: nil)
    }

    @objc private func openVocabWorkbench() {
        NotificationCenter.default.post(name: .notchOpenVocabWorkbench, object: nil)
    }

    private static let repoURL = "https://github.com/CuO-kokomi/notch-claude-app"
    private static let latestReleaseAPI = "https://api.github.com/repos/CuO-kokomi/notch-claude-app/releases/latest"

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "灵动岛 Claude  v\(appVersion)"
        alert.informativeText = """
        为 MacBook notch 设计的 Claude Code 状态悬浮面板。
        收起贴合 notch 显示实时状态，悬停展开为可自由组合的信息面板。

        任务完成 / 需要授权 / 出错时，系统通知 + 提示声音 + notch 完成动画。
        """
        if let icon = NSApp.applicationIconImage { alert.icon = icon }
        alert.addButton(withTitle: "检查更新")
        alert.addButton(withTitle: "项目主页")
        alert.addButton(withTitle: "完成")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            checkForUpdate()
        case .alertSecondButtonReturn:
            openURL(Self.repoURL)
        default:
            break
        }
    }

    private func checkForUpdate() {
        guard let url = URL(string: Self.latestReleaseAPI) else { return }
        var request = URLRequest(url: url, timeoutInterval: 12)
        // GitHub API 需要 User-Agent，否则可能 403。
        request.setValue("notch-claude-app", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                self?.presentUpdateResult(data: data, response: response, error: error)
            }
        }.resume()
    }

    private func presentUpdateResult(data: Data?, response: URLResponse?, error: Error?) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0

        guard error == nil, statusCode == 200, let data,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String else {
            alert.messageText = "暂时无法检查更新"
            alert.informativeText = statusCode == 404 ? "项目尚未发布 Release。" : "请检查网络后重试。"
            alert.addButton(withTitle: "好")
            alert.runModal()
            return
        }

        if Self.isNewer(tag, than: appVersion) {
            alert.messageText = "发现新版本 \(tag)"
            alert.informativeText = "当前 v\(appVersion)，可前往 GitHub 下载最新版本。"
            alert.addButton(withTitle: "前往下载")
            alert.addButton(withTitle: "稍后")
            if alert.runModal() == .alertFirstButtonReturn {
                openURL((json["html_url"] as? String) ?? "\(Self.repoURL)/releases/latest")
            }
        } else {
            alert.messageText = "已是最新版本"
            alert.informativeText = "当前 v\(appVersion) 已是最新。"
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
    }

    // 比较 GitHub tag（如 v4.1）与当前版本（如 4.0），按数字分段比较。
    private static func isNewer(_ tag: String, than current: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
                .split(separator: ".")
                .map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let latest = parts(tag), cur = parts(current)
        for i in 0..<max(latest.count, cur.count) {
            let l = i < latest.count ? latest[i] : 0
            let c = i < cur.count ? cur[i] : 0
            if l != c { return l > c }
        }
        return false
    }

    private func openURL(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func resize(expanded: Bool) {
        // 窗口不动，只记录状态供鼠标交互区域与焦点计算；形变动画全在 SwiftUI 内部。
        guard expanded != isExpanded else { return }
        isExpanded = expanded
        updateMouseIgnoring()
        updateKeyFocus()
    }

    // MARK: - 透明死区点击穿透

    // 窗口常驻最大包络尺寸，岛体以外的透明区会吞掉点击（macOS 不会自动按像素透明度穿透）。
    // 全局+本地鼠标监视：鼠标不在当前可见岛体上时让整个窗口忽略鼠标事件。
    private func installMouseMonitors() {
        let global = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved], handler: { [weak self] _ in
            self?.updateMouseIgnoring()
        })
        let local = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved], handler: { [weak self] event in
            self?.updateMouseIgnoring()
            return event
        })
        // 翻译 / 刘海内生词模式像弹出框：点到别的 app 就收起（全局监视器只收得到其它 app 里的点击）。
        let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            guard let self, self.isInTranslateMode || self.activeVocabMode != nil else { return }
            self.notchOpenRequest.send(.collapse)
        })
        mouseMonitors = [global, local, outside].compactMap { $0 }
    }

    private func updateMouseIgnoring() {
        let frame = panel.frame
        // 岛体始终顶部居中，按当前展开模式或收起态的精确尺寸算点击穿透矩形。
        let activeSize = isExpanded
            ? activeExpandedSize
            : CGSize(width: NotchLayout.collapsedWidth, height: visibleCollapsedHeight)
        let interactive = NSRect(
            x: frame.midX - activeSize.width / 2,
            y: frame.maxY - activeSize.height,
            width: activeSize.width,
            height: activeSize.height
        )
        let inside = interactive.contains(NSEvent.mouseLocation)
        if panel.ignoresMouseEvents == inside {
            panel.ignoresMouseEvents = !inside
        }
        // 同一份精确判定驱动展开/收起（替代 SwiftUI onHover，杜绝死区误展开）。
        if hoverInside.value != inside {
            hoverInside.send(inside)
        }
    }

    private func positionWindow() {
        let screen = screenForPanel()
        currentScreenWidth = screen.frame.width
        if screenWidthSubject.value != currentScreenWidth {
            screenWidthSubject.send(currentScreenWidth)
        }
        panel.setFrame(frameFor(size: windowSize, on: screen), display: true, animate: false)
        // 刘海屏的顶部安全区 > 0；外接显示器 / 无刘海机型为 0。
        let hasNotch = screen.safeAreaInsets.top > 0
        if screenHasNotch.value != hasNotch {
            screenHasNotch.send(hasNotch)
        }
        updateMouseIgnoring()
    }

    private func frameFor(size: NSSize, on screen: NSScreen) -> NSRect {
        let frame = screen.frame
        let x = frame.midX - size.width / 2
        let y = frame.maxY - size.height - (flushToTop ? -7 : 9)
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func screenForPanel() -> NSScreen {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    @objc private func screenParametersChanged() {
        positionWindow()
    }

    private func updateExpandedWidth(for count: Int) {
        widgetCount = count
        // 只有组件超过 5 格时窗口包络宽度才会变化；无动画即时更新包络，避免与 SwiftUI 约束重入。
        let target = windowSize
        if panel.frame.size != target {
            panel.setFrame(frameFor(size: target, on: screenForPanel()), display: true, animate: false)
        }
        updateMouseIgnoring()
    }

    private func handleAddModeChange(_ inAddMode: Bool) {
        isInAddMode = inAddMode
        updateMouseIgnoring()
    }

    private func handleSessionModeChange(_ inSessionMode: Bool) {
        isInSessionMode = inSessionMode
        updateMouseIgnoring()
        updateKeyFocus()
    }

    // 需要键盘的模式（会话搜索 / 翻译输入 / 刘海内录词与复习）且处于展开态时允许面板成为 key，收起或退出立即归还键盘。
    private func updateKeyFocus() {
        guard let keyable = panel as? KeyablePanel else { return }
        let wantsKey = isExpanded && (isInSessionMode || isInTranslateMode || activeVocabMode != nil)
        guard wantsKey != keyable.allowsKeyFocus || (wantsKey && !keyable.isKeyWindow) else { return }
        if wantsKey {
            keyable.allowsKeyFocus = true
            // 下一 runloop 再 makeKey，避开 SwiftUI onChange 派发中改窗口状态。
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isExpanded, (self.isInSessionMode || self.isInTranslateMode || self.activeVocabMode != nil) else { return }
                self.panel.makeKey()
            }
        } else {
            let wasKey = keyable.isKeyWindow
            keyable.allowsKeyFocus = false
            keyable.makeFirstResponder(nil)
            // 面板不会消失，key 状态不会自动归还：显式把键盘交回用户之前的 app
            //（我们是 accessory 且从未 activate，frontmost 仍是用户原 app）。
            // 若实测归还不干净，备案：panel.orderOut(nil); panel.orderFrontRegardless()。
            if wasKey,
               let front = NSWorkspace.shared.frontmostApplication,
               front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                front.activate(options: [])
            }
        }
    }
}
