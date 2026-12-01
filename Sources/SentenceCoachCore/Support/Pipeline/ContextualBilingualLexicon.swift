import Foundation

/// Grammatical slot analyzer & high-precision contextual bilingual lexicon.
/// Ensures Chinese stuck-word bridging fits the exact English syntactic slot (`is + adj`, `to + base verb`,
/// `prep + gerund`, `noun`, etc.) and supports mid-sentence Chinese mixed with trailing English words.
public enum ContextualBilingualLexicon {

    public enum SyntacticSlot: String, Sendable {
        case predicativeOrModifierAdjective // after "is / are / seems / very / a / the" or Chinese ending in "的"
        case gerundAfterPreposition         // after "for / without / by / after / before / of / in / on"
        case baseVerb                       // after "to / can / should / let's / need to / will" or general verb slot
        case nounObject                     // after "the / this / our / a / some"
    }

    public static func inferSlot(contextBefore: String, chineseWord: String, contextAfter: String = "") -> SyntacticSlot {
        let trimmedBefore = contextBefore.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if chineseWord.hasSuffix("的") && chineseWord.count >= 2 {
            return .predicativeOrModifierAdjective
        }
        if trimmedBefore.range(
            of: #"\b(am|is|are|was|were|be|been|seem|seems|seemed|look|looks|appear|appears|remain|remains|become|becomes|quite|pretty|very|so|too|fairly|rather)\s*$"#,
            options: .regularExpression
        ) != nil {
            return .predicativeOrModifierAdjective
        }
        if trimmedBefore.range(
            of: #"\b(for|without|by|after|before|instead\s+of|about|on|in|of|at|from)\s*$"#,
            options: .regularExpression
        ) != nil {
            // Check if followed by an object noun ("by 权衡 speed") -> gerund!
            return .gerundAfterPreposition
        }
        if trimmedBefore.range(
            of: #"\b(the|this|that|our|my|your|their|a|an|some|any)\s*$"#,
            options: .regularExpression
        ) != nil {
            // If trailing English starts with a noun ("a 偶发的 bug"), slot is an adjective modifier!
            let trimmedAfter = contextAfter.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedAfter.isEmpty, trimmedAfter.range(of: #"^[a-zA-Z]"#, options: .regularExpression) != nil {
                return .predicativeOrModifierAdjective
            }
            return .nounObject
        }
        return .baseVerb
    }

    public static func slotPromptInstruction(for slot: SyntacticSlot) -> String {
        switch slot {
        case .predicativeOrModifierAdjective:
            return "REQUIRED PART OF SPEECH: English ADJECTIVE (e.g. 'intermittent', 'sporadic', 'reliable') fitting after 'is/are/a'. NEVER output a past-tense verb like 'occurred' or 'happened'."
        case .gerundAfterPreposition:
            return "REQUIRED PART OF SPEECH: English GERUND (-ing verb phrase) or NOUN fitting after a preposition."
        case .nounObject:
            return "REQUIRED PART OF SPEECH: English NOUN phrase fitting after a determiner."
        case .baseVerb:
            return "REQUIRED PART OF SPEECH: Idiomatic English BASE VERB or verb phrase."
        }
    }

    private struct LexiconEntry {
        let keys: [String]
        let baseVerbOptions: [VocabularyPhraseOption]
        let gerundOptions: [VocabularyPhraseOption]?
        let adjectiveOptions: [VocabularyPhraseOption]?
        let nounOptions: [VocabularyPhraseOption]?
        let tipZh: String
    }

    private static let entries: [LexiconEntry] = [
        LexiconEntry(
            keys: ["偶发", "偶发的", "偶尔出现", "时好时坏"],
            baseVerbOptions: [
                VocabularyPhraseOption(
                    phrase: "happen intermittently",
                    registerTag: "日常/Slack",
                    collocationSlot: "happen intermittently [under load]",
                    exampleSentence: "This timeout happens intermittently in staging."
                ),
                VocabularyPhraseOption(
                    phrase: "occur sporadically",
                    registerTag: "正式邮件",
                    collocationSlot: "occur sporadically [in production]",
                    exampleSentence: "The crash occurs sporadically on cellular networks."
                )
            ],
            gerundOptions: nil,
            adjectiveOptions: [
                VocabularyPhraseOption(
                    phrase: "intermittent",
                    registerTag: "通用高频",
                    collocationSlot: "be intermittent / an intermittent [issue]",
                    exampleSentence: "This issue is intermittent and hard to reproduce."
                ),
                VocabularyPhraseOption(
                    phrase: "sporadic",
                    registerTag: "正式邮件",
                    collocationSlot: "be sporadic / sporadic [failures]",
                    exampleSentence: "The connection drops are sporadic."
                ),
                VocabularyPhraseOption(
                    phrase: "flaky",
                    registerTag: "日常/Slack",
                    collocationSlot: "be flaky (常用于测试/网络不稳定)",
                    exampleSentence: "This E2E test is a bit flaky on CI."
                )
            ],
            nounOptions: nil,
            tipZh: "接在 is 后描述问题「偶发的」用形容词 intermittent 或 sporadic，切勿用 occurred"
        ),
        LexiconEntry(
            keys: ["权衡", "权衡一下", "取舍"],
            baseVerbOptions: [
                VocabularyPhraseOption(
                    phrase: "balance",
                    registerTag: "通用高频",
                    collocationSlot: "balance [A] and [B] / balance [A] with [B]",
                    exampleSentence: "We need to balance speed and code quality."
                ),
                VocabularyPhraseOption(
                    phrase: "weigh",
                    registerTag: "正式邮件",
                    collocationSlot: "weigh [A] against [B] / weigh the trade-offs",
                    exampleSentence: "Let's weigh delivery speed against long-term maintenance."
                )
            ],
            gerundOptions: [
                VocabularyPhraseOption(
                    phrase: "balancing",
                    registerTag: "通用高频",
                    collocationSlot: "balancing [A] and [B]",
                    exampleSentence: "It's all about balancing speed and quality."
                ),
                VocabularyPhraseOption(
                    phrase: "weighing",
                    registerTag: "正式邮件",
                    collocationSlot: "weighing [options / trade-offs]",
                    exampleSentence: "After weighing both options, we chose Swift."
                )
            ],
            adjectiveOptions: nil,
            nounOptions: [
                VocabularyPhraseOption(
                    phrase: "trade-off",
                    registerTag: "通用高频",
                    collocationSlot: "a trade-off between [A] and [B]",
                    exampleSentence: "This is a classic trade-off between latency and accuracy."
                )
            ],
            tipZh: "后接 A and B 时直接用 balance A and B；对比利弊可用 weigh A against B"
        ),
        LexiconEntry(
            keys: ["推迟", "延后", "改期"],
            baseVerbOptions: [
                VocabularyPhraseOption(
                    phrase: "push back",
                    registerTag: "日常/Slack",
                    collocationSlot: "push back [event] to [time]",
                    exampleSentence: "Sorry, I need to push back our sync to Friday."
                ),
                VocabularyPhraseOption(
                    phrase: "reschedule",
                    registerTag: "正式邮件",
                    collocationSlot: "reschedule [meeting] for [date]",
                    exampleSentence: "Could we reschedule our call for Thursday?"
                )
            ],
            gerundOptions: [
                VocabularyPhraseOption(
                    phrase: "pushing back",
                    registerTag: "日常/Slack",
                    collocationSlot: "pushing back [event] to [time]",
                    exampleSentence: "Do you mind pushing back our 1:1 by 30 minutes?"
                ),
                VocabularyPhraseOption(
                    phrase: "rescheduling",
                    registerTag: "正式邮件",
                    collocationSlot: "rescheduling [meeting] for [date]",
                    exampleSentence: "Apologies for rescheduling on short notice."
                )
            ],
            adjectiveOptions: nil,
            nounOptions: nil,
            tipZh: "口语推迟会议高频用 push back，正式邮件改期用 reschedule"
        ),
        LexiconEntry(
            keys: ["提前"],
            baseVerbOptions: [
                VocabularyPhraseOption(
                    phrase: "move up",
                    registerTag: "日常/Slack",
                    collocationSlot: "move up [meeting] to [time]",
                    exampleSentence: "Can we move up our sync to 2 PM?"
                ),
                VocabularyPhraseOption(
                    phrase: "bring forward",
                    registerTag: "正式邮件",
                    collocationSlot: "bring forward [deadline / event]",
                    exampleSentence: "We decided to bring forward the release date."
                )
            ],
            gerundOptions: nil,
            adjectiveOptions: nil,
            nounOptions: nil,
            tipZh: "把日程时间往前调常用 move up，避免直译成 advance"
        ),
        LexiconEntry(
            keys: ["对齐", "对齐一下", "拉齐"],
            baseVerbOptions: [
                VocabularyPhraseOption(
                    phrase: "sync up",
                    registerTag: "日常/Slack",
                    collocationSlot: "sync up (with [sb]) (on [topic])",
                    exampleSentence: "Let's sync up on the API spec this afternoon."
                ),
                VocabularyPhraseOption(
                    phrase: "get aligned",
                    registerTag: "正式邮件",
                    collocationSlot: "get aligned on [priorities / scope]",
                    exampleSentence: "Let's get aligned on the Q4 deliverables first."
                )
            ],
            gerundOptions: [
                VocabularyPhraseOption(
                    phrase: "syncing up",
                    registerTag: "日常/Slack",
                    collocationSlot: "syncing up on [topic]",
                    exampleSentence: "Thanks for syncing up with the design team."
                )
            ],
            adjectiveOptions: [
                VocabularyPhraseOption(
                    phrase: "aligned",
                    registerTag: "通用高频",
                    collocationSlot: "be aligned on [plan]",
                    exampleSentence: "Make sure everyone is aligned on the scope."
                )
            ],
            nounOptions: nil,
            tipZh: "单独说「对齐一下」用 sync up；接具体议题用 align on [topic]"
        ),
        LexiconEntry(
            keys: ["复盘", "复盘一下"],
            baseVerbOptions: [
                VocabularyPhraseOption(
                    phrase: "do a retro",
                    registerTag: "日常/Slack",
                    collocationSlot: "do a retro (on [project])",
                    exampleSentence: "Let's do a quick retro after launch."
                ),
                VocabularyPhraseOption(
                    phrase: "run a postmortem",
                    registerTag: "正式邮件",
                    collocationSlot: "run a postmortem / debrief (on [incident])",
                    exampleSentence: "We'll run a postmortem once the service is stable."
                ),
                VocabularyPhraseOption(
                    phrase: "debrief",
                    registerTag: "通用高频",
                    collocationSlot: "debrief after [event / launch]",
                    exampleSentence: "Let's debrief after launch to capture lessons learned."
                )
            ],
            gerundOptions: [
                VocabularyPhraseOption(
                    phrase: "doing a retro",
                    registerTag: "日常/Slack",
                    collocationSlot: "doing a retro after [launch]",
                    exampleSentence: "How about doing a retro on Friday?"
                )
            ],
            adjectiveOptions: nil,
            nounOptions: [
                VocabularyPhraseOption(
                    phrase: "retrospective",
                    registerTag: "通用高频",
                    collocationSlot: "a sprint retrospective / postmortem",
                    exampleSentence: "Let's schedule a retrospective for tomorrow."
                )
            ],
            tipZh: "日常迭代复盘常用 do a retro 或 debrief，故障复盘用 postmortem"
        ),
        LexiconEntry(
            keys: ["报销"],
            baseVerbOptions: [
                VocabularyPhraseOption(
                    phrase: "get reimbursed",
                    registerTag: "日常/Slack",
                    collocationSlot: "get reimbursed (for [expense])",
                    exampleSentence: "How do I get reimbursed for travel expenses?"
                ),
                VocabularyPhraseOption(
                    phrase: "file an expense claim",
                    registerTag: "正式邮件",
                    collocationSlot: "file an expense claim (for [item])",
                    exampleSentence: "Please file an expense claim in the portal."
                )
            ],
            gerundOptions: nil,
            adjectiveOptions: nil,
            nounOptions: [
                VocabularyPhraseOption(
                    phrase: "reimbursement",
                    registerTag: "通用高频",
                    collocationSlot: "expense reimbursement",
                    exampleSentence: "I submitted my travel reimbursement today."
                )
            ],
            tipZh: "报销费用地道表达是 get reimbursed for 或 file an expense claim"
        ),
        LexiconEntry(
            keys: ["催一下", "催促", "跟进", "跟进一下"],
            baseVerbOptions: [
                VocabularyPhraseOption(
                    phrase: "follow up",
                    registerTag: "通用高频",
                    collocationSlot: "follow up with [sb] on [item]",
                    exampleSentence: "I'll follow up with the vendor on this."
                ),
                VocabularyPhraseOption(
                    phrase: "give a gentle nudge",
                    registerTag: "日常/Slack",
                    collocationSlot: "give [sb] a gentle nudge",
                    exampleSentence: "Let me give Alex a gentle nudge on the PR."
                )
            ],
            gerundOptions: nil,
            adjectiveOptions: nil,
            nounOptions: nil,
            tipZh: "礼貌催进度地道说法是 follow up with sb 或 gentle nudge"
        ),
        LexiconEntry(
            keys: ["排查", "定位问题"],
            baseVerbOptions: [
                VocabularyPhraseOption(
                    phrase: "troubleshoot",
                    registerTag: "通用高频",
                    collocationSlot: "troubleshoot [the issue]",
                    exampleSentence: "I'm troubleshooting the login timeout right now."
                ),
                VocabularyPhraseOption(
                    phrase: "look into",
                    registerTag: "日常/Slack",
                    collocationSlot: "look into [the root cause]",
                    exampleSentence: "Let me look into the logs and get back to you."
                )
            ],
            gerundOptions: [
                VocabularyPhraseOption(
                    phrase: "troubleshooting",
                    registerTag: "通用高频",
                    collocationSlot: "troubleshooting [the issue]",
                    exampleSentence: "Thanks for troubleshooting this with me."
                )
            ],
            adjectiveOptions: nil,
            nounOptions: nil,
            tipZh: "日常说查一下问题用 look into，技术排查用 troubleshoot"
        ),
        LexiconEntry(
            keys: ["回滚", "回退版本"],
            baseVerbOptions: [
                VocabularyPhraseOption(
                    phrase: "roll back",
                    registerTag: "通用高频",
                    collocationSlot: "roll back [the release / change]",
                    exampleSentence: "Let's roll back the deployment to restore service."
                ),
                VocabularyPhraseOption(
                    phrase: "revert",
                    registerTag: "日常/Slack",
                    collocationSlot: "revert [commit / PR]",
                    exampleSentence: "I'll revert that PR first while we investigate."
                )
            ],
            gerundOptions: nil,
            adjectiveOptions: nil,
            nounOptions: [
                VocabularyPhraseOption(
                    phrase: "rollback",
                    registerTag: "通用高频",
                    collocationSlot: "trigger a rollback",
                    exampleSentence: "Note: 'roll back' 作动词分开写，名词合写为 rollback。"
                )
            ],
            tipZh: "回滚线上发布用 roll back（动词两词），回退代码提交用 revert"
        ),
        LexiconEntry(
            keys: ["上线", "发版", "发布"],
            baseVerbOptions: [
                VocabularyPhraseOption(
                    phrase: "roll out",
                    registerTag: "通用高频",
                    collocationSlot: "roll out [feature] to [users]",
                    exampleSentence: "We plan to roll out the new UI next Tuesday."
                ),
                VocabularyPhraseOption(
                    phrase: "ship",
                    registerTag: "日常/Slack",
                    collocationSlot: "ship [the fix / v2.0]",
                    exampleSentence: "Let's ship this once QA signs off."
                )
            ],
            gerundOptions: nil,
            adjectiveOptions: [
                VocabularyPhraseOption(
                    phrase: "live in production",
                    registerTag: "通用高频",
                    collocationSlot: "be live in production",
                    exampleSentence: "The hotfix is now live in production."
                )
            ],
            nounOptions: nil,
            tipZh: "研发口语发版常用 ship，逐步放量上线用 roll out，已上线用 live"
        ),
        LexiconEntry(
            keys: ["兜底", "备选方案"],
            baseVerbOptions: [
                VocabularyPhraseOption(
                    phrase: "have a fallback for",
                    registerTag: "通用高频",
                    collocationSlot: "have a fallback (plan) for [failure]",
                    exampleSentence: "We should have a fallback in case the API times out."
                ),
                VocabularyPhraseOption(
                    phrase: "act as a safety net",
                    registerTag: "正式邮件",
                    collocationSlot: "serve as a safety net",
                    exampleSentence: "Local cache serves as a safety net when offline."
                )
            ],
            gerundOptions: nil,
            adjectiveOptions: nil,
            nounOptions: [
                VocabularyPhraseOption(
                    phrase: "fallback plan",
                    registerTag: "通用高频",
                    collocationSlot: "a fallback / contingency plan",
                    exampleSentence: "What's our fallback plan if migration takes longer?"
                )
            ],
            tipZh: "技术与职场「兜底」最地道的说法是 fallback 或 safety net"
        ),
        LexiconEntry(
            keys: ["靠谱", "稳妥"],
            baseVerbOptions: [
                VocabularyPhraseOption(
                    phrase: "count on",
                    registerTag: "日常/Slack",
                    collocationSlot: "count on [sb / plan]",
                    exampleSentence: "You can always count on her delivery."
                )
            ],
            gerundOptions: nil,
            adjectiveOptions: [
                VocabularyPhraseOption(
                    phrase: "solid",
                    registerTag: "日常/Slack",
                    collocationSlot: "be solid / a solid [plan / engineer]",
                    exampleSentence: "This architecture looks really solid."
                ),
                VocabularyPhraseOption(
                    phrase: "dependable",
                    registerTag: "正式邮件",
                    collocationSlot: "be dependable / reliable",
                    exampleSentence: "We need a dependable timeline before committing."
                )
            ],
            nounOptions: nil,
            tipZh: "形容方案或人「靠谱」口语最常用 solid，正式场合用 reliable / dependable"
        )
    ]

    private static let pinyinKeys: [String: Set<String>] = {
        var index: [String: Set<String>] = [:]
        for word in entries.flatMap(\.keys) {
            guard let latin = word.applyingTransform(.mandarinToLatin, reverse: false) else { continue }
            let key = latin.folding(options: .diacriticInsensitive, locale: nil)
                .lowercased().filter(\.isLetter)
            index[key, default: []].insert(word)
        }
        return index
    }()

    static func knownPinyin(_ query: String) -> String? {
        let key = query.lowercased().filter(\.isLetter)
        guard let words = pinyinKeys[key], words.count == 1 else { return nil }
        return words.first
    }

    public static func matchHighConfidenceScaffold(
        contextBefore: String,
        chineseWord: String,
        contextAfter: String,
        replaceRangeUTF16: NSRange
    ) -> VocabularyScaffold? {
        let normalizedKey = chineseWord.trimmingCharacters(in: CharacterSet(charactersIn: "?？ 　"))
        guard let entry = entries.first(where: { $0.keys.contains(normalizedKey) }) else {
            return nil
        }

        let slot = inferSlot(contextBefore: contextBefore, chineseWord: normalizedKey, contextAfter: contextAfter)
        let rawOptions: [VocabularyPhraseOption]
        switch slot {
        case .predicativeOrModifierAdjective:
            rawOptions = entry.adjectiveOptions ?? entry.baseVerbOptions
        case .gerundAfterPreposition:
            rawOptions = entry.gerundOptions ?? entry.baseVerbOptions
        case .nounObject:
            rawOptions = entry.nounOptions ?? entry.baseVerbOptions
        case .baseVerb:
            rawOptions = entry.baseVerbOptions
        }

        let adaptedOptions = adaptOptionsForTrailingContext(rawOptions, contextAfter: contextAfter)

        return VocabularyScaffold(
            chineseTarget: normalizedKey,
            contextBefore: contextBefore,
            replaceRangeUTF16: replaceRangeUTF16,
            options: adaptedOptions,
            microTipZh: entry.tipZh,
            engineUsed: "Contextual Bilingual Coach",
            latencyMs: 3
        )
    }

    /// Adapts verb phrase candidates when `contextAfter` begins directly with an English object noun phrase
    /// (e.g. `Please 跟进 this ticket` -> `follow up on` first so `Tab` produces `Please follow up on this ticket`).
    public static func adaptOptionsForTrailingContext(
        _ options: [VocabularyPhraseOption],
        contextAfter: String
    ) -> [VocabularyPhraseOption] {
        let trimmedAfter = contextAfter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAfter.isEmpty,
              let firstWordMatch = trimmedAfter.range(of: #"^[A-Za-z]+"#, options: .regularExpression)
        else {
            return options
        }

        let firstWord = String(trimmedAfter[firstWordMatch]).lowercased()
        let nonObjectLeadingWords: Set<String> = [
            "on", "with", "to", "for", "about", "in", "at", "by", "from", "of", "into", "over",
            "after", "before", "when", "once", "if", "while", "until", "since", "because",
            "and", "or", "but", "so", "asap", "soon", "today", "tomorrow", "tonight", "later", "now", "first", "together"
        ]
        guard !nonObjectLeadingWords.contains(firstWord) else {
            return options
        }

        // Trailing text starts with an object NP (e.g. "this ticket", "the API spec", "travel expenses")!
        let personNouns: Set<String> = ["him", "her", "them", "me", "us", "you", "alex", "sarah", "john", "someone", "everyone"]
        let isPersonObject = personNouns.contains(firstWord)

        let neededPrepositionMap: [String: (itemPrep: String, personPrep: String?)] = [
            "follow up": ("follow up on", "follow up with"),
            "sync up": ("sync up on", "sync up with"),
            "get aligned": ("align on", "align with"),
            "do a retro": ("do a retro on", nil),
            "run a postmortem": ("run a postmortem on", nil),
            "debrief": ("debrief on", "debrief with"),
            "get reimbursed": ("get reimbursed for", nil),
            "file an expense claim": ("file an expense claim for", nil)
        ]

        return options.map { opt in
            let lower = opt.phrase.lowercased()
            if let rule = neededPrepositionMap[lower] {
                let updatedPhrase = (isPersonObject ? (rule.personPrep ?? rule.itemPrep) : rule.itemPrep)
                var copy = opt
                copy.phrase = updatedPhrase
                return copy
            }
            return opt
        }
    }

    /// Translates any inline Chinese words inside `sentence` when performing Scene 3 full-sentence review
    /// (e.g. "We need to 权衡 speed and quality." -> ("We need to balance speed and quality.", "权衡 -> balance")).
    public static func replaceEmbeddedChineseForReview(in sentence: String) -> (englishSentence: String, notes: [String])? {
        guard let regex = try? NSRegularExpression(pattern: #"[?？]?[\p{Han}]{1,12}"#) else { return nil }
        let ns = sentence as NSString
        let matches = regex.matches(in: sentence, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return nil }

        let mutable = NSMutableString(string: sentence)
        var notes: [String] = []

        for m in matches.reversed() {
            let rawSpan = ns.substring(with: m.range)
            let cleanZh = rawSpan.trimmingCharacters(in: CharacterSet(charactersIn: "?？"))
            let before = ns.substring(to: m.range.location)
            let after = m.range.location + m.range.length < ns.length
                ? ns.substring(from: m.range.location + m.range.length)
                : ""

            if let hit = matchHighConfidenceScaffold(
                contextBefore: before,
                chineseWord: cleanZh,
                contextAfter: after,
                replaceRangeUTF16: m.range
            ), let top = hit.options.first {
                var phrase = top.phrase
                if m.range.location > 0 {
                    let prev = ns.substring(with: NSRange(location: m.range.location - 1, length: 1))
                    if prev.range(of: #"[A-Za-z0-9]"#, options: .regularExpression) != nil && !phrase.hasPrefix(" ") {
                        phrase = " " + phrase
                    }
                }
                if !after.isEmpty, let firstAfter = after.first, firstAfter.isLetter, !phrase.hasSuffix(" ") {
                    phrase += " "
                }
                mutable.replaceCharacters(in: m.range, with: phrase)
                notes.insert("「\(cleanZh)」地道表达为 \(top.phrase)（\(hit.microTipZh)）", at: 0)
            }
        }

        let result = (mutable as String).replacingOccurrences(of: "  ", with: " ")
        return notes.isEmpty ? nil : (result, notes)
    }
}
