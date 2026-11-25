import AppKit
import Combine
import Carbon.HIToolbox

struct TranslationRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    var source: String
    var result: String
    var refined: String?
    var sourceLanguage: TranslateLanguage?
    var targetLanguage: TranslateLanguage
    var date = Date()

    // 卡片 / 复制时优先用精翻结果。
    var best: String { refined?.isEmpty == false ? refined! : result }
}

enum RefineEngine: String, CaseIterable, Identifiable {
    case claude
    case openAI

    var id: String { rawValue }
}

extension Notification.Name {
    // 快捷键 / 卡片 → 面板进入翻译模式（userInfo["focusInput"] 为 true 时聚焦输入框）。
    static let notchOpenTranslator = Notification.Name("notchOpenTranslator")
}

// 翻译：Apple 系统翻译秒出（离线免费）+ 按需精翻（本机 claude 或 OpenAI 兼容接口，流式）。
// 入口：⌥D 划词、⌥S 截图识别、⌥A 输入、复制即译（只用本地引擎）、面板里直接输入。
@MainActor
final class TranslationProvider: ObservableObject {
    @Published var input = ""
    @Published private(set) var result = ""
    @Published private(set) var refined = ""
    @Published private(set) var detectedSource: TranslateLanguage?
    @Published private(set) var effectiveTarget: TranslateLanguage = .zhHans
    @Published private(set) var isTranslating = false
    @Published private(set) var isRefining = false
    @Published private(set) var errorText: String?
    @Published private(set) var needsLanguageDownload = false
    @Published private(set) var downloadRequest: LanguagePair?
    private var autoPrepared = false
    private var pending: (source: String, from: TranslateLanguage?, to: TranslateLanguage, refine: Bool)?
    private var retryingAfterDownload = false
    @Published private(set) var dictionaryEntry: DictionaryEntry?
    // 当前 result 是词典释义（不是机器翻译）：卡片只在词典区显示，避免同一段文字出现两遍。
    @Published private(set) var resultFromDictionary = false
    private var dictionaryLookupToken = UUID()
    @Published private(set) var history: [TranslationRecord] = []
    // 卡片上展示的最近一条（复制即译 / 任意入口的最新结果）。
    @Published private(set) var latest: TranslationRecord?
    @Published private(set) var statusNote: String?

    @Published var target: TranslateLanguage {
        didSet { UserDefaults.standard.set(target.rawValue, forKey: Keys.target) }
    }
    // 手动指定原文语言；nil = 自动检测。自动检测不准时（单个外语单词等）用它兜底，记住选择。
    @Published var sourceOverride: TranslateLanguage? {
        didSet { UserDefaults.standard.set(sourceOverride?.rawValue, forKey: Keys.source) }
    }
    @Published var refineEngine: RefineEngine {
        didSet { UserDefaults.standard.set(refineEngine.rawValue, forKey: Keys.refineEngine) }
    }
    @Published var claudeModel: String {
        didSet { UserDefaults.standard.set(claudeModel, forKey: Keys.claudeModel) }
    }
    @Published var autoRefine: Bool {
        didSet { UserDefaults.standard.set(autoRefine, forKey: Keys.autoRefine) }
    }
    @Published var copyToTranslate: Bool {
        didSet { UserDefaults.standard.set(copyToTranslate, forKey: Keys.copyToTranslate) }
    }
    @Published var openAIPresetID: String {
        didSet { UserDefaults.standard.set(openAIPresetID, forKey: Keys.openAIPreset) }
    }
    @Published var openAIBaseURL: String {
        didSet { UserDefaults.standard.set(openAIBaseURL, forKey: Keys.openAIBaseURL) }
    }
    @Published var openAIModel: String {
        didSet { UserDefaults.standard.set(openAIModel, forKey: Keys.openAIModel) }
    }

    enum Keys {
        static let target = "translateTarget"
        static let source = "translateSource"
        static let refineEngine = "translateRefineEngine"
        static let claudeModel = "translateClaudeModel"
        static let autoRefine = "translateAutoRefine"
        static let copyToTranslate = "translateCopyToTranslate"
        static let openAIPreset = "translateOpenAIPreset"
        static let openAIBaseURL = "translateOpenAIBaseURL"
        static let openAIModel = "translateOpenAIModel"
        static let hotkeys = "translateHotkeysEnabled"
        static let history = "translateHistory"
    }

    private var translateTask: Task<Void, Never>?
    private var refineTask: Task<Void, Never>?
    private var clipboardTimer: Timer?
    private var lastChangeCount = NSPasteboard.general.changeCount
    // 自己写进剪贴板的内容（点击复制译文）不再触发复制即译。
    private var ownPasteboardChange = -1
    private static let historyLimit = 30
    private static let clipboardMaxLength = 1500

    init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            Keys.claudeModel: "haiku", Keys.copyToTranslate: true, Keys.hotkeys: true,
            Keys.openAIPreset: "deepseek",
        ])
        target = TranslateLanguage(rawValue: defaults.string(forKey: Keys.target) ?? "") ?? .zhHans
        sourceOverride = TranslateLanguage(rawValue: defaults.string(forKey: Keys.source) ?? "")
        refineEngine = RefineEngine(rawValue: defaults.string(forKey: Keys.refineEngine) ?? "") ?? .claude
        claudeModel = defaults.string(forKey: Keys.claudeModel) ?? "haiku"
        autoRefine = defaults.bool(forKey: Keys.autoRefine)
        copyToTranslate = defaults.bool(forKey: Keys.copyToTranslate)
        let presetID = defaults.string(forKey: Keys.openAIPreset) ?? "deepseek"
        let preset = OpenAIPreset.all.first { $0.id == presetID } ?? OpenAIPreset.all[0]
        openAIPresetID = preset.id
        openAIBaseURL = defaults.string(forKey: Keys.openAIBaseURL) ?? preset.baseURL
        openAIModel = defaults.string(forKey: Keys.openAIModel) ?? preset.model
        if let data = defaults.data(forKey: Keys.history),
           let saved = try? JSONDecoder().decode([TranslationRecord].self, from: data) {
            history = saved
            latest = saved.first
        }
        // 不在 init 里起定时器 / 注册快捷键：等 app 启动流程走完。
        DispatchQueue.main.async { [weak self] in
            self?.startClipboardWatch()
            self?.installHotKeys()
        }
        // 预先读好登录 shell 的代理等变量，第一次精翻不用再等 shell 启动。
        DispatchQueue.global(qos: .utility).async {
            _ = ShellEnvironment.forCLI
            _ = ClaudeCLITranslator.executable
        }
    }

    // MARK: - 翻译

    var hasResult: Bool { !result.isEmpty || !refined.isEmpty }
    var appleAvailable: Bool { AppleTranslator.isAvailable }

    var refineEngineName: String {
        switch refineEngine {
        case .claude: "Claude"
        case .openAI: OpenAIPreset.all.first { $0.id == openAIPresetID }?.name ?? "大模型"
        }
    }

    func translate(_ text: String? = nil, allowAutoRefine: Bool = true) {
        if let text { input = text }
        let source = input.trimmingCharacters(in: .whitespacesAndNewlines)
        translateTask?.cancel()
        refineTask?.cancel()
        isRefining = false
        refined = ""
        result = ""
        errorText = nil
        needsLanguageDownload = false
        if retryingAfterDownload { retryingAfterDownload = false } else { autoPrepared = false }
        dictionaryEntry = nil
        resultFromDictionary = false
        let lookupToken = UUID()
        dictionaryLookupToken = lookupToken
        guard !source.isEmpty else {
            isTranslating = false
            return
        }
        let detected = sourceOverride ?? TranslateLanguage.detect(source)
        detectedSource = detected
        let to = detected == target ? target.alternate() : target
        effectiveTarget = to

        // 单词查词（英→中）：离线词典（ECDICT）优先，命中就直接出结构化结果，不用等机器翻译。
        if DictionaryLookup.isSingleWord(source), detected == .en, to.isChinese {
            if let local = LocalDictionary.lookup(source) {
                dictionaryEntry = local
                result = local.definition
                resultFromDictionary = true
                isTranslating = false
                record(source: source, result: local.definition, from: detected, to: to)
                if allowAutoRefine && self.autoRefine { refine() }
                return
            }
            // 离线没收录：先用系统词典 / 在线缓存兜底，同时补一次有道（结果会写回本地缓存）。
            dictionaryEntry = OnlineDictionary.cached(source) ?? DictionaryLookup.systemEntry(source)
            OnlineDictionary.lookup(source) { [weak self] entry in
                Task { @MainActor in
                    guard let self, self.dictionaryLookupToken == lookupToken, let entry else { return }
                    self.dictionaryEntry = entry
                    if self.result.isEmpty {
                        self.result = entry.definition
                        self.resultFromDictionary = true
                        self.isTranslating = false
                        self.record(source: source, result: entry.definition, from: detected, to: to)
                    }
                }
            }
        }

        // 没有系统翻译（老系统）就直接走精翻引擎。
        guard appleAvailable else {
            if allowAutoRefine { refine() } else { errorText = "系统翻译需要 macOS 26，点「精翻」用大模型" }
            return
        }
        isTranslating = true
        translateTask = Task { [weak self] in
            do {
                let text = try await AppleTranslator.translate(source, from: detected ?? .en, to: to)
                guard let self, !Task.isCancelled else { return }
                self.result = text
                self.resultFromDictionary = false
                self.isTranslating = false
                self.record(source: source, result: text, from: detected, to: to)
                if allowAutoRefine && self.autoRefine { self.refine() }
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.isTranslating = false
                if case TranslationFailure.needsLanguageDownload = error {
                    if !self.autoPrepared {
                        // 系统翻译首次会话常报「语言包未安装」，准备一次会话后重试即可（等同点「下载语言包」）。
                        self.autoPrepared = true
                        self.isTranslating = true
                        self.pending = (source, detected, to, allowAutoRefine && self.autoRefine)
                        self.downloadRequest = LanguagePair(source: detected ?? .en, target: to, text: source)
                        return
                    }
                    self.needsLanguageDownload = true
                }
                self.errorText = error.localizedDescription
                // 秒出失败时，有权限调用大模型的入口直接精翻兜底。
                if allowAutoRefine { self.refine() }
            }
        }
    }

    func refine() {
        let source = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return }
        refineTask?.cancel()
        refined = ""
        isRefining = true
        let to = effectiveTarget
        let engine = refineEngine
        let model = claudeModel
        let baseURL = openAIBaseURL
        let openAIModel = openAIModel
        let key = KeychainStore.get(openAIPresetID)
        refineTask = Task { [weak self] in
            let append: @MainActor (String) -> Void = { delta in self?.refined += delta }
            do {
                switch engine {
                case .claude:
                    try await ClaudeCLITranslator.stream(source, to: to, model: model, onDelta: append)
                case .openAI:
                    try await OpenAITranslator.stream(source, to: to, baseURL: baseURL, model: openAIModel,
                                                      apiKey: key, onDelta: append)
                }
                guard let self, !Task.isCancelled else { return }
                self.refined = TranslationPrompt.clean(self.refined)
                self.isRefining = false
                if self.errorText != nil && !self.refined.isEmpty { self.errorText = nil }
                self.record(source: source, result: self.result, refined: self.refined,
                            from: self.detectedSource, to: to)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.isRefining = false
                self.errorText = "\(self.refineEngineName) 精翻失败：\(error.localizedDescription)"
            }
        }
    }

    func cancel() {
        translateTask?.cancel()
        refineTask?.cancel()
        isTranslating = false
        isRefining = false
    }

    func clear() {
        cancel()
        input = ""
        result = ""
        refined = ""
        errorText = nil
        dictionaryEntry = nil
        resultFromDictionary = false
        dictionaryLookupToken = UUID()
        needsLanguageDownload = false
    }

    func load(_ record: TranslationRecord) {
        cancel()
        input = record.source
        result = record.result
        refined = record.refined ?? ""
        detectedSource = record.sourceLanguage
        effectiveTarget = record.targetLanguage
        errorText = nil
        dictionaryLookupToken = UUID()
        let entry = DictionaryLookup.isSingleWord(record.source) ? DictionaryLookup.entry(record.source) : nil
        dictionaryEntry = entry
        // 打开的历史如果就是词典释义，就别在译文区再重复一遍。
        resultFromDictionary = entry != nil && record.result == entry?.definition
    }

    func languagePackFinished(error: Error?, translated: String? = nil) {
        downloadRequest = nil
        if error == nil, let translated, !translated.isEmpty, let job = pending {
            pending = nil
            result = translated
            resultFromDictionary = false
            isTranslating = false
            errorText = nil
            record(source: job.source, result: translated, from: job.from, to: job.to)
            if job.refine { refine() }
            return
        }
        pending = nil
        if let error {
            isTranslating = false
            needsLanguageDownload = true
            // 留着下载按钮，告诉用户没装上，而不是重新翻译后又弹回同一条提示。
            errorText = "语言包没有下载成功（\(error.localizedDescription)），可以到「系统设置 → 通用 → 语言与地区 → 翻译语言」手动下载"
            return
        }
        needsLanguageDownload = false
        retryingAfterDownload = true
        translate()
    }

    func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        ownPasteboardChange = pasteboard.changeCount
        flashNote("已复制")
    }

    func flashNote(_ note: String) {
        statusNote = note
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if self?.statusNote == note { self?.statusNote = nil }
        }
    }

    func clearHistory() {
        history = []
        latest = nil
        persistHistory()
    }

    // 同一段原文只留一条（精翻完成会覆盖秒出那条）。
    private func record(source: String, result: String, refined: String? = nil,
                        from: TranslateLanguage?, to: TranslateLanguage) {
        guard !result.isEmpty || refined?.isEmpty == false else { return }
        history.removeAll { $0.source == source }
        let entry = TranslationRecord(source: source, result: result, refined: refined,
                                      sourceLanguage: from, targetLanguage: to)
        history.insert(entry, at: 0)
        if history.count > Self.historyLimit { history = Array(history.prefix(Self.historyLimit)) }
        latest = entry
        persistHistory()
    }

    private func persistHistory() {
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: Keys.history)
        }
    }

    // MARK: - 复制即译

    // 翻译卡片在面板上时才译；只用本地系统翻译，剪贴板内容不会发给任何大模型。
    private var cardActive: Bool {
        UserDefaults.standard.stringArray(forKey: "activeWidgetIDs")?.contains("translate") ?? false
    }

    private func startClipboardWatch() {
        clipboardTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkClipboard() }
        }
    }

    private func checkClipboard() {
        let pasteboard = NSPasteboard.general
        let count = pasteboard.changeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count
        guard copyToTranslate, cardActive, appleAvailable,
              count != ownPasteboardChange, !SelectionReader.isSimulatingCopy,
              let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty, text.count <= Self.clipboardMaxLength,
              // 已经是目标语言、或者看起来是路径 / 链接 / 代码片段的不译。
              TranslateLanguage.detect(text).map({ $0 != target }) ?? false,
              !text.hasPrefix("/"), !text.hasPrefix("http"), !text.contains("\n    ") else { return }
        // 面板正在翻译模式里时别打断用户手头的输入。
        guard !isTranslating, !isRefining, input.isEmpty || input == latest?.source else { return }
        translate(text, allowAutoRefine: false)
    }

    // MARK: - 快捷键

    enum HotKeyID: UInt32 {
        case selection = 1
        case screenshot = 2
        case input = 3
    }

    var hotKeysEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.hotkeys) }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.hotkeys)
            installHotKeys()
        }
    }

    // ⌥D 划词、⌥S 截图识别、⌥A 输入（和 Bob / Easydict 的默认键一致，换过来不用重新记）。
    func installHotKeys() {
        let center = HotKeyCenter.shared
        for id in [HotKeyID.selection, .screenshot, .input] { center.unregister(id: id.rawValue) }
        guard hotKeysEnabled else { return }
        let option = UInt32(optionKey)
        center.register(id: HotKeyID.selection.rawValue, keyCode: UInt32(kVK_ANSI_D), modifiers: option) { [weak self] in
            Task { @MainActor in await self?.translateSelection() }
        }
        center.register(id: HotKeyID.screenshot.rawValue, keyCode: UInt32(kVK_ANSI_S), modifiers: option) { [weak self] in
            Task { @MainActor in await self?.translateScreenshot() }
        }
        center.register(id: HotKeyID.input.rawValue, keyCode: UInt32(kVK_ANSI_A), modifiers: option) {
            NotificationCenter.default.post(name: .notchOpenTranslator, object: nil, userInfo: ["focusInput": true])
        }
    }

    func translateSelection() async {
        guard SelectionReader.isTrusted else {
            SelectionReader.requestTrust()
            clear()
            errorText = "划词需要「辅助功能」权限：在系统设置里允许灵动岛后再按 ⌥D"
            openPanel(focusInput: false)
            return
        }
        guard let text = await SelectionReader.selectedText()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            clear()
            errorText = "没有读到选中的文字（可以直接在这里输入）"
            openPanel(focusInput: true)
            return
        }
        openPanel(focusInput: false)
        translate(text)
    }

    func translateScreenshot() async {
        guard let text = await ScreenOCR.captureAndRecognize() else { return }
        openPanel(focusInput: false)
        translate(text)
    }

    private func openPanel(focusInput: Bool) {
        NotificationCenter.default.post(name: .notchOpenTranslator, object: nil, userInfo: ["focusInput": focusInput])
    }

    // MARK: - OpenAI 兼容设置

    func applyPreset(_ id: String) {
        guard let preset = OpenAIPreset.all.first(where: { $0.id == id }) else { return }
        openAIPresetID = id
        if id != "custom" {
            openAIBaseURL = preset.baseURL
            openAIModel = preset.model
        }
    }

}
