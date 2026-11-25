import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 独立生词工作台主视图

struct VocabWorkbenchView: View {
    @ObservedObject var db: VocabDatabaseManager
    @ObservedObject var state: VocabWorkbenchState
    var latestTranslationContext: (() -> String?)? = nil
    var onAppearanceChanged: () -> Void

    @AppStorage(VocabWorkbenchController.themeKey) private var isDarkMode: Bool = true
    @State private var showQuickCaptureModal: Bool = false

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                topBar
                Rectangle()
                    .fill(VocabTheme.border)
                    .frame(height: 1)

                Group {
                    switch state.selectedTab {
                    case .dashboard:
                        VocabDashboardView(
                            db: db,
                            onStartFlashcards: { stubbornOnly in
                                state.flashcardsStubbornOnly = stubbornOnly
                                state.flashcardsSessionID = UUID()
                                state.selectedTab = .flashcards
                            },
                            onStartPK: { state.selectedTab = .pk },
                            onStartOcclusion: { state.selectedTab = .occlusion },
                            onOpenQuickCapture: { showQuickCaptureModal = true }
                        )
                    case .flashcards:
                        VocabWorkbenchFlashcardView(
                            db: db,
                            filterStubbornOnly: state.flashcardsStubbornOnly,
                            onFinish: { state.selectedTab = .dashboard }
                        )
                        .id(state.flashcardsSessionID)
                    case .pk:
                        VocabWorkbenchPKView(db: db) {
                            state.selectedTab = .dashboard
                        }
                    case .occlusion:
                        VocabOcclusionTableView(db: db) {
                            state.selectedTab = .dashboard
                        }
                    case .settings:
                        VocabSettingsView(
                            db: db,
                            onAppearanceChanged: onAppearanceChanged
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(VocabTheme.canvas)

            if showQuickCaptureModal {
                Color.black.opacity(0.42)
                    .ignoresSafeArea()
                    .onTapGesture { showQuickCaptureModal = false }

                VocabQuickCaptureView(
                    db: db,
                    latestTranslationContext: latestTranslationContext,
                    onOpenWorkbench: { showQuickCaptureModal = false },
                    onDismiss: { showQuickCaptureModal = false }
                )
                .frame(width: 580, height: 360)
                .background(
                    GlassPlate(
                        shape: RoundedRectangle(cornerRadius: 18, style: .continuous),
                        style: .deep
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(0.28), radius: 28, y: 12)
                .transition(.scale(scale: 0.97).combined(with: .opacity))
            }
        }
        .tint(VocabTheme.accent)
        .frame(minWidth: 840, minHeight: 600)
        .preferredColorScheme(isDarkMode ? .dark : .light)
        .onAppear { onAppearanceChanged() }
        .onChange(of: isDarkMode) { _, _ in onAppearanceChanged() }
    }

    private var topBar: some View {
        HStack(spacing: 16) {
            HStack(spacing: 9) {
                Image(systemName: "text.book.closed.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(VocabTheme.accent)
                    .frame(width: 28, height: 28)
                    .background(VocabTheme.accentSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 0) {
                    Text("硬骨头词卡")
                        .font(.system(size: 13, weight: .semibold))
                    Text("HARDCORE VOCAB")
                        .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .tracking(0.6)
                }
            }

            HStack(spacing: 3) {
                ForEach(VocabWorkbenchTab.allCases) { tab in
                    let isSelected = state.selectedTab == tab
                    Button {
                        if tab == .flashcards {
                            state.flashcardsStubbornOnly = false
                            state.flashcardsSessionID = UUID()
                        }
                        state.selectedTab = tab
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 11, weight: .medium))
                            Text(tab.title)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        }
                        .foregroundStyle(isSelected ? VocabTheme.accent : Color.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            isSelected ? VocabTheme.accentSoft : Color.clear,
                            in: RoundedRectangle(cornerRadius: VocabTheme.radiusS, style: .continuous)
                        )
                    }
                    .buttonStyle(VocabHoverCardButtonStyle(scaleOnHover: 1.02))
                }
            }
            .padding(3)
            .background(VocabTheme.surfaceMuted, in: RoundedRectangle(cornerRadius: VocabTheme.radiusM, style: .continuous))
            .animation(.easeOut(duration: 0.15), value: state.selectedTab)

            Spacer()

            Button {
                showQuickCaptureModal = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text("速录")
                        .font(.system(size: 11.5, weight: .semibold))
                    VocabKeyCap(text: "⌥Space")
                }
                .foregroundStyle(VocabTheme.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(VocabTheme.accentSoft, in: RoundedRectangle(cornerRadius: VocabTheme.radiusS, style: .continuous))
            }
            .buttonStyle(VocabHoverCardButtonStyle())
            .help("快速录入生词")

            Button {
                isDarkMode.toggle()
            } label: {
                Image(systemName: isDarkMode ? "sun.max" : "moon")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(VocabTheme.surfaceMuted, in: RoundedRectangle(cornerRadius: VocabTheme.radiusS, style: .continuous))
            }
            .buttonStyle(VocabHoverCardButtonStyle())
            .help("切换工作台浅色 / 深色主题")
        }
        .padding(.leading, 76)
        .padding(.trailing, 20)
        .padding(.vertical, 9)
        .background(VocabTheme.surface)
    }
}

// MARK: - 1. 工作台（Dashboard）

private enum VocabWordSortMode: String, CaseIterable, Identifiable {
    case priority
    case due
    case newest
    case alphabetical
    case encounters

    var id: String { rawValue }

    var title: String {
        switch self {
        case .priority: return "按权重"
        case .due: return "按到期"
        case .newest: return "最新加入"
        case .alphabetical: return "字母顺序"
        case .encounters: return "重逢最多"
        }
    }
}

private struct VocabDashboardView: View {
    @ObservedObject var db: VocabDatabaseManager
    var onStartFlashcards: (Bool) -> Void
    var onStartPK: () -> Void
    var onStartOcclusion: () -> Void
    var onOpenQuickCapture: () -> Void

    @State private var selectedTabState: MemoryState? = nil
    @State private var searchKeyword: String = ""
    @State private var pendingDeleteWords: [WordItem] = []
    @State private var undoItems: [WordItem] = []
    @State private var undoDismissTask: DispatchWorkItem? = nil
    @State private var isHealing = false
    @State private var healMessage: String? = nil
    @State private var selectedWordForEdit: WordItem? = nil
    @State private var sortMode: VocabWordSortMode = .priority
    @State private var isManaging = false
    @State private var selectedIds: Set<Int64> = []
    @AppStorage(VocabDatabaseManager.dailyNewLimitKey) private var dailyNewLimit: Int = 20

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                hero
                VocabStudyStatsView(stats: db.studyStats, dailyNewLimit: dailyNewLimit)
                MemoryOverviewCard(
                    words: db.allUserWords,
                    selected: selectedTabState,
                    onSelect: toggleTab
                )
                modeGrid
                librarySection
            }
            .padding(VocabTheme.pagePadding)
        }
        .background(VocabTheme.canvas)
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                if isManaging { manageBar }
                if !undoItems.isEmpty { undoBar }
            }
            .padding(.bottom, 18)
        }
        .alert(
            pendingDeleteWords.count == 1 ? "删除生词？" : "删除 \(pendingDeleteWords.count) 个生词？",
            isPresented: Binding(
                get: { !pendingDeleteWords.isEmpty },
                set: { if !$0 { pendingDeleteWords = [] } }
            )
        ) {
            Button("删除", role: .destructive) {
                let words = pendingDeleteWords
                guard !words.isEmpty else { return }
                db.deleteWords(ids: Set(words.map { $0.id }))
                withAnimation { undoItems = words }
                scheduleUndoDismiss()
                selectedIds.subtract(Set(words.map { $0.id }))
                pendingDeleteWords = []
                isManaging = false
            }
            Button("取消", role: .cancel) { pendingDeleteWords = [] }
        } message: {
            Text(pendingDeleteMessage)
        }
        .sheet(item: $selectedWordForEdit) { item in
            VocabWordEditorSheet(db: db, item: item) {
                withAnimation { undoItems = [item] }
                scheduleUndoDismiss()
            }
        }
        .onChange(of: searchKeyword) { _, _ in
            if isManaging { selectedIds = [] }
        }
    }

    private var hero: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("词库工作台")
                    .font(.system(size: 24, weight: .bold))
                Text("今日到期 \(dueCount) 个 · 连续学习 \(db.studyStats.streak) 天 · 词库共 \(db.allUserWords.count) 词")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(action: onOpenQuickCapture) {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.fill")
                    Text("速录生词")
                    VocabKeyCap(text: "⌥Space")
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(VocabTheme.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(VocabTheme.accentSoft, in: RoundedRectangle(cornerRadius: VocabTheme.radiusS, style: .continuous))
            }
            .buttonStyle(VocabHoverCardButtonStyle())

            Button {
                onStartFlashcards(false)
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("开始今日复习")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(dueCount > 0 ? "\(dueCount) 个到期" : "今日已清空")
                            .font(.system(size: 10))
                            .opacity(0.80)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .opacity(0.75)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(VocabTheme.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(VocabHoverCardButtonStyle())
        }
    }

    private var modeGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            VocabSectionTitle(title: "复习模式", subtitle: "四种针对性训练")
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                spacing: 12
            ) {
                ModeCard(
                    title: "沉浸式闪卡",
                    subtitle: "\(dueCount) 个到期 · 间隔记忆与派生形近",
                    icon: "rectangle.on.rectangle",
                    tint: VocabTheme.accent,
                    keyHint: "1-4 / Space"
                ) { onStartFlashcards(false) }

                ModeCard(
                    title: "死磕区单练",
                    subtitle: "\(db.stubbornCount) 个顽固词 · 专攻反复错词",
                    icon: "flame.fill",
                    tint: VocabTheme.danger,
                    keyHint: nil
                ) { onStartFlashcards(true) }

                ModeCard(
                    title: "形近词 PK",
                    subtitle: "\(db.curatedConfusables.count) 对双胞胎 · 二选一盲测",
                    icon: "bolt.horizontal",
                    tint: VocabTheme.warning,
                    keyHint: "1 / 2"
                ) { onStartPK() }

                ModeCard(
                    title: "遮挡速刷",
                    subtitle: "\(db.allUserWords.count) 词 · 键盘移行揭晓",
                    icon: "eye.slash",
                    tint: VocabTheme.info,
                    keyHint: "↑↓ / Space"
                ) { onStartOcclusion() }
            }
        }
    }

    private var librarySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            libraryHeader
            librarySearchRow

            if filteredWords.isEmpty {
                VocabEmptyStateView(
                    icon: db.allUserWords.isEmpty ? "tray.and.arrow.down" : "line.3.horizontal.decrease.circle",
                    title: db.allUserWords.isEmpty ? "词库还是空的" : "没有匹配的词",
                    message: db.allUserWords.isEmpty
                        ? "用 ⌥Space 速录一个生词，或先导入一组高频示例词。"
                        : "换个关键词、清除状态筛选，或直接开始自由复习。"
                ) {
                    HStack(spacing: 10) {
                        if db.allUserWords.isEmpty {
                            Button("速录第一个词", action: onOpenQuickCapture)
                                .buttonStyle(.borderedProminent)
                                .tint(VocabTheme.accent)
                            Button("导入示例词包", action: populatePresets)
                                .buttonStyle(.bordered)
                        } else {
                            Button("清除筛选") {
                                selectedTabState = nil
                                searchKeyword = ""
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            } else {
                VStack(spacing: 6) {
                    columnHeader
                    LazyVStack(spacing: 5) {
                        ForEach(filteredWords) { item in
                            WordRowView(
                                item: item,
                                isManaging: isManaging,
                                isSelected: selectedIds.contains(item.id),
                                onToggleSelect: { toggleSelection(item.id) },
                                onEdit: { selectedWordForEdit = item },
                                onDelete: { pendingDeleteWords = [item] }
                            )
                        }
                    }
                }
            }
        }
    }

    private var libraryHeader: some View {
        HStack(spacing: 9) {
            Text("我的生词本")
                .font(.system(size: 15, weight: .semibold))
            Text("\(filteredWords.count) / \(db.allUserWords.count)")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)

            if let state = selectedTabState {
                HStack(spacing: 4) {
                    Image(systemName: state.icon)
                        .font(.system(size: 9))
                    Text(state.title)
                        .font(.system(size: 10.5, weight: .medium))
                    Button {
                        selectedTabState = nil
                        selectedIds = []
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                .foregroundStyle(VocabTheme.stateColor(state))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(VocabTheme.stateColor(state).opacity(0.12), in: Capsule())
            }

            if db.allUserWords.contains(where: { $0.definition.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                Button(isHealing ? "补全中…" : "补全空白释义") {
                    guard !isHealing else { return }
                    isHealing = true
                    healMessage = nil
                    VocabDictionaryLookup.shared.healMissingDefinitions(on: db) { count in
                        isHealing = false
                        healMessage = count > 0 ? "已补全 \(count) 个" : "未找到可用释义"
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                            healMessage = nil
                        }
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(VocabTheme.warning)
                .disabled(isHealing)
            }

            if let healMessage {
                Text(healMessage)
                    .font(.system(size: 10.5))
                    .foregroundStyle(VocabTheme.success)
            }

            Spacer()

            Button(isManaging ? "完成" : "管理") {
                isManaging.toggle()
                if !isManaging { selectedIds = [] }
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(isManaging ? VocabTheme.accent : .secondary)

            Menu {
                ForEach(VocabWordSortMode.allCases) { mode in
                    Button {
                        sortMode = mode
                    } label: {
                        if sortMode == mode {
                            Label(mode.title, systemImage: "checkmark")
                        } else {
                            Text(mode.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 9))
                    Text(sortMode.title)
                        .font(.system(size: 11))
                }
                .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    private var librarySearchRow: some View {
        HStack(spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("搜索单词、释义、笔记或标签", text: $searchKeyword)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !searchKeyword.isEmpty {
                    Button { searchKeyword = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(width: 280)
            .background(VocabTheme.surfaceMuted, in: RoundedRectangle(cornerRadius: VocabTheme.radiusS, style: .continuous))

            if isManaging {
                Text("点击词条勾选，底部可批量删除")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            Spacer()
        }
    }

    private var columnHeader: some View {
        HStack(spacing: 12) {
            Color.clear.frame(width: 20)
            Text("单词").frame(width: 200, alignment: .leading)
            Text("释义 / 笔记").frame(maxWidth: .infinity, alignment: .leading)
            Text("重逢").frame(width: 56, alignment: .leading)
            Text("状态").frame(width: 84, alignment: .leading)
            Text("操作").frame(width: 70, alignment: .trailing)
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 14)
        .padding(.bottom, 1)
    }

    private var manageBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle")
                .foregroundStyle(.secondary)
            Text("已选 \(selectedIds.count) 个")
                .font(.system(size: 12, weight: .medium))

            Button(allFilteredSelected ? "取消全选" : "全选筛选结果") {
                if allFilteredSelected {
                    selectedIds = []
                } else {
                    selectedIds = Set(filteredWords.map { $0.id })
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(VocabTheme.accent)
            .buttonStyle(.plain)
            .disabled(filteredWords.isEmpty)

            Button("删除所选") {
                pendingDeleteWords = db.allUserWords.filter { selectedIds.contains($0.id) }
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(selectedIds.isEmpty ? Color.secondary : VocabTheme.danger)
            .buttonStyle(.plain)
            .disabled(selectedIds.isEmpty)

            Button("完成") {
                isManaging = false
                selectedIds = []
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(VocabTheme.surfaceRaised, in: Capsule())
        .overlay(Capsule().stroke(VocabTheme.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.10), radius: 10, y: 4)
    }

    private var undoBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "trash")
                .foregroundStyle(.secondary)
            Text(undoItems.count == 1 ? "已删除「\(undoItems[0].word)」" : "已删除 \(undoItems.count) 个词")
                .font(.system(size: 12))
            Button("撤销") {
                db.restoreWords(undoItems)
                dismissUndo()
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(VocabTheme.accent)
            .buttonStyle(.plain)
            Button(action: dismissUndo) {
                Image(systemName: "xmark")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(VocabTheme.surfaceRaised, in: Capsule())
        .overlay(Capsule().stroke(VocabTheme.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.10), radius: 10, y: 4)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var dueCount: Int {
        db.dueCount(dailyNewLimit: dailyNewLimit)
    }

    private var filteredWords: [WordItem] {
        var list = db.allUserWords
        if let state = selectedTabState {
            list = list.filter { $0.state == state }
        }
        if !searchKeyword.isEmpty {
            let q = searchKeyword.lowercased()
            list = list.filter {
                $0.word.lowercased().contains(q) ||
                $0.definition.lowercased().contains(q) ||
                $0.customNote.lowercased().contains(q) ||
                $0.tags.lowercased().contains(q)
            }
        }
        switch sortMode {
        case .priority: list.sort { $0.priorityScore > $1.priorityScore }
        case .newest: list.sort { $0.createdAt > $1.createdAt }
        case .alphabetical: list.sort { $0.word.lowercased() < $1.word.lowercased() }
        case .encounters: list.sort { $0.encounterCount > $1.encounterCount }
        case .due: list.sort { $0.nextReviewAt < $1.nextReviewAt }
        }
        return list
    }

    private var allFilteredSelected: Bool {
        !filteredWords.isEmpty && Set(filteredWords.map { $0.id }).isSubset(of: selectedIds)
    }

    private var pendingDeleteMessage: String {
        if pendingDeleteWords.count == 1, let word = pendingDeleteWords.first {
            return "将从词库中移除「\(word.word)」，8 秒内可撤销。"
        }
        return "将移除选中的 \(pendingDeleteWords.count) 个词，8 秒内可撤销。"
    }

    private func toggleTab(_ state: MemoryState) {
        selectedTabState = (selectedTabState == state) ? nil : state
        selectedIds = []
    }

    private func toggleSelection(_ id: Int64) {
        if selectedIds.contains(id) {
            selectedIds.remove(id)
        } else {
            selectedIds.insert(id)
        }
    }

    private func scheduleUndoDismiss() {
        undoDismissTask?.cancel()
        let task = DispatchWorkItem {
            withAnimation { undoItems = [] }
        }
        undoDismissTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: task)
    }

    private func dismissUndo() {
        undoDismissTask?.cancel()
        withAnimation { undoItems = [] }
    }

    private func populatePresets() {
        let presets: [(String, String)] = [
            ("considerate", "体贴的，注意和 considerable 区分"),
            ("considerable", "数量相当大的，常用高频替换词"),
            ("compliment", "赞扬称赞，I love compliments"),
            ("complement", "补充物，互补相称"),
            ("ingenious", "精巧聪颖的，天才般的解法"),
            ("adapt", "适应改编，注意与 adopt 区分"),
            ("persecute", "残酷迫害"),
            ("prosecute", "依法提起公诉"),
            ("facilitate", "促进推动，写作高频词"),
            ("mitigate", "缓解减缓风险或影响"),
        ]
        for (word, note) in presets {
            db.insertOrEncounter(word: word, customNote: note)
        }
    }
}

private struct MemoryOverviewCard: View {
    let words: [WordItem]
    let selected: MemoryState?
    let onSelect: (MemoryState) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VocabSectionTitle(title: "记忆漏斗", subtitle: "点击状态可筛选词库")
                Text("\(words.count) 词")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            MemoryProgressBar(words: words)
                .frame(height: 7)

            HStack(spacing: 8) {
                ForEach(MemoryState.allCases) { state in
                    stateChip(state)
                }
            }
        }
        .vocabCard(padding: 16, radius: VocabTheme.radiusL, shadow: true)
    }

    private func stateChip(_ state: MemoryState) -> some View {
        let count = words.filter { $0.state == state }.count
        let tint = VocabTheme.stateColor(state)
        let isSelected = selected == state
        return Button {
            onSelect(state)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: state.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 26, height: 26)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                VStack(alignment: .leading, spacing: 0) {
                    Text("\(count)")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(state.title)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected ? tint.opacity(0.12) : VocabTheme.surfaceMuted,
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isSelected ? tint.opacity(0.55) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(VocabHoverCardButtonStyle())
    }
}

private struct MemoryProgressBar: View {
    let words: [WordItem]

    var body: some View {
        GeometryReader { proxy in
            let total = max(words.count, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(VocabTheme.track)
                HStack(spacing: 0) {
                    ForEach(MemoryState.allCases) { state in
                        let count = words.filter { $0.state == state }.count
                        if count > 0 {
                            Rectangle()
                                .fill(VocabTheme.stateColor(state))
                                .frame(width: proxy.size.width * CGFloat(count) / CGFloat(total))
                        }
                    }
                }
            }
            .clipShape(Capsule())
        }
    }
}

private struct ModeCard: View {
    let title: String
    let subtitle: String
    let icon: String
    let tint: Color
    let keyHint: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 38, height: 38)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        if let keyHint {
                            VocabKeyCap(text: keyHint)
                        }
                    }
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(VocabTheme.surface, in: RoundedRectangle(cornerRadius: VocabTheme.radiusM, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: VocabTheme.radiusM, style: .continuous)
                    .stroke(VocabTheme.border, lineWidth: 1)
            )
        }
        .buttonStyle(VocabHoverCardButtonStyle())
    }
}

private struct WordRowView: View {
    let item: WordItem
    let isManaging: Bool
    let isSelected: Bool
    let onToggleSelect: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            if isManaging {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isSelected ? VocabTheme.accent : Color.secondary.opacity(0.6))
                    .frame(width: 20)
            } else {
                Circle()
                    .fill(VocabTheme.stateColor(item.state).opacity(0.85))
                    .frame(width: 7, height: 7)
                    .frame(width: 20)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(item.word)
                    .vocabWordFont(size: 14.5, weight: .bold)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if !item.phonetic.isEmpty {
                    Text(item.phonetic)
                        .vocabPhoneticFont(size: 9.5)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(width: 200, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if !item.pos.isEmpty {
                        Text(item.pos)
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(VocabTheme.info)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(VocabTheme.info.opacity(0.12), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                    }
                    Text(item.definition.isEmpty ? "暂无释义" : item.definition)
                        .font(.system(size: 12))
                        .foregroundStyle(item.definition.isEmpty ? .tertiary : .primary)
                        .lineLimit(1)
                }
                if !item.customNote.isEmpty {
                    Text(item.customNote)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Group {
                if item.encounterCount > 1 {
                    Text("×\(item.encounterCount)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(VocabTheme.warning)
                } else {
                    Text("—")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 56, alignment: .leading)

            HStack(spacing: 3) {
                Image(systemName: item.state.icon)
                    .font(.system(size: 8.5))
                Text(item.state.title)
                    .font(.system(size: 9.5, weight: .medium))
            }
            .foregroundStyle(VocabTheme.stateColor(item.state))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .frame(width: 84, alignment: .leading)
            .background(VocabTheme.stateColor(item.state).opacity(0.10), in: RoundedRectangle(cornerRadius: 5, style: .continuous))

            if !isManaging {
                HStack(spacing: 9) {
                    iconButton("pencil", help: "编辑词条", action: onEdit)
                    iconButton("speaker.wave.2", help: "发音") {
                        VocabAudioService.shared.play(word: item.word)
                    }
                    iconButton("trash", help: "删除", tint: VocabTheme.danger.opacity(0.8), action: onDelete)
                }
                .frame(width: 70, alignment: .trailing)
                .opacity(hovering ? 1 : 0.35)
                .animation(.easeOut(duration: 0.12), value: hovering)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            isManaging && isSelected
                ? VocabTheme.accentSoft
                : (hovering ? VocabTheme.surfaceRaised : VocabTheme.surface),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(isManaging && isSelected ? VocabTheme.accent.opacity(0.4) : VocabTheme.border, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture {
            if isManaging { onToggleSelect() }
        }
        .contextMenu {
            if !isManaging {
                Button("编辑词条", action: onEdit)
                Button("播放发音") { VocabAudioService.shared.play(word: item.word) }
                Divider()
                Button("删除", role: .destructive, action: onDelete)
            }
        }
    }

    private func iconButton(
        _ icon: String,
        help: String,
        tint: Color = .secondary,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// MARK: - 词条编辑弹窗

private struct VocabWordEditorSheet: View {
    @ObservedObject var db: VocabDatabaseManager
    let item: WordItem
    var onDeleted: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var phonetic: String
    @State private var pos: String
    @State private var definition: String
    @State private var customNote: String
    @State private var tags: String
    @State private var state: MemoryState
    @State private var showDeleteConfirm = false

    init(db: VocabDatabaseManager, item: WordItem, onDeleted: (() -> Void)? = nil) {
        self.db = db
        self.item = item
        self.onDeleted = onDeleted
        _phonetic = State(initialValue: item.phonetic)
        _pos = State(initialValue: item.pos)
        _definition = State(initialValue: item.definition)
        _customNote = State(initialValue: item.customNote)
        _tags = State(initialValue: item.tags)
        _state = State(initialValue: item.state)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(item.word)
                    .vocabWordFont(size: 22, weight: .bold)
                if !phonetic.isEmpty {
                    Text(phonetic)
                        .vocabPhoneticFont(size: 13)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    VocabAudioService.shared.play(word: item.word)
                } label: {
                    Image(systemName: "speaker.wave.2.fill")
                }
                .buttonStyle(.borderless)
                .help("发音")
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 10)

            Divider()

            Form {
                Section("词条") {
                    TextField("音标", text: $phonetic)
                    TextField("词性（如 adj. / v.）", text: $pos)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("中文释义")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        TextEditor(text: $definition)
                            .font(.body)
                            .scrollContentBackground(.hidden)
                            .padding(5)
                            .frame(minHeight: 64)
                            .background(VocabTheme.surfaceMuted, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .stroke(VocabTheme.border, lineWidth: 1)
                            )
                    }
                    TextField("标签（逗号分隔）", text: $tags)
                }

                Section("笔记") {
                    TextEditor(text: $customNote)
                        .font(.system(size: 13))
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(minHeight: 72)
                        .background(VocabTheme.surfaceMuted, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(VocabTheme.border, lineWidth: 1)
                        )
                        .overlay(alignment: .topLeading) {
                            if customNote.isEmpty {
                                Text("语境原句、易错点、记忆口诀…")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary.opacity(0.6))
                                    .padding(.top, 12)
                                    .padding(.leading, 11)
                                    .allowsHitTesting(false)
                            }
                        }
                }

                Section("记忆状态") {
                    Picker("状态", selection: $state) {
                        ForEach(MemoryState.allCases) { state in
                            Label(state.title, systemImage: state.icon).tag(state)
                        }
                    }
                    .pickerStyle(.segmented)

                    LabeledContent("重逢 / 错误 / 复习") {
                        Text("\(item.encounterCount) / \(item.lapseCount) / \(item.reviewCount)")
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("下次复习") {
                        Text(item.nextReviewAt.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(item.isDue ? VocabAccent : .secondary)
                    }
                    LabeledContent("加入时间") {
                        Text(item.createdAt.formatted(date: .abbreviated, time: .omitted))
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Button("删除这个词", role: .destructive) {
                        showDeleteConfirm = true
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    db.updateWord(
                        id: item.id,
                        phonetic: phonetic.trimmingCharacters(in: .whitespacesAndNewlines),
                        pos: pos.trimmingCharacters(in: .whitespacesAndNewlines),
                        definition: definition.trimmingCharacters(in: .whitespacesAndNewlines),
                        customNote: customNote.trimmingCharacters(in: .whitespacesAndNewlines),
                        tags: tags.trimmingCharacters(in: .whitespacesAndNewlines),
                        state: state
                    )
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .tint(VocabTheme.accent)
        .background(VocabTheme.canvas)
        .frame(width: 580, height: 600)
        .alert("删除「\(item.word)」？", isPresented: $showDeleteConfirm) {
            Button("删除", role: .destructive) {
                db.deleteWord(id: item.id)
                onDeleted?()
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后可在工作台的撤销条中恢复（8 秒内）。")
        }
    }
}

// MARK: - 2. 沉浸式闪卡复习

private struct VocabWorkbenchFlashcardView: View {
    @ObservedObject var db: VocabDatabaseManager
    var filterStubbornOnly: Bool = false
    var onFinish: () -> Void

    @State private var reviewQueue: [WordItem] = []
    @State private var currentIndex: Int = 0
    @State private var isFlipped: Bool = false
    @State private var isEditingNote: Bool = false
    @State private var editedNote: String = ""
    @State private var requeuedIds: Set<Int64> = []
    @State private var reviewEvents: [(id: Int64, rating: Int)] = []
    @State private var lastReviewSnapshot: WordItem? = nil
    @State private var lastReviewWasRequeued = false

    // 缓存每张卡的词典信息与形近词，避免 body 重复查库。
    @State private var cachedCardId: Int64? = nil
    @State private var cachedDictEntry: DictionaryEntry? = nil
    @State private var cachedConfusables: [WordItem] = []

    @AppStorage(VocabDatabaseManager.dailyNewLimitKey) private var dailyNewLimit: Int = 20
    @FocusState private var isNoteFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if reviewQueue.isEmpty {
                emptyStateView
            } else if currentIndex >= reviewQueue.count {
                completedView
            } else {
                activeReviewView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VocabTheme.canvas)
        .onAppear {
            setupQueue()
        }
        .background(
            VocabKeyEventMonitor(isEnabled: !isEditingNote) { event in
                handleKeyEvent(event)
            }
        )
    }

    private var currentCard: WordItem { reviewQueue[currentIndex] }

    private var activeReviewView: some View {
        let card = currentCard

        return VStack(spacing: 16) {
            HStack {
                Button(action: onFinish) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text("返回")
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                Spacer()

                Text("卡片 \(currentIndex + 1) / \(reviewQueue.count)")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)

                Spacer()

                Button(action: undoLastReview) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.uturn.backward")
                        Text("撤销评分")
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(lastReviewSnapshot == nil ? Color.secondary.opacity(0.5) : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(lastReviewSnapshot == nil || isEditingNote)
                .help("撤销上一次评分 (⌘Z)")

                HStack(spacing: 4) {
                    Image(systemName: card.state.icon)
                    Text(card.state.title)
                    if card.encounterCount > 1 {
                        Text("· 栽了\(card.encounterCount)次")
                    }
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(VocabTheme.stateColor(card.state))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    VocabTheme.stateColor(card.state).opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)

            GeometryReader { proxy in
                let progress = reviewQueue.isEmpty ? 0 : min(1, Double(currentIndex) / Double(reviewQueue.count))
                ZStack(alignment: .leading) {
                    Capsule().fill(VocabTheme.track)
                    Capsule()
                        .fill(VocabTheme.accent)
                        .frame(width: max(3, proxy.size.width * progress))
                }
            }
            .frame(height: 4)
            .padding(.horizontal, 24)

            ZStack {
                RoundedRectangle(cornerRadius: VocabTheme.radiusL, style: .continuous)
                    .fill(VocabTheme.surface)
                    .shadow(color: Color.black.opacity(0.07), radius: 16, x: 0, y: 6)
                    .overlay(
                        RoundedRectangle(cornerRadius: VocabTheme.radiusL, style: .continuous)
                            .stroke(
                                card.state == .stubborn ? VocabTheme.danger.opacity(0.35) : VocabTheme.border,
                                lineWidth: 1
                            )
                    )

                VStack(spacing: 16) {
                    VStack(spacing: 8) {
                        HStack(spacing: 12) {
                            Text(card.word)
                                .vocabWordFont(size: 40, weight: .bold)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)

                            Button {
                                VocabAudioService.shared.play(word: card.word)
                            } label: {
                                Image(systemName: "speaker.wave.3.fill")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(VocabTheme.accent)
                                    .frame(width: 38, height: 38)
                                    .background(VocabTheme.accentSoft, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .help("发音 (R)")
                        }

                        if !card.phonetic.isEmpty {
                            Text(card.phonetic)
                                .vocabPhoneticFont(size: 17)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 24)

                    Divider().opacity(0.3)

                    if isFlipped {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                HStack(alignment: .top, spacing: 8) {
                                    if !card.pos.isEmpty {
                                        Text(card.pos)
                                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                                            .foregroundStyle(.teal)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.teal.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                                    }
                                    Text(card.definition.isEmpty ? (cachedDictEntry?.definition ?? "暂无预设释义") : card.definition)
                                        .font(.system(size: 18, weight: .medium))
                                        .foregroundStyle(.primary)
                                }

                                if isEditingNote {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("编辑个人笔记 / 语境原句：")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        TextField("笔记…", text: $editedNote)
                                            .textFieldStyle(.roundedBorder)
                                            .focused($isNoteFocused)
                                            .onSubmit { finishEditingNote(save: true) }
                                        HStack {
                                            Button("保存") { finishEditingNote(save: true) }
                                            Button("取消") { finishEditingNote(save: false) }
                                        }
                                    }
                                } else {
                                    HStack(alignment: .top, spacing: 6) {
                                        Image(systemName: "text.quote")
                                            .foregroundStyle(.secondary)
                                        Text(card.customNote.isEmpty ? "点击添加语境原句或个人易错笔记 (E)…" : card.customNote)
                                            .font(.system(size: 13))
                                            .foregroundStyle(card.customNote.isEmpty ? Color.secondary.opacity(0.6) : Color.primary)
                                            .italic(card.customNote.isEmpty)
                                        Spacer()
                                        Button(action: beginEditingNote) {
                                            Image(systemName: "pencil")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(8)
                                    .background(VocabTheme.surfaceMuted, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                }

                                if let derivs = cachedDictEntry?.derivatives, !derivs.isEmpty {
                                    VocabDerivativeFamilyView(derivatives: derivs, db: db)
                                }

                                if !cachedConfusables.isEmpty {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(spacing: 4) {
                                            Image(systemName: "exclamationmark.triangle.fill")
                                                .foregroundStyle(.red)
                                                .font(.caption)
                                            Text("词库中的形近冤家（差异对比）：")
                                                .font(.system(size: 12, weight: .bold))
                                                .foregroundStyle(.red)
                                        }

                                        ForEach(cachedConfusables) { conf in
                                            HStack(spacing: 8) {
                                                VocabDiffHighlighterView(word: card.word, compareTo: conf.word, fontSize: 14)
                                                Text("vs")
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                                VocabDiffHighlighterView(word: conf.word, compareTo: card.word, fontSize: 14, highlightColor: .teal)
                                                Spacer()
                                                Text(conf.definition)
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                            .padding(6)
                                            .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 24)
                            .padding(.vertical, 8)
                        }
                    } else {
                        Spacer()
                        VStack(spacing: 10) {
                            Image(systemName: "hand.tap.fill")
                                .font(.system(size: 28))
                                .foregroundStyle(.secondary.opacity(0.4))
                            Text("按【空格 Space】或点击翻面")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }
            }
            .frame(maxWidth: 820, minHeight: 360, maxHeight: 560)
            .padding(.horizontal, 24)
            .contentShape(Rectangle())
            .animation(.easeInOut(duration: 0.18), value: isFlipped)
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.18)) { isFlipped.toggle() }
            }

            if isFlipped {
                HStack(spacing: 10) {
                    WorkbenchRatingButton(title: "忘了", subtitle: "10分钟后", key: "1", color: VocabTheme.danger) {
                        rateCard(rating: 1)
                    }
                    WorkbenchRatingButton(title: "模糊", subtitle: "明天", key: "2", color: VocabTheme.warning) {
                        rateCard(rating: 2)
                    }
                    WorkbenchRatingButton(
                        title: "认识",
                        subtitle: card.correctCount + 1 >= 3 ? "7天后" : "3天后",
                        key: "3",
                        color: VocabTheme.info
                    ) {
                        rateCard(rating: 3)
                    }
                    WorkbenchRatingButton(title: "太熟", subtitle: "14天后", key: "4", color: VocabTheme.success) {
                        rateCard(rating: 4)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
            } else {
                HStack(spacing: 7) {
                    VocabKeyCap(text: "Space")
                    Text("翻面").font(.system(size: 11)).foregroundStyle(.secondary)
                    VocabKeyCap(text: "R")
                    Text("发音").font(.system(size: 11)).foregroundStyle(.secondary)
                    VocabKeyCap(text: "E")
                    Text("编辑笔记").font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
            }
        }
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

        guard modifiers.isEmpty, currentIndex < reviewQueue.count else { return false }

        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if key == " " {
            withAnimation(.easeInOut(duration: 0.18)) { isFlipped.toggle() }
            return true
        }
        if key == "r" {
            VocabAudioService.shared.play(word: currentCard.word)
            return true
        }
        if key == "e" {
            if isFlipped {
                beginEditingNote()
            } else {
                withAnimation(.easeInOut(duration: 0.18)) { isFlipped = true }
            }
            return true
        }
        if isFlipped, let rating = Int(key), (1...4).contains(rating) {
            rateCard(rating: rating)
            return true
        }
        return false
    }

    private func beginEditingNote() {
        editedNote = currentCard.customNote
        isEditingNote = true
        DispatchQueue.main.async { isNoteFocused = true }
    }

    private func finishEditingNote(save: Bool) {
        if save {
            let card = currentCard
            db.updateWordNote(id: card.id, note: editedNote)
            if currentIndex < reviewQueue.count {
                reviewQueue[currentIndex].customNote = editedNote
            }
        }
        isEditingNote = false
        isNoteFocused = false
    }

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
        isEditingNote = false
        cachedCardId = nil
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

        withAnimation(.easeInOut(duration: 0.15)) {
            currentIndex += 1
            isFlipped = false
            isEditingNote = false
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
        isEditingNote = false
        lastReviewSnapshot = nil
        lastReviewWasRequeued = false
        cachedCardId = nil
        syncCurrentCardMetadata()
    }

    private var emptyStateView: some View {
        VStack {
            Spacer()
            VocabEmptyStateView(
                icon: db.allUserWords.isEmpty ? "sparkles" : "checkmark.circle",
                title: db.allUserWords.isEmpty ? "词库暂无词汇" : (filterStubbornOnly ? "死磕区暂无词汇" : "今日复习已完成"),
                message: emptyStateSubtitle
            ) {
                HStack(spacing: 10) {
                    if !db.allUserWords.isEmpty && !filterStubbornOnly {
                        Button("自由复习全部 \(db.allUserWords.count) 词") {
                            setupQueue(includeAll: true)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(VocabTheme.accent)
                    }
                    Button("返回工作台", action: onFinish)
                        .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: 520)
            Spacer()
        }
        .padding(24)
    }

    private var emptyStateSubtitle: String {
        if db.allUserWords.isEmpty {
            return "按 ⌥Space 或点击【速录】添加第一个生词吧！"
        }
        if filterStubbornOnly {
            return "死磕区已经清空，继续保持。"
        }
        if dailyNewLimit > 0,
           db.studyStats.todayNewWords >= dailyNewLimit,
           db.allUserWords.contains(where: { $0.reviewCount == 0 && $0.isDue }) {
            return "今日新词配额已用完（\(db.studyStats.todayNewWords)/\(dailyNewLimit)），明天再来或自由复习全部。"
        }
        return "所有到期的词都复习过了。需要加练可以自由复习全部。"
    }

    private var completedView: some View {
        let counts = [1, 2, 3, 4].map { rating in reviewEvents.filter { $0.rating == rating }.count }
        let uniqueWords = Set(reviewEvents.map { $0.id }).count

        return VStack {
            Spacer()
            VStack(spacing: 16) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 36, weight: .medium))
                    .foregroundStyle(VocabTheme.success)
                    .frame(width: 64, height: 64)
                    .background(VocabTheme.success.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                Text("本轮复习完成")
                    .font(.system(size: 22, weight: .bold))
                Text("本次 \(uniqueWords) 个词 · \(reviewEvents.count) 次评分")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    sessionPill("忘了", count: counts[0], color: VocabTheme.danger)
                    sessionPill("模糊", count: counts[1], color: VocabTheme.warning)
                    sessionPill("认识", count: counts[2], color: VocabTheme.info)
                    sessionPill("太熟", count: counts[3], color: VocabTheme.success)
                }

                HStack(spacing: 10) {
                    if lastReviewSnapshot != nil {
                        Button("撤销上次评分", action: undoLastReview)
                            .buttonStyle(.bordered)
                    }
                    Button("自由复习全部") { setupQueue(includeAll: true) }
                        .buttonStyle(.borderedProminent)
                        .tint(VocabTheme.accent)
                    Button("返回工作台", action: onFinish)
                        .buttonStyle(.bordered)
                }
                .padding(.top, 6)
            }
            .padding(28)
            .frame(maxWidth: 480)
            .vocabCard(padding: 0, radius: VocabTheme.radiusL, shadow: true)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(24)
    }

    private func sessionPill(_ title: String, count: Int, color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(count)")
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .foregroundStyle(color)
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
        .frame(minWidth: 58)
        .padding(.vertical, 7)
        .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

private struct WorkbenchRatingButton: View {
    let title: String
    let subtitle: String
    let key: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Text(key)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(color)
                    .frame(width: 22, height: 22)
                    .background(color.opacity(0.18), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(color.opacity(0.22), lineWidth: 1)
            )
        }
        .buttonStyle(VocabHoverCardButtonStyle())
    }
}

// MARK: - 3. 形近词 PK

private struct VocabWorkbenchPKView: View {
    @ObservedObject var db: VocabDatabaseManager
    var onFinish: () -> Void

    @AppStorage(VocabPKMode.defaultsKey) private var pkModeRaw: String = VocabPKMode.smart.rawValue
    private var pkMode: VocabPKMode { VocabPKMode(rawValue: pkModeRaw) ?? .smart }

    @State private var questions: [VocabPKQuestion] = []
    @State private var currentIndex: Int = 0
    @State private var targetIsA: Bool = true
    @State private var selectedOption: Int? = nil
    @State private var streak: Int = 0
    @State private var totalAnswered: Int = 0
    @State private var totalCorrect: Int = 0
    @State private var requeuedPairKeys: Set<String> = []
    @State private var capturedDistractorWord: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle()
                .fill(VocabTheme.border)
                .frame(height: 1)

            if questions.isEmpty {
                VocabEmptyStateView(
                    icon: "bolt.horizontal",
                    title: pkMode == .userVocab ? "生词本暂无可配对词汇" : "暂无可用的形近辨析题库",
                    message: pkMode == .userVocab
                        ? "先用 ⌥Space 录几个生词，或切回「智能」模式混合练习。"
                        : "词典中还没有生成形近词组。"
                ) {
                    HStack(spacing: 10) {
                        if pkMode == .userVocab {
                            Button("切到智能模式") {
                                pkModeRaw = VocabPKMode.smart.rawValue
                                loadQuestions()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(VocabTheme.accent)
                        }
                        Button("返回工作台", action: onFinish)
                            .buttonStyle(.bordered)
                    }
                }
                .frame(maxWidth: 460)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VocabTheme.canvas)
        .onAppear { loadQuestions() }
        .onChange(of: pkModeRaw) { _, _ in loadQuestions() }
        .background(
            VocabKeyEventMonitor { event in
                let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                guard modifiers.isEmpty, !questions.isEmpty else { return false }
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
        )
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button(action: onFinish) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                    Text("返回")
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            HStack(spacing: 7) {
                Image(systemName: "bolt.horizontal")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(VocabTheme.warning)
                Text("形近词 PK")
                    .font(.system(size: 14, weight: .semibold))
            }

            HStack(spacing: 3) {
                ForEach(VocabPKMode.allCases) { mode in
                    let active = pkMode == mode
                    Button {
                        pkModeRaw = mode.rawValue
                    } label: {
                        Text(mode.title)
                            .font(.system(size: 11, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? VocabTheme.accent : .secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                active ? VocabTheme.accentSoft : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(mode.hint)
                }
            }
            .padding(2)
            .background(VocabTheme.surfaceMuted, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Spacer()

            scorePill(icon: "flame.fill", text: "连对 \(streak)", tint: VocabTheme.warning)
            scorePill(icon: "target", text: "准确率 \(accuracy)%", tint: VocabTheme.info)
            scorePill(icon: "number", text: "已答 \(totalAnswered)", tint: .secondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 11)
        .background(VocabTheme.surface)
    }

    private func scorePill(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9))
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(VocabTheme.surfaceMuted, in: Capsule())
    }

    private var content: some View {
        let question = questions[currentIndex]
        let currentPair = question.pair
        let targetDef = targetIsA ? currentPair.defA : currentPair.defB
        let targetPos = targetIsA ? currentPair.posA : currentPair.posB

        return VStack(spacing: 18) {
            Spacer(minLength: 4)

            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Image(systemName: question.origin.icon)
                            .font(.system(size: 9.5, weight: .bold))
                        Text(question.origin.label)
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(question.origin.tint)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(question.origin.tint.opacity(0.12), in: Capsule())

                    HStack(spacing: 5) {
                        Image(systemName: "questionmark.circle")
                            .font(.system(size: 10))
                        Text(question.isDynamicPair ? "词典动态形近配对 · 选出正确单词" : "选出符合释义的正确单词")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                }

                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    if !targetPos.isEmpty {
                        Text(targetPos)
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(VocabTheme.info)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(VocabTheme.info.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    Text(targetDef)
                        .font(.system(size: 25, weight: .bold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: 640)

            HStack(spacing: 14) {
                WorkbenchPKOptionCard(
                    keyLabel: "A",
                    shortcut: "1",
                    word: currentPair.wordA,
                    compareTo: currentPair.wordB,
                    isSelected: selectedOption == 0,
                    isTarget: targetIsA,
                    hasAnswered: selectedOption != nil
                ) { answer(choseA: true) }

                WorkbenchPKOptionCard(
                    keyLabel: "B",
                    shortcut: "2",
                    word: currentPair.wordB,
                    compareTo: currentPair.wordA,
                    isSelected: selectedOption == 1,
                    isTarget: !targetIsA,
                    hasAnswered: selectedOption != nil
                ) { answer(choseA: false) }
            }
            .frame(maxWidth: 700)

            if selectedOption != nil {
                analysis(currentPair)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            Spacer(minLength: 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 28)
        .animation(.easeOut(duration: 0.18), value: selectedOption)
    }

    private func analysis(_ currentPair: ConfusablePair) -> some View {
        let targetWord = targetIsA ? currentPair.wordA : currentPair.wordB
        let distractorWord = targetIsA ? currentPair.wordB : currentPair.wordA
        let distractorPos = targetIsA ? currentPair.posB : currentPair.posA
        let distractorDef = targetIsA ? currentPair.defB : currentPair.defA
        let distractorInVocab = capturedDistractorWord == distractorWord || db.fetchWord(by: distractorWord) != nil

        return VStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: isAnswerCorrect ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.system(size: 15))
                Text(isAnswerCorrect ? "辨析正确" : "看走眼了 · 已收入死磕区，稍后回炉")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                if !distractorInVocab {
                    Button {
                        captureDistractor(word: distractorWord, pos: distractorPos, def: distractorDef, confusedWith: targetWord)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus.circle")
                                .font(.system(size: 11, weight: .semibold))
                            Text("顺手收编 \(distractorWord)")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(VocabTheme.accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(VocabTheme.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else if capturedDistractorWord == distractorWord {
                    Text("✓ 已收编 \(distractorWord)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(VocabTheme.success)
                }
            }
            .foregroundStyle(isAnswerCorrect ? VocabTheme.success : VocabTheme.danger)

            HStack(spacing: 10) {
                meaningCard(
                    word: currentPair.wordA,
                    compareTo: currentPair.wordB,
                    pos: currentPair.posA,
                    definition: currentPair.defA,
                    tint: VocabTheme.danger
                )
                meaningCard(
                    word: currentPair.wordB,
                    compareTo: currentPair.wordA,
                    pos: currentPair.posB,
                    definition: currentPair.defB,
                    tint: VocabTheme.info
                )
            }

            if !currentPair.mnemonic.isEmpty {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "lightbulb.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(VocabTheme.warning)
                    Text(currentPair.mnemonic)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(VocabTheme.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            HStack(spacing: 6) {
                Button(action: nextPair) {
                    HStack(spacing: 6) {
                        Text("下一题")
                            .font(.system(size: 12, weight: .semibold))
                        VocabKeyCap(text: "Space / Enter")
                        Image(systemName: "arrow.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(VocabTheme.accent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(VocabHoverCardButtonStyle())
                Spacer()
            }
        }
        .frame(maxWidth: 700)
    }

    private func meaningCard(
        word: String,
        compareTo: String,
        pos: String,
        definition: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            VocabDiffHighlighterView(word: word, compareTo: compareTo, fontSize: 15, highlightColor: tint)
            Text([pos, definition].filter { !$0.isEmpty }.joined(separator: " "))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(VocabTheme.surfaceMuted, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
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
        let currentPair = question.pair
        let isCorrect = (choseA == targetIsA)
        db.recordPKResult(wordA: currentPair.wordA, wordB: currentPair.wordB, correct: isCorrect)

        if isCorrect {
            streak += 1
            totalCorrect += 1
        } else {
            streak = 0
            let wrongTarget = targetIsA ? currentPair.wordA : currentPair.wordB
            let wrongDef = targetIsA ? currentPair.defA : currentPair.defB
            let wrongPos = targetIsA ? currentPair.posA : currentPair.posB
            let confusedWith = targetIsA ? currentPair.wordB : currentPair.wordA
            db.insertOrEncounter(
                word: wrongTarget,
                pos: wrongPos,
                definition: wrongDef,
                customNote: "PK 混淆：与 \(confusedWith) 易混"
            )
            if !requeuedPairKeys.contains(question.pairKey) {
                requeuedPairKeys.insert(question.pairKey)
                let retryItem = VocabPKQuestion(
                    id: "\(question.pairKey)#requeue-\(totalAnswered)",
                    pair: currentPair,
                    pairKey: question.pairKey,
                    origin: .wrongRetry,
                    anchorWordLower: question.anchorWordLower,
                    isDynamicPair: question.isDynamicPair
                )
                let insertPos = min(currentIndex + 4, questions.count)
                questions.insert(retryItem, at: insertPos)
            }
        }

        let targetWord = targetIsA ? currentPair.wordA : currentPair.wordB
        VocabAudioService.shared.play(word: targetWord)
    }

    private func nextPair() {
        guard !questions.isEmpty else { return }
        withAnimation(.easeOut(duration: 0.16)) {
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
}

private struct WorkbenchPKOptionCard: View {
    let keyLabel: String
    let shortcut: String
    let word: String
    let compareTo: String
    let isSelected: Bool
    let isTarget: Bool
    let hasAnswered: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                HStack(spacing: 5) {
                    Text(keyLabel)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .background(VocabTheme.surfaceMuted, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    VocabKeyCap(text: shortcut)
                    Spacer()
                    if hasAnswered {
                        Image(systemName: isTarget ? "checkmark.circle.fill" : (isSelected ? "xmark.circle.fill" : "circle"))
                            .font(.system(size: 16))
                            .foregroundStyle(isTarget ? VocabTheme.success : (isSelected ? VocabTheme.danger : Color.secondary.opacity(0.3)))
                    }
                }

                if hasAnswered {
                    VocabDiffHighlighterView(
                        word: word,
                        compareTo: compareTo,
                        fontSize: 23,
                        highlightColor: isTarget ? VocabTheme.success : VocabTheme.danger
                    )
                } else {
                    Text(word)
                        .vocabWordFont(size: 24, weight: .bold)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 104)
            .background(backgroundColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(borderColor, lineWidth: isSelected || (hasAnswered && isTarget) ? 1.5 : 1)
            )
        }
        .buttonStyle(VocabHoverCardButtonStyle(scaleOnHover: 1.012))
        .disabled(hasAnswered)
    }

    private var backgroundColor: Color {
        if hasAnswered {
            if isTarget { return VocabTheme.success.opacity(0.10) }
            if isSelected { return VocabTheme.danger.opacity(0.10) }
        }
        return VocabTheme.surface
    }

    private var borderColor: Color {
        if hasAnswered {
            if isTarget { return VocabTheme.success }
            if isSelected { return VocabTheme.danger }
        }
        return VocabTheme.border
    }
}

// MARK: - 4. 遮挡速刷表

private enum VocabOcclusionMode: String, CaseIterable, Identifiable {
    case none = "全部显示"
    case hideChinese = "遮挡中文 · 看词想义"
    case hideEnglish = "遮挡英文 · 看义测词"

    var id: String { rawValue }
}

private struct VocabOcclusionTableView: View {
    @ObservedObject var db: VocabDatabaseManager
    var onFinish: () -> Void

    @State private var filterStubborn: Bool = false
    @State private var occlusionMode: VocabOcclusionMode = .hideChinese
    @State private var searchText: String = ""
    @State private var revealedRowIds: Set<Int64> = []
    @State private var exportSuccessMessage: String? = nil
    @State private var cursorWordId: Int64? = nil
    @State private var pendingDelete: WordItem? = nil
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: onFinish) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text("返回")
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                HStack(spacing: 7) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(VocabTheme.info)
                    Text("遮挡速刷表")
                        .font(.system(size: 14, weight: .semibold))
                    Text("\(filteredWords.count) 词")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Picker("", selection: $filterStubborn) {
                    Text("全部 (\(db.allUserWords.count))").tag(false)
                    Text("死磕区 (\(db.stubbornCount))").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 172)

                Picker("", selection: $occlusionMode) {
                    ForEach(VocabOcclusionMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 156)

                Button(action: exportVocabulary) {
                    HStack(spacing: 4) {
                        Image(systemName: "square.and.arrow.up")
                        Text("导出 Markdown")
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 11)
            .background(VocabTheme.surface)

            Rectangle()
                .fill(VocabTheme.border)
                .frame(height: 1)

            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("筛选词汇或释义…", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .focused($isSearchFocused)
                        .onSubmit { isSearchFocused = false }
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(width: 250)
                .background(VocabTheme.surfaceMuted, in: RoundedRectangle(cornerRadius: VocabTheme.radiusS, style: .continuous))

                Spacer()

                if let msg = exportSuccessMessage {
                    Text(msg)
                        .font(.system(size: 11))
                        .foregroundStyle(VocabTheme.success)
                }

                Button {
                    if revealedRowIds.count == filteredWords.count {
                        revealedRowIds.removeAll()
                    } else {
                        revealedRowIds = Set(filteredWords.map { $0.id })
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "eye")
                            .font(.system(size: 10))
                        Text(revealedRowIds.count == filteredWords.count ? "全部遮上" : "一键揭晓全部")
                            .font(.system(size: 11))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 9)

            if filteredWords.isEmpty {
                VocabEmptyStateView(
                    icon: "eye.slash",
                    title: "没有可速刷的词",
                    message: db.allUserWords.isEmpty
                        ? "词库还是空的，先速录或导入生词吧。"
                        : "当前筛选没有匹配的词，清除筛选或换个关键词。"
                ) {
                    Button("返回工作台", action: onFinish)
                        .buttonStyle(.bordered)
                        .tint(VocabTheme.accent)
                }
                .frame(maxWidth: 460)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        tableHeader
                        LazyVStack(spacing: 4) {
                            ForEach(filteredWords) { word in
                                occlusionRow(word)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VocabTheme.canvas)
        .background(
            VocabKeyEventMonitor(isEnabled: !isSearchFocused && pendingDelete == nil) { event in
                let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                guard modifiers.isEmpty else { return false }
                switch event.keyCode {
                case 126: // Up Arrow
                    moveCursor(by: -1)
                    return true
                case 125: // Down Arrow
                    moveCursor(by: 1)
                    return true
                case 49: // Space
                    revealCursor()
                    return true
                default:
                    return false
                }
            }
        )
        .alert(
            "删除生词？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            )
        ) {
            Button("删除", role: .destructive) {
                if let item = pendingDelete { db.deleteWord(id: item.id) }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text(pendingDelete.map { "将从词库中永久移除「\($0.word)」。" } ?? "")
        }
    }

    private func occlusionRow(_ word: WordItem) -> some View {
        let isRevealed = revealedRowIds.contains(word.id) || occlusionMode == .none

        return HStack(spacing: 12) {
            HStack(spacing: 3) {
                Image(systemName: word.state.icon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(VocabTheme.stateColor(word.state))
                if word.encounterCount > 1 {
                    Text("\(word.encounterCount)")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(VocabTheme.warning)
                }
            }
            .frame(width: 32, alignment: .leading)

            HStack(spacing: 5) {
                if occlusionMode == .hideEnglish && !isRevealed {
                    Text("••••••••")
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(.secondary.opacity(0.45))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(VocabTheme.surfaceMuted, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                } else {
                    Text(word.word)
                        .vocabWordFont(size: 14.5, weight: .bold)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !word.phonetic.isEmpty {
                        Text(word.phonetic)
                            .vocabPhoneticFont(size: 10.5)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Button {
                        VocabAudioService.shared.play(word: word.word)
                    } label: {
                        Image(systemName: "speaker.wave.2")
                            .font(.system(size: 9))
                            .foregroundStyle(VocabTheme.accent)
                    }
                    .buttonStyle(.plain)
                    .help("发音")
                }
            }
            .frame(width: 210, alignment: .leading)

            HStack(spacing: 6) {
                if occlusionMode == .hideChinese && !isRevealed {
                    Text("空格或点击揭晓")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary.opacity(0.55))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(VocabTheme.surfaceMuted, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                } else {
                    if !word.pos.isEmpty {
                        Text(word.pos)
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(VocabTheme.info)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(VocabTheme.info.opacity(0.12), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                    }
                    Text(word.definition)
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Group {
                if !word.customNote.isEmpty {
                    Text(word.customNote)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(width: 130, alignment: .leading)

            HStack(spacing: 9) {
                Button {
                    cursorWordId = word.id
                    toggleReveal(id: word.id)
                } label: {
                    Image(systemName: isRevealed ? "eye.slash" : "eye")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("切换遮挡")

                Button {
                    pendingDelete = word
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10))
                        .foregroundStyle(VocabTheme.danger.opacity(0.75))
                }
                .buttonStyle(.plain)
                .help("删除生词")
            }
            .frame(width: 52, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            cursorWordId == word.id ? VocabTheme.accentSoft : VocabTheme.surface,
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(cursorWordId == word.id ? VocabTheme.accent.opacity(0.35) : VocabTheme.border, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            cursorWordId = word.id
            revealedRowIds.insert(word.id)
        }
    }

    private var tableHeader: some View {
        HStack(spacing: 12) {
            Color.clear.frame(width: 32)
            Text("单词").frame(width: 210, alignment: .leading)
            Text("释义").frame(maxWidth: .infinity, alignment: .leading)
            Text("笔记").frame(width: 130, alignment: .leading)
            Color.clear.frame(width: 52)
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 30)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    private var filteredWords: [WordItem] {
        var list = db.allUserWords
        if filterStubborn { list = list.filter { $0.isStubborn } }
        if !searchText.isEmpty {
            let q = searchText.lowercased()
            list = list.filter {
                $0.word.lowercased().contains(q) ||
                $0.definition.lowercased().contains(q) ||
                $0.customNote.lowercased().contains(q)
            }
        }
        return list
    }

    private func toggleReveal(id: Int64) {
        if revealedRowIds.contains(id) {
            revealedRowIds.remove(id)
        } else {
            revealedRowIds.insert(id)
        }
    }

    private func moveCursor(by delta: Int) {
        let words = filteredWords
        guard !words.isEmpty else { return }
        let currentIndex = cursorWordId.flatMap { id in words.firstIndex(where: { $0.id == id }) }
        let base = currentIndex ?? (delta > 0 ? -1 : words.count)
        let next = max(0, min(words.count - 1, base + delta))
        cursorWordId = words[next].id
    }

    private func revealCursor() {
        let words = filteredWords
        guard !words.isEmpty else { return }
        let target: WordItem
        if let currentId = cursorWordId,
           let word = words.first(where: { $0.id == currentId }) {
            target = word
        } else {
            target = words[0]
            cursorWordId = target.id
        }
        toggleReveal(id: target.id)
    }

    private func markdownCell(_ text: String) -> String {
        text
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\n", with: "<br>")
    }

    private func exportVocabulary() {
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        savePanel.nameFieldStringValue = "生词复习表_\(ISO8601DateFormatter().string(from: Date()).prefix(10)).md"

        if savePanel.runModal() == .OK, let url = savePanel.url {
            let words = filteredWords
            var content = "# 硬骨头生词复习表\n\n"
            content += "导出时间: \(Date())\n"
            content += "导出词数: \(words.count) | 死磕区词数: \(words.filter { $0.isStubborn }.count)\n\n"
            content += "| 状态 | 单词 | 音标 | 词性 | 中文释义 | 重逢/错误次数 | 个人笔记 |\n"
            content += "| :--- | :--- | :--- | :--- | :--- | :--- | :--- |\n"

            for w in words {
                content += "| \(w.state.title) | **\(markdownCell(w.word))** | \(markdownCell(w.phonetic)) | \(markdownCell(w.pos)) | \(markdownCell(w.definition)) | 栽了\(w.encounterCount)次 / 错\(w.lapseCount)次 | \(markdownCell(w.customNote)) |\n"
            }

            try? content.write(to: url, atomically: true, encoding: .utf8)
            exportSuccessMessage = "✅ 成功导出到 \(url.lastPathComponent)！"
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                exportSuccessMessage = nil
            }
        }
    }
}

// MARK: - 5. 设置与备份

private struct VocabSettingsView: View {
    @ObservedObject var db: VocabDatabaseManager
    var onAppearanceChanged: () -> Void

    @AppStorage(VocabWorkbenchController.themeKey) private var isDarkMode: Bool = true
    @AppStorage(VocabWordFontStyle.defaultsKey) private var wordFontRaw: String = VocabWordFontStyle.rounded.rawValue
    @AppStorage(VocabDatabaseManager.dailyNewLimitKey) private var dailyNewLimit: Int = 20
    @AppStorage(VocabAudioService.accentKey) private var audioAccent: String = "us"
    @AppStorage(OverlayPlacement.quickCaptureCenteredKey) private var quickCaptureCentered: Bool = true
    @AppStorage(OverlayPlacement.translateCenteredKey) private var translateCentered: Bool = true
    @AppStorage(OverlayPlacement.sessionCenteredKey) private var sessionCentered: Bool = true

    @State private var dataMessage: String? = nil
    @State private var dataMessageIsError = false
    @State private var pendingRestoreURL: URL? = nil
    @State private var pendingRestoreIsDatabase = false

    private let shortcuts: [(String, String)] = [
        ("⌥ Space", "全局呼出极速录词"),
        ("↵ / ⌘↵", "保存并关闭速录窗"),
        ("Tab", "展开 / 收起笔记"),
        ("⌘R", "播放发音"),
        ("Esc", "关闭速录 / 闪卡 / PK"),
        ("Space", "闪卡翻面"),
        ("1 / 2 / 3 / 4", "忘了 / 模糊 / 认识 / 太熟"),
        ("R / E", "发音 / 编辑笔记"),
        ("⌘Z", "撤销上一次评分"),
        ("1 / 2 · Space", "PK 选 A / 选 B · 下一题"),
        ("↑ / ↓ · Space", "遮挡表移行 · 揭晓"),
    ]

    var body: some View {
        Form {
            Section("工作台外观与字体") {
                Picker("主题", selection: $isDarkMode) {
                    Text("深色").tag(true)
                    Text("浅色").tag(false)
                }
                .pickerStyle(.segmented)
                .onChange(of: isDarkMode) { _, _ in onAppearanceChanged() }

                Picker("单词字体", selection: $wordFontRaw) {
                    ForEach(VocabWordFontStyle.allCases) { style in
                        Text(style.title).tag(style.rawValue)
                    }
                }
                .pickerStyle(.segmented)

                HStack(spacing: 8) {
                    Text("预览")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("compromise")
                        .vocabWordFont(size: 17, weight: .bold)
                    Text("/ˈkɒmprəmaɪz/")
                        .vocabPhoneticFont(size: 12)
                        .foregroundStyle(.secondary)
                }

                Text("主题仅作用于独立生词工作台；单词字体同步生效于刘海闪卡、形近词 PK、极速录词与工作台。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("弹层显示位置") {
                Toggle("极速录词使用屏幕居中浮窗", isOn: Binding(
                    get: { quickCaptureCentered },
                    set: { OverlayPlacement.setCentered($0, for: .quickCapture) }
                ))
                Toggle("翻译面板使用屏幕居中浮窗", isOn: Binding(
                    get: { translateCentered },
                    set: { OverlayPlacement.setCentered($0, for: .translate) }
                ))
                Toggle("会话管理使用屏幕居中浮窗", isOn: Binding(
                    get: { sessionCentered },
                    set: { OverlayPlacement.setCentered($0, for: .sessionManager) }
                ))
                Text("关闭对应开关后，功能将立刻切换回灵动岛刘海内展开。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("复习与发音") {
                Stepper(value: $dailyNewLimit, in: 0...100, step: 5) {
                    LabeledContent("每日新词上限") {
                        Text("\(dailyNewLimit) 个")
                            .foregroundStyle(.secondary)
                    }
                }
                Picker("发音口音", selection: $audioAccent) {
                    Text("美音").tag("us")
                    Text("英音").tag("uk")
                }
                .pickerStyle(.segmented)
                Text("新词上限只影响到期复习队列，自由复习不受限制。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("快捷键") {
                ForEach(Array(shortcuts.enumerated()), id: \.offset) { _, item in
                    LabeledContent(item.0) {
                        Text(item.1)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("数据存储") {
                LabeledContent("生词数据库") {
                    Button("在 Finder 中显示") {
                        NSWorkspace.shared.open(db.userDatabaseURL.deletingLastPathComponent())
                    }
                }
                Text("所有生词、复习日志与离线音频缓存均保存在本机。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("备份与恢复") {
                HStack {
                    Button("导出 JSON 备份") { exportJSONBackup() }
                    Button("导出 SQLite 快照") { exportDatabaseSnapshot() }
                }
                HStack {
                    Button("从 JSON 恢复…") { chooseRestore(isDatabase: false) }
                    Button("从 SQLite 快照恢复…") { chooseRestore(isDatabase: true) }
                }
                Text("恢复会替换当前全部生词与复习记录，建议先导出备份。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("迁移与词表导入") {
                HStack {
                    Button("导出 CSV") { exportCSV() }
                    Button("导出 Anki (TSV)") { exportAnki() }
                    Button("导入 CSV / TSV / 词表…") { importWordList() }
                }
                Text("导入支持每行一个词，或「word, definition」，也支持本工作台导出的 CSV。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let dataMessage {
                Section {
                    Text(dataMessage)
                        .font(.caption)
                        .foregroundStyle(dataMessageIsError ? .red : .green)
                        .textSelection(.enabled)
                }
            }

            Section("关于词典与开源许可") {
                Text("硬骨头词卡 — 专治屡背屡忘、形近易混与同根派生。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("内置离线词库 \(db.dictionaryWordCount()) 词，含 ECDICT 子集（MIT License）。形近辨析题库 \(db.curatedConfusables.count) 对。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("ECDICT License: MIT License — Copyright (c) skywind3000/ECDICT. 本应用离线词库仅包含释义与派生索引，所有个人学习记录均保存在本机。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(VocabTheme.canvas)
        .alert(
            "恢复备份？",
            isPresented: Binding(
                get: { pendingRestoreURL != nil },
                set: { if !$0 { pendingRestoreURL = nil } }
            )
        ) {
            Button("恢复", role: .destructive) { performPendingRestore() }
            Button("取消", role: .cancel) { pendingRestoreURL = nil }
        } message: {
            Text(pendingRestoreIsDatabase
                 ? "当前生词库将被所选数据库快照完整替换。"
                 : "当前生词库与复习记录将被所选 JSON 备份完整替换。")
        }
    }

    private var dateStamp: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return formatter.string(from: Date())
    }

    private func runSavePanel(name: String, types: [UTType], handler: (URL) -> Void) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = types
        panel.nameFieldStringValue = name
        if panel.runModal() == .OK, let url = panel.url {
            handler(url)
        }
    }

    private func runOpenPanel(types: [UTType], handler: (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            handler(url)
        }
    }

    private func setMessage(_ text: String, isError: Bool = false) {
        dataMessage = text
        dataMessageIsError = isError
    }

    private func exportJSONBackup() {
        runSavePanel(name: "硬骨头词卡备份-\(dateStamp).json", types: [.json]) { url in
            do {
                try db.exportBackupJSON(to: url)
                setMessage("✅ JSON 备份已导出：\(url.lastPathComponent)")
            } catch {
                setMessage("导出失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func exportDatabaseSnapshot() {
        runSavePanel(
            name: "user_vocab-\(dateStamp).sqlite3",
            types: [UTType(filenameExtension: "sqlite3") ?? .data]
        ) { url in
            do {
                try db.exportSQLiteSnapshot(to: url)
                setMessage("✅ 数据库快照已导出：\(url.lastPathComponent)")
            } catch {
                setMessage("导出失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func exportCSV() {
        runSavePanel(name: "硬骨头词卡-\(dateStamp).csv", types: [.commaSeparatedText]) { url in
            do {
                try db.exportCSV(to: url)
                setMessage("✅ CSV 已导出：\(url.lastPathComponent)")
            } catch {
                setMessage("导出失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func exportAnki() {
        runSavePanel(name: "硬骨头词卡-Anki-\(dateStamp).txt", types: [.plainText]) { url in
            do {
                try db.exportAnkiTSV(to: url)
                setMessage("✅ Anki 导入文件已导出（制表符分隔，正面 / 背面）")
            } catch {
                setMessage("导出失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func chooseRestore(isDatabase: Bool) {
        let types: [UTType] = isDatabase
            ? [UTType(filenameExtension: "sqlite3") ?? .data, .data]
            : [.json]
        runOpenPanel(types: types) { url in
            pendingRestoreIsDatabase = isDatabase
            pendingRestoreURL = url
        }
    }

    private func performPendingRestore() {
        guard let url = pendingRestoreURL else { return }
        do {
            if pendingRestoreIsDatabase {
                try db.restoreSQLiteSnapshot(from: url)
            } else {
                try db.importBackupJSON(from: url)
            }
            setMessage("✅ 已恢复：\(url.lastPathComponent)（\(db.allUserWords.count) 个词）")
        } catch {
            setMessage("恢复失败：\(error.localizedDescription)", isError: true)
        }
        pendingRestoreURL = nil
    }

    private func importWordList() {
        let types: [UTType] = [
            .commaSeparatedText,
            .plainText,
            UTType(filenameExtension: "tsv") ?? .plainText,
        ]
        runOpenPanel(types: types) { url in
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                setMessage("无法读取文件（请使用 UTF-8 文本）", isError: true)
                return
            }

            let lines = text.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else {
                setMessage("文件里没有可导入的内容", isError: true)
                return
            }

            let useTab = lines[0].contains("\t")
            var inserted = 0
            var updated = 0

            for (index, line) in lines.enumerated() {
                let fields = useTab
                    ? line.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    : Self.parseCSVLine(line).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                guard let word = fields.first, !word.isEmpty else { continue }
                if index == 0 && (word.lowercased() == "word" || word == "单词") { continue }

                func field(_ i: Int) -> String { i < fields.count ? fields[i] : "" }

                var phonetic = ""
                var pos = ""
                var definition = ""
                var note = ""
                var tags = "词表导入"
                if fields.count >= 5 {
                    phonetic = field(1)
                    pos = field(2)
                    definition = field(3)
                    note = field(4)
                    if fields.count >= 6, !field(5).isEmpty {
                        tags = field(5)
                    }
                } else if fields.count >= 2 {
                    definition = field(1)
                }

                let wasNew = db.importWord(
                    word: word,
                    phonetic: phonetic,
                    pos: pos,
                    definition: definition,
                    customNote: note,
                    tags: tags,
                    reload: false
                )
                if wasNew { inserted += 1 } else { updated += 1 }
            }

            db.reloadAllData()
            setMessage("导入完成：新增 \(inserted)，合并 \(updated)")

            if db.allUserWords.contains(where: {
                $0.definition.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) {
                setMessage("导入完成：新增 \(inserted)，合并 \(updated)；正在补全空白释义…")
                VocabDictionaryLookup.shared.healMissingDefinitions(on: db) { healed in
                    setMessage("导入完成：新增 \(inserted)，合并 \(updated)，补全释义 \(healed) 个")
                }
            }
        }
    }

    private static func parseCSVLine(_ line: String) -> [String] {
        let characters = Array(line)
        var fields: [String] = []
        var current = ""
        var inQuotes = false
        var index = 0

        while index < characters.count {
            let char = characters[index]
            if char == "\"" {
                if inQuotes, index + 1 < characters.count, characters[index + 1] == "\"" {
                    current.append("\"")
                    index += 2
                    continue
                }
                inQuotes.toggle()
            } else if char == ",", !inQuotes {
                fields.append(current)
                current = ""
            } else {
                current.append(char)
            }
            index += 1
        }
        fields.append(current)
        return fields
    }
}
