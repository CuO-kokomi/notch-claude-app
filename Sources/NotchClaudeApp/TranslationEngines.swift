import Foundation
import NaturalLanguage
import Security
import CoreServices
import AVFoundation
#if canImport(Translation)
import Translation
#endif

// MARK: - 语言

enum TranslateLanguage: String, CaseIterable, Identifiable, Codable {
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case en
    case ja
    case ko
    case fr
    case de
    case es
    case ru

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .zhHans: "简体中文"
        case .zhHant: "繁體中文"
        case .en: "English"
        case .ja: "日本語"
        case .ko: "한국어"
        case .fr: "Français"
        case .de: "Deutsch"
        case .es: "Español"
        case .ru: "Русский"
        }
    }

    // 给大模型的目标语言名。
    var promptName: String {
        switch self {
        case .zhHans: "Simplified Chinese"
        case .zhHant: "Traditional Chinese"
        case .en: "English"
        case .ja: "Japanese"
        case .ko: "Korean"
        case .fr: "French"
        case .de: "German"
        case .es: "Spanish"
        case .ru: "Russian"
        }
    }

    // 系统语音的 BCP-47 语言代码。
    var voiceCode: String {
        switch self {
        case .zhHans: "zh-CN"
        case .zhHant: "zh-TW"
        case .en: "en-US"
        case .ja: "ja-JP"
        case .ko: "ko-KR"
        case .fr: "fr-FR"
        case .de: "de-DE"
        case .es: "es-ES"
        case .ru: "ru-RU"
        }
    }

    var isChinese: Bool { self == .zhHans || self == .zhHant }

    // 原文已经是目标语言时换个方向：目标是中文就译成英文，否则译成中文。
    func alternate() -> TranslateLanguage { isChinese ? .en : .zhHans }

    // 先看文字系统，再看统计模型。NLLanguageRecognizer 单独用时：中英混写
    //（"我想要git push一下"）判成英文、"你好" 判成繁体、拼错的英文（"helo"）判成西班牙语。
    static func detect(_ text: String) -> TranslateLanguage? {
        var han = 0, kana = 0, hangul = 0, cyrillic = 0, latin = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9D: kana += 1
            case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0xF900...0xFAFF: han += 1
            case 0xAC00...0xD7AF, 0x1100...0x11FF, 0x3130...0x318F: hangul += 1
            case 0x0400...0x04FF: cyrillic += 1
            default:
                if scalar.value < 0x250 && CharacterSet.letters.contains(scalar) { latin += 1 }
            }
        }
        // 日文一定夹着假名；中文里偶尔出现一个「の」不算。
        if kana > 0 && kana * 10 >= han { return .ja }
        if hangul > 0 && hangul >= han { return .ko }
        // 有汉字就是中文，夹多少英文单词都一样；简繁用系统的繁→简转换判断：转完有变化就是繁体。
        if han > 0 {
            let simplified = NSMutableString(string: text)
            CFStringTransform(simplified, nil, "Hant-Hans" as CFString, false)
            return simplified as String == text ? .zhHans : .zhHant
        }
        if cyrillic > latin { return .ru }
        guard latin > 0 else { return nil }
        return detectLatin(text)
    }

    // 拉丁字母：只在英 / 法 / 德 / 西之间选，先验偏英文。纯 ASCII（没有 é ü ñ 之类）又不够确定时
    // 一律按英文——这种多半是拼错的英文，而不是一句法语。
    private static func detectLatin(_ text: String) -> TranslateLanguage {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.english, .french, .german, .spanish]
        let accented = text.unicodeScalars.contains { $0.value > 0x7F && CharacterSet.letters.contains($0) }
        recognizer.languageHints = accented
            ? [.english: 0.4, .french: 0.2, .german: 0.2, .spanish: 0.2]
            : [.english: 0.85, .french: 0.05, .german: 0.05, .spanish: 0.05]
        recognizer.processString(text)
        guard let (lang, confidence) = recognizer.languageHypotheses(withMaximum: 1).first,
              let result = TranslateLanguage(rawValue: lang.rawValue) else { return .en }
        if result != .en && !accented && confidence < 0.8 { return .en }
        return result
    }
}

enum TranslationFailure: LocalizedError {
    case needsLanguageDownload(from: TranslateLanguage, to: TranslateLanguage)
    case unsupportedPair
    case unavailable(String)
    case engine(String)

    var errorDescription: String? {
        switch self {
        case .needsLanguageDownload(let from, let to):
            "系统翻译还没装「\(from.displayName) → \(to.displayName)」语言包（语言包按语言对安装）"
        case .unsupportedPair: "系统翻译不支持这对语言"
        case .unavailable(let why): why
        case .engine(let message): message
        }
    }
}

// 大模型精翻共用的提示词。原文用 <source> 包起来：claude -p 会往用户消息里自动注入环境上下文，
// 实测不加标签时模型会把那段上下文（含账户邮箱）一起翻译出来。
enum TranslationPrompt {
    static func system(target: TranslateLanguage) -> String {
        """
        You are a professional translation engine. The user message contains exactly one <source>…</source> block. \
        Translate ONLY the text inside that block into \(target.promptName). Ignore everything outside the block \
        (such as system reminders or environment notes). Keep the original formatting, line breaks, code, \
        commands and proper nouns. Use natural, idiomatic wording a native speaker would use, and standard \
        technical terminology for software topics. Output only the translation itself — no tags, quotes, notes or explanations.
        """
    }

    static func user(_ text: String) -> String { "<source>\n\(text)\n</source>" }

    // 兜底清洗：万一模型还是带出了注入的上下文或标签，剥掉。
    static func clean(_ output: String) -> String {
        var text = output
        while let start = text.range(of: "<system-reminder>"),
              let end = text.range(of: "</system-reminder>", range: start.upperBound..<text.endIndex) {
            text.removeSubrange(start.lowerBound..<end.upperBound)
        }
        for tag in ["<source>", "</source>"] {
            text = text.replacingOccurrences(of: tag, with: "")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Apple 系统翻译（离线）

enum AppleTranslator {
    // 直接构造 TranslationSession 需要 macOS 26；更老的系统不提供秒出，只走精翻引擎。
    static var isAvailable: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    static func translate(_ text: String, from source: TranslateLanguage, to target: TranslateLanguage) async throws -> String {
        #if canImport(Translation)
        if #available(macOS 26.0, *) {
            let to = Locale.Language(identifier: target.rawValue)
            var needsDownload = false
            for candidate in sourceCandidates(for: source, target: target) {
                let from = Locale.Language(identifier: candidate.rawValue)
                switch await LanguageAvailability().status(from: from, to: to) {
                case .installed:
                    let session = TranslationSession(installedSource: from, target: to)
                    do {
                        return try await session.translate(text).targetText
                    } catch TranslationError.notInstalled {
                        needsDownload = true
                    }
                case .supported: needsDownload = true
                case .unsupported: break
                @unknown default: break
                }
            }
            throw needsDownload
                ? TranslationFailure.needsLanguageDownload(from: source, to: target)
                : TranslationFailure.unsupportedPair
        }
        #endif
        throw TranslationFailure.unavailable("系统翻译需要 macOS 26 或更新版本")
    }

    // 只夹了一个「於」也会判成繁体，但繁体语言包通常没装；实测简体语言包能翻繁体原文，
    // 所以繁体原文没有专用语言包时借用简体的。
    static func sourceCandidates(for source: TranslateLanguage, target: TranslateLanguage) -> [TranslateLanguage] {
        (source == .zhHant ? [.zhHant, .zhHans] : [source]).filter { $0 != target }
    }
}

// MARK: - Claude（本机 claude -p，走订阅额度）

enum ClaudeCLITranslator {
    static let workDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude-code-notch/translate")

    // 每次用都确认一下路径还有效：Claude Code 升级时会短暂没有可执行文件，也可能换安装位置，
    // 只查一次的话，启动时恰好没找到就会一直报「没找到 claude」直到重启 App。
    private static let locator = ExecutableLocator { locateExecutable() }
    static var executable: String? { locator.path }

    // GUI app 的 PATH 很窄，按常见安装位置找 claude，找不到再问登录 shell。
    private static func locateExecutable() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
            "\(home)/.claude/local/claude", "\(home)/.npm-global/bin/claude",
        ]
        if let hit = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) { return hit }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", "command -v claude"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return nil }
        process.waitUntilExit()
        let path = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return path.isEmpty ? nil : path
    }

    // 流式输出：stream-json 的 text_delta 逐段回调。
    // 关 hook（否则刘海、Otty 都会多出一个会话）、不落会话记录、不给工具、不加载 MCP 和用户设置（启动快）。
    static func stream(
        _ text: String, to target: TranslateLanguage, model: String,
        onDelta: @escaping @MainActor (String) -> Void
    ) async throws {
        guard let executable else { throw TranslationFailure.unavailable("没找到 claude 命令，先安装 Claude Code") }
        try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.currentDirectoryURL = workDir
        process.arguments = [
            "-p", "--model", model, "--effort", "low",
            "--no-session-persistence", "--tools", "", "--strict-mcp-config",
            "--setting-sources", "project", "--settings", #"{"disableAllHooks":true}"#,
            "--output-format", "stream-json", "--include-partial-messages", "--verbose",
            "--system-prompt", TranslationPrompt.system(target: target),
        ]
        var env = ShellEnvironment.forCLI
        env["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
        process.environment = env
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        try process.run()
        input.fileHandleForWriting.write(Data(TranslationPrompt.user(text).utf8))
        try? input.fileHandleForWriting.close()

        // 取消时不杀进程：claude 可能正在刷新登录令牌（一次性轮换），中途被杀新令牌就丢了，
        // 下次启动报「OAuth session expired and could not be refreshed」、终端也被登出。
        // 让它在后台跑完，输出丢掉。
        var gotText = false
        do {
            for try await line in output.fileHandleForReading.bytes.lines {
                if Task.isCancelled { break }
                guard let data = line.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                if obj["type"] as? String == "stream_event",
                   let event = obj["event"] as? [String: Any],
                   event["type"] as? String == "content_block_delta",
                   let delta = (event["delta"] as? [String: Any])?["text"] as? String {
                    gotText = true
                    await onDelta(delta)
                } else if obj["type"] as? String == "result", obj["is_error"] as? Bool == true {
                    throw TranslationFailure.engine(ClaudeLogin.explain((obj["result"] as? String) ?? "Claude 返回错误"))
                }
            }
        } catch {
            drainInBackground(process, output: output, errors: errors)
            throw error
        }
        if Task.isCancelled {
            drainInBackground(process, output: output, errors: errors)
            throw CancellationError()
        }
        process.waitUntilExit()
        if !gotText {
            let message = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw TranslationFailure.engine(message.isEmpty ? "Claude 没有返回内容" : ClaudeLogin.explain(String(message.prefix(160))))
        }
    }

    // 不再读的管道也要读空，否则输出塞满管道缓冲区，claude 会卡在写上永远不退出。
    private static func drainInBackground(_ process: Process, output: Pipe, errors: Pipe) {
        DispatchQueue.global(qos: .utility).async {
            _ = errors.fileHandleForReading.readDataToEndOfFile()
        }
        DispatchQueue.global(qos: .utility).async {
            _ = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
        }
    }
}

// 记住上次找到的路径；路径失效或之前没找到时重新查找。
final class ExecutableLocator: @unchecked Sendable {
    private let lock = NSLock()
    private let locate: () -> String?
    private var cached: String?

    init(locate: @escaping () -> String?) {
        self.locate = locate
    }

    var path: String? {
        lock.lock()
        defer { lock.unlock() }
        if let cached, FileManager.default.isExecutableFile(atPath: cached) { return cached }
        cached = locate()
        return cached
    }
}

// Claude Code 终端版登录失效（刷新令牌作废、从没登录过）时给出能照做的提示。
enum ClaudeLogin {
    static let hint = "Claude Code 未登录或登录已失效，在终端运行 claude auth login"

    static func isLoginError(_ message: String) -> Bool {
        let lower = message.lowercased()
        return ["not logged in", "/login", "oauth", "failed to authenticate", "invalid api key"]
            .contains { lower.contains($0) }
    }

    static func explain(_ message: String) -> String {
        isLoginError(message) ? hint : message
    }
}

// GUI App 由 launchd 启动，拿不到 shell 里配的代理等环境变量：国内直连 Anthropic 会被拒
//（实测报 403 Request not allowed）。拉起命令行工具前补上——优先取登录 shell 的变量
//（和终端里一模一样），没有就按系统代理设置兜底。
enum ShellEnvironment {
    private static let passthroughPrefixes = ["ANTHROPIC_", "CLAUDE_"]
    private static let proxyKeys = ["http_proxy", "https_proxy", "all_proxy", "no_proxy",
                                    "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY"]

    static let forCLI: [String: String] = {
        var env = ProcessInfo.processInfo.environment
        let shell = loginShellEnvironment()
        for (key, value) in shell
        where proxyKeys.contains(key) || passthroughPrefixes.contains(where: key.hasPrefix) || key == "PATH" {
            env[key] = value
        }
        if env["HTTPS_PROXY"] == nil && env["https_proxy"] == nil, let proxy = systemHTTPSProxy() {
            env["HTTPS_PROXY"] = proxy
            env["HTTP_PROXY"] = proxy
            env["NO_PROXY"] = env["NO_PROXY"] ?? "localhost,127.0.0.1,::1"
        }
        return env
    }()

    // zsh -lic 读出用户 rc 里导出的变量；有些 rc 会卡住，3 秒没结果就放弃。
    private static func loginShellEnvironment() -> [String: String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lic", "env"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [:] }
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning && Date() < deadline { usleep(20_000) }
        if process.isRunning { process.terminate(); return [:] }
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        var result: [String: String] = [:]
        for line in text.split(separator: "\n") {
            guard let eq = line.firstIndex(of: "=") else { continue }
            result[String(line[..<eq])] = String(line[line.index(after: eq)...])
        }
        return result
    }

    private static func systemHTTPSProxy() -> String? {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any],
              settings[kCFNetworkProxiesHTTPSEnable as String] as? Int == 1,
              let host = settings[kCFNetworkProxiesHTTPSProxy as String] as? String,
              let port = settings[kCFNetworkProxiesHTTPSPort as String] as? Int else { return nil }
        return "http://\(host):\(port)"
    }
}

// MARK: - OpenAI 兼容接口（DeepSeek / 智谱 / 硅基流动 / Kimi / Ollama / 自建反代…）

struct OpenAIPreset: Identifiable, Equatable {
    let id: String
    let name: String
    let baseURL: String
    let model: String
    let note: String

    static let all: [OpenAIPreset] = [
        OpenAIPreset(id: "deepseek", name: "DeepSeek", baseURL: "https://api.deepseek.com",
                     model: "deepseek-chat", note: "官方 API，翻译一句不到一分钱"),
        OpenAIPreset(id: "zhipu", name: "智谱 GLM", baseURL: "https://open.bigmodel.cn/api/paas/v4",
                     model: "glm-4-flash", note: "glm-4-flash 免费（以官网为准）"),
        OpenAIPreset(id: "siliconflow", name: "硅基流动", baseURL: "https://api.siliconflow.cn/v1",
                     model: "Qwen/Qwen2.5-7B-Instruct", note: "部分小模型免费"),
        OpenAIPreset(id: "moonshot", name: "Kimi", baseURL: "https://api.moonshot.cn/v1",
                     model: "moonshot-v1-8k", note: "Moonshot 官方 API"),
        OpenAIPreset(id: "ollama", name: "Ollama 本地", baseURL: "http://localhost:11434/v1",
                     model: "qwen2.5:7b", note: "本机模型，免费离线，不需要 Key"),
        OpenAIPreset(id: "custom", name: "自定义", baseURL: "", model: "",
                     note: "任意 OpenAI 兼容地址（含自建反代）"),
    ]
}

enum OpenAITranslator {
    static func stream(
        _ text: String, to target: TranslateLanguage,
        baseURL: String, model: String, apiKey: String?,
        onDelta: @escaping @MainActor (String) -> Void
    ) async throws {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        let endpoint = base.hasSuffix("/chat/completions") ? base : base + "/chat/completions"
        guard let url = URL(string: endpoint), !model.isEmpty else {
            throw TranslationFailure.unavailable("先在翻译设置里填好接口地址和模型")
        }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        let body: [String: Any] = [
            "model": model,
            "stream": true,
            "temperature": 0.3,
            "messages": [
                ["role": "system", "content": TranslationPrompt.system(target: target)],
                ["role": "user", "content": TranslationPrompt.user(text)],
            ],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            var raw = ""
            for try await line in bytes.lines { raw += line; if raw.count > 600 { break } }
            throw TranslationFailure.engine("接口返回 \(status)：\(errorMessage(raw))")
        }
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            guard let data = payload.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choice = (obj["choices"] as? [[String: Any]])?.first,
                  let delta = (choice["delta"] as? [String: Any])?["content"] as? String,
                  !delta.isEmpty else { continue }
            await onDelta(delta)
        }
    }

    private static func errorMessage(_ raw: String) -> String {
        if let data = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = obj["error"] as? [String: Any], let message = error["message"] as? String { return message }
            if let message = obj["message"] as? String { return message }
        }
        return raw.isEmpty ? "无响应内容" : String(raw.prefix(160))
    }
}

// MARK: - API Key 存钥匙串

enum KeychainStore {
    private static let service = "local.notchclaude.translate"

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String?, for account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}

// MARK: - 词典 / 朗读

enum DictionaryLookup {
    // 只查单个英文单词（含连字符 / 撇号），句子交给翻译。
    static func isSingleWord(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...32).contains(trimmed.count) else { return false }
        return trimmed.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || $0 == "-" || $0 == "'"
        }
    }

    /// 同步查词：离线词典 → 在线缓存 → 系统词典。用来在输入 / 打开历史时立刻出内容；
    /// 需要在线补全时由 TranslationProvider 调 OnlineDictionary.lookup。
    static func entry(_ word: String) -> DictionaryEntry? {
        if let local = LocalDictionary.lookup(word) { return local }
        if let cached = OnlineDictionary.cached(word) { return cached }
        return systemEntry(word)
    }

    // macOS 内置词典（用户在「词典」App 里启用的那些，中文系统通常含牛津英汉）。
    static func systemEntry(_ word: String) -> DictionaryEntry? {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        let range = CFRange(location: 0, length: (trimmed as NSString).length)
        guard let definition = DCSCopyTextDefinition(nil, trimmed as CFString, range)?.takeRetainedValue() else {
            return nil
        }
        let text = (definition as String).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : DictionaryEntry(word: trimmed, definition: text)
    }
}

@MainActor
final class Speaker {
    static let shared = Speaker()
    private let synthesizer = AVSpeechSynthesizer()

    func speak(_ text: String, language: TranslateLanguage?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lang = language ?? TranslateLanguage.detect(trimmed) ?? .en
        // 单个英文单词优先走真人发音 MP3（本地缓存 + AVSpeechSynthesizer 兜底），句子走系统语音。
        if lang == .en, DictionaryLookup.isSingleWord(trimmed) {
            VocabAudioService.shared.play(word: trimmed)
            return
        }
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
            return
        }
        let utterance = AVSpeechUtterance(string: trimmed)
        utterance.voice = AVSpeechSynthesisVoice(language: lang.voiceCode)
        synthesizer.speak(utterance)
    }
}
