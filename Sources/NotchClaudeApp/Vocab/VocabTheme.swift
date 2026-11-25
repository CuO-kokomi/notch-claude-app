import AppKit
import SwiftUI

// MARK: - 主题色与视觉令牌

let VocabAccent = Color.orange

enum VocabTheme {
    static let VocabAccent = Color.orange

    static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }

    static let canvas = dynamic(
        light: NSColor(srgbRed: 0.957, green: 0.957, blue: 0.972, alpha: 1),
        dark: NSColor(srgbRed: 0.071, green: 0.071, blue: 0.086, alpha: 1)
    )
    static let surface = dynamic(
        light: NSColor.white,
        dark: NSColor(srgbRed: 0.114, green: 0.114, blue: 0.141, alpha: 1)
    )
    static let surfaceRaised = dynamic(
        light: NSColor(srgbRed: 0.992, green: 0.992, blue: 1, alpha: 1),
        dark: NSColor(srgbRed: 0.145, green: 0.145, blue: 0.176, alpha: 1)
    )
    static let surfaceMuted = dynamic(
        light: NSColor(srgbRed: 0.929, green: 0.929, blue: 0.953, alpha: 1),
        dark: NSColor(srgbRed: 0.157, green: 0.157, blue: 0.188, alpha: 1)
    )
    static let track = dynamic(
        light: NSColor(srgbRed: 0.898, green: 0.898, blue: 0.925, alpha: 1),
        dark: NSColor(srgbRed: 0.196, green: 0.196, blue: 0.231, alpha: 1)
    )
    static let border = dynamic(
        light: NSColor.black.withAlphaComponent(0.075),
        dark: NSColor.white.withAlphaComponent(0.10)
    )

    static let accent = dynamic(
        light: NSColor(srgbRed: 0.886, green: 0.435, blue: 0.063, alpha: 1),
        dark: NSColor(srgbRed: 1.0, green: 0.624, blue: 0.165, alpha: 1)
    )
    static let accentSoft = dynamic(
        light: NSColor(srgbRed: 0.886, green: 0.435, blue: 0.063, alpha: 0.11),
        dark: NSColor(srgbRed: 1.0, green: 0.624, blue: 0.165, alpha: 0.16)
    )
    static let danger = dynamic(
        light: NSColor(srgbRed: 0.851, green: 0.306, blue: 0.337, alpha: 1),
        dark: NSColor(srgbRed: 0.965, green: 0.427, blue: 0.451, alpha: 1)
    )
    static let warning = dynamic(
        light: NSColor(srgbRed: 0.835, green: 0.463, blue: 0.078, alpha: 1),
        dark: NSColor(srgbRed: 0.976, green: 0.659, blue: 0.255, alpha: 1)
    )
    static let success = dynamic(
        light: NSColor(srgbRed: 0.184, green: 0.612, blue: 0.427, alpha: 1),
        dark: NSColor(srgbRed: 0.325, green: 0.780, blue: 0.549, alpha: 1)
    )
    static let info = dynamic(
        light: NSColor(srgbRed: 0.157, green: 0.537, blue: 0.573, alpha: 1),
        dark: NSColor(srgbRed: 0.325, green: 0.741, blue: 0.776, alpha: 1)
    )

    static let radiusS: CGFloat = 7
    static let radiusM: CGFloat = 11
    static let radiusL: CGFloat = 16
    static let pagePadding: CGFloat = 24
    static let spacingS: CGFloat = 8
    static let spacingM: CGFloat = 12
    static let spacingL: CGFloat = 20

    static func stateColor(_ state: MemoryState) -> Color {
        switch state {
        case .newCaptured: return accent
        case .stubborn: return danger
        case .familiar: return info
        case .mastered: return success
        }
    }
}

extension View {
    func vocabCard(
        padding: CGFloat = 16,
        radius: CGFloat = VocabTheme.radiusM,
        fill: Color = VocabTheme.surface,
        shadow: Bool = false
    ) -> some View {
        self
            .padding(padding)
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(VocabTheme.border, lineWidth: 1)
            )
            .shadow(
                color: shadow ? Color.black.opacity(0.06) : .clear,
                radius: shadow ? 12 : 0,
                y: shadow ? 4 : 0
            )
    }
}

struct VocabHoverCardButtonStyle: ButtonStyle {
    var scaleOnHover: CGFloat = 1.01

    func makeBody(configuration: Configuration) -> some View {
        HoverBody(configuration: configuration, scaleOnHover: scaleOnHover)
    }

    private struct HoverBody: View {
        let configuration: Configuration
        let scaleOnHover: CGFloat
        @State private var hovering = false

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.985 : (hovering ? scaleOnHover : 1))
                .opacity(configuration.isPressed ? 0.86 : 1)
                .animation(.easeOut(duration: 0.12), value: hovering)
                .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
                .onHover { hovering = $0 }
        }
    }
}

// MARK: - 通用组件

struct VocabKeyCap: View {
    let text: String
    var darkGlass: Bool = false

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .foregroundStyle(darkGlass ? Color.white.opacity(0.72) : .secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                darkGlass ? Color.white.opacity(0.10) : VocabTheme.surfaceMuted,
                in: RoundedRectangle(cornerRadius: 4, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(darkGlass ? Color.white.opacity(0.16) : VocabTheme.border, lineWidth: 1)
            )
    }
}

struct VocabSectionTitle: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}

struct VocabEmptyStateView<Actions: View>: View {
    let icon: String
    let title: String
    let message: String
    var darkGlass: Bool = false
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(darkGlass ? VocabAccent : VocabTheme.accent)
                .frame(width: 54, height: 54)
                .background(
                    (darkGlass ? VocabAccent.opacity(0.16) : VocabTheme.accentSoft),
                    in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                )
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(darkGlass ? Color.white : .primary)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(darkGlass ? Color.white.opacity(0.62) : .secondary)
                .multilineTextAlignment(.center)
            actions()
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, darkGlass ? 20 : 34)
        .padding(.horizontal, 20)
        .background(
            darkGlass ? Color.white.opacity(0.06) : VocabTheme.surface,
            in: RoundedRectangle(cornerRadius: VocabTheme.radiusL, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: VocabTheme.radiusL, style: .continuous)
                .stroke(darkGlass ? Color.white.opacity(0.12) : VocabTheme.border, lineWidth: 1)
        )
    }
}

// MARK: - 单词字体风格（默认 SF Rounded 圆润体，设置页可实时切换）

enum VocabWordFontStyle: String, CaseIterable, Identifiable {
    case rounded
    case sans
    case avenir
    case mono
    case serif

    static let defaultsKey = "vocabWordFontStyle"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rounded: "圆润体"
        case .sans: "无衬线"
        case .avenir: "Avenir"
        case .mono: "等宽体"
        case .serif: "衬线体"
        }
    }

    func font(size: CGFloat, weight: Font.Weight = .bold) -> Font {
        switch self {
        case .rounded:
            return .system(size: size, weight: weight, design: .rounded)
        case .sans:
            return .system(size: size, weight: weight, design: .default)
        case .avenir:
            let name: String
            switch weight {
            case .bold, .heavy, .black: name = "AvenirNext-DemiBold"
            case .semibold, .medium: name = "AvenirNext-Medium"
            default: name = "AvenirNext-Regular"
            }
            return .custom(name, size: size)
        case .mono:
            return .system(size: size, weight: weight, design: .monospaced)
        case .serif:
            return .system(size: size, weight: weight, design: .serif)
        }
    }

    func phoneticFont(size: CGFloat) -> Font {
        switch self {
        case .rounded: return .system(size: size, weight: .regular, design: .rounded)
        case .mono: return .system(size: size, weight: .regular, design: .monospaced)
        default: return .system(size: size, weight: .regular, design: .default)
        }
    }
}

private struct VocabWordFontModifier: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    let isPhonetic: Bool
    @AppStorage(VocabWordFontStyle.defaultsKey) private var styleRaw = VocabWordFontStyle.rounded.rawValue

    func body(content: Content) -> some View {
        let style = VocabWordFontStyle(rawValue: styleRaw) ?? .rounded
        content.font(isPhonetic ? style.phoneticFont(size: size) : style.font(size: size, weight: weight))
    }
}

extension View {
    func vocabWordFont(size: CGFloat, weight: Font.Weight = .bold) -> some View {
        modifier(VocabWordFontModifier(size: size, weight: weight, isPhonetic: false))
    }

    func vocabPhoneticFont(size: CGFloat) -> some View {
        modifier(VocabWordFontModifier(size: size, weight: .regular, isPhonetic: true))
    }
}

// MARK: - 形近词差异字母高亮

struct VocabDiffHighlighterView: View {
    let word: String
    let compareTo: String
    var fontSize: CGFloat = 20
    var highlightColor: Color = .red
    var baseColor: Color = .primary

    var body: some View {
        let segments = VocabMorphology.computeDiffSegments(word: word, compareTo: compareTo)

        HStack(spacing: 0) {
            ForEach(segments) { seg in
                if seg.isDifferent {
                    Text(seg.text)
                        .vocabWordFont(size: fontSize, weight: .bold)
                        .foregroundStyle(highlightColor)
                        .padding(.horizontal, 2)
                        .padding(.vertical, 1)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(highlightColor.opacity(0.20))
                        )
                } else {
                    Text(seg.text)
                        .vocabWordFont(size: fontSize, weight: .semibold)
                        .foregroundStyle(baseColor)
                }
            }
        }
    }
}

// MARK: - 同根派生家族（一键收编）

struct VocabDerivativeFamilyView: View {
    let derivatives: [DictionaryDerivative]
    @ObservedObject var db: VocabDatabaseManager
    var darkGlass: Bool = false

    @MainActor
    init(
        derivatives: [DictionaryDerivative],
        db: VocabDatabaseManager? = nil,
        darkGlass: Bool = false
    ) {
        self.derivatives = derivatives
        self.db = db ?? .shared
        self.darkGlass = darkGlass
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.teal)
                Text("同根派生家族")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.teal)
                Spacer()
                Text("共 \(derivatives.count) 个派生词")
                    .font(.system(size: 10.5))
                    .foregroundStyle(darkGlass ? Color.white.opacity(0.5) : .secondary)
            }

            VStack(spacing: 5) {
                ForEach(Array(derivatives.enumerated()), id: \.offset) { _, item in
                    let inLib = db.allUserWords.first {
                        $0.word.compare(item.word, options: .caseInsensitive) == .orderedSame
                    }

                    HStack(spacing: 8) {
                        if !item.pos.isEmpty {
                            Text(item.pos)
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(.teal)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.teal.opacity(darkGlass ? 0.22 : 0.12), in: RoundedRectangle(cornerRadius: 4))
                        }

                        Text(item.word)
                            .vocabWordFont(size: 13, weight: .semibold)
                            .foregroundStyle(darkGlass ? Color.white : .primary)

                        Text(item.def)
                            .font(.system(size: 12))
                            .foregroundStyle(darkGlass ? Color.white.opacity(0.68) : .secondary)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if let existing = inLib {
                            HStack(spacing: 3) {
                                Image(systemName: existing.state.icon)
                                    .font(.system(size: 9))
                                Text(existing.state.title)
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .foregroundStyle(VocabTheme.stateColor(existing.state))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                VocabTheme.stateColor(existing.state).opacity(darkGlass ? 0.22 : 0.12),
                                in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                            )
                        } else {
                            Button {
                                captureDerivative(item)
                            } label: {
                                HStack(spacing: 2) {
                                    Image(systemName: "plus.circle.fill")
                                        .font(.system(size: 9.5))
                                    Text("收编")
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                                .foregroundStyle(darkGlass ? VocabAccent : VocabTheme.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    (darkGlass ? VocabAccent.opacity(0.20) : VocabTheme.accentSoft),
                                    in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        darkGlass ? Color.white.opacity(0.06) : VocabTheme.surfaceMuted.opacity(0.75),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                }
            }
        }
    }

    private func captureDerivative(_ item: DictionaryDerivative) {
        let (saved, wasExisting) = db.insertOrEncounter(
            word: item.word,
            pos: item.pos,
            definition: item.def,
            tags: "派生词"
        )
        if !wasExisting, saved.phonetic.isEmpty {
            VocabDictionaryLookup.shared.lookup(word: item.word, db: db) { result in
                guard let result, !result.phonetic.isEmpty else { return }
                db.updateWordDefinition(
                    id: saved.id,
                    phonetic: result.phonetic,
                    pos: "",
                    definition: ""
                )
            }
        }
    }
}

// MARK: - 学习统计与 30 天热力图

struct VocabStudyStatsView: View {
    let stats: StudyStats
    let dailyNewLimit: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VocabSectionTitle(title: "学习节奏", subtitle: "本机评分记录")
                Text("近 30 天 \(stats.last30Days.reduce(0) { $0 + $1.reviews }) 次")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                statTile(
                    title: "今日复习",
                    value: "\(stats.todayReviews)",
                    detail: "次评分",
                    icon: "checkmark.circle",
                    tint: VocabTheme.accent
                )
                statTile(
                    title: "今日新词",
                    value: "\(stats.todayNewWords)",
                    detail: dailyNewLimit > 0 ? "/ \(dailyNewLimit)" : "不限",
                    icon: "sparkles",
                    tint: VocabTheme.info
                )
                statTile(
                    title: "连续学习",
                    value: "\(stats.streak)",
                    detail: "天",
                    icon: "flame.fill",
                    tint: VocabTheme.warning
                )

                heatmap
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(VocabTheme.surfaceMuted, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .vocabCard(padding: 16, radius: VocabTheme.radiusL, shadow: true)
    }

    private func statTile(
        title: String,
        value: String,
        detail: String,
        icon: String,
        tint: Color
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(value)
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(detail)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(VocabTheme.surfaceMuted, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var heatmap: some View {
        let columns = Array(repeating: GridItem(.fixed(11), spacing: 3), count: 15)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("近 30 天")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(stats.last30Days.reduce(0) { $0 + $1.newWords }) 新词")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(stats.last30Days) { day in
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(color(for: day.reviews))
                        .frame(width: 11, height: 11)
                        .help("\(day.id)：\(day.reviews) 次复习，\(day.newWords) 个新词")
                }
            }
        }
        .frame(width: 15 * 11 + 14 * 3)
    }

    private func color(for reviews: Int) -> Color {
        switch reviews {
        case 0: return Color.secondary.opacity(0.14)
        case 1...2: return VocabTheme.accent.opacity(0.30)
        case 3...5: return VocabTheme.accent.opacity(0.52)
        case 6...9: return VocabTheme.accent.opacity(0.76)
        default: return VocabTheme.accent
        }
    }
}

// MARK: - 局部键盘监听器（仅在所属窗口为 Key Window 时拦截）

struct VocabKeyEventMonitor: NSViewRepresentable {
    var isEnabled: Bool = true
    var handler: (NSEvent) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.hostView = view
        context.coordinator.update(isEnabled: isEnabled, handler: handler)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.hostView = nsView
        context.coordinator.update(isEnabled: isEnabled, handler: handler)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.removeMonitor()
    }

    final class Coordinator {
        weak var hostView: NSView?
        private var monitor: Any?
        private var enabled = false
        private var handler: (NSEvent) -> Bool = { _ in false }

        func update(isEnabled: Bool, handler: @escaping (NSEvent) -> Bool) {
            self.handler = handler
            self.enabled = isEnabled
            if isEnabled, monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard let self, self.enabled else { return event }
                    guard let win = self.hostView?.window, win.isKeyWindow else { return event }
                    return self.handler(event) ? nil : event
                }
            } else if !isEnabled {
                removeMonitor()
            }
        }

        func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
            monitor = nil
        }

        deinit { removeMonitor() }
    }
}
