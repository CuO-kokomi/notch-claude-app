import Foundation
import SQLite3

// MARK: - 词典条目

struct DictionaryDerivative: Codable, Equatable {
    var word: String
    var pos: String
    var def: String
}

struct DictionaryEntry: Codable, Equatable {
    var word: String
    var phonetic: String = ""
    var pos: String = ""
    var definition: String
    var lemma: String = ""
    var derivatives: [DictionaryDerivative] = []
    var tag: String = ""
    var collocations: String = ""
    /// 来自有道在线补全（命中离线词典时为 false）。
    var online: Bool = false
}

struct ConfusablePair: Identifiable, Hashable, Codable {
    let id: Int64
    let wordA: String
    let posA: String
    let defA: String
    let wordB: String
    let posB: String
    let defB: String
    let mnemonic: String
}

struct DictionaryPrefixMatch: Identifiable, Equatable {
    var id: String { word }
    let word: String
    let pos: String
    let definition: String
}

// MARK: - 离线词典

/// 内置的 ECDICT 子集（17k 常用词，3.5MB sqlite）。
/// 数据由「单词复习」项目的 scripts/build_dictionary.py 生成：
/// 每词最多 3 个义项、词性归并、音标标准化、同根派生、考试标签。MIT License。
enum LocalDictionary {
    private static let lock = NSLock()
    private static var database: OpaquePointer?
    private static var triedOpen = false

    /// 查单个英文单词；毫秒级，直接在主线程调用即可。
    /// 先查原形；查不到再按词形变化还原（enacted → enact、compromising → compromise）。
    static func lookup(_ word: String) -> DictionaryEntry? {
        let clean = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty else { return nil }

        lock.lock()
        defer { lock.unlock() }

        for candidate in candidateLemmas(clean) {
            if let entry = lookupLocked(candidate) { return entry }
        }
        return nil
    }

    /// 调用方需持有 lock。
    private static func lookupLocked(_ word: String) -> DictionaryEntry? {
        guard let db = openLocked() else { return nil }
        let sql = """
            SELECT word, phonetic, pos, definition, lemma, derivatives, exam_tag, collocations
            FROM dictionary WHERE word = ?1 COLLATE NOCASE LIMIT 1;
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { return nil }
        defer { sqlite3_finalize(statement) }

        // SQLITE_STATIC 会让 sqlite 保留临时缓冲区指针，闭包结束后就失效；必须用 TRANSIENT 让 sqlite 自己拷贝。
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        _ = word.withCString { sqlite3_bind_text(statement, 1, $0, -1, transient) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }

        func text(_ column: Int32) -> String {
            guard let value = sqlite3_column_text(statement, column) else { return "" }
            return String(cString: value)
        }

        let definition = text(3).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !definition.isEmpty else { return nil }

        var derivatives: [DictionaryDerivative] = []
        if let data = text(5).data(using: .utf8),
           let decoded = try? JSONDecoder().decode([DictionaryDerivative].self, from: data) {
            derivatives = decoded
        }

        return DictionaryEntry(
            word: text(0),
            phonetic: text(1),
            pos: text(2),
            definition: definition,
            lemma: text(4),
            derivatives: derivatives,
            tag: text(6),
            collocations: text(7)
        )
    }

    /// 前缀检索（极速录词拼写候选）。
    static func searchPrefix(_ prefix: String, limit: Int = 6) -> [DictionaryPrefixMatch] {
        let clean = prefix.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard clean.count >= 2 else { return [] }
        lock.lock()
        defer { lock.unlock() }
        guard let db = openLocked() else { return [] }
        let sql = """
            SELECT word, pos, definition
            FROM dictionary
            WHERE word LIKE ?1 COLLATE NOCASE
            ORDER BY length(word) ASC, word ASC
            LIMIT ?2;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        let pattern = clean + "%"
        _ = pattern.withCString { sqlite3_bind_text(stmt, 1, $0, -1, transient) }
        sqlite3_bind_int(stmt, 2, Int32(limit))
        var results: [DictionaryPrefixMatch] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let word = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
            let pos = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            let def = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
            if !word.isEmpty { results.append(DictionaryPrefixMatch(word: word, pos: pos, definition: def)) }
        }
        return results
    }

    /// 内置 237 对形近易混词（读取后缓存，不再重复查库）。
    private static var cachedConfusables: [ConfusablePair]?

    static func confusablePairs() -> [ConfusablePair] {
        lock.lock()
        defer { lock.unlock() }
        if let cachedConfusables { return cachedConfusables }
        guard let db = openLocked() else { return [] }
        let sql = "SELECT id, word_a, pos_a, def_a, word_b, pos_b, def_b, mnemonic FROM confusable_pairs;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        func text(_ col: Int32) -> String {
            sqlite3_column_text(stmt, col).map { String(cString: $0) } ?? ""
        }
        var pairs: [ConfusablePair] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            pairs.append(ConfusablePair(
                id: sqlite3_column_int64(stmt, 0),
                wordA: text(1), posA: text(2), defA: text(3),
                wordB: text(4), posB: text(5), defB: text(6),
                mnemonic: text(7)
            ))
        }
        cachedConfusables = pairs
        return pairs
    }

    static func wordCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        guard let db = openLocked() else { return 0 }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM dictionary;", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return 0 }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
    }

    // MARK: - 动态形近干扰词检索（从 1.7 万离线词典为任意生词匹配最像的“双胞胎”）

    private static var distractorCache: [String: [DictionaryEntry]] = [:]

    /// 为目标单词从内置 17k 词典查找形近干扰词：
    /// 排除同词根/词形变化与同义拼写变体，优先编辑距离 1–2、首尾字母相同、词性一致的高频词。
    static func findConfusableDistractors(
        for rawWord: String,
        preferredPOS: String = "",
        targetDefinition: String = "",
        excluding: Set<String> = [],
        limit: Int = 3
    ) -> [DictionaryEntry] {
        let clean = rawWord.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard clean.count >= 3, clean.allSatisfy({ $0.isASCII && $0.isLetter }) else { return [] }

        let baseCandidates: [DictionaryEntry]
        lock.lock()
        if let cached = distractorCache[clean] {
            baseCandidates = cached
            lock.unlock()
        } else {
            let computed = computeConfusableDistractorsLocked(
                target: clean,
                preferredPOS: preferredPOS,
                targetDefinition: targetDefinition
            )
            distractorCache[clean] = computed
            baseCandidates = computed
            lock.unlock()
        }

        if excluding.isEmpty {
            return Array(baseCandidates.prefix(limit))
        }
        let lowerExcluded = Set(excluding.map { $0.lowercased() })
        return Array(baseCandidates.filter { !lowerExcluded.contains($0.word.lowercased()) }.prefix(limit))
    }

    /// 调用方需持有 lock。
    private static func computeConfusableDistractorsLocked(
        target: String,
        preferredPOS: String,
        targetDefinition: String
    ) -> [DictionaryEntry] {
        guard let db = openLocked() else { return [] }
        let targetEntry = lookupLocked(target)
        let targetLemma = (targetEntry?.lemma.isEmpty == false ? targetEntry!.lemma : target).lowercased()
        let effectivePOS = preferredPOS.isEmpty ? (targetEntry?.pos ?? "") : preferredPOS
        let effectiveDef = targetDefinition.isEmpty ? (targetEntry?.definition ?? "") : targetDefinition

        let len = target.count
        let minLen = max(3, len - 2)
        let maxLen = len + 2
        let firstPrefix = String(target.prefix(1)) + "%"
        let lastSuffix = len >= 4 ? "%" + String(target.suffix(2)) : firstPrefix

        // SQL 预筛：同首字母 或 同后两位字母（能覆盖 affect/effect、eminent/imminent 等），且长度相近。
        let sql = """
            SELECT word, phonetic, pos, definition, lemma, exam_tag
            FROM dictionary
            WHERE length(word) BETWEEN ?1 AND ?2
              AND (word LIKE ?3 COLLATE NOCASE OR word LIKE ?4 COLLATE NOCASE)
              AND word NOT LIKE '% %'
              AND word NOT LIKE '%-%'
              AND COALESCE(definition, '') != '';
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }

        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_int(stmt, 1, Int32(minLen))
        sqlite3_bind_int(stmt, 2, Int32(maxLen))
        _ = firstPrefix.withCString { sqlite3_bind_text(stmt, 3, $0, -1, transient) }
        _ = lastSuffix.withCString { sqlite3_bind_text(stmt, 4, $0, -1, transient) }

        func text(_ col: Int32) -> String {
            sqlite3_column_text(stmt, col).map { String(cString: $0) } ?? ""
        }

        let targetFirst = target.first
        let targetLast = target.last
        let targetPOSParts = normalizedPOSTokens(effectivePOS)
        let targetDefFragments = chineseMeaningTokens(effectiveDef)

        var scored: [(score: Int, entry: DictionaryEntry)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let word = text(0).trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = word.lowercased()
            guard lower != target,
                  lower.allSatisfy({ $0.isASCII && $0.isLetter }) else { continue }

            let def = text(3).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !def.isEmpty, !isInflectionOnlyDefinition(def) else { continue }

            let lemma = text(4).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !lemma.isEmpty && (lemma == targetLemma || lemma == target) { continue }
            if targetLemma == lower { continue }
            if isTrivialInflection(target, lower) { continue }

            let dist = levenshteinDistance(target, lower)
            let maxAllowedDist = len <= 4 ? 1 : (len <= 7 ? 2 : 3)
            guard dist >= 1 && dist <= maxAllowedDist else { continue }
            // 长词若距离为 3，必须共享前 2 字母或后 3 字母，避免拉出长得不像的词。
            if dist == 3 {
                let sameHead = target.prefix(2) == lower.prefix(2)
                let sameTail = target.suffix(3) == lower.suffix(3)
                guard sameHead || sameTail else { continue }
            }

            // 剔除英美拼写变体或高度同义词（否则两选项中文释义都能对上题目）。
            if !targetDefFragments.isEmpty {
                let candFragments = chineseMeaningTokens(def)
                if !candFragments.isEmpty && !targetDefFragments.isDisjoint(with: candFragments) {
                    continue
                }
            }

            let pos = text(2)
            let tag = text(5)

            // 越低越像、越适合当 PK 干扰项。
            var score = dist * 30
            if lower.first == targetFirst { score -= 12 }
            if lower.last == targetLast { score -= 10 }
            if lower.count == len { score -= 6 }
            if target.prefix(3) == lower.prefix(3) { score -= 8 }
            if len >= 4 && target.suffix(2) == lower.suffix(2) { score -= 5 }
            if !targetPOSParts.isEmpty && !targetPOSParts.isDisjoint(with: normalizedPOSTokens(pos)) {
                score -= 10
            }
            if !tag.isEmpty { score -= 6 }

            let entry = DictionaryEntry(
                word: word,
                phonetic: text(1),
                pos: pos,
                definition: def,
                lemma: lemma,
                tag: tag
            )
            scored.append((score, entry))
        }

        scored.sort { a, b in
            if a.score != b.score { return a.score < b.score }
            return a.entry.word < b.entry.word
        }
        return Array(scored.prefix(8).map(\.entry))
    }

    private static func isInflectionOnlyDefinition(_ def: String) -> Bool {
        let markers = ["的过去式", "的过去分词", "的现在分词", "的复数", "的第三人称单数", "的比较级", "的最高级"]
        return markers.contains { def.contains($0) }
    }

    private static func isTrivialInflection(_ a: String, _ b: String) -> Bool {
        let shorter = a.count <= b.count ? a : b
        let longer = a.count <= b.count ? b : a
        if longer.hasPrefix(shorter) {
            let suffix = String(longer.dropFirst(shorter.count))
            if ["s", "es", "d", "ed", "ing", "er", "est", "ly", "r", "n"].contains(suffix) {
                return true
            }
        }
        // 处理 y → ies / ied / ier，以及去 e 加 ing / ed
        if shorter.hasSuffix("y") {
            let stem = String(shorter.dropLast())
            if longer == stem + "ies" || longer == stem + "ied" || longer == stem + "ier" {
                return true
            }
        }
        if shorter.hasSuffix("e") {
            let stem = String(shorter.dropLast())
            if longer == stem + "ing" || longer == stem + "ed" || longer == stem + "er" {
                return true
            }
        }
        return false
    }

    private static func normalizedPOSTokens(_ pos: String) -> Set<String> {
        let parts = pos.lowercased()
            .replacingOccurrences(of: "vt.", with: "v.")
            .replacingOccurrences(of: "vi.", with: "v.")
            .components(separatedBy: CharacterSet(charactersIn: "/ ,;，；"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return Set(parts)
    }

    private static func chineseMeaningTokens(_ def: String) -> Set<String> {
        let separators = CharacterSet(charactersIn: "；;，,。、（）()[]【】/ ")
        let pieces = def.components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 }
        return Set(pieces)
    }

    private static func levenshteinDistance(_ s1: String, _ s2: String) -> Int {
        let a = Array(s1)
        let b = Array(s2)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        var curr = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            curr[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
            }
            swap(&prev, &curr)
        }
        return prev[b.count]
    }

    /// 词形还原候选（参考「单词复习」的 MorphologyAndRadar）：
    /// 依次尝试原词、去后缀、补 e、双写辅音还原、-ied → -y、-ies → -y 等。
    static func candidateLemmas(_ raw: String) -> [String] {
        let w = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard w.count > 3 else { return [w] }

        var results = [w]
        func add(_ value: String) { results.append(value) }

        if w.hasSuffix("ing"), w.count > 4 {
            let base = String(w.dropLast(3))
            add(base)
            add(base + "e")
            if base.count >= 3, base.hasSuffix(String(base.suffix(2).prefix(1))) {
                add(String(base.dropLast()))
            }
        }
        if w.hasSuffix("ed"), w.count > 4 {
            let base = String(w.dropLast(2))
            add(base)
            add(base + "e")
            if w.hasSuffix("ied") {
                add(String(w.dropLast(3)) + "y")
            }
            if base.count >= 3, base.hasSuffix(String(base.suffix(2).prefix(1))) {
                add(String(base.dropLast()))
            }
        }
        if w.hasSuffix("ies"), w.count > 4 {
            add(String(w.dropLast(3)) + "y")
        }
        if w.hasSuffix("es"), w.count > 4 {
            add(String(w.dropLast(2)))
            add(String(w.dropLast(1)))
        }
        if w.hasSuffix("s"), !w.hasSuffix("ss"), w.count > 3 {
            add(String(w.dropLast(1)))
        }
        if w.hasSuffix("ly"), w.count > 4 {
            add(String(w.dropLast(2)))
            add(String(w.dropLast(2)) + "e")
            if w.hasSuffix("ily") {
                add(String(w.dropLast(3)) + "y")
            }
        }
        // 保留顺序：原词 → 去后缀 → 补 e → 双写还原 …，先命中的优先。
        var seen = Set<String>()
        return results.filter { seen.insert($0).inserted }
    }

    static func hasDatabase() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return openLocked() != nil
    }

    // 调用方需持有 lock。
    private static func openLocked() -> OpaquePointer? {
        if triedOpen { return database }
        triedOpen = true
        guard let path = databasePath() else { return nil }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK else {
            if let handle { sqlite3_close(handle) }
            return nil
        }
        database = handle
        return handle
    }

    private static func databasePath() -> String? {
        let exists = FileManager.default.fileExists(atPath:)
        if let override = ProcessInfo.processInfo.environment["NOTCH_DICTIONARY_PATH"], exists(override) {
            return override
        }
        if let bundled = Bundle.main.url(forResource: "dictionary", withExtension: "sqlite3")?.path,
           exists(bundled) {
            return bundled
        }
        // 开发 / 测试环境（swift run / swift test）没有 app bundle，退回仓库里的 Resources。
        let sourceFile = URL(fileURLWithPath: #filePath)          // Sources/NotchClaudeApp/LocalDictionary.swift
            .deletingLastPathComponent()                          // Sources/NotchClaudeApp
            .deletingLastPathComponent()                          // Sources
            .deletingLastPathComponent()                          // 仓库根目录
            .appendingPathComponent("Resources/dictionary.sqlite3")
        if exists(sourceFile.path) { return sourceFile.path }
        let cwd = FileManager.default.currentDirectoryPath + "/Resources/dictionary.sqlite3"
        return exists(cwd) ? cwd : nil
    }
}

// MARK: - 在线词典兜底（有道公开 JSON 接口）

/// 离线词典没收录时的兜底。返回后再写回本地缓存，下次离线也能秒出。
enum OnlineDictionary {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 4
        configuration.timeoutIntervalForResource = 6
        return URLSession(configuration: configuration)
    }()

    private static let cacheQueue = DispatchQueue(label: "notchclaude.dictionary.cache", qos: .utility)
    private static var cache: [String: DictionaryEntry]?
    private static let cacheLimit = 2000

    static func lookup(_ word: String, completion: @escaping (DictionaryEntry?) -> Void) {
        let clean = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty else {
            completion(nil)
            return
        }

        if let cached = cachedEntry(clean) {
            completion(cached)
            return
        }

        guard let encoded = clean.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://dict.youdao.com/jsonapi?q=\(encoded)&doctype=json") else {
            completion(nil)
            return
        }

        session.dataTask(with: url) { data, _, error in
            let entry = data.flatMap { parse($0, word: clean) }
            if let entry { store(entry) }
            DispatchQueue.main.async { completion(entry) }
        }.resume()
    }

    /// 同步查缓存（加载历史记录时用，不发网络请求）。
    static func cached(_ word: String) -> DictionaryEntry? {
        cachedEntry(word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    // MARK: 解析

    private struct Response: Decodable {
        struct EC: Decodable { let word: [Word]? }
        struct Word: Decodable {
            let usphone: String?
            let ukphone: String?
            struct Trs: Decodable { let tr: [Tr]? }
            struct Tr: Decodable { let l: L? }
            struct L: Decodable { let i: [String]? }
            let trs: [Trs]?
        }
        let ec: EC?
    }

    private static func parse(_ data: Data, word: String) -> DictionaryEntry? {
        guard let response = try? JSONDecoder().decode(Response.self, from: data),
              let object = response.ec?.word?.first else { return nil }

        let phonetic: String
        if let us = object.usphone, !us.isEmpty {
            phonetic = "/\(us)/"
        } else if let uk = object.ukphone, !uk.isEmpty {
            phonetic = "/\(uk)/"
        } else {
            phonetic = ""
        }

        var senses: [String] = []
        var pos = ""
        for trs in object.trs ?? [] {
            for tr in trs.tr ?? [] {
                for line in tr.l?.i ?? [] {
                    var text = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    // 「v. enact 的过去式…」→ 词性 v. + 释义「enact 的过去式…」
                    if let space = text.firstIndex(of: " "),
                       text[..<space].hasSuffix(".") {
                        if pos.isEmpty { pos = String(text[..<space]) }
                        text = String(text[text.index(after: space)...])
                    }
                    senses.append(text.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }
        guard !senses.isEmpty else { return nil }

        var definition = senses.prefix(4).joined(separator: "；")
        if definition.count > 240 {
            definition = String(definition.prefix(237)) + "…"
        }

        return DictionaryEntry(
            word: word,
            phonetic: phonetic,
            pos: pos,
            definition: definition,
            online: true
        )
    }

    // MARK: 缓存

    private static func cachedEntry(_ word: String) -> DictionaryEntry? {
        cacheQueue.sync {
            loadCacheLocked()[word]
        }
    }

    private static func store(_ entry: DictionaryEntry) {
        cacheQueue.async {
            var current = loadCacheLocked()
            current[entry.word.lowercased()] = entry
            if current.count > cacheLimit {
                // 简单裁剪：丢掉一半，避免文件无限增长。
                for key in Array(current.keys).prefix(current.count - current.count / 4) {
                    current.removeValue(forKey: key)
                }
            }
            cache = current
            if let data = try? JSONEncoder().encode(current) {
                try? data.write(to: cacheURL, options: .atomic)
            }
        }
    }

    private static var cacheURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/NotchClaude")
            .appendingPathComponent("dictionary-cache.json")
    }

    // 调用方需在 cacheQueue 上。
    private static func loadCacheLocked() -> [String: DictionaryEntry] {
        if let cache { return cache }
        var loaded: [String: DictionaryEntry] = [:]
        if let data = try? Data(contentsOf: cacheURL),
           let decoded = try? JSONDecoder().decode([String: DictionaryEntry].self, from: data) {
            loaded = decoded
        }
        try? FileManager.default.createDirectory(
            at: cacheURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        cache = loaded
        return loaded
    }
}
