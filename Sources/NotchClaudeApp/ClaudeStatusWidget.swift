import SwiftUI

// 任务完成时短暂替换状态图标的绿色对勾，带一次弹性放大。
struct CompletionCheckIcon: View {
    @State private var popped = false

    var body: some View {
        ZStack {
            Circle().fill(Color.green)
            Circle().stroke(.white.opacity(0.16), lineWidth: 1)
            Image(systemName: "checkmark")
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(.black.opacity(0.85))
        }
        .scaleEffect(popped ? 1.0 : 0.5)
        .onAppear {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.5)) { popped = true }
        }
    }
}

struct ClaudeStatusIcon: View {
    let status: ClaudeStatus
    let compact: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(status.color.opacity(status == .idle ? 0.30 : 0.95))
            Circle()
                .stroke(.white.opacity(0.16), lineWidth: 1)
            Image(systemName: status.symbolName)
                .font(.system(size: compact ? 13 : 22, weight: .bold))
                .foregroundStyle(status == .idle ? .white.opacity(0.82) : .black.opacity(0.82))
        }
    }
}

struct ClaudeStatusWidget: View {
    @ObservedObject var claude: ClaudeStatusProvider
    @ObservedObject var permissions: PermissionServer
    @ObservedObject var usage: UsageProvider
    var titleAlignment: Alignment = .leading
    // 点会话：跳回它所在的终端（返回是否成功）。
    var onFocusSession: (String) -> Bool = { _ in false }
    @State private var hoveredID: String?

    var body: some View {
        WidgetCard(title: cardTitle, titleAlignment: titleAlignment) {
            if let request = permissions.pending.first {
                permissionContent(request)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Group {
                        if claude.sessions.count >= 2 {
                            sessionListContent
                        } else if let session = claude.sessions.first {
                            Button(action: { focus(session.id) }) {
                                singleSessionContent(session: session)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .onHover { hoveredID = $0 ? session.id : nil }
                        } else {
                            singleSessionContent(session: nil)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                    agentFilterBar
                }
            }
        }
        .animation(.easeOut(duration: 0.12), value: hoveredID)
    }

    private func focus(_ id: String) {
        if onFocusSession(id) { NotchPanelActions.requestCollapse(after: 0.1) }
    }

    // 上下文用量直接挂在标题上：Claude / Codex / AGY · 上下文 23%。
    private var cardTitle: String {
        let baseTitle: String
        if let filter = claude.agentFilter {
            baseTitle = filter.shortName
        } else if claude.sessions.count >= 2 {
            let distinctAgents = Set(claude.sessions.map(\.agent))
            baseTitle = distinctAgents.count > 1 ? "AI 状态" : (claude.sessions.first?.agent.shortName ?? "Claude")
        } else {
            baseTitle = claude.sessions.first?.agent.shortName ?? "Claude"
        }

        guard let session = claude.sessions.first,
              let percent = contextPercent(for: session) else { return baseTitle }
        return "\(baseTitle) · 上下文 \(percent)%"
    }

    private func contextPercent(for session: ClaudeSession) -> Int? {
        switch session.agent {
        case .claude:
            return usage.contextPercent(for: session.id) ?? session.contextPercent
        case .codex:
            return session.contextPercent ?? usage.codexQuota?.contextPercent
        case .antigravity:
            return session.contextPercent ?? usage.antigravityQuota?.contextPercent
        }
    }

    // MARK: - 图标式 Agent 筛选条（全部 / Claude / Codex / AGY，窄卡宽下清晰不截断）

    private var agentFilterBar: some View {
        HStack(spacing: 4) {
            agentFilterButton(agent: nil)
            ForEach(AIAgentKind.allCases) { agent in
                agentFilterButton(agent: agent)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func agentFilterButton(agent: AIAgentKind?) -> some View {
        let selected = claude.agentFilter == agent
        let tint = agent?.tint ?? .white
        let hasLive: Bool = {
            guard let agent else { return !claude.allSessions.isEmpty }
            return claude.hasActiveSession(for: agent)
        }()
        return Button {
            withAnimation(.easeOut(duration: 0.14)) {
                claude.agentFilter = agent
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let agent {
                        AIAgentIconView(
                            agent: agent,
                            size: 12.5,
                            color: selected ? .white : (hasLive ? agent.tint : .white.opacity(0.45))
                        )
                    } else {
                        Image(systemName: "square.grid.2x2.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(selected ? .white : .white.opacity(hasLive ? 0.72 : 0.45))
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 22)

                if let agent, hasLive {
                    Circle()
                        .fill(selected ? .white : agent.tint)
                        .frame(width: 4.5, height: 4.5)
                        .padding(.top, 3)
                        .padding(.trailing, 4)
                }
            }
            .background(
                Capsule()
                    .fill(selected ? tint.opacity(agent == nil ? 0.24 : 0.38) : .white.opacity(0.07))
            )
            .overlay(
                Capsule()
                    .stroke(selected ? tint.opacity(0.62) : .clear, lineWidth: 0.9)
            )
        }
        .buttonStyle(.plain)
        .help(agent?.displayName ?? "全部 AI")
    }

    private func agentBadge(_ agent: AIAgentKind, size: CGFloat = 14) -> some View {
        ZStack {
            Circle()
                .fill(agent.tint)
            Circle()
                .stroke(.black.opacity(0.65), lineWidth: 1)
            Text(agent.badgeLetter)
                .font(.system(size: size * 0.62, weight: .black, design: .rounded))
                .foregroundStyle(.black.opacity(0.85))
        }
        .frame(width: size, height: size)
    }

    // MARK: - 权限审批

    private func permissionContent(_ request: PermissionRequest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ClaudeStatusIcon(status: .allow, compact: false)
                    .frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text("需要授权")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                    Text(permissionSubtitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
            }
            if let detail = request.detail {
                Text(detail)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.74))
                    .lineLimit(request.alwaysAllowSuggestion != nil ? 1 : 2)
                    .truncationMode(.tail)
            }
            // 卡片宽度有限，三个按钮排不下：允许/拒绝一行，始终允许单独一行。
            HStack(spacing: 8) {
                permissionButton("允许", color: .green) {
                    permissions.respond(request.id, decision: .allow)
                }
                permissionButton("拒绝", color: .red) {
                    permissions.respond(request.id, decision: .deny)
                }
            }
            if request.alwaysAllowSuggestion != nil {
                permissionButton("始终允许", color: .orange) {
                    permissions.respond(request.id, decision: .alwaysAllow)
                }
            }
        }
    }

    private var permissionSubtitle: String {
        guard let request = permissions.pending.first else { return "" }
        let queued = permissions.pending.count - 1
        return queued > 0 ? "\(request.toolName) · 还有 \(queued) 个排队" : request.toolName
    }

    private func permissionButton(_ label: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.black.opacity(0.85))
                .lineLimit(1)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity)
                .background(Capsule().fill(color.opacity(0.9)))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 单会话

    private func singleSessionContent(session: ClaudeSession?) -> some View {
        let activeAgent = session?.agent ?? claude.agentFilter ?? claude.dominantAgent
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ZStack(alignment: .bottomTrailing) {
                    ClaudeStatusIcon(status: claude.status, compact: false)
                        .frame(width: 36, height: 36)
                    if session != nil || claude.agentFilter != nil {
                        agentBadge(activeAgent, size: 14)
                            .offset(x: 2, y: 2)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(claude.status.displayText)
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(secondaryText(agent: activeAgent))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.64))
                        .lineLimit(2)
                }
            }
            // 任务交回时展示最后一条回复摘要，"走开即用"看一眼结果；出错时这里是错误原因。
            if claude.status == .waiting || claude.status == .error,
               let result = session?.lastResult {
                Text(result)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(2)
                    .truncationMode(.tail)
            }
            // 悬停时提示可点：整张卡片点一下就跳回这个会话的终端。
            Text(hoveredID != nil ? "点击跳到终端 ↗" : actionText(agent: activeAgent))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(hoveredID != nil ? .white.opacity(0.88) : claude.status.color)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    // 运行中显示当前工具与目标（如 Edit · App.swift · 12s），等你回答时显示问题，否则显示状态说明。
    private func secondaryText(agent: AIAgentKind) -> String {
        var line: String
        switch claude.status {
        case .disconnected:
            line = "\(claude.agentFilter?.displayName ?? "AI Agent") 未运行或无最近状态"
        case .idle:
            line = "\(agent.displayName) 当前空闲"
        default:
            line = claude.status.description
        }
        if let detail = claude.detail, !detail.isEmpty {
            if claude.status == .running {
                line = detail
                if let toolName = claude.tool, !toolName.isEmpty {
                    line = "\(toolName) · \(detail)"
                }
                if claude.toolElapsed > 0 {
                    line += " · \(claude.toolElapsed)s"
                }
            } else if claude.status == .question {
                line = detail
            }
        }
        if let agents = claude.sessions.first?.subagentCount, agents > 0 {
            line += " · \(agents) 个子代理"
        }
        return line
    }

    private func actionText(agent: AIAgentKind) -> String {
        if claude.status == .disconnected {
            return "启动 \(claude.agentFilter?.shortName ?? "Agent") 后自动更新"
        }
        return claude.status.actionText
    }

    // MARK: - 多会话列表

    private var sessionListContent: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(claude.sessions.prefix(3)) { session in
                Button(action: { focus(session.id) }) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(session.status.color)
                            .frame(width: 7, height: 7)
                        agentBadge(session.agent, size: 13)
                        Text(session.projectName ?? String(session.id.prefix(8)))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.94))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(hoveredID == session.id ? "跳到终端 ↗" : sessionRowText(session))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(hoveredID == session.id ? .white.opacity(0.88) : session.status.color)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(.white.opacity(hoveredID == session.id ? 0.1 : 0))
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hoveredID = $0 ? session.id : nil }
            }
            if claude.sessions.count > 3 {
                Text("+\(claude.sessions.count - 3) 个会话")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
    }

    private func sessionRowText(_ session: ClaudeSession) -> String {
        if session.status == .running, let detail = session.detail, !detail.isEmpty {
            return detail.count > 12 ? String(detail.prefix(12)) + "…" : detail
        }
        return session.status.displayText
    }
}
