import AppKit
import SwiftUI

// MARK: - 刘海生词模块通知

extension Notification.Name {
    static let notchOpenQuickCapture = Notification.Name("NotchOpenQuickCapture")
    static let notchOpenVocabFlashcards = Notification.Name("NotchOpenVocabFlashcards")
    static let notchOpenVocabPK = Notification.Name("NotchOpenVocabPK")
    static let notchOpenVocabWorkbench = Notification.Name("NotchOpenVocabWorkbench")
}

// MARK: - 灵动岛组件卡片：生词本

struct VocabWidget: View {
    @ObservedObject var db: VocabDatabaseManager
    var titleAlignment: Alignment = .leading
    // 卡片内「碎片快背」：展示当前最优先的到期/死磕词，点一下原地翻面看义并朗读。
    @State private var peekRevealed = false

    @MainActor
    init(db: VocabDatabaseManager? = nil, titleAlignment: Alignment = .leading) {
        self.db = db ?? .shared
        self.titleAlignment = titleAlignment
    }

    private var spotlightWord: WordItem? {
        db.allUserWords.first(where: { $0.isStubborn && $0.isDue })
            ?? db.dueWords.first
            ?? db.allUserWords.first
    }

    var body: some View {
        WidgetCard(title: "生词本", titleAlignment: titleAlignment) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("\(db.dueCount)")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(db.dueCount > 0 ? VocabAccent : .white)
                    Text("待背")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                        .fixedSize()

                    Spacer(minLength: 2)

                    if db.stubbornCount > 0 {
                        Button {
                            NotificationCenter.default.post(
                                name: .notchOpenVocabFlashcards,
                                object: nil,
                                userInfo: ["stubbornOnly": true]
                            )
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "flame.fill")
                                    .font(.system(size: 10, weight: .bold))
                                Text("\(db.stubbornCount)")
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .lineLimit(1)
                            }
                            .fixedSize()
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(.orange.opacity(0.2), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("死磕区单练 (\(db.stubbornCount) 词)")
                    }
                }

                if let word = spotlightWord {
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) { peekRevealed.toggle() }
                        if peekRevealed { VocabAudioService.shared.play(word: word.word) }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 4) {
                                Text(word.word)
                                    .font(.system(size: 14.5, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.95))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                Spacer(minLength: 2)
                                Image(systemName: peekRevealed ? "eye.fill" : "eye.slash")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.48))
                            }
                            Text(peekRevealed ? (word.definition.isEmpty ? "暂无释义" : word.definition) : "点击翻面 · 听发音")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(peekRevealed ? VocabAccent : .white.opacity(0.58))
                                .lineLimit(peekRevealed ? 2 : 1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .onChange(of: word.id) { _, _ in peekRevealed = false }
                } else {
                    Text("按 ⌥Space 极速录词")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                }

                Spacer(minLength: 1)

                HStack(spacing: 4) {
                    actionChip("录词", tint: VocabAccent) {
                        NotificationCenter.default.post(name: .notchOpenQuickCapture, object: nil)
                    }
                    actionChip("闪卡") {
                        NotificationCenter.default.post(
                            name: .notchOpenVocabFlashcards,
                            object: nil,
                            userInfo: ["stubbornOnly": false]
                        )
                    }
                    actionChip("PK") {
                        NotificationCenter.default.post(name: .notchOpenVocabPK, object: nil)
                    }
                    Button {
                        NotificationCenter.default.post(name: .notchOpenVocabWorkbench, object: nil)
                    } label: {
                        Image(systemName: "macwindow")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.82))
                            .frame(width: 26, height: 24)
                            .background(.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("打开生词工作台")
                }
            }
        }
    }

    private func actionChip(_ title: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(tint ?? .white.opacity(0.9))
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .background(
                    (tint?.opacity(0.20) ?? .white.opacity(0.11)),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 刘海内紧凑闪卡复习（780 × 320）

struct VocabNotchFlashcardView: View {
    @ObservedObject var db: VocabDatabaseManager
    var filterStubbornOnly: Bool = false
    var onOpenWorkbench: (() -> Void)? = nil
    var onClose: () -> Void

    @AppStorage(VocabDatabaseManager.dailyNewLimitKey) private var dailyNewLimit: Int = 20

    @State private var reviewQueue: [WordItem] = []
    @State private var currentIndex: Int = 0
    @State private var isFlipped: Bool = false
    @State private var requeuedIds: Set<Int64> = []
    @State private var reviewEvents: [(id: Int64, rating: Int)] = []
    @State private var lastReviewSnapshot: WordItem? = nil
    @State private var lastReviewWasRequeued = false

    // 按当前卡片 ID 缓存词典结果与形近词，不在 body 里反复查库。
    @State private var cachedCardId: Int64? = nil
    @State private var cachedDictEntry: DictionaryEntry? = nil
    @State private var cachedConfusables: [WordItem] = []

    @MainActor
    init(
        db: VocabDatabaseManager? = nil,
        filterStubbornOnly: Bool = false,
        onOpenWorkbench: (() -> Void)? = nil,
        onClose: @escaping () -> Void
    ) {
        self.db = db ?? .shared
        self.filterStubbornOnly = filterStubbornOnly
        self.onOpenWorkbench = onOpenWorkbench
        self.onClose = onClose
    }

    var body: some View {
        VStack(spacing: 8) {
            header

            if reviewQueue.isEmpty {
                emptyState
            } else if currentIndex >= reviewQueue.count {
                completedState
            } else {
                activeCard
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            setupQueue()
        }
        .background(
            VocabKeyEventMonitor { event in
                handleKeyEvent(event)
            }
        )
    }

    // MARK: - 顶栏

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: filterStubbornOnly ? "flame.fill" : "rectangle.on.rectangle")
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(filterStubbornOnly ? .red : VocabAccent)
            Text(filterStubbornOnly ? "死磕区闪卡" : "闪卡复习")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))

            if !reviewQueue.isEmpty && currentIndex < reviewQueue.count {
                let card = reviewQueue[currentIndex]
                Text("\(currentIndex + 1) / \(reviewQueue.count)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))

                HStack(spacing: 3) {
                    Image(systemName: card.state.icon)
                        .font(.system(size: 9))
                    Text(card.state.title)
                        .font(.system(size: 10, weight: .semibold))
                    if card.encounterCount > 1 {
                        Text("· 栽\(card.encounterCount)次")
                            .font(.system(size: 10, weight: .semibold))
                    }
                }
                .foregroundStyle(VocabTheme.stateColor(card.state))
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(VocabTheme.stateColor(card.state).opacity(0.20), in: Capsule())
            }

            Spacer()

            if lastReviewSnapshot != nil {
                Button(action: undoLastReview) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 10))
                        Text("撤销 ⌘Z")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.72))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Button {
                onClose()
                if let onOpenWorkbench {
                    onOpenWorkbench()
                } else {
                    NotificationCenter.default.post(name: .notchOpenVocabWorkbench, object: nil)
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("工作台")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(.white.opacity(0.76))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            .help("在独立工作台展开完整复习视图")

            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.54))
            }
            .buttonStyle(.plain)
            .help("关闭 (Esc)")
        }
    }

    // MARK: - 活跃闪卡

    private var activeCard: some View {
        let card = reviewQueue[currentIndex]

        return VStack(spacing: 8) {
            // 细进度条
            GeometryReader { proxy in
                let progress = reviewQueue.isEmpty ? 0 : min(1, Double(currentIndex) / Double(reviewQueue.count))
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.10))
                    Capsule()
                        .fill(VocabAccent)
                        .frame(width: max(4, proxy.size.width * progress))
                }
            }
            .frame(height: 3)

            // 主卡面
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.white.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(
                                card.state == .stubborn ? Color.red.opacity(0.38) : .white.opacity(0.12),
                                lineWidth: 1
                            )
                    )

                if isFlipped {
                    flippedContent(card)
                } else {
                    unflippedContent(card)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.16)) { isFlipped.toggle() }
            }

            // 底部评分 / 提示栏
            if isFlipped {
                HStack(spacing: 8) {
                    notchRatingButton("忘了", sub: "10分后", key: "1", color: .red) { rateCard(rating: 1) }
                    notchRatingButton("模糊", sub: "明天", key: "2", color: .orange) { rateCard(rating: 2) }
                    notchRatingButton("认识", sub: card.correctCount + 1 >= 3 ? "7天后" : "3天后", key: "3", color: .teal) {
                        rateCard(rating: 3)
                    }
                    notchRatingButton("太熟", sub: "14天后", key: "4", color: .green) { rateCard(rating: 4) }
                }
            } else {
                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        VocabKeyCap(text: "Space", darkGlass: true)
                        Text("翻面").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                    }
                    HStack(spacing: 4) {
                        VocabKeyCap(text: "R", darkGlass: true)
                        Text("发音").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                    }
                    Spacer()
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { isFlipped = true }
                    } label: {
                        Text("点击或按空格揭晓释义")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(VocabAccent)
                    }
                    .buttonStyle(.plain)
                }
                .frame(height: 36)
            }
        }
    }

    private func unflippedContent(_ card: WordItem) -> some View {
        VStack(spacing: 8) {
            Spacer(minLength: 4)
            HStack(spacing: 10) {
                Text(card.word)
                    .font(.system(size: 36, weight: .bold, design: .serif))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)

                Button {
                    VocabAudioService.shared.play(word: card.word)
                } label: {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(VocabAccent)
                        .frame(width: 32, height: 32)
                        .background(VocabAccent.opacity(0.18), in: Circle())
                }
                .buttonStyle(.plain)
                .help("发音 (R)")
            }

            if !card.phonetic.isEmpty {
                Text(card.phonetic)
                    .font(.system(size: 14, design: .serif))
                    .foregroundStyle(.white.opacity(0.56))
            }
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 18)
    }

    private func flippedContent(_ card: WordItem) -> some View {
        HStack(alignment: .top, spacing: 14) {
            // 左侧：词头 + 音标 + 发音
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(card.word)
                        .font(.system(size: 24, weight: .bold, design: .serif))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    Button {
                        VocabAudioService.shared.play(word: card.word)
                    } label: {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(VocabAccent)
                            .frame(width: 26, height: 26)
                            .background(VocabAccent.opacity(0.18), in: Circle())
                    }
                    .buttonStyle(.plain)
                }

                if !card.phonetic.isEmpty {
                    Text(card.phonetic)
                        .font(.system(size: 12.5, design: .serif))
                        .foregroundStyle(.white.opacity(0.56))
                }

                if !card.customNote.isEmpty {
                    HStack(alignment: .top, spacing: 4) {
                        Image(systemName: "text.quote")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.white.opacity(0.45))
                        Text(card.customNote)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.74))
                            .lineLimit(4)
                    }
                    .padding(7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .padding(.top, 2)
                }

                Spacer(minLength: 0)
            }
            .frame(width: 220, alignment: .topLeading)

            Rectangle()
                .fill(.white.opacity(0.10))
                .frame(width: 1)
                .padding(.vertical, 4)

            // 右侧：释义 + 派生 + 形近词
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 6) {
                        if !card.pos.isEmpty {
                            Text(card.pos)
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(.teal)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.teal.opacity(0.20), in: RoundedRectangle(cornerRadius: 4))
                        }
                        let defText = card.definition.isEmpty
                            ? (cachedDictEntry?.definition ?? "暂无释义")
                            : card.definition
                        Text(defText)
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(.white)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let derivs = cachedDictEntry?.derivatives, !derivs.isEmpty {
                        VocabDerivativeFamilyView(derivatives: derivs, db: db, darkGlass: true)
                    }

                    if !cachedConfusables.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 4) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.red)
                                Text("词库形近冤家")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.red)
                            }
                            ForEach(cachedConfusables.prefix(3)) { conf in
                                HStack(spacing: 6) {
                                    VocabDiffHighlighterView(
                                        word: card.word,
                                        compareTo: conf.word,
                                        fontSize: 12.5,
                                        highlightColor: .red,
                                        baseColor: .white
                                    )
                                    Text("vs")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.white.opacity(0.45))
                                    VocabDiffHighlighterView(
                                        word: conf.word,
                                        compareTo: card.word,
                                        fontSize: 12.5,
                                        highlightColor: .teal,
                                        baseColor: .white
                                    )
                                    Spacer(minLength: 4)
                                    Text(conf.definition)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.white.opacity(0.62))
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
    }

    private func notchRatingButton(_ title: String, sub: String, key: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Text(key)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(color)
                    .frame(width: 20, height: 20)
                    .background(color.opacity(0.22), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(sub)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.56))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(color.opacity(0.32), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - 空态与完成态

    private var emptyState: some View {
        VocabEmptyStateView(
            icon: db.allUserWords.isEmpty ? "sparkles" : "checkmark.circle",
            title: db.allUserWords.isEmpty ? "词库暂无词汇" : (filterStubbornOnly ? "死磕区已清空" : "今日复习已完成"),
            message: db.allUserWords.isEmpty
                ? "点击「录词」添加第一个生词吧。"
                : "所有到期词汇已复习完成，可自由加练全部词库。",
            darkGlass: true
        ) {
            HStack(spacing: 8) {
                if !db.allUserWords.isEmpty && !filterStubbornOnly {
                    Button("自由复习全部 (\(db.allUserWords.count))") {
                        setupQueue(includeAll: true)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(VocabAccent)
                }
                Button("关闭", action: onClose)
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var completedState: some View {
        let counts = [1, 2, 3, 4].map { r in reviewEvents.filter { $0.rating == r }.count }
        let uniqueCount = Set(reviewEvents.map { $0.id }).count

        return VStack(spacing: 12) {
            Spacer(minLength: 2)
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("本轮复习完成")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                    Text("共 \(uniqueCount) 词 · \(reviewEvents.count) 次评分")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.58))
                }
            }

            HStack(spacing: 10) {
                summaryPill("忘了", counts[0], .red)
                summaryPill("模糊", counts[1], .orange)
                summaryPill("认识", counts[2], .teal)
                summaryPill("太熟", counts[3], .green)
            }

            HStack(spacing: 10) {
                if lastReviewSnapshot != nil {
                    Button("撤销上次评分", action: undoLastReview)
                        .buttonStyle(.bordered)
                }
                Button("再来一轮") { setupQueue(includeAll: true) }
                    .buttonStyle(.borderedProminent)
                    .tint(VocabAccent)
                Button("完成", action: onClose)
                    .buttonStyle(.bordered)
            }
            Spacer(minLength: 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func summaryPill(_ title: String, _ count: Int, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(count)")
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.62))
        }
        .frame(width: 66)
        .padding(.vertical, 6)
        .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - 队列与键盘逻辑

    private func setupQueue(includeAll: Bool = false) {
        requeuedIds = []
        reviewEvents = []
        lastReviewSnapshot = nil
        lastReviewWasRequeued = false

        if filterStubbornOnly {
            reviewQueue = db.allUserWords
                .filter { $0.isStubborn }
                .sorted { $0.priorityScore > $1.priorityScore }
        } else if includeAll {
            reviewQueue = db.allUserWords.sorted { a, b in
                if a.isDue != b.isDue { return a.isDue && !b.isDue }
                return a.priorityScore > b.priorityScore
            }
        } else {
            reviewQueue = db.dueWords(dailyNewLimit: dailyNewLimit)
        }

        currentIndex = 0
        isFlipped = false
        syncCurrentCardMetadata()

        if !reviewQueue.isEmpty {
            VocabAudioService.shared.play(word: reviewQueue[0].word)
            if reviewQueue.count > 1 {
                VocabAudioService.shared.prefetch(word: reviewQueue[1].word)
            }
        }
    }

    private func syncCurrentCardMetadata() {
        guard currentIndex < reviewQueue.count else {
            cachedCardId = nil
            cachedDictEntry = nil
            cachedConfusables = []
            return
        }
        let card = reviewQueue[currentIndex]
        if cachedCardId == card.id { return }
        cachedCardId = card.id
        cachedDictEntry = db.lookupDictionary(word: card.word)
        cachedConfusables = db.findConfusablesInLibrary(for: card.word)
    }

    private func rateCard(rating: Int) {
        guard currentIndex < reviewQueue.count else { return }
        let card = reviewQueue[currentIndex]
        lastReviewSnapshot = db.fetchWord(by: card.word) ?? card
        db.recordReview(id: card.id, rating: rating)
        reviewEvents.append((id: card.id, rating: rating))

        lastReviewWasRequeued = false
        if rating == 1, !requeuedIds.contains(card.id) {
            requeuedIds.insert(card.id)
            if let refreshed = db.fetchWord(by: card.word) {
                reviewQueue.append(refreshed)
                lastReviewWasRequeued = true
            }
        }

        withAnimation(.easeInOut(duration: 0.14)) {
            currentIndex += 1
            isFlipped = false
        }
        syncCurrentCardMetadata()

        if currentIndex < reviewQueue.count {
            VocabAudioService.shared.play(word: reviewQueue[currentIndex].word)
            if currentIndex + 1 < reviewQueue.count {
                VocabAudioService.shared.prefetch(word: reviewQueue[currentIndex + 1].word)
            }
        }
    }

    private func undoLastReview() {
        guard let snapshot = lastReviewSnapshot, !reviewEvents.isEmpty else { return }
        reviewEvents.removeLast()

        db.restoreWord(snapshot)
        db.deleteLatestReviewLog(wordId: snapshot.id)

        if lastReviewWasRequeued,
           let appendedIndex = reviewQueue.lastIndex(where: { $0.id == snapshot.id }),
           appendedIndex >= currentIndex {
            reviewQueue.remove(at: appendedIndex)
        }
        requeuedIds.remove(snapshot.id)

        if currentIndex > 0 { currentIndex -= 1 }
        if currentIndex < reviewQueue.count {
            reviewQueue[currentIndex] = snapshot
            isFlipped = true
        }
        lastReviewSnapshot = nil
        lastReviewWasRequeued = false
        cachedCardId = nil
        syncCurrentCardMetadata()
    }

    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if modifiers == [.command], event.charactersIgnoringModifiers?.lowercased() == "z" {
            if lastReviewSnapshot != nil {
                undoLastReview()
                return true
            }
            return false
        }

        guard modifiers.isEmpty else { return false }

        if event.keyCode == 53 { // Esc
            onClose()
            return true
        }

        guard currentIndex < reviewQueue.count else { return false }

        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if key == " " {
            withAnimation(.easeInOut(duration: 0.16)) { isFlipped.toggle() }
            return true
        }
        if key == "r" {
            VocabAudioService.shared.play(word: reviewQueue[currentIndex].word)
            return true
        }
        if isFlipped, let rating = Int(key), (1...4).contains(rating) {
            rateCard(rating: rating)
            return true
        }
        return false
    }
}

// MARK: - 刘海内紧凑形近词 PK（780 × 320）

struct VocabNotchPKView: View {
    @ObservedObject var db: VocabDatabaseManager
    var onOpenWorkbench: (() -> Void)? = nil
    var onClose: () -> Void

    @AppStorage(VocabPKMode.defaultsKey) private var pkModeRaw: String = VocabPKMode.smart.rawValue
    private var pkMode: VocabPKMode { VocabPKMode(rawValue: pkModeRaw) ?? .smart }

    @State private var questions: [VocabPKQuestion] = []
    @State private var currentIndex: Int = 0
    @State private var targetIsA: Bool = true
    @State private var selectedOption: Int? = nil // 0 = A, 1 = B
    @State private var streak: Int = 0
    @State private var totalAnswered: Int = 0
    @State private var totalCorrect: Int = 0
    @State private var requeuedPairKeys: Set<String> = []
    @State private var capturedDistractorWord: String? = nil

    @MainActor
    init(
        db: VocabDatabaseManager? = nil,
        onOpenWorkbench: (() -> Void)? = nil,
        onClose: @escaping () -> Void
    ) {
        self.db = db ?? .shared
        self.onOpenWorkbench = onOpenWorkbench
        self.onClose = onClose
    }

    var body: some View {
        VStack(spacing: 9) {
            header

            if questions.isEmpty {
                VocabEmptyStateView(
                    icon: "bolt.horizontal",
                    title: pkMode == .userVocab ? "生词本暂无可配对词汇" : "暂无形近词题库",
                    message: pkMode == .userVocab
                        ? "先用 ⌥Space 录几个生词，或切回「智能」模式混合练习。"
                        : "内置词典未加载到形近易混词对。",
                    darkGlass: true
                ) {
                    HStack(spacing: 8) {
                        if pkMode == .userVocab {
                            Button("切到智能模式") {
                                pkModeRaw = VocabPKMode.smart.rawValue
                                loadQuestions()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(VocabAccent)
                        }
                        Button("关闭", action: onClose)
                            .buttonStyle(.bordered)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                content
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            loadQuestions()
        }
        .onChange(of: pkModeRaw) { _, _ in
            loadQuestions()
        }
        .background(
            VocabKeyEventMonitor { event in
                handleKeyEvent(event)
            }
        )
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "bolt.horizontal.fill")
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(VocabAccent)
            Text("形近词 PK")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))

            // 3 档出题范围切换：智能（默认侧重错题与生词本）/ 仅生词本 / 经典 237 精选库
            HStack(spacing: 2) {
                ForEach(VocabPKMode.allCases) { mode in
                    let active = pkMode == mode
                    Button {
                        pkModeRaw = mode.rawValue
                    } label: {
                        Text(mode.title)
                            .font(.system(size: 10, weight: active ? .bold : .medium))
                            .foregroundStyle(active ? .white : .white.opacity(0.58))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                active ? VocabAccent.opacity(0.32) : .clear,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .help(mode.hint)
                }
            }
            .padding(2)
            .background(.white.opacity(0.07), in: Capsule())

            scoreBadge("flame.fill", "连对 \(streak)", .orange)
            scoreBadge("target", "\(accuracy)%", .teal)

            Spacer()

            Button {
                onClose()
                if let onOpenWorkbench {
                    onOpenWorkbench()
                } else {
                    NotificationCenter.default.post(name: .notchOpenVocabWorkbench, object: nil)
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("工作台")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(.white.opacity(0.76))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)

            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.54))
            }
            .buttonStyle(.plain)
            .help("关闭 (Esc)")
        }
    }

    private func scoreBadge(_ icon: String, _ text: String, _ tint: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 9))
            Text(text)
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(.white.opacity(0.08), in: Capsule())
    }

    private var content: some View {
        let question = questions[currentIndex]
        let pair = question.pair
        let targetDef = targetIsA ? pair.defA : pair.defB
        let targetPos = targetIsA ? pair.posA : pair.posB
        let targetWord = targetIsA ? pair.wordA : pair.wordB
        let distractorWord = targetIsA ? pair.wordB : pair.wordA
        let distractorPos = targetIsA ? pair.posB : pair.posA
        let distractorDef = targetIsA ? pair.defB : pair.defA
        let distractorInVocab = capturedDistractorWord == distractorWord || db.fetchWord(by: distractorWord) != nil

        return VStack(spacing: 10) {
            // 题目释义 + 出题来源徽章
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 3) {
                    Image(systemName: question.origin.icon)
                        .font(.system(size: 9, weight: .bold))
                    Text(question.origin.label)
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(question.origin.tint)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2.5)
                .background(question.origin.tint.opacity(0.18), in: Capsule())

                if !targetPos.isEmpty {
                    Text(targetPos)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(.teal)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.teal.opacity(0.20), in: RoundedRectangle(cornerRadius: 4))
                }
                Text(targetDef)
                    .font(.system(size: 18.5, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 2)

            // A / B 两个选项卡（弹性填满中部空间，底部提示/解析栏贴底不留大片空白）
            HStack(spacing: 12) {
                pkOptionCard(
                    keyLabel: "A",
                    shortcut: "1",
                    word: pair.wordA,
                    compareTo: pair.wordB,
                    def: [pair.posA, pair.defA].filter { !$0.isEmpty }.joined(separator: " "),
                    isSelected: selectedOption == 0,
                    isTarget: targetIsA
                ) {
                    answer(choseA: true)
                }

                pkOptionCard(
                    keyLabel: "B",
                    shortcut: "2",
                    word: pair.wordB,
                    compareTo: pair.wordA,
                    def: [pair.posB, pair.defB].filter { !$0.isEmpty }.joined(separator: " "),
                    isSelected: selectedOption == 1,
                    isTarget: !targetIsA
                ) {
                    answer(choseA: false)
                }
            }
            .frame(maxHeight: .infinity)

            // 答题后解析 + 助记 + 顺手收编干扰词 + 下一题
            if selectedOption != nil {
                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Image(systemName: isAnswerCorrect ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .font(.system(size: 13))
                        Text(isAnswerCorrect ? "辨析正确" : "看走眼 · 稍后回炉")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(isAnswerCorrect ? .green : .red)

                    if !pair.mnemonic.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "lightbulb.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.orange)
                            Text(pair.mnemonic)
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.75))
                                .lineLimit(2)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }

                    if !distractorInVocab {
                        Button {
                            captureDistractor(word: distractorWord, pos: distractorPos, def: distractorDef, confusedWith: targetWord)
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "plus.circle")
                                    .font(.system(size: 10, weight: .semibold))
                                Text("收编 \(distractorWord)")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.orange.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("把干扰词 \(distractorWord) 也收入生词本，成对巩固")
                    } else if capturedDistractorWord == distractorWord {
                        Text("✓ 已收编 \(distractorWord)")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.green)
                    }

                    Spacer(minLength: 4)

                    Button(action: nextPair) {
                        HStack(spacing: 5) {
                            Text("下一题")
                                .font(.system(size: 11.5, weight: .semibold))
                            VocabKeyCap(text: "Space", darkGlass: true)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(VocabAccent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            } else {
                HStack(spacing: 8) {
                    VocabKeyCap(text: "1", darkGlass: true)
                    Text("选 A").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                    VocabKeyCap(text: "2", darkGlass: true)
                    Text("选 B").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                    Spacer()
                    Text(question.isDynamicPair ? "词典动态形近配对 · 答错自动回炉" : "答错自动收入死磕区并回炉")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.45))
                }
                .frame(minHeight: 28)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func pkOptionCard(
        keyLabel: String,
        shortcut: String,
        word: String,
        compareTo: String,
        def: String,
        isSelected: Bool,
        isTarget: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let hasAnswered = selectedOption != nil
        let bgColor: Color = {
            if hasAnswered {
                if isTarget { return .green.opacity(0.18) }
                if isSelected { return .red.opacity(0.18) }
            }
            return .white.opacity(0.08)
        }()
        let borderColor: Color = {
            if hasAnswered {
                if isTarget { return .green.opacity(0.85) }
                if isSelected { return .red.opacity(0.85) }
            }
            return .white.opacity(0.12)
        }()

        return Button(action: action) {
            VStack(spacing: 7) {
                HStack(spacing: 5) {
                    Text(keyLabel)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.75))
                        .frame(width: 18, height: 18)
                        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                    VocabKeyCap(text: shortcut, darkGlass: true)
                    Spacer()
                    if hasAnswered {
                        Image(systemName: isTarget ? "checkmark.circle.fill" : (isSelected ? "xmark.circle.fill" : "circle"))
                            .font(.system(size: 14))
                            .foregroundStyle(isTarget ? .green : (isSelected ? .red : .white.opacity(0.22)))
                    }
                }

                Spacer(minLength: 0)

                if hasAnswered {
                    VocabDiffHighlighterView(
                        word: word,
                        compareTo: compareTo,
                        fontSize: 22,
                        highlightColor: isTarget ? .green : .red,
                        baseColor: .white
                    )
                    Text(def)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                } else {
                    Text(word)
                        .font(.system(size: 26, weight: .bold, design: .serif))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }

                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(bgColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(borderColor, lineWidth: isSelected || (hasAnswered && isTarget) ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(hasAnswered)
    }

    private var accuracy: Int {
        totalAnswered > 0 ? Int(Double(totalCorrect) / Double(totalAnswered) * 100) : 100
    }

    private var isAnswerCorrect: Bool {
        guard let opt = selectedOption else { return false }
        return (opt == 0 && targetIsA) || (opt == 1 && !targetIsA)
    }

    private func loadQuestions() {
        questions = db.buildPKQueue(mode: pkMode)
        currentIndex = 0
        requeuedPairKeys = []
        capturedDistractorWord = nil
        targetIsA = questions.first?.pickTargetIsA() ?? Bool.random()
        selectedOption = nil
    }

    private func captureDistractor(word: String, pos: String, def: String, confusedWith: String) {
        let dict = db.lookupDictionary(word: word)
        db.insertOrEncounter(
            word: dict?.word ?? word,
            phonetic: dict?.phonetic ?? "",
            pos: pos.isEmpty ? (dict?.pos ?? "") : pos,
            definition: def.isEmpty ? (dict?.definition ?? "") : def,
            customNote: "PK 形近混淆：与 \(confusedWith) 易混",
            tags: "形近混淆"
        )
        capturedDistractorWord = word
    }

    private func answer(choseA: Bool) {
        guard selectedOption == nil, currentIndex < questions.count else { return }
        selectedOption = choseA ? 0 : 1
        totalAnswered += 1

        let question = questions[currentIndex]
        let pair = question.pair
        let isCorrect = (choseA == targetIsA)
        db.recordPKResult(wordA: pair.wordA, wordB: pair.wordB, correct: isCorrect)

        if isCorrect {
            streak += 1
            totalCorrect += 1
        } else {
            streak = 0
            let wrongTarget = targetIsA ? pair.wordA : pair.wordB
            let wrongDef = targetIsA ? pair.defA : pair.defB
            let wrongPos = targetIsA ? pair.posA : pair.posB
            let confusedWith = targetIsA ? pair.wordB : pair.wordA
            db.insertOrEncounter(
                word: wrongTarget,
                pos: wrongPos,
                definition: wrongDef,
                customNote: "PK 混淆：与 \(confusedWith) 易混"
            )
            // 本轮隔 3–4 题自动回炉再考一次，趁热钉牢。
            if !requeuedPairKeys.contains(question.pairKey) {
                requeuedPairKeys.insert(question.pairKey)
                let retryItem = VocabPKQuestion(
                    id: "\(question.pairKey)#requeue-\(totalAnswered)",
                    pair: pair,
                    pairKey: question.pairKey,
                    origin: .wrongRetry,
                    anchorWordLower: question.anchorWordLower,
                    isDynamicPair: question.isDynamicPair
                )
                let insertPos = min(currentIndex + 4, questions.count)
                questions.insert(retryItem, at: insertPos)
            }
        }

        let targetWord = targetIsA ? pair.wordA : pair.wordB
        VocabAudioService.shared.play(word: targetWord)
    }

    private func nextPair() {
        guard !questions.isEmpty else { return }
        withAnimation(.easeOut(duration: 0.14)) {
            if currentIndex + 1 < questions.count {
                currentIndex += 1
            } else {
                loadQuestions()
                return
            }
            capturedDistractorWord = nil
            targetIsA = questions[currentIndex].pickTargetIsA()
            selectedOption = nil
        }
    }

    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard modifiers.isEmpty else { return false }

        if event.keyCode == 53 { // Esc
            onClose()
            return true
        }
        guard !questions.isEmpty else { return false }

        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if selectedOption == nil {
            if key == "1" { answer(choseA: true); return true }
            if key == "2" { answer(choseA: false); return true }
        } else if key == " " || event.keyCode == 36 || event.keyCode == 76 {
            nextPair()
            return true
        }
        return false
    }
}
