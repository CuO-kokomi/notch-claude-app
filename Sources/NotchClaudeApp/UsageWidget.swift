import SwiftUI

// 「用量」组件：5 小时 / 7 天额度两个环 + 当前会话上下文。
// 数据来自 statusline 桥（终端里的 Claude Code 每次刷新状态栏都会更新），
// 读数旧了，展开面板时由 UsageProvider 后台跑 `claude -p "/usage"` 兜底。
struct UsageWidget: View {
    @ObservedObject var usage: UsageProvider
    @ObservedObject var claude: ClaudeStatusProvider
    var titleAlignment: Alignment = .leading

    var body: some View {
        WidgetCard(title: title, titleAlignment: titleAlignment) {
            if usage.fiveHour == nil && usage.sevenDay == nil {
                emptyState
            } else {
                // 每 30 秒重绘一次，让重置倒计时走起来（数据本身由 provider 推送）。
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            RateRing(label: "5 小时", window: usage.fiveHour, now: context.date)
                            RateRing(label: "7 天", window: usage.sevenDay, now: context.date)
                        }
                        contextLine
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    // 数据超过 10 分钟没更新（没开着的会话），标题上注明读数时间。
    private var title: String {
        guard let updated = usage.rateUpdatedAt, Date().timeIntervalSince(updated) > 600 else { return "用量" }
        return "用量 · \(SessionHistoryProvider.timeAgo(updated))"
    }

    @ViewBuilder
    private var contextLine: some View {
        if let session = claude.sessions.first, let live = usage.contexts[session.id] {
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
            .font(.system(size: 11, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
    }

    private var emptyText: String {
        switch usage.fallbackStatus {
        case .loading: return "正在读取用量…"
        case .needsLogin: return "Claude Code 未登录\n终端运行 claude auth login"
        case .failed(let reason): return "读不到用量\n\(reason)"
        case .idle: return usage.bridgeEnabled ? "等待 Claude Code\n刷新状态栏" : "右键开启「用量额度」"
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "gauge.with.dots.needle.33percent")
                .font(.system(size: 24))
                .foregroundStyle(UsageColor.brand.opacity(0.7))
            Text(emptyText)
                .font(.system(size: 11, weight: .medium))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct RateRing: View {
    let label: String
    let window: RateWindow?
    let now: Date

    private var percent: Double { window?.percent(now: now) ?? 0 }

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle()
                    .stroke(.white.opacity(0.1), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: percent / 100)
                    .stroke(UsageColor.rate(percent), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.5), value: percent)
                Text(window == nil ? "—" : "\(Int(percent.rounded()))%")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }
            .frame(width: 58, height: 58)
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.72))
            Text(window?.resetText(now: now) ?? "无数据")
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }
}

enum UsageColor {
    // Claude 品牌珊瑚色做额度环的语义色；越接近用完越暖越红。
    static let brand = Color(red: 0.85, green: 0.47, blue: 0.34)

    static func rate(_ percent: Double) -> Color {
        if percent >= 90 { return .red }
        if percent >= 70 { return .yellow }
        return brand
    }

    // 与 Claude 卡片标题一致：>60% 黄、>85% 红。
    static func context(_ percent: Int) -> Color {
        if percent > 85 { return .red }
        if percent > 60 { return .yellow }
        return .white.opacity(0.85)
    }
}
