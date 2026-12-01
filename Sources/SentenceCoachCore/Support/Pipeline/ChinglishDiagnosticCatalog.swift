import Foundation

public struct ChinglishDiagnosticMatch: Equatable, Sendable {
    public let ruleID: String
    public let matchedText: String
    public let rangeInTextUTF16: NSRange
    public let replacementText: String
    public let ghostSlotHint: String
    public let reasonZh: String
    public let examples: [String]
    public let errorTag: String
    public let isPureSlotHint: Bool
}

/// Fast (< 1ms) local linguistic & Chinglish diagnostic analyzer used for:
/// 1. Scene 2 real-time inline collocation & grammar scaffolding near the caret (no whole-sentence auto-completion).
/// 2. Authoritative linguistic grounding & deterministic minimal-fix rules for Scene 3 sentence review.
public enum ChinglishDiagnosticCatalog {

    private static let commonBaseVerbsToIng: [String: String] = [
        "see": "seeing", "hear": "hearing", "meet": "meeting", "work": "working",
        "receive": "receiving", "discuss": "discussing", "have": "having", "join": "joining",
        "get": "getting", "learn": "learning", "read": "reading", "talk": "talking",
        "attend": "attending", "collaborate": "collaborating", "visit": "visiting",
        "build": "building", "try": "trying", "share": "sharing", "explore": "exploring",
        "start": "starting", "make": "making", "do": "doing", "be": "being",
        "use": "using", "write": "writing", "solve": "solving", "improve": "improving",
        "help": "helping", "speak": "speaking", "play": "playing", "go": "going",
        "come": "coming", "take": "taking", "give": "giving", "find": "finding",
        "know": "knowing", "watch": "watching", "buy": "buying", "ship": "shipping",
        "test": "testing", "launch": "launching", "review": "reviewing", "sync": "syncing",
        "tell": "telling", "fix": "fixing", "send": "sending", "check": "checking",
        "update": "updating", "create": "creating", "add": "adding", "remove": "removing",
        "delete": "deleting", "run": "running", "deploy": "deploying", "reply": "replying",
        "answer": "answering", "ask": "asking", "call": "calling", "wait": "waiting",
        "change": "changing", "finish": "finishing", "open": "opening", "close": "closing",
        "explain": "explaining", "support": "supporting", "invite": "inviting", "let": "letting"
    ]

    private static let uncountableNouns: [String: (singular: String, example: String)] = [
        "advices": ("advice", "some advice / a piece of advice"),
        "informations": ("information", "more information / helpful details"),
        "equipments": ("equipment", "new equipment / pieces of equipment"),
        "furnitures": ("furniture", "office furniture"),
        "homeworks": ("homework", "much homework"),
        "feedbacks": ("feedback", "helpful feedback"),
        "knowledges": ("knowledge", "domain knowledge"),
        "softwares": ("software", "open-source software"),
        "baggages": ("baggage", "carry-on baggage"),
        "luggages": ("luggage", "two pieces of luggage"),
        "researches": ("research", "further research"),
        "evidences": ("evidence", "strong evidence"),
        "traffics": ("traffic", "heavy traffic"),
        "progresses": ("progress", "good progress")
    ]

    private static let analyticComparatives: [String: String] = [
        "fast": "faster", "easy": "easier", "good": "better", "bad": "worse",
        "big": "bigger", "small": "smaller", "cheap": "cheaper", "high": "higher",
        "low": "lower", "clear": "clearer", "early": "earlier", "quick": "quicker",
        "simple": "simpler", "safe": "safer", "long": "longer", "short": "shorter",
        "hard": "harder", "soon": "sooner", "strong": "stronger", "clean": "cleaner",
        "close": "closer", "large": "larger", "nice": "nicer", "smart": "smarter",
        "slow": "slower", "warm": "warmer", "cool": "cooler", "old": "older",
        "young": "younger", "deep": "deeper", "wide": "wider", "light": "lighter",
        "heavy": "heavier"
    ]

    private static let alreadyComparativeAdjectives: Set<String> = [
        "faster", "slower", "better", "worse", "easier", "harder", "higher", "lower",
        "bigger", "smaller", "larger", "shorter", "longer", "quicker", "clearer",
        "simpler", "safer", "cheaper", "closer", "earlier", "sooner", "stronger",
        "weaker", "cleaner", "smarter", "nicer", "warmer", "cooler", "older",
        "younger", "richer", "poorer", "deeper", "wider", "thinner", "thicker",
        "lighter", "heavier", "brighter", "darker", "louder", "quieter"
    ]

    private static let irregularPastMap: [String: String] = [
        "done": "did", "gone": "went", "seen": "saw", "been": "was",
        "taken": "took", "given": "gave", "written": "wrote", "spoken": "spoke",
        "broken": "broke", "chosen": "chose", "driven": "drove", "eaten": "ate",
        "fallen": "fell", "forgotten": "forgot", "known": "knew", "begun": "began",
        "run": "ran", "come": "came", "become": "became"
    ]

    /// Detects the most relevant mid-sentence inline collocation scaffold near the end of `precedingText`.
    public static func detectInlineScaffold(in precedingText: String) -> InlineCollocationScaffold? {
        let clauseInfo = extractActiveClause(from: precedingText)
        let clause = clauseInfo.clause
        let clauseOffsetUTF16 = clauseInfo.offsetUTF16
        guard !clause.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        let matches = scanMatches(in: clause, baseOffsetUTF16: clauseOffsetUTF16, includeSlotPrompts: true)
        let clauseEndUTF16 = clauseOffsetUTF16 + (clause as NSString).length

        guard let picked = matches.last(where: { clauseEndUTF16 - ($0.rangeInTextUTF16.location + $0.rangeInTextUTF16.length) <= 38 })
            ?? matches.last(where: { !$0.isPureSlotHint })
        else {
            return nil
        }

        return InlineCollocationScaffold(
            ruleID: picked.ruleID,
            matchedText: picked.matchedText,
            replaceRangeUTF16: picked.rangeInTextUTF16,
            replacementText: picked.replacementText,
            ghostSlotHint: picked.ghostSlotHint,
            reasonZh: picked.reasonZh,
            examples: picked.examples,
            errorTag: picked.errorTag,
            isPureSlotHint: picked.isPureSlotHint
        )
    }

    /// Scans an entire sentence for all high-confidence Chinglish & grammar traps.
    public static func diagnosticNotes(for sentence: String) -> [ChinglishDiagnosticMatch] {
        scanMatches(in: sentence, baseOffsetUTF16: 0, includeSlotPrompts: false)
    }

    /// Combines up to 2 distinct rule explanations into a crisp, complete Chinese coaching tip without mid-word cuts.
    public static func combinedReasonZh(for matches: [ChinglishDiagnosticMatch]) -> String {
        var seen = Set<String>()
        var parts: [String] = []
        for m in matches where !m.isPureSlotHint {
            if seen.insert(m.ruleID).inserted {
                parts.append(m.reasonZh)
                if parts.count >= 2 { break }
            }
        }
        return parts.joined(separator: "；")
    }

    /// Applies deterministic minimal fixes from matched rules onto `sentence` (iterative up to 3 passes for overlapping transforms).
    public static func applyRuleFixes(to sentence: String) -> String {
        var current = sentence
        for _ in 0..<3 {
            let matches = scanMatches(in: current, baseOffsetUTF16: 0, includeSlotPrompts: false)
                .filter { !$0.isPureSlotHint }
            guard !matches.isEmpty else { break }

            // Filter out overlapping matches in a single pass (keep non-overlapping from left to right, apply right to left)
            var nonOverlapping: [ChinglishDiagnosticMatch] = []
            var lastEnd = 0
            for m in matches.sorted(by: { $0.rangeInTextUTF16.location < $1.rangeInTextUTF16.location }) {
                if m.rangeInTextUTF16.location >= lastEnd {
                    nonOverlapping.append(m)
                    lastEnd = m.rangeInTextUTF16.location + m.rangeInTextUTF16.length
                }
            }

            let mutable = NSMutableString(string: current)
            for m in nonOverlapping.reversed() {
                if m.rangeInTextUTF16.location + m.rangeInTextUTF16.length <= mutable.length {
                    mutable.replaceCharacters(in: m.rangeInTextUTF16, with: m.replacementText)
                }
            }
            let updated = mutable as String
            if updated == current { break }
            current = updated
        }
        // Normalize accidental full-width Chinese IME sentence-ending punctuation on English sentences
        if current.hasSuffix("。") {
            current = String(current.dropLast()) + "."
        } else if current.hasSuffix("？") {
            current = String(current.dropLast()) + "?"
        } else if current.hasSuffix("！") {
            current = String(current.dropLast()) + "!"
        }
        return current
    }

    // MARK: - Internal Scanner

    private static func extractActiveClause(from precedingText: String) -> (clause: String, offsetUTF16: Int) {
        let ns = precedingText as NSString
        guard ns.length > 0 else { return ("", 0) }

        var idx = ns.length - 1
        while idx >= 0 {
            let ch = ns.character(at: idx)
            if ch == 10 || ch == 13 {
                let start = idx + 1
                return (ns.substring(from: start), start)
            }
            if (ch == 0x3002 || ch == 0xFF1F || ch == 0xFF01), idx + 1 < ns.length {
                let start = idx + 1
                return (ns.substring(from: start), start)
            }
            if (ch == 46 || ch == 63 || ch == 33), idx + 1 < ns.length {
                let next = ns.character(at: idx + 1)
                if next == 32 || next == 9 {
                    let start = idx + 1
                    return (ns.substring(from: start), start)
                }
            }
            idx -= 1
        }
        return (precedingText, 0)
    }

    private static func scanMatches(
        in text: String,
        baseOffsetUTF16: Int,
        includeSlotPrompts: Bool
    ) -> [ChinglishDiagnosticMatch] {
        var results: [ChinglishDiagnosticMatch] = []
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)

        // 1. look forward to + base verb
        if let regex = try? NSRegularExpression(
            pattern: #"\b(look(?:s|ed|ing)?\s+forward\s+to\s+)([a-zA-Z]+)\b"#,
            options: [.caseInsensitive]
        ) {
            for m in regex.matches(in: text, range: fullRange) {
                let verbRange = m.range(at: 2)
                let verb = nsText.substring(with: verbRange).lowercased()
                if let ing = commonBaseVerbsToIng[verb] {
                    results.append(ChinglishDiagnosticMatch(
                        ruleID: "look_forward_to_ing",
                        matchedText: nsText.substring(with: verbRange),
                        rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + verbRange.location, length: verbRange.length),
                        replacementText: ing,
                        ghostSlotHint: "→ \(ing) [verb-ing / noun]",
                        reasonZh: "look forward to 的 to 是介词，后接 doing 或名词",
                        examples: ["seeing the demo", "hearing from you"],
                        errorTag: "非谓语搭配",
                        isPureSlotHint: false
                    ))
                }
            }
        }

        // 2. Other preposition-to phrases + base verb
        if let regex = try? NSRegularExpression(
            pattern: #"\b((?:am|is|are|was|were|be|been|get|getting|got)\s+used\s+to\s+|contribute(?:s|d)?\s+to\s+|object(?:s|ed)?\s+to\s+|pay(?:s|ing)?\s+attention\s+to\s+)([a-zA-Z]+)\b"#,
            options: [.caseInsensitive]
        ) {
            for m in regex.matches(in: text, range: fullRange) {
                let verbRange = m.range(at: 2)
                let verb = nsText.substring(with: verbRange).lowercased()
                if let ing = commonBaseVerbsToIng[verb] {
                    results.append(ChinglishDiagnosticMatch(
                        ruleID: "prep_to_ing",
                        matchedText: nsText.substring(with: verbRange),
                        rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + verbRange.location, length: verbRange.length),
                        replacementText: ing,
                        ghostSlotHint: "→ \(ing) [此处 to 为介词 + doing]",
                        reasonZh: "该短语中的 to 是介词，后面应接动词 -ing 形式",
                        examples: ["\(ing) together", "\(ing) the details"],
                        errorTag: "介词搭配",
                        isPureSlotHint: false
                    ))
                }
            }
        }

        // 2b. Prepositions (for / without / instead of / before / after / interested in / good at) + bare verb
        if let regex = try? NSRegularExpression(
            pattern: #"\b(thanks\s+for|thank\s+you\s+for|sorry\s+for|apologize\s+for|without|instead\s+of|interested\s+in|good\s+at|capable\s+of|tired\s+of|before|after)\s+([a-zA-Z]+)\b"#,
            options: [.caseInsensitive]
        ) {
            let pronounsAndDeterminers: Set<String> = [
                "you", "me", "him", "her", "us", "them", "it", "this", "that", "these", "those",
                "the", "a", "an", "my", "your", "our", "his", "their", "all", "any", "some", "no",
                "help", "work", "support", "review", "launch", "test", "call", "change", "update", "reply"
            ]
            for m in regex.matches(in: text, range: fullRange) {
                let prepPhrase = nsText.substring(with: m.range(at: 1))
                let verbRange = m.range(at: 2)
                let rawVerb = nsText.substring(with: verbRange)
                let lowerVerb = rawVerb.lowercased()
                // Note: words like "for help." are valid nouns, UNLESS followed by an object pronoun like "for tell me" / "for help me"!
                let afterVerbStart = verbRange.location + verbRange.length
                let restAfterVerb = afterVerbStart < nsText.length ? nsText.substring(from: afterVerbStart) : ""
                let followedByObjectPronoun = restAfterVerb.range(
                    of: #"^\s+(me|you|him|her|us|them|it|this|that|the|a|an|my|our|your)\b"#,
                    options: [.regularExpression, .caseInsensitive]
                ) != nil

                if let ing = commonBaseVerbsToIng[lowerVerb],
                   (!pronounsAndDeterminers.contains(lowerVerb) || followedByObjectPronoun) {
                    // For before/after, skip if followed by a finite clause ("after we finish") — here `lowerVerb` is directly after before/after
                    results.append(ChinglishDiagnosticMatch(
                        ruleID: "prep_bare_verb_ing",
                        matchedText: rawVerb,
                        rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + verbRange.location, length: verbRange.length),
                        replacementText: ing,
                        ghostSlotHint: "→ \(ing) [介词后接动词 -ing]",
                        reasonZh: "介词短语（\(prepPhrase.lowercased())）后接动词需用 -ing 形式（\(ing)）",
                        examples: ["thanks for \(ing)", "without \(ing)"],
                        errorTag: "介词搭配",
                        isPureSlotHint: false
                    ))
                }
            }
        }

        // 3. Redundant prepositions after transitive verbs (discuss about, contact with, emphasize on, etc.)
        let redundantPrepPatterns: [(id: String, pattern: String, reason: String, examples: [String])] = [
            ("discuss_about", #"\b(discuss(?:es|ed|ing)?)\s+about\b"#, "discuss 是及物动词，直接接宾语，不加 about", ["discuss the plan", "discussed this requirement"]),
            ("contact_with", #"\b(contact(?:s|ed|ing)?)\s+with\b"#, "contact 作动词时直接接人，不加 with", ["contact support", "contacted him directly"]),
            ("emphasize_on", #"\b(emphasize(?:s|d)?|emphasising|emphasizing)\s+on\b"#, "emphasize 是及物动词，直接接宾语，不加 on", ["emphasize code quality"]),
            ("marry_with", #"\b(marry|married|marrying)\s+with\b"#, "表示和某人结婚直接用 marry sb，不用 marry with", ["married her college friend"]),
            ("enter_into_place", #"\b(enter(?:s|ed|ing)?)\s+into\s+(the\s+(?:room|office|meeting|building|hall|call))\b"#, "进入具体空间或会议直接用 enter，不加 into", ["enter the meeting"])
        ]
        for rule in redundantPrepPatterns {
            if let regex = try? NSRegularExpression(pattern: rule.pattern, options: [.caseInsensitive]) {
                for m in regex.matches(in: text, range: fullRange) {
                    let verbPart = nsText.substring(with: m.range(at: 1))
                    let replacement: String
                    if m.numberOfRanges >= 3 {
                        replacement = "\(verbPart) \(nsText.substring(with: m.range(at: 2)))"
                    } else {
                        replacement = verbPart
                    }
                    results.append(ChinglishDiagnosticMatch(
                        ruleID: rule.id,
                        matchedText: nsText.substring(with: m.range),
                        rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + m.range.location, length: m.range.length),
                        replacementText: replacement,
                        ghostSlotHint: "→ \(replacement) [去掉多余介词]",
                        reasonZh: rule.reason,
                        examples: rule.examples,
                        errorTag: "及物动词多加介词",
                        isPureSlotHint: false
                    ))
                }
            }
        }

        // 4a. suggest / recommend sb to do
        if let regex = try? NSRegularExpression(
            pattern: #"\b(suggest(?:s|ed|ing)?|recommend(?:s|ed|ing)?)\s+(me|you|him|her|us|them|everyone|somebody|someone)\s+to\s+([a-zA-Z]+)\b"#,
            options: [.caseInsensitive]
        ) {
            for m in regex.matches(in: text, range: fullRange) {
                let verb = nsText.substring(with: m.range(at: 1))
                let pronounObj = nsText.substring(with: m.range(at: 2)).lowercased()
                let actionVerb = nsText.substring(with: m.range(at: 3))
                let subjMap = ["me": "I", "you": "you", "him": "he", "her": "she", "us": "we", "them": "they"]
                let subj = subjMap[pronounObj] ?? pronounObj
                let replacement = "\(verb) that \(subj) \(actionVerb)"
                results.append(ChinglishDiagnosticMatch(
                    ruleID: "suggest_sb_to_do",
                    matchedText: nsText.substring(with: m.range),
                    rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + m.range.location, length: m.range.length),
                    replacementText: replacement,
                    ghostSlotHint: "→ \(verb) that \(subj) \(actionVerb)",
                    reasonZh: "英文不说 \(verb.lowercased()) sb to do，改用 doing 或 that 从句",
                    examples: ["suggest trying this", "suggest that we wait"],
                    errorTag: "动宾搭配",
                    isPureSlotHint: false
                ))
            }
        }

        // 4b. suggest + indirect person pronoun + wh-clause / noun ("suggest me how...", "suggest us what...")
        if let regex = try? NSRegularExpression(
            pattern: #"\b(suggest)(s|ed|ing)?\s+(me|us|him|her|them)\b(?!\s+to\b)"#,
            options: [.caseInsensitive]
        ) {
            for m in regex.matches(in: text, range: fullRange) {
                let rawStem = nsText.substring(with: m.range(at: 1))
                let suffix = m.range(at: 2).location != NSNotFound ? nsText.substring(with: m.range(at: 2)).lowercased() : ""
                let pronoun = nsText.substring(with: m.range(at: 3))
                let adviseForm: String
                switch suffix {
                case "s": adviseForm = "advises"
                case "ed": adviseForm = "advised"
                case "ing": adviseForm = "advising"
                default: adviseForm = "advise"
                }
                let fixedVerb = preserveLeadingCase(from: rawStem, target: adviseForm)
                let replacement = "\(fixedVerb) \(pronoun)"
                results.append(ChinglishDiagnosticMatch(
                    ruleID: "suggest_indirect_object",
                    matchedText: nsText.substring(with: m.range),
                    rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + m.range.location, length: m.range.length),
                    replacementText: replacement,
                    ghostSlotHint: "→ \(replacement) [suggest 不直接接人作宾语]",
                    reasonZh: "suggest 不能直接接人（不说 suggest me），改用 advise me 或 suggest to me",
                    examples: ["advise me on how to reply", "suggest a plan to me"],
                    errorTag: "动宾搭配",
                    isPureSlotHint: false
                ))
            }
        }

        // 4c. reply + person without "to" ("reply him", "reply me", "reply the client")
        if let regex = try? NSRegularExpression(
            pattern: #"\b(reply|replies|replied|replying)\s+(me|him|her|us|them|you|the\s+(?:client|customer|user|team|sender|manager|vendor))\b"#,
            options: [.caseInsensitive]
        ) {
            for m in regex.matches(in: text, range: fullRange) {
                let verb = nsText.substring(with: m.range(at: 1))
                let person = nsText.substring(with: m.range(at: 2))
                let replacement = "\(verb) to \(person)"
                results.append(ChinglishDiagnosticMatch(
                    ruleID: "reply_to_person",
                    matchedText: nsText.substring(with: m.range),
                    rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + m.range.location, length: m.range.length),
                    replacementText: replacement,
                    ghostSlotHint: "→ \(replacement) [reply 后接人需加 to]",
                    reasonZh: "reply 表示回复某人时是不及物动词，需用 reply to sb",
                    examples: ["reply to him", "reply to the client"],
                    errorTag: "介词搭配",
                    isPureSlotHint: false
                ))
            }
        }

        // 5. Uncountable nouns pluralized
        if let regex = try? NSRegularExpression(
            pattern: #"\b(advices|informations|equipments|furnitures|homeworks|feedbacks|knowledges|softwares|baggages|luggages|researches|evidences|traffics|progresses)\b"#,
            options: [.caseInsensitive]
        ) {
            for m in regex.matches(in: text, range: fullRange) {
                let rawWord = nsText.substring(with: m.range)
                let lower = rawWord.lowercased()
                if let info = uncountableNouns[lower] {
                    let fixed = preserveLeadingCase(from: rawWord, target: info.singular)
                    results.append(ChinglishDiagnosticMatch(
                        ruleID: "uncountable_\(info.singular)",
                        matchedText: rawWord,
                        rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + m.range.location, length: m.range.length),
                        replacementText: fixed,
                        ghostSlotHint: "→ \(fixed) [不可数名词不加 -s]",
                        reasonZh: "\(info.singular) 是不可数名词，不能加 -s",
                        examples: [info.example],
                        errorTag: "不可数名词",
                        isPureSlotHint: false
                    ))
                }
            }
        }

        // 6. very + verb
        if let regex = try? NSRegularExpression(
            pattern: #"\bvery\s+(like|love|enjoy|appreciate|agree|recommend|support|need|want|prefer|admire)\b"#,
            options: [.caseInsensitive]
        ) {
            for m in regex.matches(in: text, range: fullRange) {
                let rawMatch = nsText.substring(with: m.range)
                let verb = nsText.substring(with: m.range(at: 1))
                let replacement = preserveLeadingCase(from: rawMatch, target: "really \(verb)")
                results.append(ChinglishDiagnosticMatch(
                    ruleID: "very_plus_verb",
                    matchedText: rawMatch,
                    rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + m.range.location, length: m.range.length),
                    replacementText: replacement,
                    ghostSlotHint: "→ \(replacement) [very 不直接修饰动词]",
                    reasonZh: "very 不能直接修饰动词，改用 really 或 greatly",
                    examples: ["really appreciate your help", "greatly appreciate it"],
                    errorTag: "副词修饰",
                    isPureSlotHint: false
                ))
            }
        }

        // 7a. Double comparatives ("more faster", "more better", "more easier")
        if let regex = try? NSRegularExpression(
            pattern: #"\bmore\s+([a-zA-Z]+)\b"#,
            options: [.caseInsensitive]
        ) {
            for m in regex.matches(in: text, range: fullRange) {
                let wordRange = m.range(at: 1)
                let rawSecond = nsText.substring(with: wordRange)
                let lowerSecond = rawSecond.lowercased()

                if alreadyComparativeAdjectives.contains(lowerSecond) {
                    let rawMatch = nsText.substring(with: m.range)
                    let fixed = preserveLeadingCase(from: rawMatch, target: rawSecond)
                    results.append(ChinglishDiagnosticMatch(
                        ruleID: "double_comparative_\(lowerSecond)",
                        matchedText: rawMatch,
                        rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + m.range.location, length: m.range.length),
                        replacementText: fixed,
                        ghostSlotHint: "→ \(fixed) [去掉重复比较级 more]",
                        reasonZh: "\(lowerSecond) 本身已是形容词/副词比较级，前面不能再加 more",
                        examples: ["make startup \(lowerSecond)", "much \(lowerSecond) than before"],
                        errorTag: "比较级",
                        isPureSlotHint: false
                    ))
                } else if let synthetic = analyticComparatives[lowerSecond] {
                    // 7b. Analytic comparatives ("more fast" -> "faster")
                    let rawMatch = nsText.substring(with: m.range)
                    let fixed = preserveLeadingCase(from: rawMatch, target: synthetic)
                    results.append(ChinglishDiagnosticMatch(
                        ruleID: "comparative_\(lowerSecond)",
                        matchedText: rawMatch,
                        rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + m.range.location, length: m.range.length),
                        replacementText: fixed,
                        ghostSlotHint: "→ \(fixed) [比较级直接变形]",
                        reasonZh: "\(lowerSecond) 的比较级直接用 \(synthetic)，不加 more",
                        examples: ["make it \(synthetic)", "much \(synthetic) than before"],
                        errorTag: "比较级",
                        isPureSlotHint: false
                    ))
                }
            }
        }

        // 8. open / close appliances
        if let regex = try? NSRegularExpression(
            pattern: #"\b(open|opened|opening|close|closed|closing)\s+(the\s+(?:light|lights|tv|television|ac|air\s+conditioner|computer|laptop|phone|mic|microphone|camera))\b"#,
            options: [.caseInsensitive]
        ) {
            for m in regex.matches(in: text, range: fullRange) {
                let rawVerb = nsText.substring(with: m.range(at: 1))
                let obj = nsText.substring(with: m.range(at: 2))
                let vLower = rawVerb.lowercased()
                let phrasal: String
                if vLower.hasPrefix("open") {
                    if vLower == "opened" { phrasal = "turned on" }
                    else if vLower == "opening" { phrasal = "turning on" }
                    else { phrasal = "turn on" }
                } else {
                    if vLower == "closed" { phrasal = "turned off" }
                    else if vLower == "closing" { phrasal = "turning off" }
                    else { phrasal = "turn off" }
                }
                let fixedPhrase = preserveLeadingCase(from: rawVerb, target: "\(phrasal) \(obj)")
                results.append(ChinglishDiagnosticMatch(
                    ruleID: "open_close_appliance",
                    matchedText: nsText.substring(with: m.range),
                    rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + m.range.location, length: m.range.length),
                    replacementText: fixedPhrase,
                    ghostSlotHint: "→ \(fixedPhrase)",
                    reasonZh: "电器/设备开关用 turn on / turn off，不用 open / close",
                    examples: ["turn on the camera", "turn off the light"],
                    errorTag: "动宾搭配",
                    isPureSlotHint: false
                ))
            }
        }

        // 9. according to me
        if let regex = try? NSRegularExpression(pattern: #"\baccording\s+to\s+me\b"#, options: [.caseInsensitive]) {
            for m in regex.matches(in: text, range: fullRange) {
                let raw = nsText.substring(with: m.range)
                let fixed = preserveLeadingCase(from: raw, target: "in my view")
                results.append(ChinglishDiagnosticMatch(
                    ruleID: "according_to_me",
                    matchedText: raw,
                    rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + m.range.location, length: m.range.length),
                    replacementText: fixed,
                    ghostSlotHint: "→ \(fixed) / I think",
                    reasonZh: "according to 只引述他人；表达自己观点用 in my view",
                    examples: ["In my view, we should ship v1 first."],
                    errorTag: "中式直译",
                    isPureSlotHint: false
                ))
            }
        }

        // 10. Standalone "How to + verb ... ?" pseudo-question
        if let regex = try? NSRegularExpression(
            pattern: #"^\s*(how)\s+to\s+([a-zA-Z]+)\b"#,
            options: [.caseInsensitive]
        ), text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") {
            if let m = regex.firstMatch(in: text, range: fullRange) {
                let howWord = nsText.substring(with: m.range(at: 1))
                let verbWord = nsText.substring(with: m.range(at: 2))
                let subRange = NSRange(
                    location: m.range(at: 1).location,
                    length: (m.range(at: 2).location + m.range(at: 2).length) - m.range(at: 1).location
                )
                let replacement = preserveLeadingCase(from: howWord, target: "how can we \(verbWord)")
                results.append(ChinglishDiagnosticMatch(
                    ruleID: "how_to_question",
                    matchedText: nsText.substring(with: subRange),
                    rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + subRange.location, length: subRange.length),
                    replacementText: replacement,
                    ghostSlotHint: "→ \(replacement) [完整问句需加助动词与主语]",
                    reasonZh: "How to do 是名词短语而非完整问句，提问应用 How can we / How do I",
                    examples: ["How can we make startup faster?", "How do I configure this?"],
                    errorTag: "中式直译",
                    isPureSlotHint: false
                ))
            }
        }

        // 11. Redundant correlative conjunctions: "Although/Though ..., but ..." and "Because ..., so ..."
        if let regex = try? NSRegularExpression(
            pattern: #"\b(?:although|though)\b[^.?!]*?(,\s*)(but\s+)"#,
            options: [.caseInsensitive]
        ) {
            for m in regex.matches(in: text, range: fullRange) {
                let butRange = m.range(at: 2)
                results.append(ChinglishDiagnosticMatch(
                    ruleID: "although_but",
                    matchedText: nsText.substring(with: butRange),
                    rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + butRange.location, length: butRange.length),
                    replacementText: "",
                    ghostSlotHint: "→ [去掉多余的 but]",
                    reasonZh: "英文中 although 与 but 不能同时使用，保留 although 即可",
                    examples: ["Although the network was slow, the upload succeeded."],
                    errorTag: "连词赘余",
                    isPureSlotHint: false
                ))
            }
        }
        if let regex = try? NSRegularExpression(
            pattern: #"\bbecause\b[^.?!]*?(,\s*)(so\s+)"#,
            options: [.caseInsensitive]
        ) {
            for m in regex.matches(in: text, range: fullRange) {
                let soRange = m.range(at: 2)
                results.append(ChinglishDiagnosticMatch(
                    ruleID: "because_so",
                    matchedText: nsText.substring(with: soRange),
                    rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + soRange.location, length: soRange.length),
                    replacementText: "",
                    ghostSlotHint: "→ [去掉多余的 so]",
                    reasonZh: "英文中 because 与 so 不能同时连用，保留其一即可",
                    examples: ["Because CI failed, we paused the release."],
                    errorTag: "连词赘余",
                    isPureSlotHint: false
                ))
            }
        }

        // 12. Existential "There have / There has" -> "There are / There is"
        if let regex = try? NSRegularExpression(
            pattern: #"\b(there)\s+(have|has)\s+(?!been\b)([a-zA-Z0-9]+)"#,
            options: [.caseInsensitive]
        ) {
            let singularDeterminers: Set<String> = ["a", "an", "one", "1", "this", "that", "another", "each", "every", "much", "little"]
            for m in regex.matches(in: text, range: fullRange) {
                let thereWord = nsText.substring(with: m.range(at: 1))
                let haveRange = m.range(at: 2)
                let nextWord = nsText.substring(with: m.range(at: 3)).lowercased()
                let beVerb = singularDeterminers.contains(nextWord) ? "is" : "are"
                let spanRange = NSRange(
                    location: m.range(at: 1).location,
                    length: (haveRange.location + haveRange.length) - m.range(at: 1).location
                )
                let fixed = preserveLeadingCase(from: thereWord, target: "there \(beVerb)")
                results.append(ChinglishDiagnosticMatch(
                    ruleID: "there_have",
                    matchedText: nsText.substring(with: spanRange),
                    rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + spanRange.location, length: spanRange.length),
                    replacementText: fixed,
                    ghostSlotHint: "→ \(fixed) [存在句型用 there is/are]",
                    reasonZh: "表示客观存在「有…」应用 there is / there are，不用 there have",
                    examples: ["There are three failing tests.", "There is a bug in login."],
                    errorTag: "中式直译",
                    isPureSlotHint: false
                ))
            }
        }

        // 13. Past-time marker ("Yesterday", "Last week", "... ago") + Present Perfect ("have/has + past participle")
        if let regex = try? NSRegularExpression(
            pattern: #"\b(yesterday|last\s+(?:night|week|month|year|monday|tuesday|wednesday|thursday|friday)|(?:\d+|two|three|few|several)\s+(?:days|weeks|months|years|hours)\s+ago)\b[^.?!]*?\b(have|has)\s+([a-zA-Z]+)\b"#,
            options: [.caseInsensitive]
        ) {
            for m in regex.matches(in: text, range: fullRange) {
                let timeMarker = nsText.substring(with: m.range(at: 1)).lowercased()
                let auxRange = m.range(at: 2)
                let ppRange = m.range(at: 3)
                let rawPP = nsText.substring(with: ppRange)
                let lowerPP = rawPP.lowercased()

                let pastForm: String?
                if let irreg = irregularPastMap[lowerPP] {
                    pastForm = irreg
                } else if lowerPP.hasSuffix("ed") || ["made", "sent", "told", "met", "found", "built", "spent", "left", "kept", "felt", "held", "heard", "read", "paid", "said", "bought", "brought", "thought", "caught", "taught", "lost", "won"].contains(lowerPP) {
                    pastForm = rawPP
                } else {
                    pastForm = nil
                }

                if let pastForm {
                    let combinedRange = NSRange(
                        location: auxRange.location,
                        length: (ppRange.location + ppRange.length) - auxRange.location
                    )
                    results.append(ChinglishDiagnosticMatch(
                        ruleID: "past_time_present_perfect",
                        matchedText: nsText.substring(with: combinedRange),
                        rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + combinedRange.location, length: combinedRange.length),
                        replacementText: pastForm,
                        ghostSlotHint: "→ \(pastForm) [过去明确时间用一般过去时]",
                        reasonZh: "句中有明确过去时间（\(timeMarker)），应用一般过去时（\(pastForm)），不用现在完成时",
                        examples: ["Yesterday I \(pastForm)...", "Last week we shipped v2."],
                        errorTag: "时态语态",
                        isPureSlotHint: false
                    ))
                }
            }
        }

        // 13b. Subject + simple present verb paired with explicit past-time marker ("I go to school yesterday" -> "went")
        if !includeSlotPrompts,
           let regex = try? NSRegularExpression(
               pattern: #"\b(I|we|they|you|he|she)\s+(go|goes|eat|eats|see|sees|buy|buys|come|comes|make|makes|take|takes|give|gives|write|writes|meet|meets|tell|tells|send|sends|find|finds|get|gets|have|has|do|does|say|says|finish|work|play|watch|visit|study|talk|call|ask|help|try|start)\b[^.?!。？！]{0,55}?\b(yesterday|last\s+(?:night|week|month|year|monday|tuesday|wednesday|thursday|friday)|(?:\d+|two|three|few|several)\s+(?:days|weeks|months|years|hours)\s+ago)\b"#,
               options: [.caseInsensitive]
           ) {
            let presentToPast: [String: String] = [
                "go": "went", "goes": "went", "eat": "ate", "eats": "ate",
                "see": "saw", "sees": "saw", "buy": "bought", "buys": "bought",
                "come": "came", "comes": "came", "make": "made", "makes": "made",
                "take": "took", "takes": "took", "give": "gave", "gives": "gave",
                "write": "wrote", "writes": "wrote", "meet": "met", "meets": "met",
                "tell": "told", "tells": "told", "send": "sent", "sends": "sent",
                "find": "found", "finds": "found", "get": "got", "gets": "got",
                "have": "had", "has": "had", "do": "did", "does": "did",
                "say": "said", "says": "said", "finish": "finished", "work": "worked",
                "play": "played", "watch": "watched", "visit": "visited", "study": "studied",
                "talk": "talked", "call": "called", "ask": "asked", "help": "helped",
                "try": "tried", "start": "started"
            ]
            for m in regex.matches(in: text, range: fullRange) {
                let verbRange = m.range(at: 2)
                let rawVerb = nsText.substring(with: verbRange)
                let timeMarker = nsText.substring(with: m.range(at: 3)).lowercased()
                // Skip if verb is "have/has" followed by a past participle (handled by rule 13)
                if rawVerb.lowercased() == "have" || rawVerb.lowercased() == "has" {
                    let afterVerb = nsText.substring(from: verbRange.location + verbRange.length)
                    if afterVerb.range(of: #"^\s+[a-zA-Z]+(?:ed|en)\b"#, options: .regularExpression) != nil {
                        continue
                    }
                }
                if let past = presentToPast[rawVerb.lowercased()] {
                    let fixed = preserveLeadingCase(from: rawVerb, target: past)
                    results.append(ChinglishDiagnosticMatch(
                        ruleID: "past_time_simple_present",
                        matchedText: rawVerb,
                        rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + verbRange.location, length: verbRange.length),
                        replacementText: fixed,
                        ghostSlotHint: "→ \(fixed) [过去时间用一般过去时]",
                        reasonZh: "句中有明确过去时间（\(timeMarker)），动词应用一般过去时（\(fixed)）",
                        examples: ["I went to school yesterday.", "We met last week."],
                        errorTag: "时态语态",
                        isPureSlotHint: false
                    ))
                }
            }
        }

        // 14. Embedded wh-question word order inversion ("advise/suggest/tell/know ... how should I / what can we")
        if let regex = try? NSRegularExpression(
            pattern: #"\b(tell|ask|advise|suggest|know|wonder|explain|show|decide|sure)\s+(?:(?:to\s+)?(?:me|us|him|her|them|you)\s+)?(how|what|where|when|why|whether)\s+(should|can|could|would|will|shall)\s+(I|we|he|she|they|you|it)\b"#,
            options: [.caseInsensitive]
        ) {
            for m in regex.matches(in: text, range: fullRange) {
                let whRange = m.range(at: 2)
                let modalRange = m.range(at: 3)
                let subjRange = m.range(at: 4)
                let wh = nsText.substring(with: whRange)
                let modal = nsText.substring(with: modalRange)
                let subj = nsText.substring(with: subjRange)
                let targetSpan = NSRange(
                    location: whRange.location,
                    length: (subjRange.location + subjRange.length) - whRange.location
                )
                let fixed = "\(wh) \(subj) \(modal.lowercased())"
                results.append(ChinglishDiagnosticMatch(
                    ruleID: "embedded_question_order",
                    matchedText: nsText.substring(with: targetSpan),
                    rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + targetSpan.location, length: targetSpan.length),
                    replacementText: fixed,
                    ghostSlotHint: "→ \(fixed) [宾语从句用陈述语序]",
                    reasonZh: "宾语从句需用陈述语序（\(fixed)），不能用疑问倒装",
                    examples: ["how I should reply", "what we can improve"],
                    errorTag: "时态语态",
                    isPureSlotHint: false
                ))
            }
        }

        // 15. Missing definite article "the" before singular workplace role after preposition ("with product manager")
        if let regex = try? NSRegularExpression(
            pattern: #"\b(with|to|from|ask|asked|tell|told|contact|contacted)\s+(product\s+manager|project\s+manager|engineering\s+manager|team\s+lead|tech\s+lead|client|customer|reviewer|designer)\b"#,
            options: [.caseInsensitive]
        ) {
            for m in regex.matches(in: text, range: fullRange) {
                let prep = nsText.substring(with: m.range(at: 1))
                let role = nsText.substring(with: m.range(at: 2))
                let replacement = "\(prep) the \(role)"
                results.append(ChinglishDiagnosticMatch(
                    ruleID: "missing_article_role",
                    matchedText: nsText.substring(with: m.range),
                    rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + m.range.location, length: m.range.length),
                    replacementText: replacement,
                    ghostSlotHint: "→ \(replacement) [单数可数角色前加冠词]",
                    reasonZh: "单数可数职位名词（\(role)）前需加冠词 the 或 a",
                    examples: ["with the \(role)", "ask the \(role)"],
                    errorTag: "冠词用法",
                    isPureSlotHint: false
                ))
            }
        }

        // 16a. Punctual action verb + "until <deadline>" -> "by <deadline>" ("send you the report until Friday")
        if let regex = try? NSRegularExpression(
            pattern: #"\b(send|sent|submit|submitted|finish|finished|complete|completed|deliver|delivered|share|shared|provide|provided|upload|uploaded|return|returned|resolve|resolved|fix|fixed|ship|shipped|confirm|confirmed|pay|paid|update|updated|reply)\b(?![^.?!]*\b(?:not|n't|never)\b)[^.?!]{0,48}?\b(until)\s+(monday|tuesday|wednesday|thursday|friday|saturday|sunday|tomorrow|tonight|noon|midnight|eod|eow|next\s+(?:week|month|monday|tuesday|wednesday|thursday|friday)|this\s+(?:evening|afternoon|friday|week)|the\s+end\s+of\b|\d{1,2}(?::\d{2})?\s*(?:am|pm|a\.m\.|p\.m\.)?)"#,
            options: [.caseInsensitive]
        ) {
            for m in regex.matches(in: text, range: fullRange) {
                let untilRange = m.range(at: 2)
                let rawUntil = nsText.substring(with: untilRange)
                let deadline = nsText.substring(with: m.range(at: 3))
                let fixed = preserveLeadingCase(from: rawUntil, target: "by")
                results.append(ChinglishDiagnosticMatch(
                    ruleID: "until_vs_by_deadline",
                    matchedText: rawUntil,
                    rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + untilRange.location, length: untilRange.length),
                    replacementText: fixed,
                    ghostSlotHint: "→ \(fixed) \(deadline) [截止时间点用 by]",
                    reasonZh: "表示「在某截止时间前完成一次性动作」应用 by，until 表示持续状态",
                    examples: ["send the report by Friday", "finish it by EOD"],
                    errorTag: "介词搭配",
                    isPureSlotHint: false
                ))
            }
        }

        // 16b. "Please kindly" redundancy -> "Please"
        if let regex = try? NSRegularExpression(
            pattern: #"\b(please)\s+kindly\b"#,
            options: [.caseInsensitive]
        ) {
            for m in regex.matches(in: text, range: fullRange) {
                let pleaseWord = nsText.substring(with: m.range(at: 1))
                results.append(ChinglishDiagnosticMatch(
                    ruleID: "please_kindly",
                    matchedText: nsText.substring(with: m.range),
                    rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + m.range.location, length: m.range.length),
                    replacementText: pleaseWord,
                    ghostSlotHint: "→ \(pleaseWord) [去掉重复客套词 kindly]",
                    reasonZh: "Please 与 kindly 语义重复，保留 Please 即可",
                    examples: ["Please see the attachment", "Please review this PR"],
                    errorTag: "中式直译",
                    isPureSlotHint: false
                ))
            }
        }

        // 16c. "revert (back)? (to)? me" misused for "reply / get back to me"
        if let regex = try? NSRegularExpression(
            pattern: #"\b(revert(?:ed|ing)?)(?:\s+back)?(?:\s+to)?\s+(me|us)\b"#,
            options: [.caseInsensitive]
        ) {
            for m in regex.matches(in: text, range: fullRange) {
                let rawVerb = nsText.substring(with: m.range(at: 1))
                let pronoun = nsText.substring(with: m.range(at: 2))
                let lowerVerb = rawVerb.lowercased()
                let replacementBase: String
                if lowerVerb == "reverted" {
                    replacementBase = "got back to \(pronoun)"
                } else if lowerVerb == "reverting" {
                    replacementBase = "getting back to \(pronoun)"
                } else {
                    replacementBase = "get back to \(pronoun)"
                }
                let fixed = preserveLeadingCase(from: rawVerb, target: replacementBase)
                results.append(ChinglishDiagnosticMatch(
                    ruleID: "revert_me_misuse",
                    matchedText: nsText.substring(with: m.range),
                    rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + m.range.location, length: m.range.length),
                    replacementText: fixed,
                    ghostSlotHint: "→ \(fixed) [表示回复我用 get back to me]",
                    reasonZh: "revert 意为「恢复原状/回滚代码」，请对方回复应用 get back to me",
                    examples: ["get back to me ASAP", "reply to me when convenient"],
                    errorTag: "动宾搭配",
                    isPureSlotHint: false
                ))
            }
        }

        // 16. Proactive slot hint right after typing a high-error collocation stem + trailing space
        if includeSlotPrompts, results.isEmpty {
            let slotStems: [(pattern: String, ghost: String, reason: String, examples: [String])] = [
                (#"\blook(?:s|ed|ing)?\s+forward\s+to\s+$"#, "↳ + [doing / noun]", "look forward to 后接动词 -ing 或名词", ["seeing you", "your reply"]),
                (#"\bpay(?:s|ing)?\s+attention\s+to\s+$"#, "↳ + [doing / noun]", "pay attention to 后接名词或动词 -ing", ["checking edge cases"]),
                (#"\b(?:apologize|apologise)(?:s|d)?\s+for\s+$"#, "↳ + [doing / noun]", "apologize for 后接原因名词或动词 -ing", ["the delay", "replying late"]),
                (#"\bresponsible\s+for\s+$"#, "↳ + [doing / noun]", "be responsible for 后接动词 -ing 或职责名词", ["maintaining the API"])
            ]
            for stem in slotStems {
                if let regex = try? NSRegularExpression(pattern: stem.pattern, options: [.caseInsensitive]),
                   let m = regex.firstMatch(in: text, range: fullRange) {
                    results.append(ChinglishDiagnosticMatch(
                        ruleID: "slot_hint",
                        matchedText: nsText.substring(with: m.range),
                        rangeInTextUTF16: NSRange(location: baseOffsetUTF16 + nsText.length, length: 0),
                        replacementText: "",
                        ghostSlotHint: stem.ghost,
                        reasonZh: stem.reason,
                        examples: stem.examples,
                        errorTag: "介词搭配",
                        isPureSlotHint: true
                    ))
                    break
                }
            }
        }

        return results.sorted { $0.rangeInTextUTF16.location < $1.rangeInTextUTF16.location }
    }

    private static func preserveLeadingCase(from original: String, target: String) -> String {
        guard let firstOrig = original.first, firstOrig.isUppercase, let firstTarget = target.first else {
            return target
        }
        return String(firstTarget).uppercased() + target.dropFirst()
    }
}
