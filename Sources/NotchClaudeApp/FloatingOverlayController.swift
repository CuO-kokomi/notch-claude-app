import AppKit
import SwiftUI

// 支持在「屏幕居中浮窗 ↔ 刘海内展开」之间自由切换的三个重交互功能。
enum OverlayFeature: String {
    case translate
    case sessionManager
    case quickCapture

    var defaultsKey: String {
        switch self {
        case .translate: OverlayPlacement.translateCenteredKey
        case .sessionManager: OverlayPlacement.sessionCenteredKey
        case .quickCapture: OverlayPlacement.quickCaptureCenteredKey
        }
    }

    var notchMode: NotchExpandedMode {
        switch self {
        case .translate: .translate
        case .sessionManager: .session
        case .quickCapture: .quickCapture
        }
    }
}

// 三个重交互弹层的显示位置：默认屏幕居中 Spotlight 浮窗，设置里可各自切回「刘海内」。
enum OverlayPlacement {
    static let quickCaptureCenteredKey = "overlayQuickCaptureCentered"
    static let translateCenteredKey = "overlayTranslateCentered"
    static let sessionCenteredKey = "overlaySessionCentered"
    static let switchNotification = Notification.Name("NotchOverlayPlacementSwitch")

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            quickCaptureCenteredKey: true,
            translateCenteredKey: true,
            sessionCenteredKey: true,
        ])
    }

    static var isQuickCaptureCentered: Bool {
        get { UserDefaults.standard.bool(forKey: quickCaptureCenteredKey) }
        set { UserDefaults.standard.set(newValue, forKey: quickCaptureCenteredKey) }
    }

    static var isTranslateCentered: Bool {
        get { UserDefaults.standard.bool(forKey: translateCenteredKey) }
        set { UserDefaults.standard.set(newValue, forKey: translateCenteredKey) }
    }

    static var isSessionCentered: Bool {
        get { UserDefaults.standard.bool(forKey: sessionCenteredKey) }
        set { UserDefaults.standard.set(newValue, forKey: sessionCenteredKey) }
    }

    static func isCentered(_ feature: OverlayFeature) -> Bool {
        UserDefaults.standard.bool(forKey: feature.defaultsKey)
    }

    // 写入偏好并通知控制器：如果该窗口当前正开着，立刻以平滑动画在居中浮窗与刘海之间切换过去。
    static func setCentered(
        _ centered: Bool,
        for feature: OverlayFeature,
        translateStartPage: TranslationView.Page? = nil
    ) {
        UserDefaults.standard.set(centered, forKey: feature.defaultsKey)
        var info: [AnyHashable: Any] = [
            "feature": feature.rawValue,
            "centered": centered,
        ]
        if let translateStartPage {
            info["translatePage"] = translateStartPage
        }
        NotificationCenter.default.post(name: switchNotification, object: nil, userInfo: info)
    }
}

// 由控制器路由给刘海内部打开或收起的请求（不走全局通知，避免误关正在弹出的居中浮窗）。
enum NotchOpenRequest {
    case translate(focusInput: Bool, startPage: TranslationView.Page = .main)
    case sessionManager
    case quickCapture
    case vocabFlashcards(stubbornOnly: Bool)
    case vocabPK
    case collapse
}

// 居中浮窗承载的内容类型。
enum FloatingOverlayKind: Equatable {
    case translate(focusInput: Bool, startPage: TranslationView.Page = .main)
    case sessionManager
    case quickCapture

    var feature: OverlayFeature {
        switch self {
        case .translate: .translate
        case .sessionManager: .sessionManager
        case .quickCapture: .quickCapture
        }
    }

    var preferredSize: CGSize {
        switch self {
        case .translate:
            return CGSize(width: 780, height: 320)
        case .sessionManager:
            return CGSize(width: 860, height: 440)
        case .quickCapture:
            return CGSize(width: 600, height: 360)
        }
    }
}

// Spotlight 式屏幕居中浮窗：无边框、非激活但可接收键盘输入、可拖动挪位置（记住位置、双击顶栏复位）、点窗外或 Esc 关闭并归还键盘焦点。
@MainActor
final class FloatingOverlayController: NSObject, NSWindowDelegate {
    private let widgetEnv: WidgetEnvironment
    private var panel: FloatingKeyPanel?
    private var currentKind: FloatingOverlayKind?
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    private var collapseObserver: NSObjectProtocol?
    private var hostingView: NSHostingView<AnyView>?
    // 驱动内容轻微缩放+透明度入场，每次切换内容递增 token。
    private var presentationID = UUID()
    // 防止点开浮窗的同一次点击事件落入点击穿透监视器造成误关。
    private var monitorInstallTask: DispatchWorkItem?
    // 记住用户手动拖放后的窗口位置（按功能独立记忆；双击顶栏拖手可一键复位居中）。
    private var customOrigins: [OverlayFeature: NSPoint] = [:]
    private var isProgrammaticMove = false

    // 浮窗里放动态内容时的自定义视图提供者（录词页合并后通过此处注入）。
    var quickCaptureBuilder: ((@escaping () -> Void) -> AnyView)?

    init(widgetEnv: WidgetEnvironment) {
        self.widgetEnv = widgetEnv
        super.init()
        collapseObserver = NotificationCenter.default.addObserver(
            forName: .notchCollapseRequested,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.hide() }
        }
    }

    deinit {
        if let collapseObserver { NotificationCenter.default.removeObserver(collapseObserver) }
    }

    var isVisible: Bool {
        panel?.isVisible == true && currentKind != nil
    }

    var activeFeature: OverlayFeature? {
        guard isVisible else { return nil }
        return currentKind?.feature
    }

    func show(
        _ kind: FloatingOverlayKind,
        fromNotchRect: NSRect? = nil,
        toggleIfSameQuickCapture: Bool = true
    ) {
        let isSameKindVisible = isVisible && currentKind == kind
        // 再次按 ⌥Space 录词时切换开关，手感与独立录词工具一致。
        if toggleIfSameQuickCapture, case .quickCapture = kind, isSameKindVisible {
            hide()
            return
        }

        currentKind = kind
        presentationID = UUID()

        let size = kind.preferredSize
        let panel = ensurePanel(size: size)
        let content = makeRootView(for: kind, size: size, skipScaleBounce: fromNotchRect != nil)

        if let hosting = hostingView {
            hosting.rootView = content
        } else {
            let hosting = NSHostingView(rootView: content)
            hosting.sizingOptions = []
            panel.contentView = hosting
            hostingView = hosting
        }

        let targetFrame = resolvedFrame(for: kind, resetToCenter: fromNotchRect != nil)
        let wasVisible = panel.isVisible

        if let notchRect = fromNotchRect {
            // 从刘海平顺滑出落到屏幕中央：起止帧平滑插值 + 渐显，体现空间连续性。
            customOrigins.removeValue(forKey: kind.feature)
            let startFrame = interpolatedFrame(from: notchRect, to: targetFrame, progress: 0.35)
            setPanelFrameProgrammatically(panel, frame: startFrame)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            DispatchQueue.main.async { [weak panel] in
                panel?.makeKey()
            }
            isProgrammaticMove = true
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.28
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                panel.animator().setFrame(targetFrame, display: true)
                panel.animator().alphaValue = 1
            }, completionHandler: { [weak self] in
                Task { @MainActor in self?.isProgrammaticMove = false }
            })
        } else {
            setPanelFrameProgrammatically(panel, frame: targetFrame)
            if !wasVisible {
                panel.alphaValue = 0
            }
            panel.orderFrontRegardless()
            DispatchQueue.main.async { [weak panel] in
                panel?.makeKey()
            }
            if !wasVisible {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.18
                    ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                    panel.animator().alphaValue = 1
                }
            }
        }

        scheduleInstallOutsideClickMonitors()
    }

    // 双击顶栏拖手或空白顶区：平滑复位到屏幕居中甜区。
    func recenterCurrentOverlay() {
        guard let panel, let kind = currentKind else { return }
        customOrigins.removeValue(forKey: kind.feature)
        let target = centeredFrame(for: kind.preferredSize)
        isProgrammaticMove = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.24
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            panel.animator().setFrame(target, display: true)
        }, completionHandler: { [weak self] in
            Task { @MainActor in self?.isProgrammaticMove = false }
        })
    }

    private func setPanelFrameProgrammatically(_ panel: NSPanel, frame: NSRect) {
        isProgrammaticMove = true
        panel.setFrame(frame, display: true, animate: false)
        isProgrammaticMove = false
    }

    func windowDidMove(_ notification: Notification) {
        guard !isProgrammaticMove,
              let panel, panel.isVisible,
              let feature = currentKind?.feature else { return }
        customOrigins[feature] = panel.frame.origin
    }

    // 从居中浮窗丝滑收回刘海：向刘海目标位置滑行缩放并淡出，与刘海展开弹簧交接。
    func transitionToNotch(targetRect: NSRect, completion: (() -> Void)? = nil) {
        removeOutsideClickMonitors()
        guard let panel, panel.isVisible else {
            currentKind = nil
            completion?()
            return
        }
        currentKind = nil
        panel.makeFirstResponder(nil)
        let glideTarget = interpolatedFrame(from: panel.frame, to: targetRect, progress: 0.72)
        isProgrammaticMove = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.24
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            panel.animator().setFrame(glideTarget, display: true)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.isProgrammaticMove = false
                if self.currentKind == nil {
                    self.panel?.orderOut(nil)
                    self.panel?.alphaValue = 1
                }
                completion?()
            }
        })
    }

    func hide() {
        removeOutsideClickMonitors()
        guard let panel, panel.isVisible else {
            currentKind = nil
            return
        }
        let wasKey = panel.isKeyWindow
        currentKind = nil
        panel.makeFirstResponder(nil)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.currentKind == nil else { return }
                self.panel?.orderOut(nil)
                self.panel?.alphaValue = 1
                if wasKey,
                   let front = NSWorkspace.shared.frontmostApplication,
                   front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                    front.activate(options: [])
                }
            }
        })
    }

    // MARK: - 构建内容

    private func makeRootView(for kind: FloatingOverlayKind, size: CGSize, skipScaleBounce: Bool) -> AnyView {
        let onClose: () -> Void = { [weak self] in self?.hide() }
        let inner: AnyView
        switch kind {
        case .translate(let focusInput, let startPage):
            inner = AnyView(
                TranslationView(
                    provider: widgetEnv.translator,
                    focusInputOnAppear: focusInput,
                    startPage: startPage,
                    onClose: onClose
                )
            )
        case .sessionManager:
            inner = AnyView(
                SessionManagerView(
                    provider: widgetEnv.sessionHistory,
                    isSessionMode: Binding(
                        get: { true },
                        set: { if !$0 { onClose() } }
                    )
                )
            )
        case .quickCapture:
            if let builder = quickCaptureBuilder {
                inner = builder(onClose)
            } else {
                inner = AnyView(
                    VocabQuickCaptureView(
                        db: widgetEnv.vocab,
                        draft: widgetEnv.quickCaptureDraft,
                        latestTranslationContext: { [weak widgetEnv] in widgetEnv?.latestTranslationContext() },
                        onOpenWorkbench: {
                            onClose()
                            VocabWorkbenchController.shared.show(tab: .dashboard)
                        },
                        onDismiss: onClose
                    )
                )
            }
        }
        return AnyView(
            FloatingOverlayShell(
                presentationID: presentationID,
                size: size,
                skipScaleBounce: skipScaleBounce,
                onRecenter: { [weak self] in self?.recenterCurrentOverlay() }
            ) {
                inner
            }
        )
    }

    // MARK: - 面板与定位

    private func ensurePanel(size: CGSize) -> FloatingKeyPanel {
        if let panel { return panel }
        let p = FloatingKeyPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isFloatingPanel = true
        p.isMovableByWindowBackground = true
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.delegate = self
        panel = p
        return p
    }

    private func resolvedFrame(for kind: FloatingOverlayKind, resetToCenter: Bool) -> NSRect {
        let fallback = centeredFrame(for: kind.preferredSize)
        guard !resetToCenter, let saved = customOrigins[kind.feature] else {
            return fallback
        }
        // 确保记忆的位置仍在任意可见屏幕内，避免外接显示器断开后窗口丢出屏外。
        let candidate = NSRect(origin: saved, size: fallback.size)
        let targetScreen = NSScreen.screens.first { $0.visibleFrame.intersects(candidate) }
            ?? NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
            ?? NSScreen.main ?? NSScreen.screens[0]
        let vis = targetScreen.visibleFrame
        let clampedX = min(max(candidate.origin.x, vis.minX + 12), max(vis.minX + 12, vis.maxX - candidate.width - 12))
        let clampedY = min(max(candidate.origin.y, vis.minY + 12), max(vis.minY + 12, vis.maxY - candidate.height - 12))
        return NSRect(x: clampedX, y: clampedY, width: fallback.width, height: fallback.height)
    }

    private func centeredFrame(for size: CGSize) -> NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        let width = min(size.width, visible.width - 48)
        let height = min(size.height, visible.height - 80)
        let x = visible.midX - width / 2
        // 落在屏幕中上部（Spotlight 视线甜区），比正中央更不挡视线。
        let preferredY = visible.maxY - height - min(130, visible.height * 0.14)
        let y = max(visible.minY + 40, preferredY)
        return NSRect(x: x, y: y, width: width, height: height)
    }

    private func interpolatedFrame(from a: NSRect, to b: NSRect, progress t: CGFloat) -> NSRect {
        NSRect(
            x: a.origin.x + (b.origin.x - a.origin.x) * t,
            y: a.origin.y + (b.origin.y - a.origin.y) * t,
            width: a.size.width + (b.size.width - a.size.width) * t,
            height: a.size.height + (b.size.height - a.size.height) * t
        )
    }

    // MARK: - 点窗外关闭

    private func scheduleInstallOutsideClickMonitors() {
        removeOutsideClickMonitors()
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.currentKind != nil else { return }
            self.installOutsideClickMonitors()
        }
        monitorInstallTask = task
        // 延后到下一个 runloop 再挂点击监视，避开触发打开浮窗的那一次点击事件。
        DispatchQueue.main.async(execute: task)
    }

    private func installOutsideClickMonitors() {
        guard globalClickMonitor == nil, localClickMonitor == nil else { return }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.hideIfOutside() }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            Task { @MainActor in self?.hideIfOutside() }
            return event
        }
    }

    private func removeOutsideClickMonitors() {
        monitorInstallTask?.cancel()
        monitorInstallTask = nil
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let localClickMonitor {
            NSEvent.removeMonitor(localClickMonitor)
            self.localClickMonitor = nil
        }
    }

    private func hideIfOutside() {
        guard let panel, panel.isVisible, currentKind != nil else { return }
        // Menu / Popover 等系统附着子窗口不算“点到窗外”，否则点语言下拉菜单会误关浮窗。
        if panel.attachedSheet != nil { return }
        let mouse = NSEvent.mouseLocation
        if panel.frame.contains(mouse) { return }
        // 如果点击落在我们自己的下拉菜单 / 子窗口上也不关闭。
        for win in NSApp.windows where win !== panel && win.isVisible && win.level.rawValue > panel.level.rawValue {
            if win.frame.contains(mouse) { return }
        }
        hide()
    }

    private final class FloatingKeyPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }
}

// 居中浮窗统一外框：复用灵动岛的厚/薄暗色振动玻璃与描边，支持原生拖移与双击顶栏复位居中。
private struct FloatingOverlayShell<Content: View>: View {
    let presentationID: UUID
    let size: CGSize
    var skipScaleBounce: Bool = false
    var onRecenter: () -> Void
    @ViewBuilder let content: () -> Content
    @AppStorage(GlassStyle.key) private var glassStyleRaw = GlassStyle.deep.rawValue
    private var glassStyle: GlassStyle { GlassStyle(rawValue: glassStyleRaw) ?? .deep }
    @State private var appeared = false

    private let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)

    var body: some View {
        ZStack {
            GlassPlate(shape: shape, style: glassStyle)
            // 垫在内容之下的原生窗口拖移层：任意顶栏空白区、标题区或外边距拖拽都能丝滑挪动窗口，
            // 不干扰按钮点击、文字选择和列表滚动；双击可一键回正居中。
            WindowDragSurface(onDoubleClick: onRecenter)
            VStack(spacing: 0) {
                // 顶部极细拖手条：既作为可拖动视觉暗示，也提供专属拖动热区（双击居中复位）。
                ZStack {
                    WindowDragSurface(onDoubleClick: onRecenter)
                    Capsule()
                        .fill(.white.opacity(0.24))
                        .frame(width: 38, height: 3.5)
                        .allowsHitTesting(false)
                }
                .frame(height: 12)
                .help("拖动可移动浮窗位置，双击复位居中")

                content()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(shape)
        .scaleEffect(appeared || skipScaleBounce ? 1.0 : 0.96)
        .onAppear {
            if skipScaleBounce {
                appeared = true
            } else {
                appeared = false
                withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                    appeared = true
                }
            }
        }
        .onChange(of: presentationID) { _, _ in
            if skipScaleBounce {
                appeared = true
            } else {
                appeared = false
                withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                    appeared = true
                }
            }
        }
    }
}

// 原生 AppKit 窗口拖移视图：在 NSHostingView 内显式调用 performDrag，绕开 SwiftUI 吞掉 isMovableByWindowBackground 的限制。
private struct WindowDragSurface: NSViewRepresentable {
    var onDoubleClick: () -> Void

    func makeNSView(context: Context) -> DragNSView {
        let view = DragNSView()
        view.onDoubleClick = onDoubleClick
        return view
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {
        nsView.onDoubleClick = onDoubleClick
    }

    final class DragNSView: NSView {
        var onDoubleClick: (() -> Void)?

        override var mouseDownCanMoveWindow: Bool { true }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                onDoubleClick?()
                return
            }
            window?.performDrag(with: event)
        }
    }
}
