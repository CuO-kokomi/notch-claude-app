import Foundation

// MARK: - 记忆漏斗四态

enum MemoryState: String, CaseIterable, Codable, Identifiable {
    case newCaptured = "newCaptured" // 新捕获
    case stubborn = "stubborn"       // 死磕区（错 >= 2 次或重复录入）
    case familiar = "familiar"       // 混脸熟（连续正确 1~2 次）
    case mastered = "mastered"       // 已拿捏（连续正确 3 次以上）

    var id: String { rawValue }

    var title: String {
        switch self {
        case .newCaptured: return "新捕获"
        case .stubborn: return "死磕区"
        case .familiar: return "混脸熟"
        case .mastered: return "已拿捏"
        }
    }

    var icon: String {
        switch self {
        case .newCaptured: return "sparkles"
        case .stubborn: return "flame.fill"
        case .familiar: return "leaf.fill"
        case .mastered: return "checkmark.seal.fill"
        }
    }
}

// MARK: - 生词条目

struct WordItem: Identifiable, Codable, Hashable {
    let id: Int64
    var word: String
    var phonetic: String
    var pos: String
    var definition: String
    var customNote: String
    var tags: String
    var state: MemoryState
    var encounterCount: Int
    var lapseCount: Int
    var correctCount: Int
    var reviewCount: Int
    var priorityScore: Double
    var nextReviewAt: Date
    var lastReviewedAt: Date?
    var createdAt: Date

    init(
        id: Int64 = 0,
        word: String,
        phonetic: String = "",
        pos: String = "",
        definition: String = "",
        customNote: String = "",
        tags: String = "CET6",
        state: MemoryState = .newCaptured,
        encounterCount: Int = 1,
        lapseCount: Int = 0,
        correctCount: Int = 0,
        reviewCount: Int = 0,
        priorityScore: Double = 1.0,
        nextReviewAt: Date = Date(),
        lastReviewedAt: Date? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.word = word
        self.phonetic = phonetic
        self.pos = pos
        self.definition = definition
        self.customNote = customNote
        self.tags = tags
        self.state = state
        self.encounterCount = encounterCount
        self.lapseCount = lapseCount
        self.correctCount = correctCount
        self.reviewCount = reviewCount
        self.priorityScore = priorityScore
        self.nextReviewAt = nextReviewAt
        self.lastReviewedAt = lastReviewedAt
        self.createdAt = createdAt
    }

    var isDue: Bool { nextReviewAt <= Date() }
    var isStubborn: Bool { state == .stubborn }
}

// MARK: - 学习统计 & 备份结构

struct StudyDay: Identifiable, Hashable {
    let id: String // yyyy-MM-dd（本地时区）
    let date: Date
    let reviews: Int
    let newWords: Int

    init(date: Date, reviews: Int, newWords: Int) {
        self.id = StudyStats.dayString(date)
        self.date = date
        self.reviews = reviews
        self.newWords = newWords
    }
}

struct StudyStats: Equatable {
    let todayReviews: Int
    let todayNewWords: Int
    let streak: Int
    let last30Days: [StudyDay]

    init(todayReviews: Int = 0, todayNewWords: Int = 0, streak: Int = 0, last30Days: [StudyDay] = []) {
        self.todayReviews = todayReviews
        self.todayNewWords = todayNewWords
        self.streak = streak
        self.last30Days = last30Days
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func dayString(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }
}

struct ReviewLogEntry: Identifiable, Codable, Hashable {
    let id: Int64
    let wordId: Int64
    let word: String
    let rating: Int
    let wasNew: Bool
    let reviewedAt: Date
    let localDay: String
}

enum VocabDataError: LocalizedError {
    case invalidMessage(String)

    var errorDescription: String? {
        switch self {
        case .invalidMessage(let message): return message
        }
    }
}

struct VocabBackup: Codable {
    let schemaVersion: Int
    let exportedAt: Date
    let words: [WordItem]
    let reviewLogs: [ReviewLogEntry]

    init(schemaVersion: Int = 1, exportedAt: Date = Date(), words: [WordItem], reviewLogs: [ReviewLogEntry]) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.words = words
        self.reviewLogs = reviewLogs
    }
}

// MARK: - 形近词雷达 & 差异字母高亮

struct DiffHighlightSegment: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isDifferent: Bool
}

enum VocabMorphology {
    static func candidateLemmas(for rawWord: String) -> [String] {
        LocalDictionary.candidateLemmas(rawWord)
    }

    static func levenshteinDistance(_ s1: String, _ s2: String) -> Int {
        let a = Array(s1.lowercased())
        let b = Array(s2.lowercased())
        let m = a.count, n = b.count
        if m == 0 { return n }
        if n == 0 { return m }

        var matrix = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        for i in 0...m { matrix[i][0] = i }
        for j in 0...n { matrix[0][j] = j }
        for i in 1...m {
            for j in 1...n {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                matrix[i][j] = min(
                    matrix[i - 1][j] + 1,
                    matrix[i][j - 1] + 1,
                    matrix[i - 1][j - 1] + cost
                )
            }
        }
        return matrix[m][n]
    }

    static func areConfusable(_ s1: String, _ s2: String) -> Bool {
        let w1 = s1.lowercased()
        let w2 = s2.lowercased()
        guard w1 != w2, abs(w1.count - w2.count) <= 2, w1.count >= 4, w2.count >= 4 else { return false }
        return levenshteinDistance(w1, w2) <= 2
    }

    static func computeDiffSegments(word: String, compareTo other: String) -> [DiffHighlightSegment] {
        let w1 = Array(word)
        let w2 = Array(other)
        guard !w1.isEmpty else { return [] }
        guard !w2.isEmpty else { return [DiffHighlightSegment(text: word, isDifferent: false)] }

        var prefixLen = 0
        while prefixLen < w1.count && prefixLen < w2.count
                && w1[prefixLen].lowercased() == w2[prefixLen].lowercased() {
            prefixLen += 1
        }
        var suffixLen = 0
        while suffixLen < (w1.count - prefixLen) && suffixLen < (w2.count - prefixLen) {
            let i1 = w1.count - 1 - suffixLen
            let i2 = w2.count - 1 - suffixLen
            if w1[i1].lowercased() == w2[i2].lowercased() {
                suffixLen += 1
            } else {
                break
            }
        }

        var segments: [DiffHighlightSegment] = []
        if prefixLen > 0 {
            segments.append(DiffHighlightSegment(text: String(w1[0..<prefixLen]), isDifferent: false))
        }
        let midStart = prefixLen
        let midEnd = w1.count - suffixLen
        if midEnd > midStart {
            segments.append(DiffHighlightSegment(text: String(w1[midStart..<midEnd]), isDifferent: true))
        }
        if suffixLen > 0 {
            segments.append(DiffHighlightSegment(text: String(w1[(w1.count - suffixLen)..<w1.count]), isDifferent: false))
        }
        return segments
    }
}
