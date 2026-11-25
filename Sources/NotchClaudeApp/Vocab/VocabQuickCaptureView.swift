import AppKit
import SwiftUI

/// Spotlight / 刘海内 共用的暗色玻璃极速录词视图。
struct VocabQuickCaptureView: View {
    @ObservedObject var db: VocabDatabaseManager
    var draft: VocabQuickCaptureDraft? = nil
    var latestTranslationContext: (() -> String?)? = nil
    var onOpenWorkbench: (() -> Void)? = nil
    var onDismiss: () -> Void

    @AppStorage(OverlayPlacement.quickCaptureCenteredKey) private var quickCaptureCentered = true

    @State private var inputWord: String = ""
    @State private var customNote: String = ""
    @State private var showNoteField: Bool = false
    @State private var lookupResult: DictionaryEntry? = nil
    @State private var resolvedWord: String? = nil
    @State private var existingItem: WordItem? = nil
    @State private var isLoadingDefinition: Bool = false
    @State private var isSavedToast: Bool = false
    @State private var savedMessage: String = ""
    @State private var pendingLookup: DispatchWorkItem? = nil
    @State private var suggestions: [DictionaryPrefixMatch] = []
    @State private var manualDefinition: String = ""
    @State private var showManualDefinition: Bool = false
    @State private var cachedTranslationContext: String? = nil
    @FocusState private var focusedField: FocusField?

    private enum FocusField: Hashable {
        case word
        case note
        case manual
    }

    @MainActor
    init(
        db: VocabDatabaseManager? = nil,
        draft: VocabQuickCaptureDraft? = nil,
        latestTranslationContext: (() -> String?)? = nil,
        onOpenWorkbench: (() -> Void)? = nil,
        onDismiss: @escaping () -> Void
    ) {
        self.db = db ?? .shared
        self.draft = draft
        self.latestTranslationContext = latestTranslationContext
        self.onOpenWorkbench = onOpenWorkbench
        self.onDismiss = onDismiss
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            Rectangle()
                .fill(.white.opacity(0.08))
                .frame(height: 1)

            inputRow

            ScrollView {
                VStack(spacing: 8) {
                    if let existing = existingItem {
                        reEncounterBanner(existing)
                    }

                    if isLoadingDefinition && lookupResult == nil {
                        loadingRow
                    }

                    if let res = lookupResult {
                        resultCard(res)
                    } else if !trimmedInput.isEmpty && !isLoadingDefinition {
                        if !suggestions.isEmpty {
                            suggestionList
                        }
                        manualDefinitionEditor
                    }

                    if trimmedInput.isEmpty && !showNoteField {
                        recentStubbornStrip
                    }

                    if showNoteField || !customNote.isEmpty {
                        noteEditor
                    }
                }
                .padding(.bottom, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Rectangle()
                .fill(.white.opacity(0.08))
                .frame(height: 1)

            bottomBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            cachedTranslationContext = normalizedTranslationContext()
            if let draft, !draft.inputWord.isEmpty || !draft.customNote.isEmpty {
                inputWord = draft.inputWord
                customNote = draft.customNote
                showNoteField = draft.showNoteField
                if !draft.inputWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    scheduleLookup(for: draft.inputWord)
                }
            }
            DispatchQueue.main.async {
                focusedField = .word
            }
        }
        .onChange(of: customNote) { _, newValue in
            draft?.customNote = newValue
        }
        .onChange(of: showNoteField) { _, newValue in
            draft?.showNoteField = newValue
        }
        .onDisappear {
            pendingLookup?.cancel()
        }
        .background(
            VocabKeyEventMonitor { event in
                let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                // ⌘R 发音
                if modifiers == [.command], event.charactersIgnoringModifiers?.lowercased() == "r" {
                    if !trimmedInput.isEmpty {
                        VocabAudioService.shared.play(word: resolvedWord ?? trimmedInput)
                        return true
                    }
                    return false
                }
                // ⌘↩ 保存入库（光标在笔记框时也能一键提交）
                if modifiers == [.command], event.keyCode == 36 || event.keyCode == 76 {
                    if !trimmedInput.isEmpty {
                        saveAndClose()
                        return true
                    }
                    return false
                }
                guard modifiers.isEmpty else { return false }
                switch event.keyCode {
                case 48: // Tab 切换笔记区
                    toggleNoteField()
                    return true
                case 53: // Esc 关闭
                    onDismiss()
                    return true
                default:
                    return false
                }
            }
        )
    }

    // MARK: - 顶栏

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(VocabAccent)
            Text("极速录词")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))

            Text("↵ 保存 · Tab 笔记 · ⌘R 发音")
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.42))
                .lineLimit(1)

            Spacer(minLength: 4)

            Button {
                draft?.inputWord = inputWord
                draft?.customNote = customNote
                draft?.showNoteField = showNoteField
                OverlayPlacement.setCentered(!quickCaptureCentered, for: .quickCapture)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: quickCaptureCentered ? "macwindow" : "menubar.dock.rectangle")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(quickCaptureCentered ? "居中浮窗" : "刘海内")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(quickCaptureCentered ? VocabAccent : .white.opacity(0.68))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    quickCaptureCentered ? VocabAccent.opacity(0.16) : .white.opacity(0.08),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .help(quickCaptureCentered ? "立即切换到刘海内展开" : "立即切换到屏幕居中浮窗")

            Button {
                onDismiss()
                if let onOpenWorkbench {
                    onOpenWorkbench()
                } else {
                    NotificationCenter.default.post(name: .notchOpenVocabWorkbench, object: nil)
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "rectangle.grid.2x2")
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
            .help("打开独立生词工作台")

            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .buttonStyle(.plain)
            .help("关闭 (Esc)")
        }
        .padding(.horizontal, 16)
        .padding(.top, 11)
        .padding(.bottom, 9)
    }

    // MARK: - 主输入行

    private var inputRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))

            TextField("", text: $inputWord, prompt: Text("敲入新词或顽固词…").foregroundStyle(.white.opacity(0.36)))
                .textFieldStyle(.plain)
                .font(.system(size: 20, weight: .semibold, design: .serif))
                .foregroundStyle(.white)
                .focused($focusedField, equals: .word)
                .onSubmit { saveAndClose() }
                .onChange(of: inputWord) { _, newValue in
                    draft?.inputWord = newValue
                    scheduleLookup(for: newValue)
                }

            if !trimmedInput.isEmpty {
                Button {
                    VocabAudioService.shared.play(word: resolvedWord ?? trimmedInput)
                } label: {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(VocabAccent)
                        .frame(width: 26, height: 26)
                        .background(VocabAccent.opacity(0.16), in: Circle())
                }
                .buttonStyle(.plain)
                .help("发音 (⌘R)")

                Button(action: clearInput) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.42))
                }
                .buttonStyle(.plain)
                .help("清空")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    // MARK: - 重逢警告横幅

    private func reEncounterBanner(_ existing: WordItem) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "flame.fill")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(VocabAccent)
            Text("🔥 这是你第 \(existing.encounterCount + 1) 次栽在它手里！已归入【死磕区】并置顶复习")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(VocabAccent)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(VocabAccent.opacity(0.15), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(VocabAccent.opacity(0.35), lineWidth: 1)
        )
        .padding(.horizontal, 16)
    }

    // MARK: - 查询中

    // 空输入时展示最近顽固词 / 到期词，消除大块空白，点一下即可复查或听发音。
    @ViewBuilder
    private var recentStubbornStrip: some View {
        let preview = Array((db.allUserWords.filter(\.isStubborn) + db.dueWords)
            .reduce(into: [WordItem]()) { acc, item in
                if !acc.contains(where: { $0.id == item.id }) { acc.append(item) }
            }
            .prefix(4))
        if !preview.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.orange)
                    Text("近期顽固词 · 点击复查")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                    Spacer()
                    Text("词库 \(db.allUserWords.count) 词 · 待背 \(db.dueCount)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.36))
                }
                VStack(spacing: 4) {
                    ForEach(preview) { item in
                        Button {
                            inputWord = item.word
                            VocabAudioService.shared.play(word: item.word)
                            focusedField = .word
                        } label: {
                            HStack(spacing: 8) {
                                Text(item.word)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.9))
                                if !item.pos.isEmpty {
                                    Text(item.pos)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(VocabAccent.opacity(0.85))
                                }
                                Text(item.definition.isEmpty ? "待补全释义" : item.definition)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.white.opacity(0.55))
                                    .lineLimit(1)
                                Spacer()
                                if item.encounterCount > 1 {
                                    Text("×\(item.encounterCount)")
                                        .font(.system(size: 10, weight: .bold, design: .rounded))
                                        .foregroundStyle(.orange.opacity(0.9))
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
    }

    private var loadingRow: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.75)
            Text("正在补全音标与释义…")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.58))
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    // MARK: - 释义与派生卡片

    private func resultCard(_ res: DictionaryEntry) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(res.word)
                    .font(.system(size: 16, weight: .bold, design: .serif))
                    .foregroundStyle(.white)
                if !res.phonetic.isEmpty {
                    Text(res.phonetic)
                        .font(.system(size: 12, design: .serif))
                        .foregroundStyle(.white.opacity(0.62))
                }
                if !res.pos.isEmpty {
                    Text(res.pos)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.teal)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.teal.opacity(0.20), in: RoundedRectangle(cornerRadius: 4))
                }
                if let resolvedWord,
                   resolvedWord.compare(trimmedInput, options: .caseInsensitive) != .orderedSame {
                    Text("已还原原型")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(VocabAccent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(VocabAccent.opacity(0.20), in: RoundedRectangle(cornerRadius: 4))
                }
                Spacer()
                if res.online {
                    Text("在线补全")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }

            Text(res.definition)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.92))
                .fixedSize(horizontal: false, vertical: true)

            if !res.collocations.isEmpty {
                Text(res.collocations)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.58))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !res.derivatives.isEmpty {
                Rectangle()
                    .fill(.white.opacity(0.08))
                    .frame(height: 1)
                    .padding(.vertical, 2)
                VocabDerivativeFamilyView(derivatives: res.derivatives, db: db, darkGlass: true)
            }
        }
        .padding(11)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(.white.opacity(0.10), lineWidth: 1)
        )
        .padding(.horizontal, 16)
    }

    // MARK: - 前缀拼写候选

    private var suggestionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("词典候选")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
                .padding(.horizontal, 10)
                .padding(.top, 6)
                .padding(.bottom, 3)

            ForEach(suggestions) { suggestion in
                Button {
                    inputWord = suggestion.word
                    DispatchQueue.main.async { focusedField = .word }
                } label: {
                    HStack(spacing: 7) {
                        Text(suggestion.word)
                            .font(.system(size: 13, weight: .semibold, design: .serif))
                            .foregroundStyle(.white)
                        if !suggestion.pos.isEmpty {
                            Text(suggestion.pos)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.teal)
                        }
                        Text(suggestion.definition)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.62))
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "arrow.up.left")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.white.opacity(0.42))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.bottom, 4)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .padding(.horizontal, 16)
    }

    // MARK: - 手动释义折叠区

    private var manualDefinitionEditor: some View {
        DisclosureGroup(isExpanded: $showManualDefinition) {
            TextEditor(text: $manualDefinition)
                .font(.system(size: 12))
                .foregroundStyle(.white)
                .scrollContentBackground(.hidden)
                .focused($focusedField, equals: .manual)
                .frame(height: 46)
                .padding(5)
                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(.white.opacity(0.12), lineWidth: 1)
                )
        } label: {
            Label("未查到释义？手动填写", systemImage: "square.and.pencil")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.62))
        }
        .padding(.horizontal, 16)
        .onChange(of: showManualDefinition) { _, expanded in
            if expanded {
                DispatchQueue.main.async { focusedField = .manual }
            }
        }
    }

    // MARK: - 笔记区（支持一键带入最近翻译语境）

    private var noteEditor: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("语境例句 / 易错笔记")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                Spacer()
                if let ctx = cachedTranslationContext {
                    Button {
                        applyTranslationContext(ctx)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "text.badge.plus")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("填入最近翻译")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(.teal)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Color.teal.opacity(0.18), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(ctx)
                }
            }

            ZStack(alignment: .topLeading) {
                if customNote.isEmpty {
                    Text("例：读文档遇到，容易和 considerable 弄混")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.32))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 6)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $customNote)
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .scrollContentBackground(.hidden)
                    .focused($focusedField, equals: .note)
                    .padding(2)
            }
            .frame(height: 54)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(.white.opacity(0.12), lineWidth: 1)
            )
        }
        .padding(.horizontal, 16)
    }

    // MARK: - 底栏

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button(action: toggleNoteField) {
                HStack(spacing: 4) {
                    Image(systemName: showNoteField ? "chevron.up.circle" : "square.and.pencil")
                    Text(showNoteField ? "收起笔记" : "笔记")
                    VocabKeyCap(text: "Tab", darkGlass: true)
                }
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.66))
            }
            .buttonStyle(.plain)

            if !showNoteField, let ctx = cachedTranslationContext {
                Button {
                    applyTranslationContext(ctx)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "character.bubble")
                            .font(.system(size: 10))
                        Text("填入最近翻译")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(.teal)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Color.teal.opacity(0.16), in: Capsule())
                }
                .buttonStyle(.plain)
                .help(ctx)
            }

            Spacer()

            if isSavedToast {
                Text(savedMessage)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.green)
                    .transition(.opacity)
            }

            Button(action: saveAndClose) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.right.circle.fill")
                    Text("保存入库")
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 5.5)
                .background(
                    trimmedInput.isEmpty ? VocabAccent.opacity(0.35) : VocabAccent,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(trimmedInput.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(.white.opacity(0.04))
    }

    // MARK: - 逻辑

    private var trimmedInput: String {
        inputWord.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func normalizedTranslationContext() -> String? {
        guard let raw = latestTranslationContext?()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    private func applyTranslationContext(_ context: String) {
        let trimmed = customNote.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            customNote = context
        } else if !trimmed.contains(context) {
            customNote = trimmed + "\n" + context
        }
        if !showNoteField {
            withAnimation(.easeOut(duration: 0.14)) {
                showNoteField = true
            }
        }
        DispatchQueue.main.async { focusedField = .note }
    }

    private func toggleNoteField() {
        withAnimation(.easeOut(duration: 0.14)) {
            showNoteField.toggle()
        }
        let target: FocusField = showNoteField ? .note : .word
        DispatchQueue.main.async { focusedField = target }
    }

    private func clearInput() {
        pendingLookup?.cancel()
        draft?.reset()
        inputWord = ""
        lookupResult = nil
        resolvedWord = nil
        existingItem = nil
        isLoadingDefinition = false
        customNote = ""
        showNoteField = false
        suggestions = []
        manualDefinition = ""
        showManualDefinition = false
        focusedField = .word
    }

    private func scheduleLookup(for raw: String) {
        pendingLookup?.cancel()
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            lookupResult = nil
            resolvedWord = nil
            existingItem = nil
            isLoadingDefinition = false
            suggestions = []
            manualDefinition = ""
            showManualDefinition = false
            return
        }

        // 先按原始拼写即时检查重逢，毫秒级弹出死磕区警示。
        existingItem = db.fetchWord(by: clean)
        resolvedWord = nil
        suggestions = []
        manualDefinition = ""
        showManualDefinition = false
        isLoadingDefinition = true

        let work = DispatchWorkItem { [clean] in
            performLookup(clean: clean)
        }
        pendingLookup = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func performLookup(clean: String) {
        guard trimmedInput.compare(clean, options: .caseInsensitive) == .orderedSame else { return }
        VocabDictionaryLookup.shared.lookup(word: clean, db: db) { result in
            guard trimmedInput.compare(clean, options: .caseInsensitive) == .orderedSame else { return }
            lookupResult = result
            resolvedWord = result?.word
            isLoadingDefinition = false
            if let resolved = result?.word {
                existingItem = db.fetchWord(by: resolved) ?? db.fetchWord(by: clean)
                suggestions = []
            } else {
                existingItem = db.fetchWord(by: clean)
                suggestions = LocalDictionary.searchPrefix(clean, limit: 6)
            }
        }
    }

    private func saveAndClose() {
        let clean = trimmedInput
        guard !clean.isEmpty else { return }

        // 若防抖查词还没完成就回车，立刻同步查一次本地词典还原原型。
        let immediateResult = lookupResult ?? db.lookupDictionary(word: clean)
        let manual = manualDefinition.trimmingCharacters(in: .whitespacesAndNewlines)
        let definition = immediateResult?.definition ?? manual
        let saveWord = (resolvedWord ?? immediateResult?.word ?? clean)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let (savedItem, wasExisting) = db.insertOrEncounter(
            word: saveWord,
            phonetic: immediateResult?.phonetic ?? "",
            pos: immediateResult?.pos ?? "",
            definition: definition,
            customNote: customNote,
            tags: "生词"
        )

        if savedItem.definition.isEmpty {
            VocabDictionaryLookup.shared.lookup(word: saveWord, db: db) { result in
                guard let res = result, !res.definition.isEmpty else { return }
                db.updateWordDefinition(
                    id: savedItem.id,
                    phonetic: res.phonetic,
                    pos: res.pos,
                    definition: res.definition
                )
            }
        }

        if wasExisting {
            savedMessage = "🔥 重逢权重已提升"
        } else if saveWord.compare(clean, options: .caseInsensitive) != .orderedSame {
            savedMessage = "✅ 已按原型 \(saveWord) 入库"
        } else {
            savedMessage = "✅ 已捕获"
        }

        withAnimation { isSavedToast = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            pendingLookup?.cancel()
            draft?.reset()
            inputWord = ""
            customNote = ""
            showNoteField = false
            lookupResult = nil
            resolvedWord = nil
            existingItem = nil
            isLoadingDefinition = false
            suggestions = []
            manualDefinition = ""
            showManualDefinition = false
            isSavedToast = false
            onDismiss()
        }
    }
}
