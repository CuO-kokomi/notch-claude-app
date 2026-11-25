import SwiftUI

// 「用量」组件：支持在 Claude Code / Codex / Antigravity 之间切换查看配额环与上下文。
struct UsageWidget: View {
    @ObservedObject var usage: UsageProvider
    @ObservedObject var claude: ClaudeStatusProvider
    var titleAlignment: Alignment = .leading
    @State private var showAgy3P = false

    var body: some View {
        WidgetCard(title: title, titleAlignment: titleAlignment) {
            VStack(spacing: 5) {
                Group {
                    switch usage.selectedAgent {
                    case .claude:
                        claudeContent
                    case .codex:
                        codexContent
                    case .antigravity:
                        antigravityContent
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                agentSwitcherBar
            }
        }
    }

    // 数据超过 10 分钟没更新，标题上注明读数时间。
    private var title: String {
        let updated: Date? = {
            switch usage.selectedAgent {
            case .claude: return usage.rateUpdatedAt
            case .codex: return usage.codexQuota?.updatedAt
            case .antigravity: return usage.antigravityQuota?.updatedAt
            }
        }()
        guard let updated, Date().timeIntervalSince(updated) > 600 else { return "用量" }
        return "用量 · \(SessionHistoryProvider.timeAgo(updated))"
    }

    // MARK: - 顶部 / 底部 3 段 Agent 切换条

    private var agentSwitcherBar: some View {
        HStack(spacing: 3) {
            ForEach(AIAgentKind.allCases) { agent in
                let selected = usage.selectedAgent == agent
                let hasData = usage.hasFreshQuota(for: agent)
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        usage.selectedAgent = agent
                    }
                } label: {
                    HStack(spacing: 2.5) {
                        if hasData {
                            Circle()
                                .fill(agent.tint)
                                .frame(width: 4, height: 4)
                        }
                        Text(agent.shortName)
                            .font(.system(size: 8.5, weight: selected ? .bold : .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                    }
                    .foregroundStyle(selected ? .white : .white.opacity(hasData ? 0.68 : 0.44))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2.5)
                    .frame(maxWidth: .infinity)
                    .background(
                        Capsule()
                            .fill(selected ? agent.tint.opacity(0.32) : .white.opacity(0.06))
                    )
                    .overlay(
                        Capsule()
                            .stroke(selected ? agent.tint.opacity(0.58) : .clear, lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Claude Code

    @ViewBuilder
    private var claudeContent: some View {
        if usage.fiveHour == nil && usage.sevenDay == nil {
            claudeEmptyState
        } else {
            // 每 30 秒重绘一次，让重置倒计时走起来（数据本身由 provider 推送）。
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(spacing: 5) {
                    HStack(spacing: 6) {
                        RateRing(
                            label: "5 小时",
                            window: usage.fiveHour,
                            now: context.date,
                            tint: AIAgentKind.claude.tint
                        )
                        RateRing(
                            label: "7 天",
                            window: usage.sevenDay,
                            now: context.date,
                            tint: AIAgentKind.claude.tint
                        )
                    }
                    claudeContextLine
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private var claudeContextLine: some View {
        if let session = claude.allSessions.first(where: { $0.agent == .claude }) ?? claude.sessions.first,
           let live = usage.contexts[session.id] {
            HStack(spacing: 4) {
                Text("上下文")
                    .foregroundStyle(.white.opacity(0.5))
                Text("\(live.percent)%")
                    .foregroundStyle(UsageColor.context(live.percent))
                if let model = live.model {
                    Text("· \(model)")
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }
            }
            .font(.system(size: 10, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.78)
        }
    }

    private var claudeEmptyText: String {
        switch usage.fallbackStatus {
        case .loading: return "正在读取用量…"
        case .needsLogin: return "Claude Code 未登录\n终端运行 claude auth login"
        case .failed(let reason): return "读不到用量\n\(reason)"
        case .idle: return usage.bridgeEnabled ? "等待 Claude Code\n刷新状态栏" : "右键开启「用量额度」"
        }
    }

    private var claudeEmptyState: some View {
        VStack(spacing: 5) {
            Image(systemName: "gauge.with.dots.needle.33percent")
                .font(.system(size: 20))
                .foregroundStyle(AIAgentKind.claude.tint.opacity(0.75))
            Text(claudeEmptyText)
                .font(.system(size: 10, weight: .medium))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.52))
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Codex

    @ViewBuilder
    private var codexContent: some View {
        if let quota = usage.codexQuota, quota.hasRates {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(spacing: 5) {
                    HStack(spacing: 6) {
                        RateRing(
                            label: quota.primaryLabel,
                            window: quota.primary,
                            now: context.date,
                            tint: AIAgentKind.codex.tint
                        )
                        RateRing(
                            label: quota.secondaryLabel,
                            window: quota.secondary,
                            now: context.date,
                            tint: AIAgentKind.codex.tint
                        )
                    }
                    codexMetaLine(quota)
                }
                .frame(maxWidth: .infinity)
            }
        } else {
            codexEmptyState
        }
    }

    private func codexMetaLine(_ quota: AgentQuotaSnapshot) -> some View {
        HStack(spacing: 4) {
            if let plan = quota.planName, !plan.isEmpty {
                Text(plan)
                    .foregroundStyle(AIAgentKind.codex.tint.opacity(0.92))
            }
            if let pct = quota.contextPercent {
                Text("上下文 \(pct)%")
                    .foregroundStyle(UsageColor.context(pct))
            } else if let model = quota.modelName, !model.isEmpty {
                Text(model)
                    .foregroundStyle(.white.opacity(0.54))
                    .lineLimit(1)
            }
            Spacer(minLength: 2)
            Button {
                usage.refreshSelectedAgentNow()
            } label: {
                Image(systemName: usage.codexRefreshing ? "arrow.triangle.2.circlepath" : "arrow.clockwise")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.62))
            }
            .buttonStyle(.plain)
            .help("立即刷新 Codex 配额")
        }
        .font(.system(size: 10, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }

    private var codexEmptyState: some View {
        VStack(spacing: 5) {
            Image(systemName: AIAgentKind.codex.symbolName)
                .font(.system(size: 18))
                .foregroundStyle(AIAgentKind.codex.tint.opacity(0.8))
            Text(codexEmptyHint)
                .font(.system(size: 10, weight: .medium))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.52))
                .lineLimit(2)
                .minimumScaleFactor(0.82)
            HStack(spacing: 5) {
                Button {
                    usage.refreshSelectedAgentNow()
                } label: {
                    Text(usage.codexRefreshing ? "刷新中…" : "刷新")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.86))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(.white.opacity(0.12)))
                }
                .buttonStyle(.plain)

                Button {
                    usage.codexOnlineRefreshEnabled.toggle()
                } label: {
                    Text(usage.codexOnlineRefreshEnabled ? "在线开" : "在线关")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(usage.codexOnlineRefreshEnabled ? .black.opacity(0.85) : .white.opacity(0.7))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule()
                                .fill(usage.codexOnlineRefreshEnabled ? AIAgentKind.codex.tint.opacity(0.9) : .white.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var codexEmptyHint: String {
        if let note = usage.codexStatusNote, !note.isEmpty {
            return note
        }
        if let model = usage.codexQuota?.modelName {
            return "等待配额 · \(model)"
        }
        return "等待 Codex 会话同步\n或点刷新查在线额度"
    }

    // MARK: - Antigravity (AGY)

    @ViewBuilder
    private var antigravityContent: some View {
        if let quota = usage.antigravityQuota, quota.hasRates {
            let showing3P = quota.hasExtraRates && (showAgy3P || !quota.hasPrimaryOrSecondary)
            let leftLabel = showing3P ? (quota.extraPrimaryLabel ?? "3P 5h") : quota.primaryLabel
            let leftWindow = showing3P ? quota.extraPrimary : quota.primary
            let rightLabel = showing3P ? (quota.extraSecondaryLabel ?? "3P 周") : quota.secondaryLabel
            let rightWindow = showing3P ? quota.extraSecondary : quota.secondary

            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(spacing: 5) {
                    HStack(spacing: 6) {
                        RateRing(
                            label: leftLabel,
                            window: leftWindow,
                            now: context.date,
                            tint: AIAgentKind.antigravity.tint
                        )
                        RateRing(
                            label: rightLabel,
                            window: rightWindow,
                            now: context.date,
                            tint: AIAgentKind.antigravity.tint
                        )
                    }
                    antigravityMetaLine(quota, showing3P: showing3P)
                }
                .frame(maxWidth: .infinity)
            }
        } else {
            antigravityEmptyState
        }
    }

    private func antigravityMetaLine(_ quota: AgentQuotaSnapshot, showing3P: Bool) -> some View {
        HStack(spacing: 4) {
            if let plan = quota.planName, !plan.isEmpty {
                Text(plan)
                    .foregroundStyle(AIAgentKind.antigravity.tint.opacity(0.92))
            }
            if let pct = quota.contextPercent {
                Text("上下文 \(pct)%")
                    .foregroundStyle(UsageColor.context(pct))
            } else if let model = quota.modelName, !model.isEmpty {
                Text(model)
                    .foregroundStyle(.white.opacity(0.54))
                    .lineLimit(1)
            }
            Spacer(minLength: 2)
            if quota.hasPrimaryOrSecondary && quota.hasExtraRates {
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        showAgy3P.toggle()
                    }
                } label: {
                    Text(showing3P ? "3P ▸" : "Gemini ▸")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(AIAgentKind.antigravity.tint)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(AIAgentKind.antigravity.tint.opacity(0.18)))
                }
                .buttonStyle(.plain)
            }
            Button {
                usage.refreshSelectedAgentNow()
            } label: {
                Image(systemName: usage.antigravityRefreshing ? "arrow.triangle.2.circlepath" : "arrow.clockwise")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.62))
            }
            .buttonStyle(.plain)
            .help("立即刷新 Antigravity 配额")
        }
        .font(.system(size: 10, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }

    private var antigravityEmptyState: some View {
        VStack(spacing: 5) {
            Image(systemName: AIAgentKind.antigravity.symbolName)
                .font(.system(size: 18))
                .foregroundStyle(AIAgentKind.antigravity.tint.opacity(0.8))
            Text(antigravityEmptyHint)
                .font(.system(size: 10, weight: .medium))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.52))
                .lineLimit(2)
                .minimumScaleFactor(0.82)
            HStack(spacing: 5) {
                Button {
                    usage.refreshSelectedAgentNow()
                } label: {
                    Text(usage.antigravityRefreshing ? "刷新中…" : "刷新")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.86))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(.white.opacity(0.12)))
                }
                .buttonStyle(.plain)

                Button {
                    usage.antigravityDesktopSyncEnabled.toggle()
                } label: {
                    Text(usage.antigravityDesktopSyncEnabled ? "桌面开" : "桌面关")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(usage.antigravityDesktopSyncEnabled ? .black.opacity(0.85) : .white.opacity(0.7))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule()
                                .fill(usage.antigravityDesktopSyncEnabled ? AIAgentKind.antigravity.tint.opacity(0.9) : .white.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var antigravityEmptyHint: String {
        if let note = usage.antigravityStatusNote, !note.isEmpty {
            return note
        }
        return usage.antigravityDesktopSyncEnabled
            ? "点击刷新同步桌面版\n或等待 agy CLI 推送"
            : "已关闭桌面同步\n等待 agy CLI 状态栏"
    }
}

private struct RateRing: View {
    let label: String
    let window: RateWindow?
    let now: Date
    var tint: Color = UsageColor.brand

    private var percent: Double { window?.percent(now: now) ?? 0 }

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                Circle()
                    .stroke(.white.opacity(0.1), lineWidth: 5)
                Circle()
                    .trim(from: 0, to: percent / 100)
                    .stroke(UsageColor.rate(percent, tint: tint), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.5), value: percent)
                Text(window == nil ? "—" : "\(Int(percent.rounded()))%")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }
            .frame(width: 50, height: 50)
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.74))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(window?.resetText(now: now) ?? "无数据")
                .font(.system(size: 9.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
    }
}

enum UsageColor {
    // Claude 品牌珊瑚色做额度环的默认语义色；越接近用完越暖越红。
    static let brand = Color(red: 0.85, green: 0.47, blue: 0.34)

    static func rate(_ percent: Double, tint: Color = brand) -> Color {
        if percent >= 90 { return .red }
        if percent >= 70 { return .yellow }
        return tint
    }

    // 与 Claude 卡片标题一致：>60% 黄、>85% 红。
    static func context(_ percent: Int) -> Color {
        if percent > 85 { return .red }
        if percent > 60 { return .yellow }
        return .white.opacity(0.85)
    }
}
