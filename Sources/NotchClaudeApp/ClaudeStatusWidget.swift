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
            } else if claude.sessions.count >= 2 {
                sessionListContent
            } else if let session = claude.sessions.first {
                Button(action: { focus(session.id) }) {
                    singleSessionContent
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hoveredID = $0 ? session.id : nil }
            } else {
                singleSessionContent
            }
        }
        .animation(.easeOut(duration: 0.12), value: hoveredID)
    }

    private func focus(_ id: String) {
        if onFocusSession(id) { NotchPanelActions.requestCollapse(after: 0.1) }
    }

    // 上下文用量直接挂在标题上：Claude · 上下文 23%。
    // 优先用 statusline 给的实时官方百分比，没有桥数据时退回任务结束时的 transcript 推算。
    private var cardTitle: String {
        guard let session = claude.sessions.first,
              let percent = usage.contextPercent(for: session.id) ?? session.contextPercent else { return "Claude" }
        return "Claude · 上下文 \(percent)%"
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

    private var singleSessionContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ClaudeStatusIcon(status: claude.status, compact: false)
                    .frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text(claude.status.displayText)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                    Text(secondaryText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.56))
                        .lineLimit(2)
                }
            }
            // 任务交回时展示 Claude 最后一条回复的摘要，"走开即用"看一眼结果；出错时这里是错误原因。
            if claude.status == .waiting || claude.status == .error,
               let result = claude.sessions.first?.lastResult {
                Text(result)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(2)
                    .truncationMode(.tail)
            }
            // 悬停时提示可点：整张卡片点一下就跳回这个会话的终端。
            Text(hoveredID != nil ? "点击跳到终端 ↗" : claude.status.actionText)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(hoveredID != nil ? .white.opacity(0.85) : claude.status.color)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    // 运行中显示当前工具与目标（如 Edit · App.swift · 12s），等你回答时显示问题，否则显示状态说明。
    private var secondaryText: String {
        var line = claude.status.description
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

    // MARK: - 多会话列表

    private var sessionListContent: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(claude.sessions.prefix(3)) { session in
                Button(action: { focus(session.id) }) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(session.status.color)
                            .frame(width: 9, height: 9)
                        Text(session.projectName ?? String(session.id.prefix(8)))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        Text(hoveredID == session.id ? "跳到终端 ↗" : sessionRowText(session))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(hoveredID == session.id ? .white.opacity(0.85) : session.status.color)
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
                    .foregroundStyle(.white.opacity(0.45))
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
