import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

// MARK: - 用户生词库管理（SQLite3）

/// 兼容并原位复用 ~/Library/Application Support/CET6HardCore/user_vocab.sqlite3。
/// 支持传入自定义 `userDatabaseURL` 供单元测试隔离运行。
@MainActor
final class VocabDatabaseManager: ObservableObject {
    static let shared = VocabDatabaseManager()
    static let dailyNewLimitKey = "dailyNewLimit"

    let userDatabaseURL: URL

    private var userDb: OpaquePointer?

    @Published var allUserWords: [WordItem] = []
    @Published var curatedConfusables: [ConfusablePair] = []
    @Published var studyStats: StudyStats = StudyStats()

    // 单一持久化日期编解码器，同时兼容旧版 SQLite CURRENT_TIMESTAMP 文本。
    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static let sqliteFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    static func encodeDate(_ date: Date) -> String {
        isoFormatter.string(from: date)
    }

    static func decodeDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        if let date = isoFormatter.date(from: raw) { return date }
        return sqliteFormatter.date(from: raw)
    }

    init(userDatabaseURL: URL? = nil) {
        if let userDatabaseURL {
            self.userDatabaseURL = userDatabaseURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let appDir = appSupport.appendingPathComponent("CET6HardCore", isDirectory: true)
            self.userDatabaseURL = appDir.appendingPathComponent("user_vocab.sqlite3")
        }

        // 内置形近易混词库只读一次，避免每次 reloadAllData() 重复扫描。
        self.curatedConfusables = LocalDictionary.confusablePairs()

        openUserDatabase()
        reloadAllData()
    }

    deinit {
        if let db = userDb {
            sqlite3_close(db)
        }
    }

    // MARK: - 派生统计属性

    var configuredDailyNewLimit: Int {
        if UserDefaults.standard.object(forKey: Self.dailyNewLimitKey) == nil {
            return 20
        }
        return max(0, UserDefaults.standard.integer(forKey: Self.dailyNewLimitKey))
    }

    var stubbornCount: Int {
        allUserWords.filter { $0.isStubborn }.count
    }

    var dueWords: [WordItem] {
        dueWords(dailyNewLimit: configuredDailyNewLimit)
    }

    func dueWords(dailyNewLimit: Int) -> [WordItem] {
        let reviewedDue = allUserWords
            .filter { $0.reviewCount > 0 && $0.isDue }
            .sorted { a, b in
                if a.nextReviewAt != b.nextReviewAt {
                    return a.nextReviewAt < b.nextReviewAt
                }
                return a.priorityScore > b.priorityScore
            }

        let remainingNew = max(0, dailyNewLimit - studyStats.todayNewWords)
        let newDue = allUserWords
            .filter { $0.reviewCount == 0 && $0.isDue }
            .sorted { $0.createdAt < $1.createdAt }
            .prefix(remainingNew)

        return reviewedDue + Array(newDue)
    }

    var dueCount: Int {
        dueCount(dailyNewLimit: configuredDailyNewLimit)
    }

    func dueCount(dailyNewLimit: Int) -> Int {
        let reviewedDue = allUserWords.filter { $0.reviewCount > 0 && $0.isDue }.count
        let newDue = allUserWords.filter { $0.reviewCount == 0 && $0.isDue }.count
        let remainingNew = max(0, dailyNewLimit - studyStats.todayNewWords)
        return reviewedDue + min(newDue, remainingNew)
    }

    func dictionaryWordCount() -> Int {
        LocalDictionary.wordCount()
    }

    func searchDictionaryPrefix(prefix: String, limit: Int = 8) -> [DictionaryPrefixMatch] {
        LocalDictionary.searchPrefix(prefix, limit: limit)
    }

    // MARK: - SQLite 辅助绑定与列读取

    @discardableResult
    private func bindText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String) -> Int32 {
        value.withCString { cstr in
            sqlite3_bind_text(stmt, index, cstr, -1, sqliteTransient)
        }
    }

    private func columnText(_ stmt: OpaquePointer?, _ column: Int32) -> String {
        guard let cstr = sqlite3_column_text(stmt, column) else { return "" }
        return String(cString: cstr)
    }

    private func columnOptionalText(_ stmt: OpaquePointer?, _ column: Int32) -> String? {
        guard let cstr = sqlite3_column_text(stmt, column) else { return nil }
        return String(cString: cstr)
    }

    // MARK: - 打开数据库与 Schema 迁移

    private func openUserDatabase() {
        let dir = userDatabaseURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(userDatabaseURL.path, &handle, flags, nil) == SQLITE_OK,
              let handle else {
            if let handle { sqlite3_close(handle) }
            userDb = nil
            return
        }

        userDb = handle
        sqlite3_exec(handle, "PRAGMA journal_mode = WAL;", nil, nil, nil)
        sqlite3_exec(handle, "PRAGMA busy_timeout = 3000;", nil, nil, nil)

        migrateUserDatabase()
    }

    private func currentSchemaVersion() -> Int {
        guard let db = userDb else { return 0 }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA user_version;", -1, &stmt, nil) == SQLITE_OK,
              let stmt else {
            return 0
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int(stmt, 0))
    }

    private func setSchemaVersion(_ version: Int) {
        guard let db = userDb else { return }
        sqlite3_exec(db, "PRAGMA user_version = \(version);", nil, nil, nil)
    }

    private func migrateUserDatabase() {
        guard let db = userDb else { return }
        var version = currentSchemaVersion()

        if version < 1 {
            let baseSQL = """
            CREATE TABLE IF NOT EXISTS user_words (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                word TEXT UNIQUE COLLATE NOCASE,
                phonetic TEXT,
                pos TEXT,
                definition TEXT,
                custom_note TEXT,
                tags TEXT,
                state TEXT DEFAULT 'newCaptured',
                encounter_count INTEGER DEFAULT 1,
                lapse_count INTEGER DEFAULT 0,
                correct_count INTEGER DEFAULT 0,
                review_count INTEGER DEFAULT 0,
                priority_score REAL DEFAULT 1.0,
                next_review_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
                last_reviewed_at TIMESTAMP,
                created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
            );
            CREATE TABLE IF NOT EXISTS cached_dictionary (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                word TEXT UNIQUE COLLATE NOCASE,
                phonetic TEXT,
                pos TEXT,
                definition TEXT,
                created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
            );
            CREATE INDEX IF NOT EXISTS idx_word ON user_words(word);
            CREATE INDEX IF NOT EXISTS idx_state ON user_words(state);
            CREATE INDEX IF NOT EXISTS idx_cache_word ON cached_dictionary(word);
            """
            if sqlite3_exec(db, baseSQL, nil, nil, nil) == SQLITE_OK {
                version = 1
                setSchemaVersion(version)
            }
        }

        if version < 2 {
            let reviewSQL = """
            CREATE TABLE IF NOT EXISTS review_log (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                word_id INTEGER NOT NULL,
                word TEXT,
                rating INTEGER NOT NULL,
                was_new INTEGER DEFAULT 0,
                reviewed_at TEXT NOT NULL,
                local_day TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_review_day ON review_log(local_day);
            CREATE INDEX IF NOT EXISTS idx_review_word ON review_log(word_id);
            """
            if sqlite3_exec(db, reviewSQL, nil, nil, nil) == SQLITE_OK {
                version = 2
                setSchemaVersion(version)
            }
        }

        if version < 3 {
            let pkSQL = """
            CREATE TABLE IF NOT EXISTS pk_stats (
                pair_key TEXT PRIMARY KEY,
                word_a TEXT NOT NULL,
                word_b TEXT NOT NULL,
                wrong_count INTEGER DEFAULT 0,
                correct_count INTEGER DEFAULT 0,
                correct_streak INTEGER DEFAULT 0,
                last_seen_at TEXT,
                next_due_at TEXT
            );
            CREATE INDEX IF NOT EXISTS idx_pk_due ON pk_stats(next_due_at);
            """
            if sqlite3_exec(db, pkSQL, nil, nil, nil) == SQLITE_OK {
                version = 3
                setSchemaVersion(version)
            }
        }
    }

    // MARK: - 重载发布数据

    func reloadAllData() {
        allUserWords = fetchUserWords()
        studyStats = fetchStudyStats()
    }

    // MARK: - 词典查询与在线缓存

    func lookupDictionary(word: String) -> DictionaryEntry? {
        let cleanWord = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanWord.isEmpty else { return nil }

        // 1. 优先查内置离线词典（自带词形还原）。
        if let local = LocalDictionary.lookup(cleanWord) {
            return local
        }

        // 2. 查用户库的 cached_dictionary。
        guard let udb = userDb else { return nil }
        let candidates = VocabMorphology.candidateLemmas(for: cleanWord)
        let sql = "SELECT word, phonetic, pos, definition FROM cached_dictionary WHERE word = ?1 COLLATE NOCASE LIMIT 1;"

        for candidate in candidates {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(udb, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { continue }
            defer { sqlite3_finalize(stmt) }

            bindText(stmt, 1, candidate)
            if sqlite3_step(stmt) == SQLITE_ROW {
                let foundWord = columnText(stmt, 0)
                let phonetic = columnText(stmt, 1)
                let pos = columnText(stmt, 2)
                let definition = columnText(stmt, 3).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !definition.isEmpty else { continue }
                return DictionaryEntry(
                    word: foundWord,
                    phonetic: phonetic,
                    pos: pos,
                    definition: definition,
                    lemma: cleanWord,
                    derivatives: [],
                    tag: "已缓存",
                    collocations: "",
                    online: true
                )
            }
        }

        return nil
    }

    func cacheOnlineWord(word: String, phonetic: String, pos: String, definition: String) {
        guard let udb = userDb else { return }
        let cleanWord = word.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDef = definition.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanWord.isEmpty, !cleanDef.isEmpty else { return }

        let sql = """
        INSERT OR REPLACE INTO cached_dictionary (word, phonetic, pos, definition)
        VALUES (?1, ?2, ?3, ?4);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(udb, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, 1, cleanWord)
        bindText(stmt, 2, phonetic)
        bindText(stmt, 3, pos)
        bindText(stmt, 4, cleanDef)
        sqlite3_step(stmt)
    }

    // MARK: - 用户生词 CRUD

    @discardableResult
    func insertOrEncounter(
        word: String,
        phonetic: String = "",
        pos: String = "",
        definition: String = "",
        customNote: String = "",
        tags: String = "生词"
    ) -> (item: WordItem, wasExisting: Bool) {
        let cleanWord = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanWord.isEmpty else {
            return (WordItem(word: ""), false)
        }
        guard let db = userDb else {
            return (WordItem(word: cleanWord), false)
        }

        if let existing = fetchWord(by: cleanWord) {
            // 重逢加权：直接归入死磕区并置顶复习，不额外增加 lapse_count。
            let newEncounter = existing.encounterCount + 1
            let newState: MemoryState = .stubborn
            let newPriority = existing.priorityScore + 1.5
            let now = Date()
            let newNote = mergedNote(existing.customNote, customNote)
            let newPhonetic = existing.phonetic.isEmpty ? phonetic : existing.phonetic
            let newPos = existing.pos.isEmpty ? pos : existing.pos
            let newDefinition = existing.definition.isEmpty ? definition : existing.definition

            let updateSQL = """
            UPDATE user_words
            SET encounter_count = ?1, state = ?2, priority_score = ?3, next_review_at = ?4,
                custom_note = ?5, phonetic = ?6, pos = ?7, definition = ?8
            WHERE id = ?9;
            """
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, updateSQL, -1, &stmt, nil) == SQLITE_OK, let stmt {
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_int(stmt, 1, Int32(newEncounter))
                bindText(stmt, 2, newState.rawValue)
                sqlite3_bind_double(stmt, 3, newPriority)
                bindText(stmt, 4, Self.encodeDate(now))
                bindText(stmt, 5, newNote)
                bindText(stmt, 6, newPhonetic)
                bindText(stmt, 7, newPos)
                bindText(stmt, 8, newDefinition)
                sqlite3_bind_int64(stmt, 9, existing.id)
                sqlite3_step(stmt)
            }

            reloadAllData()
            var updated = existing
            updated.encounterCount = newEncounter
            updated.state = newState
            updated.priorityScore = newPriority
            updated.nextReviewAt = now
            updated.customNote = newNote
            updated.phonetic = newPhonetic
            updated.pos = newPos
            updated.definition = newDefinition
            return (updated, true)
        } else {
            var finalPhonetic = phonetic
            var finalPos = pos
            var finalDef = definition
            if finalDef.isEmpty, let dictRes = lookupDictionary(word: cleanWord) {
                finalPhonetic = finalPhonetic.isEmpty ? dictRes.phonetic : finalPhonetic
                finalPos = finalPos.isEmpty ? dictRes.pos : finalPos
                finalDef = dictRes.definition
            }

            let now = Date()
            let insertSQL = """
            INSERT INTO user_words
            (word, phonetic, pos, definition, custom_note, tags, state, encounter_count, priority_score, next_review_at, created_at)
            VALUES (?1, ?2, ?3, ?4, ?5, ?6, 'newCaptured', 1, 1.0, ?7, ?8);
            """
            var stmt: OpaquePointer?
            var newId: Int64 = 0
            if sqlite3_prepare_v2(db, insertSQL, -1, &stmt, nil) == SQLITE_OK, let stmt {
                defer { sqlite3_finalize(stmt) }
                bindText(stmt, 1, cleanWord)
                bindText(stmt, 2, finalPhonetic)
                bindText(stmt, 3, finalPos)
                bindText(stmt, 4, finalDef)
                bindText(stmt, 5, customNote)
                bindText(stmt, 6, tags)
                bindText(stmt, 7, Self.encodeDate(now))
                bindText(stmt, 8, Self.encodeDate(now))
                if sqlite3_step(stmt) == SQLITE_DONE {
                    newId = sqlite3_last_insert_rowid(db)
                }
            }

            reloadAllData()
            let item = WordItem(
                id: newId,
                word: cleanWord,
                phonetic: finalPhonetic,
                pos: finalPos,
                definition: finalDef,
                customNote: customNote,
                tags: tags,
                state: .newCaptured,
                encounterCount: 1,
                lapseCount: 0,
                correctCount: 0,
                reviewCount: 0,
                priorityScore: 1.0,
                nextReviewAt: now,
                lastReviewedAt: nil,
                createdAt: now
            )
            return (item, false)
        }
    }

    private func mergedNote(_ old: String, _ new: String) -> String {
        let trimmedNew = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedNew.isEmpty else { return old }
        let trimmedOld = old.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedOld.isEmpty else { return trimmedNew }
        guard trimmedOld != trimmedNew else { return old }
        return old + "\n" + trimmedNew
    }

    func fetchWord(by word: String) -> WordItem? {
        guard let db = userDb else { return nil }
        let sql = """
        SELECT id, word, phonetic, pos, definition, custom_note, tags, state,
               encounter_count, lapse_count, correct_count, review_count,
               priority_score, next_review_at, last_reviewed_at, created_at
        FROM user_words
        WHERE word = ?1 COLLATE NOCASE
        LIMIT 1;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, 1, word)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return parseWordRow(stmt: stmt)
    }

    func fetchUserWords() -> [WordItem] {
        guard let db = userDb else { return [] }
        let sql = """
        SELECT id, word, phonetic, pos, definition, custom_note, tags, state,
               encounter_count, lapse_count, correct_count, review_count,
               priority_score, next_review_at, last_reviewed_at, created_at
        FROM user_words
        ORDER BY priority_score DESC, next_review_at ASC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }

        var list: [WordItem] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            list.append(parseWordRow(stmt: stmt))
        }
        return list
    }

    private func parseWordRow(stmt: OpaquePointer) -> WordItem {
        let id = sqlite3_column_int64(stmt, 0)
        let word = columnText(stmt, 1)
        let phonetic = columnText(stmt, 2)
        let pos = columnText(stmt, 3)
        let def = columnText(stmt, 4)
        let note = columnText(stmt, 5)
        let tags = columnText(stmt, 6)
        let stateStr = columnText(stmt, 7)
        let encCount = Int(sqlite3_column_int(stmt, 8))
        let lapseCount = Int(sqlite3_column_int(stmt, 9))
        let correctCount = Int(sqlite3_column_int(stmt, 10))
        let reviewCount = Int(sqlite3_column_int(stmt, 11))
        let priority = sqlite3_column_double(stmt, 12)

        let state = MemoryState(rawValue: stateStr) ?? .newCaptured
        let nextReview = Self.decodeDate(columnOptionalText(stmt, 13)) ?? Date()
        let lastReview = Self.decodeDate(columnOptionalText(stmt, 14))
        let createdAt = Self.decodeDate(columnOptionalText(stmt, 15)) ?? Date()

        return WordItem(
            id: id,
            word: word,
            phonetic: phonetic,
            pos: pos,
            definition: def,
            customNote: note,
            tags: tags,
            state: state,
            encounterCount: encCount,
            lapseCount: lapseCount,
            correctCount: correctCount,
            reviewCount: reviewCount,
            priorityScore: priority,
            nextReviewAt: nextReview,
            lastReviewedAt: lastReview,
            createdAt: createdAt
        )
    }

    // MARK: - 间隔重复复习

    func recordReview(id: Int64, rating: Int) {
        guard let item = allUserWords.first(where: { $0.id == id }),
              let db = userDb else { return }

        var newState = item.state
        var newCorrect = item.correctCount
        var newLapse = item.lapseCount
        let newRevCount = item.reviewCount + 1
        let wasNew = item.reviewCount == 0
        var intervalSeconds: TimeInterval = 600
        var newPriority = item.priorityScore

        switch rating {
        case 1: // 忘了 (Again)
            newLapse += 1
            newCorrect = 0
            newState = .stubborn
            intervalSeconds = 600 // 10 分钟
            newPriority += 1.0
        case 2: // 模糊 (Hard)
            newCorrect = 0
            if newState == .mastered { newState = .familiar }
            intervalSeconds = 86400 // 1 天
            newPriority += 0.2
        case 3: // 认识 (Good)
            newCorrect += 1
            if newCorrect >= 3 {
                newState = .mastered
                intervalSeconds = 86400 * 7 // 7 天
            } else if newState != .stubborn {
                newState = .familiar
                intervalSeconds = 86400 * 3 // 3 天
            } else {
                intervalSeconds = 86400 * 3
            }
            newPriority = max(0.5, newPriority - 0.3)
        case 4: // 太熟 (Easy)
            newCorrect += 2
            newState = .mastered
            intervalSeconds = 86400 * 14 // 14 天
            newPriority = max(0.2, newPriority - 0.6)
        default:
            break
        }

        let now = Date()
        let nextDate = now.addingTimeInterval(intervalSeconds)

        let updateSQL = """
        UPDATE user_words
        SET state = ?1, lapse_count = ?2, correct_count = ?3, review_count = ?4,
            priority_score = ?5, next_review_at = ?6, last_reviewed_at = ?7
        WHERE id = ?8;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, updateSQL, -1, &stmt, nil) == SQLITE_OK, let stmt {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, newState.rawValue)
            sqlite3_bind_int(stmt, 2, Int32(newLapse))
            sqlite3_bind_int(stmt, 3, Int32(newCorrect))
            sqlite3_bind_int(stmt, 4, Int32(newRevCount))
            sqlite3_bind_double(stmt, 5, newPriority)
            bindText(stmt, 6, Self.encodeDate(nextDate))
            bindText(stmt, 7, Self.encodeDate(now))
            sqlite3_bind_int64(stmt, 8, id)
            sqlite3_step(stmt)
        }

        let logSQL = """
        INSERT INTO review_log (word_id, word, rating, was_new, reviewed_at, local_day)
        VALUES (?1, ?2, ?3, ?4, ?5, ?6);
        """
        var logStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, logSQL, -1, &logStmt, nil) == SQLITE_OK, let logStmt {
            defer { sqlite3_finalize(logStmt) }
            sqlite3_bind_int64(logStmt, 1, id)
            bindText(logStmt, 2, item.word)
            sqlite3_bind_int(logStmt, 3, Int32(rating))
            sqlite3_bind_int(logStmt, 4, wasNew ? 1 : 0)
            bindText(logStmt, 5, Self.encodeDate(now))
            bindText(logStmt, 6, StudyStats.dayString(now))
            sqlite3_step(logStmt)
        }

        reloadAllData()
    }

    func restoreWord(_ item: WordItem) {
        guard let db = userDb else { return }
        _ = writeWord(item, into: db)
        reloadAllData()
    }

    func restoreWords(_ items: [WordItem]) {
        guard let db = userDb, !items.isEmpty else { return }
        for item in items {
            _ = writeWord(item, into: db)
        }
        reloadAllData()
    }

    @discardableResult
    private func writeWord(_ item: WordItem, into db: OpaquePointer) -> Int32 {
        let sql = """
        INSERT OR REPLACE INTO user_words
        (id, word, phonetic, pos, definition, custom_note, tags, state, encounter_count,
         lapse_count, correct_count, review_count, priority_score, next_review_at,
         last_reviewed_at, created_at)
        VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16);
        """
        var stmt: OpaquePointer?
        let prep = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prep == SQLITE_OK, let stmt else { return prep }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_int64(stmt, 1, item.id)
        bindText(stmt, 2, item.word)
        bindText(stmt, 3, item.phonetic)
        bindText(stmt, 4, item.pos)
        bindText(stmt, 5, item.definition)
        bindText(stmt, 6, item.customNote)
        bindText(stmt, 7, item.tags)
        bindText(stmt, 8, item.state.rawValue)
        sqlite3_bind_int(stmt, 9, Int32(item.encounterCount))
        sqlite3_bind_int(stmt, 10, Int32(item.lapseCount))
        sqlite3_bind_int(stmt, 11, Int32(item.correctCount))
        sqlite3_bind_int(stmt, 12, Int32(item.reviewCount))
        sqlite3_bind_double(stmt, 13, item.priorityScore)
        bindText(stmt, 14, Self.encodeDate(item.nextReviewAt))
        if let last = item.lastReviewedAt {
            bindText(stmt, 15, Self.encodeDate(last))
        } else {
            sqlite3_bind_null(stmt, 15)
        }
        bindText(stmt, 16, Self.encodeDate(item.createdAt))
        return sqlite3_step(stmt)
    }

    func deleteLatestReviewLog(wordId: Int64) {
        guard let db = userDb else { return }
        let sql = """
        DELETE FROM review_log
        WHERE id = (SELECT id FROM review_log WHERE word_id = ?1 ORDER BY id DESC LIMIT 1);
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, wordId)
            sqlite3_step(stmt)
        }
        reloadAllData()
    }

    // MARK: - 编辑与删除

    func updateWord(
        id: Int64,
        phonetic: String,
        pos: String,
        definition: String,
        customNote: String,
        tags: String,
        state: MemoryState
    ) {
        guard let db = userDb else { return }
        let sql = """
        UPDATE user_words
        SET phonetic = ?1, pos = ?2, definition = ?3, custom_note = ?4, tags = ?5, state = ?6
        WHERE id = ?7;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, phonetic)
            bindText(stmt, 2, pos)
            bindText(stmt, 3, definition)
            bindText(stmt, 4, customNote)
            bindText(stmt, 5, tags)
            bindText(stmt, 6, state.rawValue)
            sqlite3_bind_int64(stmt, 7, id)
            sqlite3_step(stmt)
        }
        reloadAllData()
    }

    func updateWordNote(id: Int64, note: String) {
        guard let db = userDb else { return }
        let sql = "UPDATE user_words SET custom_note = ?1 WHERE id = ?2;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, note)
            sqlite3_bind_int64(stmt, 2, id)
            sqlite3_step(stmt)
        }
        reloadAllData()
    }

    func updateWordDefinition(id: Int64, phonetic: String, pos: String, definition: String) {
        guard let db = userDb else { return }
        let sql = """
        UPDATE user_words
        SET phonetic = CASE WHEN COALESCE(phonetic, '') = '' THEN ?1 ELSE phonetic END,
            pos = CASE WHEN COALESCE(pos, '') = '' THEN ?2 ELSE pos END,
            definition = CASE WHEN COALESCE(definition, '') = '' THEN ?3 ELSE definition END
        WHERE id = ?4;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, phonetic)
            bindText(stmt, 2, pos)
            bindText(stmt, 3, definition)
            sqlite3_bind_int64(stmt, 4, id)
            sqlite3_step(stmt)
        }
        reloadAllData()
    }

    func deleteWord(id: Int64) {
        guard let db = userDb else { return }
        let sql = "DELETE FROM user_words WHERE id = ?1;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, id)
            sqlite3_step(stmt)
        }
        reloadAllData()
    }

    func deleteWords(ids: Set<Int64>) {
        guard let db = userDb, !ids.isEmpty else { return }
        let idList = ids.sorted().map(String.init).joined(separator: ",")
        let sql = "DELETE FROM user_words WHERE id IN (\(idList));"
        sqlite3_exec(db, sql, nil, nil, nil)
        reloadAllData()
    }

    func deleteAllData() {
        guard let db = userDb else { return }
        sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil)
        sqlite3_exec(db, "DELETE FROM user_words; DELETE FROM review_log; DELETE FROM cached_dictionary;", nil, nil, nil)
        sqlite3_exec(db, "COMMIT;", nil, nil, nil)
        reloadAllData()
    }

    // MARK: - 形近词雷达与 PK 错题记忆

    func findConfusablesInLibrary(for targetWord: String) -> [WordItem] {
        let lower = targetWord.lowercased()
        return allUserWords.filter {
            $0.word.lowercased() != lower &&
            VocabMorphology.areConfusable($0.word, targetWord)
        }
    }

    func fetchPKStats() -> [String: VocabPKStat] {
        guard let db = userDb else { return [:] }
        let sql = """
        SELECT pair_key, word_a, word_b, wrong_count, correct_count, correct_streak, last_seen_at, next_due_at
        FROM pk_stats;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [:] }
        defer { sqlite3_finalize(stmt) }

        var result: [String: VocabPKStat] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            let key = columnText(stmt, 0)
            guard !key.isEmpty else { continue }
            result[key] = VocabPKStat(
                pairKey: key,
                wordA: columnText(stmt, 1),
                wordB: columnText(stmt, 2),
                wrongCount: Int(sqlite3_column_int(stmt, 3)),
                correctCount: Int(sqlite3_column_int(stmt, 4)),
                correctStreak: Int(sqlite3_column_int(stmt, 5)),
                lastSeenAt: Self.decodeDate(columnOptionalText(stmt, 6)),
                nextDueAt: Self.decodeDate(columnOptionalText(stmt, 7))
            )
        }
        return result
    }

    /// 记录一次形近词 PK 作答结果：
    /// - 答错：清零连对并立刻到期，下次与本轮都会优先回炉；
    /// - 答对：按连对次数递增冷却期（12 小时 → 3 天 → 7 天 → 14 天），熟题自动让位给生词和错题。
    func recordPKResult(wordA: String, wordB: String, correct: Bool, now: Date = Date()) {
        guard let db = userDb else { return }
        let key = VocabPKEngine.canonicalPairKey(wordA, wordB)
        let existing = fetchPKStats()[key]

        let wrongCount = (existing?.wrongCount ?? 0) + (correct ? 0 : 1)
        let correctCount = (existing?.correctCount ?? 0) + (correct ? 1 : 0)
        let streak = correct ? (existing?.correctStreak ?? 0) + 1 : 0
        let cooldown: TimeInterval
        if !correct {
            cooldown = 0
        } else {
            switch streak {
            case 1: cooldown = 12 * 3600
            case 2: cooldown = 3 * 86400
            case 3: cooldown = 7 * 86400
            default: cooldown = 14 * 86400
            }
        }
        let nextDue = now.addingTimeInterval(cooldown)

        let sql = """
        INSERT INTO pk_stats (pair_key, word_a, word_b, wrong_count, correct_count, correct_streak, last_seen_at, next_due_at)
        VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
        ON CONFLICT(pair_key) DO UPDATE SET
            wrong_count = excluded.wrong_count,
            correct_count = excluded.correct_count,
            correct_streak = excluded.correct_streak,
            last_seen_at = excluded.last_seen_at,
            next_due_at = excluded.next_due_at;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, key)
            bindText(stmt, 2, wordA)
            bindText(stmt, 3, wordB)
            sqlite3_bind_int(stmt, 4, Int32(wrongCount))
            sqlite3_bind_int(stmt, 5, Int32(correctCount))
            sqlite3_bind_int(stmt, 6, Int32(streak))
            bindText(stmt, 7, Self.encodeDate(now))
            bindText(stmt, 8, Self.encodeDate(nextDue))
            sqlite3_step(stmt)
        }
    }

    func buildPKQueue(mode: VocabPKMode, now: Date = Date()) -> [VocabPKQuestion] {
        VocabPKEngine.buildQueue(
            mode: mode,
            userWords: allUserWords,
            curatedPairs: curatedConfusables,
            stats: fetchPKStats(),
            now: now
        )
    }

    // MARK: - 学习统计

    func fetchStudyStats() -> StudyStats {
        guard let db = userDb else { return StudyStats() }

        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: Date())
        let cutoffDate = calendar.date(byAdding: .day, value: -365, to: startOfToday) ?? startOfToday
        let cutoff = StudyStats.dayString(cutoffDate)
        let todayKey = StudyStats.dayString(Date())

        var rows: [String: (reviews: Int, newWords: Int)] = [:]
        let sql = """
        SELECT local_day, COUNT(*), COALESCE(SUM(was_new), 0)
        FROM review_log
        WHERE local_day >= ?1
        GROUP BY local_day;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, cutoff)
            while sqlite3_step(stmt) == SQLITE_ROW {
                let day = columnText(stmt, 0)
                guard !day.isEmpty else { continue }
                rows[day] = (
                    reviews: Int(sqlite3_column_int(stmt, 1)),
                    newWords: Int(sqlite3_column_int(stmt, 2))
                )
            }
        }

        var days: [StudyDay] = []
        for offset in stride(from: 29, through: 0, by: -1) {
            let date = calendar.date(byAdding: .day, value: -offset, to: startOfToday) ?? startOfToday
            let key = StudyStats.dayString(date)
            let row = rows[key] ?? (0, 0)
            days.append(StudyDay(date: date, reviews: row.reviews, newWords: row.newWords))
        }

        var streak = 0
        var offset = (rows[todayKey]?.reviews ?? 0) > 0 ? 0 : 1
        while offset <= 365 {
            let date = calendar.date(byAdding: .day, value: -offset, to: startOfToday) ?? startOfToday
            let key = StudyStats.dayString(date)
            if (rows[key]?.reviews ?? 0) > 0 {
                streak += 1
                offset += 1
            } else {
                break
            }
        }

        return StudyStats(
            todayReviews: rows[todayKey]?.reviews ?? 0,
            todayNewWords: rows[todayKey]?.newWords ?? 0,
            streak: streak,
            last30Days: days
        )
    }

    func fetchReviewLogs(limit: Int = 5000) -> [ReviewLogEntry] {
        guard let db = userDb else { return [] }
        let sql = """
        SELECT id, word_id, word, rating, was_new, reviewed_at, local_day
        FROM review_log
        ORDER BY id ASC
        \(limit > 0 ? "LIMIT \(limit)" : "");
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }

        var entries: [ReviewLogEntry] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            entries.append(ReviewLogEntry(
                id: sqlite3_column_int64(stmt, 0),
                wordId: sqlite3_column_int64(stmt, 1),
                word: columnText(stmt, 2),
                rating: Int(sqlite3_column_int(stmt, 3)),
                wasNew: sqlite3_column_int(stmt, 4) != 0,
                reviewedAt: Self.decodeDate(columnOptionalText(stmt, 5)) ?? Date(),
                localDay: columnText(stmt, 6)
            ))
        }
        return entries
    }

    // MARK: - 词表导入

    /// 批量词表导入：已有词条只补全空白字段（使用 COALESCE 判断 NULL/空串），不增加重逢/错次权重。
    @discardableResult
    func importWord(
        word: String,
        phonetic: String = "",
        pos: String = "",
        definition: String = "",
        customNote: String = "",
        tags: String = "词表导入",
        reload: Bool = true
    ) -> Bool {
        let clean = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let db = userDb else { return false }

        if let existing = fetchWord(by: clean) {
            let sql = """
            UPDATE user_words
            SET phonetic = CASE WHEN COALESCE(phonetic, '') = '' THEN ?1 ELSE phonetic END,
                pos = CASE WHEN COALESCE(pos, '') = '' THEN ?2 ELSE pos END,
                definition = CASE WHEN COALESCE(definition, '') = '' THEN ?3 ELSE definition END,
                custom_note = CASE WHEN COALESCE(custom_note, '') = '' THEN ?4 ELSE custom_note END,
                tags = CASE WHEN COALESCE(tags, '') = '' THEN ?5 ELSE tags END
            WHERE id = ?6;
            """
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                defer { sqlite3_finalize(stmt) }
                bindText(stmt, 1, phonetic)
                bindText(stmt, 2, pos)
                bindText(stmt, 3, definition)
                bindText(stmt, 4, customNote)
                bindText(stmt, 5, tags)
                sqlite3_bind_int64(stmt, 6, existing.id)
                sqlite3_step(stmt)
            }
            if reload { reloadAllData() }
            return false
        }

        let now = Date()
        let sql = """
        INSERT OR IGNORE INTO user_words
        (word, phonetic, pos, definition, custom_note, tags, state, encounter_count,
         priority_score, next_review_at, created_at)
        VALUES (?1, ?2, ?3, ?4, ?5, ?6, 'newCaptured', 1, 1.0, ?7, ?8);
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, clean)
            bindText(stmt, 2, phonetic)
            bindText(stmt, 3, pos)
            bindText(stmt, 4, definition)
            bindText(stmt, 5, customNote)
            bindText(stmt, 6, tags)
            bindText(stmt, 7, Self.encodeDate(now))
            bindText(stmt, 8, Self.encodeDate(now))
            sqlite3_step(stmt)
        }
        if reload { reloadAllData() }
        return true
    }

    // MARK: - 备份、恢复与导出

    func makeBackup() -> VocabBackup {
        VocabBackup(words: allUserWords, reviewLogs: fetchReviewLogs(limit: 0))
    }

    func exportBackupJSON(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(makeBackup())
        try data.write(to: url, options: .atomic)
    }

    func importBackupJSON(from url: URL) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try Data(contentsOf: url)
        let backup = try decoder.decode(VocabBackup.self, from: data)
        try applyBackup(backup)
    }

    private func applyBackup(_ backup: VocabBackup) throws {
        guard let db = userDb else {
            throw VocabDataError.invalidMessage("生词数据库未打开")
        }
        guard backup.schemaVersion <= 1 else {
            throw VocabDataError.invalidMessage("备份版本 \(backup.schemaVersion) 高于当前支持的版本")
        }

        func rollbackAndThrow(_ message: String) throws -> Never {
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            throw VocabDataError.invalidMessage(message)
        }

        let beginRC = sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil)
        guard beginRC == SQLITE_OK else {
            throw VocabDataError.invalidMessage("无法开启事务（错误码 \(beginRC)）")
        }

        let clearRC = sqlite3_exec(db, "DELETE FROM user_words; DELETE FROM review_log;", nil, nil, nil)
        if clearRC != SQLITE_OK {
            try rollbackAndThrow("清理旧数据失败（错误码 \(clearRC)）")
        }

        for word in backup.words {
            let rc = writeWord(word, into: db)
            if rc != SQLITE_DONE {
                try rollbackAndThrow("写入生词「\(word.word)」失败（错误码 \(rc)）")
            }
        }

        let logSQL = """
        INSERT OR REPLACE INTO review_log
        (id, word_id, word, rating, was_new, reviewed_at, local_day)
        VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7);
        """
        for log in backup.reviewLogs {
            var stmt: OpaquePointer?
            let prepRC = sqlite3_prepare_v2(db, logSQL, -1, &stmt, nil)
            if prepRC != SQLITE_OK || stmt == nil {
                try rollbackAndThrow("准备写入复习日志失败（错误码 \(prepRC)）")
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, log.id)
            sqlite3_bind_int64(stmt, 2, log.wordId)
            bindText(stmt, 3, log.word)
            sqlite3_bind_int(stmt, 4, Int32(log.rating))
            sqlite3_bind_int(stmt, 5, log.wasNew ? 1 : 0)
            bindText(stmt, 6, Self.encodeDate(log.reviewedAt))
            bindText(stmt, 7, log.localDay)
            let stepRC = sqlite3_step(stmt)
            if stepRC != SQLITE_DONE {
                try rollbackAndThrow("写入复习日志失败（错误码 \(stepRC)）")
            }
        }

        let commitRC = sqlite3_exec(db, "COMMIT;", nil, nil, nil)
        if commitRC != SQLITE_OK {
            try rollbackAndThrow("提交备份恢复事务失败（错误码 \(commitRC)）")
        }

        reloadAllData()
    }

    func exportSQLiteSnapshot(to url: URL) throws {
        guard let db = userDb else {
            throw VocabDataError.invalidMessage("生词数据库未打开")
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
        let escaped = url.path.replacingOccurrences(of: "'", with: "''")
        var errorMessage: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(db, "VACUUM INTO '\(escaped)';", nil, nil, &errorMessage)
        if result != SQLITE_OK {
            let message = errorMessage.map { String(cString: $0) } ?? "错误码 \(result)"
            if let errorMessage { sqlite3_free(errorMessage) }
            throw VocabDataError.invalidMessage("数据库备份失败：\(message)")
        }
    }

    func restoreSQLiteSnapshot(from url: URL) throws {
        // 先校验所选文件是否包含合法的 user_words 表。
        var probe: OpaquePointer?
        guard sqlite3_open_v2(url.path, &probe, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let probe else {
            if let probe { sqlite3_close(probe) }
            throw VocabDataError.invalidMessage("无法打开备份文件")
        }
        defer { sqlite3_close(probe) }

        var checkStmt: OpaquePointer?
        let ok = sqlite3_prepare_v2(probe, "SELECT COUNT(*) FROM user_words;", -1, &checkStmt, nil) == SQLITE_OK
            && sqlite3_step(checkStmt) == SQLITE_ROW
        sqlite3_finalize(checkStmt)
        guard ok else {
            throw VocabDataError.invalidMessage("这不是有效的生词数据库备份")
        }

        let tempURL = userDatabaseURL.deletingLastPathComponent()
            .appendingPathComponent(".restore-\(UUID().uuidString).sqlite3")
        do {
            try FileManager.default.copyItem(at: url, to: tempURL)
        } catch {
            throw VocabDataError.invalidMessage("复制备份失败：\(error.localizedDescription)")
        }

        if let db = userDb {
            sqlite3_close(db)
            userDb = nil
        }

        // 清理旧的 WAL/SHM 旁路文件，防止新库被旧 WAL 污染。
        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: userDatabaseURL.path + suffix)
            try? FileManager.default.removeItem(at: sidecar)
        }

        do {
            _ = try FileManager.default.replaceItemAt(userDatabaseURL, withItemAt: tempURL)
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            openUserDatabase()
            reloadAllData()
            throw VocabDataError.invalidMessage("替换数据库失败：\(error.localizedDescription)")
        }

        openUserDatabase()
        guard userDb != nil else {
            throw VocabDataError.invalidMessage("恢复后数据库无法打开")
        }
        reloadAllData()
    }

    func exportCSVString() -> String {
        var lines = ["word,phonetic,pos,definition,note,tags,state,encounters,lapses,reviews,next_review"]
        for word in allUserWords.sorted(by: { $0.word.lowercased() < $1.word.lowercased() }) {
            let fields = [
                word.word, word.phonetic, word.pos, word.definition,
                word.customNote, word.tags, word.state.title,
                String(word.encounterCount), String(word.lapseCount),
                String(word.reviewCount), Self.encodeDate(word.nextReviewAt),
            ]
            lines.append(fields.map(csvEscape).joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    func exportCSV(to url: URL) throws {
        try exportCSVString().write(to: url, atomically: true, encoding: .utf8)
    }

    func exportAnkiTSVString() -> String {
        var lines: [String] = []
        for word in allUserWords.sorted(by: { $0.word.lowercased() < $1.word.lowercased() }) {
            var backParts: [String] = []
            if !word.phonetic.isEmpty { backParts.append(word.phonetic) }
            let meaning = [word.pos, word.definition].filter { !$0.isEmpty }.joined(separator: " ")
            if !meaning.isEmpty { backParts.append(meaning) }
            if !word.customNote.isEmpty { backParts.append(word.customNote) }
            let front = tsvEscape(word.word)
            let back = tsvEscape(backParts.joined(separator: "<br>").replacingOccurrences(of: "\n", with: "<br>"))
            lines.append("\(front)\t\(back)")
        }
        return lines.joined(separator: "\n")
    }

    func exportAnkiTSV(to url: URL) throws {
        try exportAnkiTSVString().write(to: url, atomically: true, encoding: .utf8)
    }

    private func csvEscape(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }

    private func tsvEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: "\r", with: "")
    }
}

// MARK: - 离线优先 + 有道在线补全查词服务

@MainActor
final class VocabDictionaryLookup {
    static let shared = VocabDictionaryLookup()

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 8
        return URLSession(configuration: configuration)
    }()

    private init() {}

    /// 离线 ECDICT / cached_dictionary → 有道 jsonapi → 有道 suggest 兜底。
    func lookup(
        word: String,
        db: VocabDatabaseManager? = nil,
        completion: @escaping (DictionaryEntry?) -> Void
    ) {
        let targetDB = db ?? .shared
        let cleanWord = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanWord.isEmpty else {
            completion(nil)
            return
        }

        // 1. 本地离线词典 + SQLite 缓存（< 1ms）
        if let local = targetDB.lookupDictionary(word: cleanWord) {
            completion(local)
            return
        }

        // 2. 复用翻译模块已缓存的在线词条
        if let onlineCached = OnlineDictionary.cached(cleanWord) {
            targetDB.cacheOnlineWord(
                word: onlineCached.word,
                phonetic: onlineCached.phonetic,
                pos: onlineCached.pos,
                definition: onlineCached.definition
            )
            completion(onlineCached)
            return
        }

        // 3. 请求有道 jsonapi
        guard let encoded = cleanWord.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let jsonApiUrl = URL(string: "https://dict.youdao.com/jsonapi?q=\(encoded)&doctype=json") else {
            completion(nil)
            return
        }

        session.dataTask(with: jsonApiUrl) { [weak self] data, _, error in
            guard let self else { return }
            if let data, error == nil, let entry = Self.parseYoudaoJsonAPI(data: data, originalWord: cleanWord) {
                Task { @MainActor in
                    targetDB.cacheOnlineWord(
                        word: entry.word,
                        phonetic: entry.phonetic,
                        pos: entry.pos,
                        definition: entry.definition
                    )
                    completion(entry)
                }
            } else {
                self.fallbackSuggest(word: cleanWord, db: targetDB, completion: completion)
            }
        }.resume()
    }

    private nonisolated static func parseYoudaoJsonAPI(data: Data, originalWord: String) -> DictionaryEntry? {
        struct YoudaoJsonAPI: Decodable {
            struct EC: Decodable {
                struct Word: Decodable {
                    let usphone: String?
                    let ukphone: String?
                    struct Trs: Decodable {
                        struct Tr: Decodable {
                            struct L: Decodable { let i: [String]? }
                            let l: L?
                        }
                        let tr: [Tr]?
                    }
                    let trs: [Trs]?
                }
                let word: [Word]?
            }
            let ec: EC?
        }

        guard let obj = try? JSONDecoder().decode(YoudaoJsonAPI.self, from: data),
              let wordObj = obj.ec?.word?.first else {
            return nil
        }

        let phone: String
        if let us = wordObj.usphone, !us.isEmpty {
            phone = "/\(us)/"
        } else if let uk = wordObj.ukphone, !uk.isEmpty {
            phone = "/\(uk)/"
        } else {
            phone = ""
        }

        var definitions: [String] = []
        var pos = ""
        for trs in wordObj.trs ?? [] {
            for tr in trs.tr ?? [] {
                for line in tr.l?.i ?? [] {
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { continue }
                    definitions.append(trimmed)
                    if pos.isEmpty {
                        let parts = trimmed.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
                        if parts.count >= 2, parts[0].contains(".") {
                            pos = String(parts[0])
                        }
                    }
                }
            }
        }

        guard !definitions.isEmpty else { return nil }
        let fullDef = definitions.prefix(4).joined(separator: "；")

        return DictionaryEntry(
            word: originalWord,
            phonetic: phone,
            pos: pos,
            definition: fullDef,
            lemma: originalWord,
            derivatives: [],
            tag: "在线自动补全",
            collocations: "",
            online: true
        )
    }

    private nonisolated func fallbackSuggest(
        word: String,
        db: VocabDatabaseManager,
        completion: @escaping (DictionaryEntry?) -> Void
    ) {
        guard let encoded = word.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let suggestUrl = URL(string: "https://dict.youdao.com/suggest?num=1&doctype=json&q=\(encoded)") else {
            Task { @MainActor in completion(nil) }
            return
        }

        session.dataTask(with: suggestUrl) { data, _, error in
            guard let data, error == nil else {
                Task { @MainActor in completion(nil) }
                return
            }

            struct YoudaoSuggestResp: Decodable {
                struct DataClass: Decodable {
                    struct Entry: Decodable {
                        let explain: String
                        let entry: String
                    }
                    let entries: [Entry]?
                }
                let data: DataClass?
            }

            guard let resp = try? JSONDecoder().decode(YoudaoSuggestResp.self, from: data),
                  let first = resp.data?.entries?.first else {
                Task { @MainActor in completion(nil) }
                return
            }

            let entryWord = first.entry.trimmingCharacters(in: .whitespacesAndNewlines)
            let explain = first.explain.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !entryWord.isEmpty, !explain.isEmpty else {
                Task { @MainActor in completion(nil) }
                return
            }

            var pos = ""
            var def = explain
            let parts = explain.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            if parts.count >= 2, parts[0].contains(".") {
                pos = String(parts[0])
                def = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !def.isEmpty else {
                Task { @MainActor in completion(nil) }
                return
            }

            // 仅当返回词条与查询词或其词形候选一致时才写入缓存，避免拼写错误把无关联想词污染进本地缓存。
            let candidates = Set(VocabMorphology.candidateLemmas(for: word).map { $0.lowercased() })
            let matchesQuery = entryWord.lowercased() == word || candidates.contains(entryWord.lowercased())

            let result = DictionaryEntry(
                word: entryWord,
                phonetic: "",
                pos: pos,
                definition: def,
                lemma: word,
                derivatives: [],
                tag: "在线自动补全",
                collocations: "",
                online: true
            )

            Task { @MainActor in
                if matchesQuery {
                    db.cacheOnlineWord(word: entryWord, phonetic: "", pos: pos, definition: def)
                }
                completion(matchesQuery ? result : nil)
            }
        }.resume()
    }

    /// 顺序补全用户生词库中释义为空的条目。
    func healMissingDefinitions(
        on db: VocabDatabaseManager? = nil,
        completion: ((Int) -> Void)? = nil
    ) {
        let targetDB = db ?? .shared
        let missingWords = targetDB.allUserWords
            .filter { $0.definition.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        guard !missingWords.isEmpty else {
            completion?(0)
            return
        }

        func healNext(_ index: Int, healed: Int) {
            guard index < missingWords.count else {
                completion?(healed)
                return
            }
            let item = missingWords[index]
            lookup(word: item.word, db: targetDB) { result in
                var healedCount = healed
                if let res = result,
                   !res.definition.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    targetDB.updateWordDefinition(
                        id: item.id,
                        phonetic: res.phonetic,
                        pos: res.pos,
                        definition: res.definition
                    )
                    healedCount += 1
                }
                Task { @MainActor in
                    healNext(index + 1, healed: healedCount)
                }
            }
        }

        healNext(0, healed: 0)
    }
}
