import SwiftUI

// 「用量」组件：支持在 Claude Code / Codex / Antigravity 之间切换查看配额环与上下文。
struct UsageWidget: View {
    @ObservedObject var usage: UsageProvider
    @ObservedObject var claude: ClaudeStatusProvider
    var titleAlignment: Alignment = .leading
    // Antigravity 内 Google 订阅包含 Gemini 与 Claude 两套额度池，可切换查看。
    @State private var showAgyClaude = false

    var body: some View {
        WidgetCard(title: title, titleAlignment: titleAlignment) {
            VStack(spacing: 4) {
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
                .clipped()

                agentSwitcherBar
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // 标题标明当前查看的 Agent 余量与套餐等级；数据超过 10 分钟没更新时改为附上读数时间。
    private var title: String {
        let base = "\(usage.selectedAgent.shortName) 余量"
        let updated: Date? = {
            switch usage.selectedAgent {
            case .claude: return usage.rateUpdatedAt
            case .codex: return usage.codexQuota?.updatedAt
            case .antigravity: return usage.antigravityQuota?.updatedAt
            }
        }()
        if let updated, Date().timeIntervalSince(updated) > 600 {
            return "\(base) · \(SessionHistoryProvider.timeAgo(updated))"
        }
        let plan: String? = {
            switch usage.selectedAgent {
            case .claude: return nil
            case .codex: return usage.codexQuota?.planName
            case .antigravity: return usage.antigravityQuota?.planName
            }
        }()
        if let plan, !plan.isEmpty {
            return "\(base) · \(plan)"
        }
        return base
    }

    // MARK: - 底部 3 段图标切换条（与 AI 状态卡片统一，窄卡宽下清晰不截断）

    private var agentSwitcherBar: some View {
        HStack(spacing: 4) {
            ForEach(AIAgentKind.allCases) { agent in
                let selected = usage.selectedAgent == agent
                let hasData = usage.hasFreshQuota(for: agent)
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        usage.selectedAgent = agent
                    }
                } label: {
                    ZStack(alignment: .topTrailing) {
                        AIAgentIconView(
                            agent: agent,
                            size: 14,
                            dimmed: !selected && !hasData
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: 22)

                        if hasData {
                            Circle()
                                .fill(selected ? .white : agent.tint)
                                .frame(width: 4.5, height: 4.5)
                                .padding(.top, 3)
                                .padding(.trailing, 5)
                        }
                    }
                    .background(
                        Capsule()
                            .fill(selected ? agent.tint.opacity(0.28) : .white.opacity(0.07))
                    )
                    .overlay(
                        Capsule()
                            .stroke(selected ? agent.tint.opacity(0.62) : .clear, lineWidth: 0.9)
                    )
                }
                .buttonStyle(.plain)
                .help(agent.displayName)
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
                VStack(spacing: 3) {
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
                        .frame(height: 15)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private var claudeContextLine: some View {
        if let session = claude.allSessions.first(where: { $0.agent == .claude }) ?? claude.sessions.first(where: { $0.agent == .claude }) {
            let live = usage.contexts[session.id]
            if let pct = live?.percent ?? session.contextPercent {
                HStack(spacing: 4) {
                    Text("上下文")
                        .foregroundStyle(.white.opacity(0.5))
                    Text("\(pct)%")
                        .foregroundStyle(UsageColor.context(pct))
                    if let model = live?.model {
                        Text("· \(model)")
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                    }
                }
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
        }
    }

    private var claudeEmptyText: String {
        switch usage.fallbackStatus {
        case .loading: return "正在读取额度…"
        case .needsLogin: return "Claude Code 未登录\n终端运行 claude auth login"
        case .failed(let reason): return "读不到额度\n\(reason)"
        case .idle: return usage.bridgeEnabled ? "等待 Claude Code\n刷新状态栏" : "右键开启「用量额度」"
        }
    }

    private var claudeEmptyState: some View {
        VStack(spacing: 5) {
            Image(systemName: "gauge.with.dots.needle.33percent")
                .font(.system(size: 20))
                .foregroundStyle(AIAgentKind.claude.tint.opacity(0.78))
            Text(claudeEmptyText)
                .font(.system(size: 11.5, weight: .medium))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.64))
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Codex

    @ViewBuilder
    private var codexContent: some View {
        if let quota = usage.codexQuota, quota.hasRates {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(spacing: 3) {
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
                        .frame(height: 15)
                }
                .frame(maxWidth: .infinity)
            }
        } else {
            codexEmptyState
        }
    }

    private func codexMetaLine(_ quota: AgentQuotaSnapshot) -> some View {
        let liveSession = claude.allSessions.first(where: { $0.agent == .codex })
        let liveContext = liveSession?.contextPercent
            ?? (Date().timeIntervalSince(quota.updatedAt) <= 30 * 60 ? quota.contextPercent : nil)
        return HStack(spacing: 4) {
            if let pct = liveContext {
                Text("上下文 \(pct)%")
                    .monospacedDigit()
                    .foregroundStyle(UsageColor.context(pct))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                    .layoutPriority(2)
            } else if let model = quota.modelName, !model.isEmpty {
                Text(model)
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 2)
            Button {
                usage.refreshSelectedAgentNow()
            } label: {
                Image(systemName: usage.codexRefreshing ? "arrow.triangle.2.circlepath" : "arrow.clockwise")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("立即刷新 Codex 配额")
        }
        .font(.system(size: 10.5, weight: .semibold))
    }

    private var codexEmptyState: some View {
        VStack(spacing: 6) {
            AIAgentIconView(agent: .codex, size: 19)
            Text(codexEmptyHint)
                .font(.system(size: 11, weight: .medium))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.66))
                .lineLimit(2)
                .minimumScaleFactor(0.84)
            HStack(spacing: 5) {
                Button {
                    usage.refreshSelectedAgentNow()
                } label: {
                    Text(usage.codexRefreshing ? "刷新中…" : "刷新")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(.white.opacity(0.14)))
                }
                .buttonStyle(.plain)

                Button {
                    usage.codexOnlineRefreshEnabled.toggle()
                } label: {
                    Text(usage.codexOnlineRefreshEnabled ? "在线开" : "在线关")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(usage.codexOnlineRefreshEnabled ? .black.opacity(0.85) : .white.opacity(0.76))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(usage.codexOnlineRefreshEnabled ? AIAgentKind.codex.tint.opacity(0.9) : .white.opacity(0.1))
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
            let showingClaude = quota.hasExtraRates && (showAgyClaude || !quota.hasPrimaryOrSecondary)
            let leftLabel = showingClaude ? (quota.extraPrimaryLabel ?? "Claude 5h") : quota.primaryLabel
            let leftWindow = showingClaude ? quota.extraPrimary : quota.primary
            let rightLabel = showingClaude ? (quota.extraSecondaryLabel ?? "Claude 周") : quota.secondaryLabel
            let rightWindow = showingClaude ? quota.extraSecondary : quota.secondary
            let poolTint = showingClaude ? AIAgentKind.claude.tint : AIAgentKind.antigravity.tint

            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(spacing: 3) {
                    HStack(spacing: 6) {
                        RateRing(
                            label: leftLabel,
                            window: leftWindow,
                            now: context.date,
                            tint: poolTint
                        )
                        RateRing(
                            label: rightLabel,
                            window: rightWindow,
                            now: context.date,
                            tint: poolTint
                        )
                    }
                    antigravityMetaLine(quota, showingClaude: showingClaude)
                        .frame(height: 15)
                }
                .frame(maxWidth: .infinity)
            }
        } else {
            antigravityEmptyState
        }
    }

    private func antigravityMetaLine(_ quota: AgentQuotaSnapshot, showingClaude: Bool) -> some View {
        let liveSession = claude.allSessions.first(where: { $0.agent == .antigravity })
        let liveContext = liveSession.flatMap { usage.contextPercent(for: $0.id) ?? $0.contextPercent }
            ?? quota.contextPercent
        return HStack(spacing: 4) {
            if let pct = liveContext {
                Text("上下文 \(pct)%")
                    .monospacedDigit()
                    .foregroundStyle(UsageColor.context(pct))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                    .layoutPriority(2)
            } else if let model = quota.modelName, !model.isEmpty {
                Text(model)
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 2)
            if quota.hasPrimaryOrSecondary && quota.hasExtraRates {
                let chipTint = showingClaude ? AIAgentKind.claude.tint : AIAgentKind.antigravity.tint
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        showAgyClaude.toggle()
                    }
                } label: {
                    Text(showingClaude ? "Claude ▸" : "Gemini ▸")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.94))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(chipTint.opacity(0.32)))
                        .overlay(Capsule().stroke(chipTint.opacity(0.55), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("切换查看 Google 订阅内的 Gemini / Claude 额度")
            }
            Button {
                usage.refreshSelectedAgentNow()
            } label: {
                Image(systemName: usage.antigravityRefreshing ? "arrow.triangle.2.circlepath" : "arrow.clockwise")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("立即刷新 Antigravity 配额")
        }
        .font(.system(size: 10.5, weight: .semibold))
    }

    private var antigravityEmptyState: some View {
        VStack(spacing: 6) {
            AIAgentIconView(agent: .antigravity, size: 19)
            Text(antigravityEmptyHint)
                .font(.system(size: 11, weight: .medium))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.66))
                .lineLimit(2)
                .minimumScaleFactor(0.84)
            HStack(spacing: 5) {
                Button {
                    usage.refreshSelectedAgentNow()
                } label: {
                    Text(usage.antigravityRefreshing ? "刷新中…" : "刷新")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(.white.opacity(0.14)))
                }
                .buttonStyle(.plain)

                Button {
                    usage.antigravityDesktopSyncEnabled.toggle()
                } label: {
                    Text(usage.antigravityDesktopSyncEnabled ? "桌面开" : "桌面关")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(usage.antigravityDesktopSyncEnabled ? .black.opacity(0.85) : .white.opacity(0.76))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(usage.antigravityDesktopSyncEnabled ? AIAgentKind.antigravity.tint.opacity(0.9) : .white.opacity(0.1))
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

    private var remaining: Double { window?.remainingPercent(now: now) ?? 0 }

    private var tooltipText: String {
        guard let window else { return "\(label)：无数据" }
        let rem = Int(window.remainingPercent(now: now).rounded())
        let used = Int(window.percent(now: now).rounded())
        return "\(label)：剩余 \(rem)%（已用 \(used)%）"
    }

    var body: some View {
        VStack(spacing: 1.5) {
            ZStack {
                Circle()
                    .stroke(.white.opacity(0.1), lineWidth: 4.5)
                Circle()
                    .trim(from: 0, to: window == nil ? 0 : remaining / 100)
                    .stroke(UsageColor.remaining(remaining, tint: tint), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.5), value: remaining)
                Text(window == nil ? "—" : "\(Int(remaining.rounded()))%")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }
            .frame(width: 44, height: 44)
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.88))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(window?.resetText(now: now) ?? "无数据")
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
        .help(tooltipText)
    }
}

enum UsageColor {
    // Claude 品牌珊瑚色做额度环的默认语义色；剩余越少越暖越红。
    static let brand = Color(red: 0.85, green: 0.47, blue: 0.34)

    static func remaining(_ remainingPercent: Double, tint: Color = brand) -> Color {
        if remainingPercent <= 10 { return .red }
        if remainingPercent <= 30 { return .yellow }
        return tint
    }

    // 与 Claude 卡片标题一致：>60% 黄、>85% 红。
    static func context(_ percent: Int) -> Color {
        if percent > 85 { return .red }
        if percent > 60 { return .yellow }
        return .white.opacity(0.85)
    }
}
