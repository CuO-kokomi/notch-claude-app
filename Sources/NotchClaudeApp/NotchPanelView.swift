import SwiftUI
import Combine

struct NotchPanelView: View {
    @State private var isExpanded = false
    @State private var isAddMode = false
    @State private var isSessionMode = false
    // 提问模式：有待回答的选择题时，展开的面板整块显示题目与选项。
    @State private var isQuestionMode = false
    // 翻译模式：⌥D / ⌥S / ⌥A 或卡片打开，整块显示原文 / 译文；常驻到 ✗、Esc 或点面板外。
    @State private var isTranslateMode = false
    @State private var translateFocusInput = false
    @State private var translateStartPage: TranslationView.Page = .main
    // 刘海内生词模式（录词 / 闪卡 / 形近词 PK）。
    @State private var vocabMode: NotchVocabMode? = nil
    @State private var isLocked = false
    @State private var isDraggingWidget = false
    @State private var collapseTask: DispatchWorkItem?
    // 收起后延迟重置模式的任务（可取消）：若用户手速快在收起尾声移回刘海，立刻取消并清掉旧模式，避免展开中途跳变卡顿。
    @State private var modeResetTask: DispatchWorkItem?
    @State private var completionGlowLevel: Double = 0
    @State private var showCompletionCheck = false
    @State private var completionRevertTask: DispatchWorkItem?
    // 贴顶模式探出态：文字变化时向下伸出一行提醒，几秒后收回；待审批时持续伸出。
    @State private var isPeeking = false
    @State private var peekRetractTask: DispatchWorkItem?
    // 无刘海屏（外接显示器等）主行不被遮挡，探出行只保留「始终允许」按钮，不再重复文字。
    @State private var screenHasNotch = true
    @State private var currentScreenWidth: CGFloat = NSScreen.main?.frame.width ?? 1440
    @State private var isHovering = false
    @ObservedObject var widgetEnv: WidgetEnvironment
    @StateObject private var widgetConfig = WidgetConfigurationManager()
    @AppStorage("flushToTop") private var flushToTop = false
    // 反向键：默认 false = 探出提醒开启，右键菜单可关。
    @AppStorage("peekDisabled") private var peekDisabled = false
    @AppStorage(GlassStyle.key) private var glassStyleRaw = GlassStyle.deep.rawValue
    private var glassStyle: GlassStyle { GlassStyle(rawValue: glassStyleRaw) ?? .deep }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let onExpandedChanged: (Bool) -> Void
    let onWidgetCountChanged: (Int) -> Void
    let onAddModeChanged: (Bool) -> Void
    let onSessionModeChanged: (Bool) -> Void
    let onQuestionModeChanged: (Bool) -> Void
    let onTranslateModeChanged: (Bool) -> Void
    let onVocabModeChanged: (NotchVocabMode?) -> Void
    // 控制器用精确岛体矩形判定的悬停（替代 SwiftUI onHover，死区不误展开）。
    let hoverInside: AnyPublisher<Bool, Never>
    // 面板所在屏幕是否有物理刘海，由控制器按屏幕安全区判定。
    let hasNotch: AnyPublisher<Bool, Never>
    // 面板所在屏幕宽度，用于计算各模式岛体宽度（与控制器 NotchLayout 共用一套公式）。
    let screenWidth: AnyPublisher<CGFloat, Never>
    // 由控制器路由过来的刘海内打开请求（居中浮窗关闭时触发）。
    let openRequest: AnyPublisher<NotchOpenRequest, Never>
    // 回传探出行数给控制器算交互区域（纯数据，控制器不得借此 setFrame）。
    let onPeekChanged: (Int) -> Void

    private var expandedMode: NotchExpandedMode {
        if isAddMode { return .add }
        if isSessionMode { return .session }
        if isTranslateMode { return .translate }
        if let vocabMode {
            switch vocabMode {
            case .quickCapture: return .quickCapture
            case .flashcards: return .vocabFlashcard
            case .pk: return .vocabPK
            }
        }
        if isQuestionMode { return .question }
        return .normal
    }

    private var expandedIslandSize: CGSize {
        NotchLayout.expandedSize(
            mode: expandedMode,
            widgetCount: widgetConfig.widgetCount,
            screenWidth: currentScreenWidth
        )
    }

    private var islandTargetSize: CGSize {
        isExpanded
            ? expandedIslandSize
            : CGSize(width: NotchLayout.collapsedWidth, height: collapsedVisibleHeight)
    }

    private var usesSquareTopCorners: Bool {
        flushToTop && !isExpanded
    }

    private var panelShape: PanelShape {
        PanelShape(squareTopCorners: usesSquareTopCorners, cornerRadius: isExpanded ? 34 : 21)
    }

    var body: some View {
        // 窗口常驻最大包络尺寸，岛体是其中一块顶部居中的形变容器：
        // 收起 260×(42+探出)、普通展开 188 高、翻译 760×260、会话管理 860×340，
        // 同一个视图身份 + 纯 SwiftUI 弹簧驱动所有宽高形变，交互期间窗口绝不 setFrame。
        island
            .frame(width: islandTargetSize.width, height: islandTargetSize.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .onReceive(widgetEnv.claudeStatus.events) { event in
                handleClaudeEvent(event)
            }
            .onReceive(hoverInside) { inside in
                isHovering = inside
                if inside {
                    // 收起态显示权限审批按钮时不展开（保留收起态的 ✓/✗ 直接操作）。
                    if isExpanded || widgetEnv.permissions.pending.isEmpty { expand() }
                } else {
                    scheduleCollapse()
                }
            }
            .onChange(of: isExpanded) { expanded in
                widgetEnv.usage.setPanelExpanded(expanded)
            }
            .onChange(of: widgetConfig.widgetCount) { newCount in
                onWidgetCountChanged(newCount)
            }
            .onChange(of: isAddMode) { newValue in
                onAddModeChanged(newValue)
            }
            .onChange(of: isSessionMode) { newValue in
                onSessionModeChanged(newValue)
            }
            .onChange(of: isQuestionMode) { newValue in
                onQuestionModeChanged(newValue)
            }
            .onChange(of: isTranslateMode) { newValue in
                onTranslateModeChanged(newValue)
            }
            .onChange(of: vocabMode) { _, newValue in
                onVocabModeChanged(newValue)
            }
            .onReceive(openRequest) { request in
                handleOpenRequest(request)
            }
            // 新题到达时正展开着就直接切过去；题目被答完 / 在终端处理掉就退出提问模式。
            .onChange(of: widgetEnv.permissions.pendingQuestions.first?.id) { id in
                if id != nil {
                    if isExpanded && !isAddMode && !isSessionMode && !isTranslateMode { isQuestionMode = true }
                } else if isQuestionMode {
                    if isExpanded {
                        collapseAfterAction()
                    } else {
                        isQuestionMode = false
                    }
                }
            }
            // 会话已在终端打开 / 切入居中浮窗：面板收起，不用再手动点 ✗。
            .onReceive(NotificationCenter.default.publisher(for: .notchCollapseRequested)) { _ in
                collapseAfterAction()
            }
            .onReceive(hasNotch) { screenHasNotch = $0 }
            .onReceive(screenWidth) { currentScreenWidth = $0 }
            // 贴顶模式：状态/工具/目标文字变化时探出一行提醒（耗时秒数跳动不触发）。
            .onChange(of: peekTriggerKey) { _ in
                triggerPeek()
            }
            // 待审批期间持续探出不收回，处理完短暂显示后收回。
            .onChange(of: widgetEnv.permissions.pending.count) { count in
                guard flushToTop, !peekDisabled else { return }
                if count > 0 {
                    setPeek(true, autoRetract: false)
                } else if isPeeking {
                    schedulePeekRetract(after: 1.2)
                }
            }
            .onChange(of: peekLineCount) { lines in
                onPeekChanged(lines)
            }
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    widgetEnv.warmUp()
                }
            }
            // 统一由 islandTargetSize 驱动所有尺寸过渡：展开带回弹、模式切换平滑拉伸、收起干脆利落。
            .animation(expandAnimation, value: islandTargetSize)
            .animation(expandAnimation, value: isExpanded)
            .animation(.spring(response: 0.34, dampingFraction: 0.86), value: flushToTop)
    }

    private var expandAnimation: Animation {
        if reduceMotion { return .easeInOut(duration: 0.24) }
        return isExpanded
            ? .spring(response: 0.40, dampingFraction: 0.76)
            : .spring(response: 0.32, dampingFraction: 0.85)
    }

    // 与旧窗口尺寸一致：主行 42 + 探出行各 26。
    private var collapsedVisibleHeight: CGFloat {
        NotchLayout.collapsedBaseHeight + CGFloat(peekLineCount) * NotchLayout.peekLineHeight
    }

    private var island: some View {
        ZStack {
            // 展开态用玻璃质感；收起态贴着 notch，保持纯深色以求最高对比度。
            Group {
                if isExpanded {
                    GlassPlate(shape: panelShape, style: glassStyle)
                } else {
                    panelShape
                        .fill(.black.opacity(0.86))
                        .overlay(panelShape.stroke(.white.opacity(0.10), lineWidth: 1))
                }
            }
            // 阴影跟随同一条弹簧加深，给展开一点"浮起"的纵深感。
            .shadow(color: .black.opacity(0.35), radius: isExpanded ? 30 : 16, y: isExpanded ? 12 : 8)

            // 模糊交叉淡化：旧内容快速虚化退场，新内容稍晚入场——内容切换不和形变同帧硬切。
            if isExpanded {
                expandedContent
                    .transition(.asymmetric(
                        insertion: AnyTransition.blurFade
                            .combined(with: .scale(scale: 0.88))
                            .animation(.spring(response: 0.40, dampingFraction: 0.75).delay(0.06)),
                        removal: AnyTransition.blurFade.animation(.easeOut(duration: 0.10))
                    ))
            } else {
                collapsedContent
                    .transition(.asymmetric(
                        insertion: AnyTransition.blurFade
                            .animation(.easeOut(duration: 0.16).delay(0.08)),
                        removal: AnyTransition.blurFade.animation(.easeOut(duration: 0.10))
                    ))
            }
        }
        .clipShape(panelShape)
        // 完成发光叠在裁剪之上，绿光可溢出 notch 轮廓。
        .overlay(completionGlow)
        // 裁剪外层圆角，避免展开内容轻微溢出破坏灵动岛轮廓。
        .padding(1)
        // 悬停判定改由控制器（hoverInside 发布者）用精确岛体矩形驱动，这里不再用 onHover。
    }

    private var collapsedContent: some View {
        ZStack {
            VStack(spacing: 0) {
                Group {
                    if let request = widgetEnv.permissions.pending.first {
                        collapsedPermissionText(request)
                    } else {
                        collapsedStatusText
                    }
                }
                .frame(height: 42)
                if screenHasNotch && peekLineCount >= 1 {
                    peekLine
                }
                if showsAlwaysAllowLine, let request = widgetEnv.permissions.pending.first {
                    peekAlwaysAllowLine(request)
                }
            }
            // 左右图标/按钮独立于行结构：刘海屏两行探出（文字 + 始终允许）时钉在探出区域内
            // 垂直居中（主行被刘海挡住）；无刘海屏有探出时跟主行对齐；其余相对整个岛体居中。
            if !screenHasNotch && peekLineCount >= 1 {
                HStack {
                    collapsedLeftItem
                    Spacer()
                    collapsedRightItem
                }
                .frame(height: 42)
                .frame(maxHeight: .infinity, alignment: .top)
            } else if widgetEnv.permissions.pending.first != nil && peekLineCount >= 2 {
                HStack {
                    collapsedLeftItem
                    Spacer()
                    collapsedRightItem
                }
                .frame(height: CGFloat(peekLineCount) * 26)
                .frame(maxHeight: .infinity, alignment: .bottom)
            } else {
                HStack {
                    collapsedLeftItem
                    Spacer()
                    collapsedRightItem
                }
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: peekLineCount)
    }

    // 探出行数：审批时 1 行文字 +（有规则建议时）1 行"始终允许"；平时文字变化探出 1 行。
    // 文字行只为刘海屏存在——主行被物理刘海挡住才需要在下方复述；无刘海屏只探出按钮行。
    private var peekLineCount: Int {
        guard flushToTop, !peekDisabled, !isExpanded else { return 0 }
        let textLine = screenHasNotch ? 1 : 0
        if let request = widgetEnv.permissions.pending.first {
            return textLine + (request.alwaysAllowSuggestion != nil ? 1 : 0)
        }
        return isPeeking ? textLine : 0
    }

    private var showsAlwaysAllowLine: Bool {
        guard widgetEnv.permissions.pending.first?.alwaysAllowSuggestion != nil else { return false }
        return peekLineCount == (screenHasNotch ? 2 : 1)
    }

    @ViewBuilder
    private var collapsedLeftItem: some View {
        if let request = widgetEnv.permissions.pending.first {
            Button(action: { widgetEnv.permissions.respond(request.id, decision: .allow) }) {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(.black.opacity(0.85))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.green.opacity(0.92)))
            }
            .buttonStyle(.plain)
            .padding(.leading, 10)
        } else {
            ZStack {
                ClaudeStatusIcon(status: widgetEnv.claudeStatus.status, compact: true)
                    .opacity(showCompletionCheck ? 0 : 1)
                if showCompletionCheck {
                    CompletionCheckIcon()
                }
            }
            .frame(width: 26, height: 26)
            .padding(.leading, 13)
        }
    }

    @ViewBuilder
    private var collapsedRightItem: some View {
        if let request = widgetEnv.permissions.pending.first {
            Button(action: { widgetEnv.permissions.respond(request.id, decision: .deny) }) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(.black.opacity(0.85))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.red.opacity(0.88)))
            }
            .buttonStyle(.plain)
            .padding(.trailing, 10)
        } else {
            Image(systemName: showCompletionCheck ? "checkmark" : widgetEnv.claudeStatus.status.symbolName)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(showCompletionCheck ? Color.green : widgetEnv.claudeStatus.status.color)
                .padding(.trailing, 13)
        }
    }

    // MARK: - 贴顶探出行

    // 贴顶时主行文字被物理刘海挡住，探出行在刘海下方完整显示一行提醒。
    private var peekLine: some View {
        Text(peekLineText)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(peekLineColor)
            .lineLimit(1)
            .truncationMode(.tail)
            // 左右图标/按钮全高居中后会盖到探出行两端，文字必须避开。
            .padding(.horizontal, 48)
            .frame(maxWidth: .infinity)
            .frame(height: 26)
            .transition(.opacity)
    }

    private var peekLineText: String {
        if let request = widgetEnv.permissions.pending.first {
            return request.detail.map { "\(request.toolName) 请求权限 · \($0)" }
                ?? "\(request.toolName) 请求权限"
        }
        if showCompletionCheck { return "完成" }
        return collapsedSecondLine
    }

    private var peekLineColor: Color {
        if !widgetEnv.permissions.pending.isEmpty { return .orange }
        if showCompletionCheck { return .green }
        return widgetEnv.claudeStatus.status.color
    }

    // 审批时的第二行：一键"始终允许"（带 Claude Code 的规则建议时才出现）。
    private func peekAlwaysAllowLine(_ request: PermissionRequest) -> some View {
        Button(action: { widgetEnv.permissions.respond(request.id, decision: .alwaysAllow) }) {
            Text("始终允许")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.black.opacity(0.85))
                .padding(.horizontal, 16)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.orange.opacity(0.9)))
        }
        .buttonStyle(.plain)
        // 避开两侧全高居中的 ✓/✗ 按钮。
        .padding(.horizontal, 48)
        .frame(maxWidth: .infinity)
        .frame(height: 26)
        .transition(.opacity)
    }

    // 状态/工具/目标的指纹：变化才触发探出，秒数跳动不算。
    private var peekTriggerKey: String {
        let claude = widgetEnv.claudeStatus
        return "\(claude.status.rawValue)|\(claude.tool ?? "")|\(claude.detail ?? "")|\(showCompletionCheck)"
    }

    private func triggerPeek() {
        guard flushToTop, !peekDisabled, !isExpanded else { return }
        setPeek(true, autoRetract: widgetEnv.permissions.pending.isEmpty)
    }

    private func setPeek(_ on: Bool, autoRetract: Bool) {
        peekRetractTask?.cancel()
        peekRetractTask = nil
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { isPeeking = on }
        if on && autoRetract {
            schedulePeekRetract(after: 1.5)
        }
    }

    private func schedulePeekRetract(after delay: TimeInterval) {
        peekRetractTask?.cancel()
        let task = DispatchWorkItem {
            guard widgetEnv.permissions.pending.isEmpty else { return }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { isPeeking = false }
        }
        peekRetractTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: task)
    }

    // 权限请求：中间显示工具与命令摘要（左右 ✓/✗ 按钮在 collapsedLeftItem/RightItem）。
    private func collapsedPermissionText(_ request: PermissionRequest) -> some View {
        VStack(spacing: 1) {
            Text(collapsedPermissionTitle(request))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.orange)
                .lineLimit(1)
            Text(request.detail ?? "等待批准")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.78))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(maxWidth: 148)
        .offset(y: 2)
    }

    private func collapsedPermissionTitle(_ request: PermissionRequest) -> String {
        let queued = widgetEnv.permissions.pending.count - 1
        return queued > 0 ? "\(request.toolName) 请求权限 +\(queued)" : "\(request.toolName) 请求权限"
    }

    private var collapsedStatusText: some View {
        VStack(spacing: 1) {
            Text(widgetEnv.claudeStatus.dominantAgent.displayName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
            Text(collapsedSecondLine)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(showCompletionCheck ? Color.green : widgetEnv.claudeStatus.status.color)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        // 限定中间文字宽度，给左右图标留位，避免长命令溢出面板。
        .frame(maxWidth: 156)
        .offset(y: 2)
    }

    // 第二行 = 状态/工具文字 + 子代理数 + 多会话数量角标（×N 跟文字同行）。
    private var collapsedSecondLine: String {
        var line = collapsedDetailText
        let agents = widgetEnv.claudeStatus.sessions.first?.subagentCount ?? 0
        if agents > 0 && !showCompletionCheck { line += " · \(agents)代理" }
        let count = widgetEnv.claudeStatus.sessions.count
        return count >= 2 ? "\(line)  ×\(count)" : line
    }

    private var collapsedDetailText: String {
        if showCompletionCheck {
            return "完成"
        }
        let claude = widgetEnv.claudeStatus
        // 运行中优先显示当前工具目标 + 已耗时（如 App.swift  12s）。
        // 收起态很窄，先把 detail 截短，保证耗时不被挤掉。
        if claude.status == .running, let detail = claude.detail, !detail.isEmpty {
            let short = detail.count > 14 ? String(detail.prefix(14)) + "…" : detail
            return claude.toolElapsed > 0 ? "\(short)  \(claude.toolElapsed)s" : short
        }
        // 等你回答：直接把问题露出来，悬停展开即可作答。
        if claude.status == .question, let detail = claude.detail, !detail.isEmpty {
            return detail.count > 16 ? String(detail.prefix(16)) + "…" : detail
        }
        if let timerText = widgetEnv.timerModel.collapsedStatusText {
            return "\(claude.status.displayText)  \(timerText)"
        }
        return claude.status.displayText
    }

    private var expandedContent: some View {
        ZStack {
            if isAddMode {
                // 顶部对齐：可添加项多时网格会变高，居中会把表头（打勾按钮）顶出可点区域。
                WidgetAddView(config: widgetConfig, isAddMode: $isAddMode)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .transition(modeContentTransition)
            } else if isSessionMode {
                SessionManagerView(provider: widgetEnv.sessionHistory, isSessionMode: $isSessionMode)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .transition(modeContentTransition)
            } else if isTranslateMode {
                TranslationView(
                    provider: widgetEnv.translator,
                    focusInputOnAppear: translateFocusInput,
                    startPage: translateStartPage,
                    onClose: collapseAfterAction
                )
                .transition(modeContentTransition)
            } else if let activeVocab = vocabMode {
                vocabModeView(activeVocab)
                    .transition(modeContentTransition)
            } else if isQuestionMode, let request = widgetEnv.permissions.pendingQuestions.first {
                questionView(request)
                    .transition(modeContentTransition)
            } else {
                WidgetDragContainer(
                    config: widgetConfig,
                    widgetEnv: widgetEnv,
                    isDragging: $isDraggingWidget,
                    titleAlignmentFor: titleAlignment
                )
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .transition(modeContentTransition)
            }

            if !isAddMode && !isSessionMode && !isQuestionMode && !isTranslateMode && vocabMode == nil {
                VStack {
                    Spacer()
                    HStack {
                        Button(action: { isLocked.toggle() }) {
                            Image(systemName: isLocked ? "lock.fill" : "lock.open.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(isLocked ? .orange.opacity(0.82) : .white.opacity(0.38))
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(.white.opacity(isLocked ? 0.10 : 0.05)))
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        if !widgetConfig.inactiveDescriptors.isEmpty {
                            Button(action: { isAddMode = true }) {
                                Image(systemName: "plus")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.48))
                                    .frame(width: 26, height: 26)
                                    .background(Circle().fill(.white.opacity(0.08)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: expandedMode)
    }

    // 展开态内切模式（普通 ↔ 会话管理 ↔ 翻译）的内容交叉淡化，配合外层宽高弹簧同步过渡。
    private var modeContentTransition: AnyTransition {
        .asymmetric(
            insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.05)),
            removal: .opacity.animation(.easeOut(duration: 0.10))
        )
    }

    @ViewBuilder
    private func vocabModeView(_ mode: NotchVocabMode) -> some View {
        switch mode {
        case .quickCapture:
            VocabQuickCaptureView(
                db: widgetEnv.vocab,
                draft: widgetEnv.quickCaptureDraft,
                latestTranslationContext: { widgetEnv.latestTranslationContext() },
                onOpenWorkbench: {
                    collapseAfterAction()
                    VocabWorkbenchController.shared.show(tab: .dashboard)
                },
                onDismiss: collapseAfterAction
            )
        case .flashcards(let stubbornOnly):
            VocabNotchFlashcardView(
                db: widgetEnv.vocab,
                filterStubbornOnly: stubbornOnly,
                onOpenWorkbench: {
                    collapseAfterAction()
                    VocabWorkbenchController.shared.show(tab: .flashcards, stubbornOnly: stubbornOnly)
                },
                onClose: { vocabMode = nil }
            )
        case .pk:
            VocabNotchPKView(
                db: widgetEnv.vocab,
                onOpenWorkbench: {
                    collapseAfterAction()
                    VocabWorkbenchController.shared.show(tab: .pk)
                },
                onClose: { vocabMode = nil }
            )
        }
    }

    private func handleOpenRequest(_ request: NotchOpenRequest) {
        if case .collapse = request {
            collapseAfterAction()
            return
        }
        modeResetTask?.cancel()
        modeResetTask = nil
        switch request {
        case .translate(let focusInput, let startPage):
            openTranslator(focusInput: focusInput, startPage: startPage)
        case .sessionManager:
            collapseTask?.cancel()
            isAddMode = false
            isTranslateMode = false
            isQuestionMode = false
            vocabMode = nil
            isSessionMode = true
            expandNow()
        case .quickCapture:
            if isExpanded, vocabMode == .quickCapture {
                collapseAfterAction()
                return
            }
            collapseTask?.cancel()
            isAddMode = false
            isSessionMode = false
            isTranslateMode = false
            isQuestionMode = false
            vocabMode = .quickCapture
            expandNow()
        case .vocabFlashcards(let stubbornOnly):
            collapseTask?.cancel()
            isAddMode = false
            isSessionMode = false
            isTranslateMode = false
            isQuestionMode = false
            vocabMode = .flashcards(stubbornOnly: stubbornOnly)
            expandNow()
        case .vocabPK:
            collapseTask?.cancel()
            isAddMode = false
            isSessionMode = false
            isTranslateMode = false
            isQuestionMode = false
            vocabMode = .pk
            expandNow()
        case .collapse:
            break
        }
    }

    // 快捷键可能在面板收起、鼠标远在别处时触发：窗口已常驻最大包络，直接切模式并同步弹簧展开。
    private func openTranslator(focusInput: Bool, startPage: TranslationView.Page = .main) {
        modeResetTask?.cancel()
        modeResetTask = nil
        collapseTask?.cancel()
        translateFocusInput = focusInput
        translateStartPage = startPage
        isAddMode = false
        isSessionMode = false
        isQuestionMode = false
        vocabMode = nil
        isTranslateMode = true
        expandNow()
    }

    private func questionView(_ request: QuestionRequest) -> some View {
        let projectName = widgetEnv.claudeStatus.sessions
            .first { $0.id == request.sessionId }?.projectName
        return QuestionView(
            request: request,
            projectName: projectName,
            onAnswer: { answers in
                widgetEnv.permissions.answer(request.id, answers: answers)
            },
            onDeferToTerminal: {
                widgetEnv.permissions.release(request.id)
                if let sid = request.sessionId { widgetEnv.focusSession(sid) }
            }
        )
        // 每个请求一份独立的作答进度。
        .id(request.id)
    }

    private func titleAlignment(for index: Int) -> Alignment {
        let count = widgetConfig.activeDescriptors.count
        if count <= 1 { return .leading }
        let midpoint = Double(count - 1) / 2.0
        if Double(index) < midpoint { return .leading }
        if Double(index) > midpoint { return .trailing }
        return .center
    }

    private func expand() {
        collapseTask?.cancel()
        collapseTask = nil
        guard !isExpanded else { return }
        // 若上一轮关闭翻译/会话后的延迟清理尚未触发，用户已快速移回刘海：
        // 立刻取消定时并同步复位旧模式，避免展开中途突然切回普通模式导致动画跳变卡顿。
        if let pending = modeResetTask {
            pending.cancel()
            modeResetTask = nil
            isAddMode = false
            isSessionMode = false
            isTranslateMode = false
            isQuestionMode = false
            vocabMode = nil
        }
        if !isAddMode && !isSessionMode && !isTranslateMode && !isQuestionMode && vocabMode == nil
            && !widgetEnv.permissions.pendingQuestions.isEmpty {
            isQuestionMode = true
        }
        expandNow()
    }

    private func expandNow() {
        collapseTask?.cancel()
        collapseTask = nil
        guard !isExpanded else { return }
        isExpanded = true
        onExpandedChanged(true)
    }

    private func scheduleCollapse() {
        // 会话 / 翻译 / 刘海内生词模式下面板常驻（打字或刷卡期间鼠标移出也不能塌缩）。
        guard !isAddMode && !isSessionMode && !isTranslateMode && vocabMode == nil && !isDraggingWidget && !isLocked else { return }
        collapseTask?.cancel()
        let task = DispatchWorkItem {
            guard isExpanded else { return }
            isExpanded = false
            onExpandedChanged(false)
        }
        collapseTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: task)
    }

    // 点击后已把用户带去别处（如 resume 打开了终端 / 关闭翻译）：先收起，等收起弹簧落定后再清模式。
    private func collapseAfterAction() {
        guard isExpanded else { return }
        if isLocked {
            modeResetTask?.cancel()
            modeResetTask = nil
            isAddMode = false
            isSessionMode = false
            isQuestionMode = false
            isTranslateMode = false
            vocabMode = nil
            return
        }
        collapseTask?.cancel()
        collapseTask = nil
        modeResetTask?.cancel()
        isExpanded = false
        onExpandedChanged(false)
        let reset = DispatchWorkItem {
            guard !isExpanded else { return }
            isAddMode = false
            isSessionMode = false
            isTranslateMode = false
            vocabMode = nil
            // 收起期间又来了新题就留在提问模式，下次展开直接显示。
            isQuestionMode = !widgetEnv.permissions.pendingQuestions.isEmpty
            modeResetTask = nil
        }
        modeResetTask = reset
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.36, execute: reset)
    }

    // 完成时溢出 notch 的绿光描边脉冲，由 completionGlowLevel 驱动呼吸。
    private var completionGlow: some View {
        panelShape
            .stroke(Color.green, lineWidth: 2.5)
            .shadow(color: .green.opacity(0.85), radius: 14)
            .opacity(completionGlowLevel * 0.9)
            .allowsHitTesting(false)
    }

    private func handleClaudeEvent(_ event: ClaudeEvent) {
        // 仅在收起态做完成动画；展开态用户正盯着面板，不打扰。
        guard case .completed = event, !isExpanded else { return }
        triggerCompletionFlash()
    }

    private func triggerCompletionFlash() {
        completionRevertTask?.cancel()
        completionGlowLevel = 0
        showCompletionCheck = true

        if reduceMotion {
            // 减弱动态效果：单次淡入淡出，无弹跳呼吸。
            withAnimation(.easeInOut(duration: 0.35)) { completionGlowLevel = 1 }
        } else {
            // 0→1→0 呼吸两轮（autoreverses 偶数次回到 0）。
            withAnimation(.easeInOut(duration: 0.45).repeatCount(4, autoreverses: true)) {
                completionGlowLevel = 1
            }
        }

        let revert = DispatchWorkItem {
            withAnimation(.easeOut(duration: 0.4)) {
                completionGlowLevel = 0
                showCompletionCheck = false
            }
        }
        completionRevertTask = revert
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.9, execute: revert)
    }
}

// 旧内容虚化退场 / 新内容清晰入场的交叉淡化（模仿原生灵动岛的内容切换）。
private struct BlurFadeModifier: ViewModifier {
    let radius: CGFloat
    let opacity: Double

    func body(content: Content) -> some View {
        content.blur(radius: radius).opacity(opacity)
    }
}

extension AnyTransition {
    static var blurFade: AnyTransition {
        .modifier(
            active: BlurFadeModifier(radius: 8, opacity: 0),
            identity: BlurFadeModifier(radius: 0, opacity: 1)
        )
    }
}

private struct PanelShape: Shape {
    let squareTopCorners: Bool
    var cornerRadius: CGFloat

    // 圆角参与形变动画（21 ↔ 34 连续过渡），否则轮廓在 morph 中途跳变。
    var animatableData: CGFloat {
        get { cornerRadius }
        set { cornerRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        if squareTopCorners {
            return SquareTopPanelShape(bottomRadius: cornerRadius).path(in: rect)
        }
        return RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).path(in: rect)
    }
}

private struct SquareTopPanelShape: Shape {
    let bottomRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let bottomRadius = min(bottomRadius, rect.height / 2)

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - bottomRadius))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - bottomRadius, y: rect.maxY),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX + bottomRadius, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - bottomRadius),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        path.closeSubpath()
        return path
    }
}
