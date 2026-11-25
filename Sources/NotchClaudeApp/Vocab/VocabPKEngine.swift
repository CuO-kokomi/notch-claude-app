import SwiftUI

// MARK: - 形近词 PK 模式与题型模型

enum VocabPKMode: String, CaseIterable, Identifiable {
    case smart
    case userVocab
    case curated

    static let defaultsKey = "vocabPKMode"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smart: "智能"
        case .userVocab: "生词本"
        case .curated: "精选库"
        }
    }

    var hint: String {
        switch self {
        case .smart: "优先错题、死磕词与生词本动态配对，穿插精选易混对"
        case .userVocab: "全部围绕你个人生词本里的词配对（精选命中 + 词典动态双胞胎）"
        case .curated: "内置 237 组带助记口诀的精选形近词对（优先未做与错题）"
        }
    }
}

struct VocabPKStat: Equatable {
    var pairKey: String
    var wordA: String
    var wordB: String
    var wrongCount: Int
    var correctCount: Int
    var correctStreak: Int
    var lastSeenAt: Date?
    var nextDueAt: Date?

    var needsRetry: Bool {
        wrongCount > 0 && correctStreak == 0
    }

    func isCoolingDown(now: Date = Date()) -> Bool {
        guard correctStreak > 0, let nextDueAt else { return false }
        return nextDueAt > now
    }
}

enum VocabPKOrigin: Equatable {
    case wrongRetry
    case stubborn
    case userVocab
    case curated

    var label: String {
        switch self {
        case .wrongRetry: "错题回炉"
        case .stubborn: "死磕词"
        case .userVocab: "生词本"
        case .curated: "精选"
        }
    }

    var icon: String {
        switch self {
        case .wrongRetry: "arrow.counterclockwise"
        case .stubborn: "flame.fill"
        case .userVocab: "book.fill"
        case .curated: "sparkles"
        }
    }

    var tint: Color {
        switch self {
        case .wrongRetry: .red
        case .stubborn: .orange
        case .userVocab: Color(red: 0.96, green: 0.72, blue: 0.28)
        case .curated: .teal
        }
    }
}

struct VocabPKQuestion: Identifiable, Equatable {
    let id: String
    let pair: ConfusablePair
    let pairKey: String
    let origin: VocabPKOrigin
    /// 若该题锚定了用户生词本里的某个词，记录其小写形式，用于目标偏向抽样（约 70% 测生词、30% 测干扰词）。
    let anchorWordLower: String?
    let isDynamicPair: Bool

    /// 为本题决定考 A 还是考 B：锚定生词时 ~70% 考你的生词、~30% 考干扰词，避免只靠眼熟盲蒙。
    func pickTargetIsA() -> Bool {
        guard let anchor = anchorWordLower else { return Bool.random() }
        let anchorIsA = pair.wordA.lowercased() == anchor
        let anchorIsB = pair.wordB.lowercased() == anchor
        if anchorIsA && !anchorIsB {
            return Int.random(in: 0..<10) < 7
        }
        if anchorIsB && !anchorIsA {
            return Int.random(in: 0..<10) >= 7
        }
        return Bool.random()
    }
}

// MARK: - 自适应形近词 PK 出题引擎

enum VocabPKEngine {
    static func canonicalPairKey(_ a: String, _ b: String) -> String {
        let la = a.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let lb = b.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return la <= lb ? "\(la)|\(lb)" : "\(lb)|\(la)"
    }

    /// 构建带侧重与冷却记忆的 PK 题目队列：
    /// - 你的每个生词（死磕词 / 待背 / 新词 / 其余）都会自动找最佳形近双胞胎：
    ///   1) 命中内置精选词对（附助记口诀）
    ///   2) 命中你词库里的另一形近生词（一题双练）
    ///   3) 从 1.7 万离线词典动态匹配高相似度干扰词（过滤词形变化与同义词）
    /// - 结合 `pk_stats` 错题与连对冷却期排序，答错的置顶、熟透的自动让位。
    static func buildQueue(
        mode: VocabPKMode,
        userWords: [WordItem],
        curatedPairs: [ConfusablePair],
        stats: [String: VocabPKStat],
        now: Date = Date()
    ) -> [VocabPKQuestion] {
        // 索引内置精选对：word -> [ConfusablePair]
        var curatedByWord: [String: [ConfusablePair]] = [:]
        for pair in curatedPairs {
            curatedByWord[pair.wordA.lowercased(), default: []].append(pair)
            curatedByWord[pair.wordB.lowercased(), default: []].append(pair)
        }

        if mode == .curated {
            return buildCuratedOnlyQueue(curatedPairs: curatedPairs, stats: stats, now: now)
        }

        // 按优先级排序用户生词：死磕词 → 到期词 → 新词 → 其余（按权重降序）。
        let prioritizedUsers = userWords.sorted { a, b in
            let ra = userWordRank(a, now: now)
            let rb = userWordRank(b, now: now)
            if ra != rb { return ra < rb }
            if a.priorityScore != b.priorityScore { return a.priorityScore > b.priorityScore }
            return a.encounterCount > b.encounterCount
        }

        var usedKeys = Set<String>()
        var tier1RetryAndStubborn: [VocabPKQuestion] = []
        var tier2UserVocab: [VocabPKQuestion] = []
        var userCooling: [VocabPKQuestion] = []
        var syntheticID: Int64 = -1

        for word in prioritizedUsers {
            let lower = word.word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard lower.count >= 3 else { continue }

            guard let match = resolveBestPair(
                for: word,
                allUserWords: prioritizedUsers,
                curatedByWord: curatedByWord,
                stats: stats,
                usedKeys: usedKeys,
                syntheticID: &syntheticID,
                now: now
            ) else { continue }

            let key = canonicalPairKey(match.pair.wordA, match.pair.wordB)
            usedKeys.insert(key)

            let stat = stats[key]
            let origin: VocabPKOrigin
            if stat?.needsRetry == true {
                origin = .wrongRetry
            } else if word.isStubborn {
                origin = .stubborn
            } else {
                origin = .userVocab
            }

            let q = VocabPKQuestion(
                id: "\(key)#\(origin.label)",
                pair: match.pair,
                pairKey: key,
                origin: origin,
                anchorWordLower: lower,
                isDynamicPair: match.isDynamic
            )

            if stat?.needsRetry == true {
                tier1RetryAndStubborn.insert(q, at: 0)
            } else if stat?.isCoolingDown(now: now) == true && !word.isStubborn {
                userCooling.append(q)
            } else if word.isStubborn {
                tier1RetryAndStubborn.append(q)
            } else {
                tier2UserVocab.append(q)
            }
        }

        if mode == .userVocab {
            return tier1RetryAndStubborn + tier2UserVocab + userCooling
        }

        // .smart 模式：把精选库里「未消耗的错题 / 未做或到期题 / 冷却题」也按梯队整理，再与个人词对自然穿插。
        var curatedRetries: [VocabPKQuestion] = []
        var curatedFreshOrDue: [VocabPKQuestion] = []
        var curatedCooling: [VocabPKQuestion] = []

        for pair in curatedPairs {
            let key = canonicalPairKey(pair.wordA, pair.wordB)
            guard !usedKeys.contains(key) else { continue }
            let stat = stats[key]
            if stat?.needsRetry == true {
                curatedRetries.append(VocabPKQuestion(
                    id: "\(key)#retry",
                    pair: pair,
                    pairKey: key,
                    origin: .wrongRetry,
                    anchorWordLower: nil,
                    isDynamicPair: false
                ))
            } else if stat?.isCoolingDown(now: now) == true {
                curatedCooling.append(VocabPKQuestion(
                    id: "\(key)#cool",
                    pair: pair,
                    pairKey: key,
                    origin: .curated,
                    anchorWordLower: nil,
                    isDynamicPair: false
                ))
            } else {
                curatedFreshOrDue.append(VocabPKQuestion(
                    id: "\(key)#curated",
                    pair: pair,
                    pairKey: key,
                    origin: .curated,
                    anchorWordLower: nil,
                    isDynamicPair: false
                ))
            }
        }

        curatedFreshOrDue.shuffle()
        curatedCooling.shuffle()

        let personalPrimary = tier1RetryAndStubborn + curatedRetries + tier2UserVocab
        guard !personalPrimary.isEmpty else {
            return curatedFreshOrDue + userCooling + curatedCooling
        }

        // 约 75% 个人侧重 + 25% 精选穿插：每 3 道个人/错题穿插 1 道新鲜精选对，既打痛点又不枯燥。
        var merged: [VocabPKQuestion] = []
        var curatedIdx = 0
        for (idx, q) in personalPrimary.enumerated() {
            merged.append(q)
            if (idx + 1) % 3 == 0, curatedIdx < curatedFreshOrDue.count {
                merged.append(curatedFreshOrDue[curatedIdx])
                curatedIdx += 1
            }
        }
        if curatedIdx < curatedFreshOrDue.count {
            merged.append(contentsOf: curatedFreshOrDue[curatedIdx...])
        }
        merged.append(contentsOf: userCooling)
        merged.append(contentsOf: curatedCooling)
        return merged
    }

    private static func buildCuratedOnlyQueue(
        curatedPairs: [ConfusablePair],
        stats: [String: VocabPKStat],
        now: Date
    ) -> [VocabPKQuestion] {
        var retries: [VocabPKQuestion] = []
        var freshOrDue: [VocabPKQuestion] = []
        var cooling: [VocabPKQuestion] = []

        for pair in curatedPairs {
            let key = canonicalPairKey(pair.wordA, pair.wordB)
            let stat = stats[key]
            if stat?.needsRetry == true {
                retries.append(VocabPKQuestion(
                    id: "\(key)#retry",
                    pair: pair,
                    pairKey: key,
                    origin: .wrongRetry,
                    anchorWordLower: nil,
                    isDynamicPair: false
                ))
            } else if stat?.isCoolingDown(now: now) == true {
                cooling.append(VocabPKQuestion(
                    id: "\(key)#cool",
                    pair: pair,
                    pairKey: key,
                    origin: .curated,
                    anchorWordLower: nil,
                    isDynamicPair: false
                ))
            } else {
                freshOrDue.append(VocabPKQuestion(
                    id: "\(key)#curated",
                    pair: pair,
                    pairKey: key,
                    origin: .curated,
                    anchorWordLower: nil,
                    isDynamicPair: false
                ))
            }
        }

        retries.shuffle()
        freshOrDue.shuffle()
        cooling.shuffle()
        return retries + freshOrDue + cooling
    }

    private static func userWordRank(_ word: WordItem, now: Date) -> Int {
        if word.isStubborn { return 0 }
        if word.nextReviewAt <= now { return 1 }
        if word.state == .newCaptured { return 2 }
        if word.state == .familiar { return 3 }
        return 4
    }

    private static func resolveBestPair(
        for word: WordItem,
        allUserWords: [WordItem],
        curatedByWord: [String: [ConfusablePair]],
        stats: [String: VocabPKStat],
        usedKeys: Set<String>,
        syntheticID: inout Int64,
        now: Date
    ) -> (pair: ConfusablePair, isDynamic: Bool)? {
        let lower = word.word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // 1. 优先命中内置精选词对（自带助记口诀）
        if let matches = curatedByWord[lower] {
            let available = matches.filter { !usedKeys.contains(canonicalPairKey($0.wordA, $0.wordB)) }
            if let best = available.min(by: { a, b in
                let sa = stats[canonicalPairKey(a.wordA, a.wordB)]
                let sb = stats[canonicalPairKey(b.wordA, b.wordB)]
                if (sa?.needsRetry ?? false) != (sb?.needsRetry ?? false) {
                    return sa?.needsRetry ?? false
                }
                return (sa?.isCoolingDown(now: now) ?? false) == false && (sb?.isCoolingDown(now: now) ?? false) == true
            }) {
                return (best, false)
            }
        }

        // 确保生词自身有释义（无释义时从离线词典现补）。
        let selfDict = word.definition.isEmpty ? LocalDictionary.lookup(word.word) : nil
        let selfDef = word.definition.isEmpty ? (selfDict?.definition ?? "") : word.definition
        let selfPos = word.pos.isEmpty ? (selfDict?.pos ?? "") : word.pos
        guard !selfDef.isEmpty else { return nil }

        // 2. 其次在用户自己的词库里找形近冤家（一题同时练两个自己的生词！）
        for other in allUserWords {
            let otherLower = other.word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard otherLower != lower,
                  VocabMorphology.areConfusable(lower, otherLower) else { continue }
            let key = canonicalPairKey(lower, otherLower)
            guard !usedKeys.contains(key) else { continue }
            let otherDict = other.definition.isEmpty ? LocalDictionary.lookup(other.word) : nil
            let otherDef = other.definition.isEmpty ? (otherDict?.definition ?? "") : other.definition
            let otherPos = other.pos.isEmpty ? (otherDict?.pos ?? "") : other.pos
            guard !otherDef.isEmpty else { continue }

            syntheticID -= 1
            let pair = ConfusablePair(
                id: syntheticID,
                wordA: word.word,
                posA: selfPos,
                defA: selfDef,
                wordB: other.word,
                posB: otherPos,
                defB: otherDef,
                mnemonic: "同在你生词本里的形近冤家，注意标红差异字母。"
            )
            return (pair, true)
        }

        // 3. 最后从 1.7 万离线词典动态匹配编辑距离 1–2 的高相似度干扰词！
        let distractors = LocalDictionary.findConfusableDistractors(
            for: word.word,
            preferredPOS: selfPos,
            targetDefinition: selfDef,
            limit: 4
        )
        for distractor in distractors {
            let key = canonicalPairKey(word.word, distractor.word)
            guard !usedKeys.contains(key) else { continue }
            syntheticID -= 1
            let pair = ConfusablePair(
                id: syntheticID,
                wordA: word.word,
                posA: selfPos,
                defA: selfDef,
                wordB: distractor.word,
                posB: distractor.pos,
                defB: distractor.definition,
                mnemonic: ""
            )
            return (pair, true)
        }

        return nil
    }
}
