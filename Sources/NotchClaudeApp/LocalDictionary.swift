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
    var derivatives: [DictionaryDerivative] = []
    var tag: String = ""
    /// 来自有道在线补全（命中离线词典时为 false）。
    var online: Bool = false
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
            SELECT word, phonetic, pos, definition, derivatives, exam_tag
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
        if let data = text(4).data(using: .utf8),
           let decoded = try? JSONDecoder().decode([DictionaryDerivative].self, from: data) {
            derivatives = decoded
        }

        return DictionaryEntry(
            word: text(0),
            phonetic: text(1),
            pos: text(2),
            definition: definition,
            derivatives: derivatives,
            tag: text(5)
        )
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
