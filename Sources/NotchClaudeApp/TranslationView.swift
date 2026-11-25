import SwiftUI
#if canImport(Translation)
import Translation
#endif

// 翻译组件与翻译模式共用的语义色：青色只点信号（图标、精翻按钮、选中态）。
private let translateTint = Color.teal

// MARK: - 翻译模式（展开面板整块）

struct TranslationView: View {
    @ObservedObject var provider: TranslationProvider
    @ObservedObject private var vocab = VocabDatabaseManager.shared
    @AppStorage(OverlayPlacement.translateCenteredKey) private var translateCentered = true
    let focusInputOnAppear: Bool
    let onClose: () -> Void

    enum Page { case main, history, settings }
    @State private var page: Page

    init(provider: TranslationProvider, focusInputOnAppear: Bool, startPage: Page = .main, onClose: @escaping () -> Void) {
        self.provider = provider
        self.focusInputOnAppear = focusInputOnAppear
        self.onClose = onClose
        _page = State(initialValue: startPage)
    }
    @State private var liveTranslate: DispatchWorkItem?
    @State private var downloadPair: LanguagePair?
    @State private var keyDraft = ""
    @State private var hovered: String?
    @State private var focusToken = 0
    @State private var hasTyped = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            switch page {
            case .main: mainPage
            case .history: historyPage
            case .settings: settingsPage
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(LanguagePackDownloader(pair: downloadPair) { error, translated in
            downloadPair = nil
            provider.languagePackFinished(error: error, translated: translated)
        })
        .onChange(of: provider.downloadRequest) { request in
            if let request { downloadPair = request }
        }
        .onAppear {
            if focusInputOnAppear { focusToken += 1 }
        }
        .animation(.easeOut(duration: 0.12), value: hovered)
    }

    // MARK: - 顶栏

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "character.bubble.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(translateTint)
            Text("翻译")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
            languageMenu
            if let note = provider.statusNote {
                Text(note)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.green)
                    .transition(.opacity)
            }
            Spacer()
            Button {
                if page == .settings { saveKeyDraft() }
                OverlayPlacement.setCentered(!translateCentered, for: .translate, translateStartPage: page)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: translateCentered ? "macwindow" : "menubar.dock.rectangle")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(translateCentered ? "居中浮窗" : "刘海内")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(translateCentered ? translateTint : .white.opacity(0.68))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    (translateCentered ? translateTint.opacity(0.16) : .white.opacity(0.08)),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .help(translateCentered ? "立即切换到刘海内展开" : "立即切换到屏幕居中浮窗")
            headerButton("clock.arrow.circlepath", id: "history", active: page == .history) {
                page = page == .history ? .main : .history
            }
            headerButton("gearshape.fill", id: "settings", active: page == .settings) {
                if page == .settings { saveKeyDraft() } else { keyDraft = KeychainStore.get(provider.openAIPresetID) ?? "" }
                page = page == .settings ? .main : .settings
            }
            Button(action: close) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.56))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
        }
    }

    // 「自动 → 目标语言」：原文语言自动检测，目标语言可切换并记住。
    private var languageMenu: some View {
        Menu {
            Section("原文") {
                Button(action: { pickSource(nil) }) {
                    Text(provider.sourceOverride == nil ? "✓ 自动检测" : "自动检测")
                }
                ForEach(TranslateLanguage.allCases) { lang in
                    Button(action: { pickSource(lang) }) {
                        Text(lang == provider.sourceOverride ? "✓ \(lang.displayName)" : lang.displayName)
                    }
                }
            }
            Section("译成") {
                ForEach(TranslateLanguage.allCases) { lang in
                    Button(action: {
                        provider.target = lang
                        provider.translate(allowAutoRefine: false)
                    }) {
                        Text(lang == provider.target ? "✓ \(lang.displayName)" : lang.displayName)
                    }
                }
            }
        } label: {
            // macOS 的 Menu 标签只取一个图标 + 一段文字，多段 HStack 会被截成第一段，所以拼成一句。
            Text(languageLabel)
                .font(.system(size: 12, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.horizontal, 6)
        .padding(.vertical, 1)
        .background(Capsule().fill(.white.opacity(0.08)))
    }

    // 自动检测时标「（自动）」，用户一眼能看出是不是猜错了。
    private var languageLabel: String {
        let source: String
        if let manual = provider.sourceOverride {
            source = manual.displayName
        } else {
            source = provider.detectedSource.map { "\($0.displayName)（自动）" } ?? "自动检测"
        }
        let target = provider.hasResult ? provider.effectiveTarget.displayName : provider.target.displayName
        return "\(source) → \(target)"
    }

    private func pickSource(_ lang: TranslateLanguage?) {
        provider.sourceOverride = lang
        provider.translate(allowAutoRefine: false)
    }

    private func headerButton(_ symbol: String, id: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(active ? translateTint : .white.opacity(hovered == id ? 0.85 : 0.55))
                .frame(width: 24, height: 24)
                .background(Circle().fill(.white.opacity(active || hovered == id ? 0.14 : 0.06)))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? id : nil }
    }

    // MARK: - 主页：原文 | 译文

    // 原文 4 : 译文 6。输入框没有理想宽度，不钉死比例会被译文栏挤成一条。
    private var mainPage: some View {
        GeometryReader { geo in
            HStack(alignment: .top, spacing: 10) {
                sourcePane
                    .frame(width: (geo.size.width - 10) * 0.4)
                resultPane
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var sourcePane: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                if provider.input.isEmpty && !hasTyped {
                    Text("输入或粘贴要翻译的文字…\n⌥D 划词 · ⌥S 截图 · ⌘↩ 精翻")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.35))
                        .padding(.top, 1)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                IMETextView(
                    text: $provider.input,
                    focusToken: focusToken,
                    onEscape: close,
                    onComposingChanged: { hasTyped = $0 }
                )
                .onChange(of: provider.input) { _, newValue in
                    hasTyped = !newValue.isEmpty
                    scheduleLiveTranslate()
                }
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: 6) {
                smallButton("speaker.wave.2.fill", id: "speakSource", disabled: provider.input.isEmpty) {
                    Speaker.shared.speak(provider.input, language: provider.detectedSource)
                }
                if !provider.input.isEmpty {
                    smallButton("xmark", id: "clear") {
                        provider.clear()
                        focusToken += 1
                    }
                }
                Spacer()
                Text("\(provider.input.count) 字")
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.07)))
    }

    private var resultPane: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    resultBlocks
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            resultActions
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.07)))
    }

    @ViewBuilder
    private var resultBlocks: some View {
        if provider.isTranslating && provider.result.isEmpty {
            ProgressView().controlSize(.small)
        }
        if !provider.result.isEmpty && !provider.resultFromDictionary {
            resultText(provider.result, label: provider.refined.isEmpty && !provider.isRefining ? nil : "系统翻译",
                       dimmed: !provider.refined.isEmpty)
        }
        if provider.isRefining || !provider.refined.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: "sparkles")
                    Text("\(provider.refineEngineName) 精翻")
                    if provider.isRefining { ProgressView().controlSize(.mini) }
                }
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(translateTint)
                if !provider.refined.isEmpty {
                    resultText(provider.refined, label: nil, dimmed: false)
                }
            }
        }
        if let error = provider.errorText {
            Text(error)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.orange)
            if provider.needsLanguageDownload {
                HStack(spacing: 8) {
                    pillButton("下载语言包", id: "download") {
                        downloadPair = LanguagePair(source: provider.detectedSource ?? .en, target: provider.effectiveTarget)
                    }
                    pillButton("打开系统设置", id: "settingsApp") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension")!)
                    }
                }
            }
        }
        if let entry = provider.dictionaryEntry {
            dictionaryBlock(entry)
        }
        if !provider.hasResult && !provider.isTranslating && !provider.isRefining && provider.errorText == nil {
            Text("译文会显示在这里，点击译文即可复制")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.35))
        }
    }

    private func resultText(_ text: String, label: String?, dimmed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let label {
                Text(label)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.45))
            }
            Button(action: { provider.copy(text) }) {
                Text(text)
                    .font(.system(size: dimmed ? 13 : 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(dimmed ? 0.6 : 0.95))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("点击复制")
        }
    }

    // MARK: - 词典（与生词本深度联动：重逢感知 / 一键收词 ⌘S / 同根派生点选收编）

    private func dictionaryBlock(_ entry: DictionaryEntry) -> some View {
        let existing = vocab.fetchWord(by: entry.word)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Label("词典", systemImage: "book.closed.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.5))
                if entry.online {
                    Text("在线")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(translateTint.opacity(0.9))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(translateTint.opacity(0.14)))
                }
                Spacer()
                Button(action: { captureToVocab(entry) }) {
                    HStack(spacing: 3) {
                        Image(systemName: existing == nil ? "plus.circle.fill" : "flame.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text(existing == nil ? "收词" : "记重逢 ×\(existing!.encounterCount)")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(existing == nil ? translateTint : .orange)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill((existing == nil ? translateTint : Color.orange).opacity(0.16))
                    )
                }
                .buttonStyle(.plain)
                .keyboardShortcut("s", modifiers: .command)
                .help(existing == nil ? "一键收入生词本 (⌘S)" : "已在生词本，点此记一次重逢并置顶复习 (⌘S)")

                Button(action: { Speaker.shared.speak(entry.word, language: .en) }) {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("真人发音朗读单词")
            }

            // 已在生词本中时亮出重逢状态条，读文档查到旧词一眼警觉。
            if let existing {
                HStack(spacing: 5) {
                    Image(systemName: existing.state.icon)
                        .font(.system(size: 10, weight: .semibold))
                    Text("已在生词本 · \(existing.state.title)（已遇 \(existing.encounterCount) 次）")
                        .font(.system(size: 10.5, weight: .semibold))
                    Spacer()
                }
                .foregroundStyle(.orange)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.orange.opacity(0.12)))
            }

            HStack(spacing: 6) {
                Text(entry.word)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white.opacity(0.92))
                    .textSelection(.enabled)
                if !entry.phonetic.isEmpty {
                    Text(entry.phonetic)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                        .textSelection(.enabled)
                }
                if !entry.pos.isEmpty {
                    Text(entry.pos)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(translateTint.opacity(0.9))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(translateTint.opacity(0.14)))
                }
            }
            Button(action: { provider.copy(entry.definition) }) {
                Text(entry.definition)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("点击复制释义")

            if !entry.derivatives.isEmpty {
                derivativeChips(entry.derivatives)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.06)))
    }

    // 同根派生升级为可点胶囊：点词直接跳查，点 + 顺手收编进生词本。
    private func derivativeChips(_ list: [DictionaryDerivative]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("派生")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.42))
                ForEach(list, id: \.word) { item in
                    let inVocab = vocab.fetchWord(by: item.word) != nil
                    HStack(spacing: 4) {
                        Button(action: { provider.translate(item.word, allowAutoRefine: false) }) {
                            HStack(spacing: 3) {
                                Text(item.word)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.85))
                                if !item.pos.isEmpty {
                                    Text(item.pos)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(translateTint.opacity(0.85))
                                }
                                Text(item.def)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.white.opacity(0.5))
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        .help("点击查 \(item.word)")

                        Button(action: { captureDerivative(item) }) {
                            Image(systemName: inVocab ? "checkmark.circle.fill" : "plus.circle")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(inVocab ? .green.opacity(0.8) : .orange.opacity(0.85))
                        }
                        .buttonStyle(.plain)
                        .help(inVocab ? "已在生词本" : "收编 \(item.word) 进生词本")
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(.white.opacity(0.07)))
                }
            }
        }
    }

    private func captureToVocab(_ entry: DictionaryEntry) {
        let (_, wasExisting) = vocab.insertOrEncounter(
            word: entry.word,
            phonetic: entry.phonetic,
            pos: entry.pos,
            definition: entry.definition,
            customNote: "",
            tags: entry.tag.isEmpty ? "翻译收词" : entry.tag
        )
        provider.flashNote(wasExisting ? "🔥 重逢权重已提升" : "✓ 已收入生词本")
    }

    private func captureDerivative(_ item: DictionaryDerivative) {
        let dict = vocab.lookupDictionary(word: item.word)
        let (_, wasExisting) = vocab.insertOrEncounter(
            word: dict?.word ?? item.word,
            phonetic: dict?.phonetic ?? "",
            pos: dict?.pos.isEmpty == false ? dict!.pos : item.pos,
            definition: dict?.definition.isEmpty == false ? dict!.definition : item.def,
            customNote: "派生自 \(provider.dictionaryEntry?.word ?? provider.input)",
            tags: dict?.tag ?? "派生词"
        )
        provider.flashNote(wasExisting ? "🔥 \(item.word) 重逢+1" : "✓ 已收编 \(item.word)")
    }

    private var resultActions: some View {
        HStack(spacing: 6) {
            let best = provider.refined.isEmpty ? provider.result : provider.refined
            smallButton("speaker.wave.2.fill", id: "speakResult", disabled: best.isEmpty) {
                // 词典结果是中文释义，朗读按钮念单词；普通译文念译文。
                if provider.resultFromDictionary, let word = provider.dictionaryEntry?.word {
                    Speaker.shared.speak(word, language: .en)
                } else {
                    Speaker.shared.speak(best, language: provider.effectiveTarget)
                }
            }
            smallButton("doc.on.doc.fill", id: "copy", disabled: best.isEmpty) {
                provider.copy(best)
            }
            Spacer()
            Button(action: { provider.refine() }) {
                HStack(spacing: 4) {
                    Image(systemName: "sparkles")
                    Text(provider.isRefining ? "精翻中…" : "\(provider.refineEngineName) 精翻")
                }
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.black.opacity(0.85))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(translateTint.opacity(provider.input.isEmpty ? 0.35 : 0.9)))
            }
            .buttonStyle(.plain)
            .disabled(provider.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || provider.isRefining)
            .keyboardShortcut(.return, modifiers: .command)
        }
    }

    // 边打边译：停手 0.6 秒后用系统翻译出结果（不自动调用大模型，省额度）。
    private func scheduleLiveTranslate() {
        liveTranslate?.cancel()
        let work = DispatchWorkItem { provider.translate(allowAutoRefine: false) }
        liveTranslate = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    // MARK: - 历史

    private var historyPage: some View {
        VStack(alignment: .leading, spacing: 4) {
            if provider.history.isEmpty {
                Text("还没有翻译记录")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.4))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(provider.history) { record in historyRow(record) }
                    }
                }
                HStack {
                    Spacer()
                    pillButton("清空历史", id: "clearHistory") { provider.clearHistory() }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func historyRow(_ record: TranslationRecord) -> some View {
        Button(action: {
            provider.load(record)
            page = .main
        }) {
            HStack(spacing: 10) {
                Text(record.source.replacingOccurrences(of: "\n", with: " "))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.3))
                Text(record.best.replacingOccurrences(of: "\n", with: " "))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(SessionHistoryProvider.timeAgo(record.date))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.35))
            }
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(.white.opacity(hovered == record.id.uuidString ? 0.1 : 0.05))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? record.id.uuidString : nil }
    }

    // MARK: - 设置

    private var settingsPage: some View {
        VStack(alignment: .leading, spacing: 7) {
            settingRow("精翻引擎") {
                chip("Claude（本机 claude）", selected: provider.refineEngine == .claude) { provider.refineEngine = .claude }
                chip("OpenAI 兼容接口", selected: provider.refineEngine == .openAI) { provider.refineEngine = .openAI }
            }
            if provider.refineEngine == .claude {
                settingRow("Claude 模型") {
                    chip("Haiku · 约 5 秒", selected: provider.claudeModel == "haiku") { provider.claudeModel = "haiku" }
                    chip("Sonnet · 更地道", selected: provider.claudeModel == "sonnet") { provider.claudeModel = "sonnet" }
                    Text("走你的 Claude 订阅额度，不留会话记录、不触发 hook")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.4))
                }
            } else {
                settingRow("预设") {
                    ForEach(OpenAIPreset.all) { preset in
                        chip(preset.name, selected: provider.openAIPresetID == preset.id) {
                            saveKeyDraft()
                            provider.applyPreset(preset.id)
                            keyDraft = KeychainStore.get(preset.id) ?? ""
                        }
                    }
                }
                settingRow("接口") {
                    field("接口地址", text: $provider.openAIBaseURL, width: 250)
                    field("模型", text: $provider.openAIModel, width: 160)
                    SecureField("API Key（存钥匙串）", text: $keyDraft, onCommit: saveKeyDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.08)))
                }
                if let note = OpenAIPreset.all.first(where: { $0.id == provider.openAIPresetID })?.note {
                    Text(note)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
            settingRow("选项") {
                toggleChip("自动精翻", isOn: $provider.autoRefine)
                toggleChip("复制即译（仅系统翻译）", isOn: $provider.copyToTranslate)
                toggleChip("快捷键 ⌥D / ⌥S / ⌥A", isOn: Binding(
                    get: { provider.hotKeysEnabled },
                    set: { provider.hotKeysEnabled = $0 }
                ))
                toggleChip("居中浮窗", isOn: Binding(
                    get: { translateCentered },
                    set: {
                        saveKeyDraft()
                        OverlayPlacement.setCentered($0, for: .translate, translateStartPage: .settings)
                    }
                ))
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func saveKeyDraft() {
        KeychainStore.set(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines), for: provider.openAIPresetID)
    }

    private func settingRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.5))
                .frame(width: 70, alignment: .leading)
            content()
        }
    }

    private func chip(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(selected ? .black.opacity(0.85) : .white.opacity(0.75))
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(Capsule().fill(selected ? translateTint.opacity(0.9) : .white.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }

    private func toggleChip(_ label: String, isOn: Binding<Bool>) -> some View {
        Button(action: { isOn.wrappedValue.toggle() }) {
            HStack(spacing: 4) {
                Image(systemName: isOn.wrappedValue ? "checkmark.square.fill" : "square")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isOn.wrappedValue ? translateTint : .white.opacity(0.42))
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isOn.wrappedValue ? .white.opacity(0.9) : .white.opacity(0.56))
            }
        }
        .buttonStyle(.plain)
    }

    private func field(_ placeholder: String, text: Binding<String>, width: CGFloat) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(width: width)
            .background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.08)))
    }

    // MARK: - 小控件

    private func smallButton(_ symbol: String, id: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(disabled ? 0.25 : (hovered == id ? 0.9 : 0.6)))
                .frame(width: 24, height: 22)
                .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(hovered == id && !disabled ? 0.14 : 0.06)))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovered = $0 ? id : nil }
    }

    private func pillButton(_ label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(.white.opacity(hovered == id ? 0.18 : 0.1)))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? id : nil }
    }

    private func close() {
        if page == .settings { saveKeyDraft() }
        provider.cancel()
        onClose()
    }
}

// MARK: - 语言包下载（系统 Translation 的下载确认界面）

struct LanguagePair: Equatable {
    let source: TranslateLanguage
    let target: TranslateLanguage
    var text: String? = nil
}

private struct LanguagePackDownloader: ViewModifier {
    let pair: LanguagePair?
    let onDone: (Error?, String?) -> Void

    func body(content: Content) -> some View {
        #if canImport(Translation)
        if #available(macOS 15.0, *) {
            content.modifier(DownloaderImpl(pair: pair, onDone: onDone))
        } else {
            content
        }
        #else
        content
        #endif
    }
}

#if canImport(Translation)
@available(macOS 15.0, *)
private struct DownloaderImpl: ViewModifier {
    let pair: LanguagePair?
    let onDone: (Error?, String?) -> Void
    @State private var configuration: TranslationSession.Configuration?
    @State private var pendingText: String?

    func body(content: Content) -> some View {
        content
            .translationTask(configuration) { session in
                var failure: Error?
                var translated: String?
                do {
                    try await session.prepareTranslation()
                    if let text = pendingText { translated = try await session.translate(text).targetText }
                } catch {
                    failure = error
                }
                let result = failure
                let output = translated
                await MainActor.run { onDone(result, output) }
            }
            .onChange(of: pair) { _, newPair in
                pendingText = newPair?.text
                configuration = newPair.map {
                    TranslationSession.Configuration(
                        source: Locale.Language(identifier: $0.source.rawValue),
                        target: Locale.Language(identifier: $0.target.rawValue)
                    )
                }
            }
    }
}
#endif

// MARK: - 翻译卡片（组件行里）

struct TranslationWidget: View {
    @ObservedObject var provider: TranslationProvider
    var titleAlignment: Alignment = .leading
    @State private var hovered = false

    var body: some View {
        WidgetCard(title: "翻译", titleAlignment: titleAlignment) {
            VStack(alignment: .leading, spacing: 6) {
                if let latest = provider.latest {
                    Button(action: { provider.copy(latest.best) }) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(latest.source.replacingOccurrences(of: "\n", with: " "))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.5))
                                .lineLimit(2)
                            Text(provider.statusNote ?? latest.best)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(provider.statusNote == nil ? .white : .green)
                                .lineLimit(3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("点击复制译文")
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "character.bubble.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(translateTint.opacity(0.8))
                        Text("复制外文自动翻译\n⌥D 划词 · ⌥S 截图")
                            .font(.system(size: 11, weight: .medium))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .frame(maxWidth: .infinity)
                }
                Spacer(minLength: 0)
                Button(action: {
                    NotificationCenter.default.post(name: .notchOpenTranslator, object: nil, userInfo: ["focusInput": true])
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "keyboard")
                        Text("输入翻译")
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(hovered ? 0.9 : 0.6))
                    .frame(maxWidth: .infinity, minHeight: 22)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white.opacity(hovered ? 0.14 : 0.07)))
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 }
            }
        }
    }
}
