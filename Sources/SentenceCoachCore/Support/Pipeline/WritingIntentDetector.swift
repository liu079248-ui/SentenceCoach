import Foundation

public enum WritingIntent: Equatable, Sendable {
    /// Scene 1: Chinese word(s) mixed into an ongoing English sentence (or `?中文` lookup) after ~350ms pause,
    /// supporting both clause-end Chinese (`I need to 推迟`) and mid-clause Chinese (`We need to 权衡 speed and quality`).
    case mixedLanguage(
        contextBefore: String,
        chineseWord: String,
        contextAfter: String,
        replaceRangeUTF16: NSRange,
        fullClause: String
    )

    /// Scene 2: Real-time mid-sentence Chinglish / collocation scaffold (never whole-sentence completion).
    case inlineCollocation(InlineCollocationScaffold)

    /// Scene 3: Complete sentence ready for review (triggered by `.`/`?`/`!` or `⌥ + Space`),
    /// including English sentences that contain an embedded Chinese stuck word (`We need to 权衡 speed and quality.`).
    case sentenceEnd(
        sentence: String,
        sentenceRangeUTF16: NSRange
    )
}

public enum WritingIntentDetector {

    /// Abbreviations whose trailing period does NOT terminate a sentence.
    private static let nonTerminatingAbbreviations: Set<String> = [
        "e.g", "i.e", "etc", "vs", "v",
        "mr", "mrs", "ms", "mx", "dr", "prof", "sr", "jr", "st", "ave", "blvd", "rd",
        "no", "fig", "eq", "ref", "inc", "ltd", "co", "corp", "dept", "est", "approx",
        "min", "max", "ca", "cf", "al",
        "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec",
        "a.m", "p.m", "u.s", "u.k", "u.s.a", "e.u", "ph.d", "m.d", "b.a", "m.s"
    ]

    /// Common TLDs / file extensions so typing URLs or filenames (`example.com`, `main.swift`) never misfires.
    private static let domainOrFileExtensions: Set<String> = [
        "com", "org", "net", "io", "ai", "dev", "app", "edu", "gov", "cn", "co", "uk",
        "md", "txt", "json", "yaml", "yml", "swift", "py", "js", "ts", "tsx", "html", "css", "sh"
    ]

    public static func detect(
        precedingText: String,
        isPausedForMixedLanguage: Bool = true,
        forceSentenceReview: Bool = false,
        allowPureChineseDraft: Bool = false
    ) -> WritingIntent? {
        guard !precedingText.isEmpty else { return nil }

        // 1. Explicit shortcut `⌥ + Space`:
        if forceSentenceReview {
            if let extracted = extractCurrentSentence(from: precedingText, requireEndingPunctuation: false) {
                let hasZh = containsChineseCharacters(extracted.sentence)
                if !hasZh, containsEnglishWords(extracted.sentence, minimumWords: 2) {
                    return .sentenceEnd(
                        sentence: extracted.sentence,
                        sentenceRangeUTF16: extracted.rangeUTF16
                    )
                }
                // If mixed Chinese + trailing English words ("We need to 权衡 speed and quality"),
                // review & polish the whole sentence while translating the Chinese word!
                if hasZh,
                   let mixed = detectMixedLanguage(in: precedingText, allowPureChineseDraft: allowPureChineseDraft),
                   case .mixedLanguage(_, _, let contextAfter, _, _) = mixed {
                    if containsEnglishWords(contextAfter, minimumWords: 1),
                       containsEnglishWords(extracted.sentence, minimumWords: 3) {
                        return .sentenceEnd(
                            sentence: extracted.sentence,
                            sentenceRangeUTF16: extracted.rangeUTF16
                        )
                    }
                    return mixed
                }
            }
            if let mixed = detectMixedLanguage(in: precedingText, allowPureChineseDraft: allowPureChineseDraft) {
                return mixed
            }
            return nil
        }

        // 2. Scene 3: Sentence-ending `.`, `?`, `!` (and full-width `。`, `？`, `！`) right before caret.
        if let sentenceReview = detectSentenceEnd(in: precedingText) {
            return sentenceReview
        }

        // 3. Scene 1: Mixed Chinese-English Rescue (after ~360ms pause, or pure-Chinese draft after ~550ms in Practice mode).
        if isPausedForMixedLanguage,
           let mixed = detectMixedLanguage(in: precedingText, allowPureChineseDraft: allowPureChineseDraft) {
            return mixed
        }

        // 4. Scene 2: Mid-sentence Inline Collocation & Grammar Scaffold (real-time).
        if let scaffold = ChinglishDiagnosticCatalog.detectInlineScaffold(in: precedingText) {
            return .inlineCollocation(scaffold)
        }

        return nil
    }

    // MARK: - Scene 3 Detection

    public static func detectSentenceEnd(in precedingText: String) -> WritingIntent? {
        let ns = precedingText as NSString
        guard ns.length >= 2 else { return nil }

        let trimmedRight = precedingText.replacingOccurrences(
            of: #"["'”’)\]）】」』]+$"#,
            with: "",
            options: .regularExpression
        )
        guard let lastChar = trimmedRight.last else {
            return nil
        }

        let isASCIIEnd = (lastChar == "." || lastChar == "?" || lastChar == "!")
        let isFullWidthEnd = (lastChar == "。" || lastChar == "？" || lastChar == "！")
        guard isASCIIEnd || isFullWidthEnd else {
            return nil
        }

        if lastChar == "." {
            if isNonSentencePeriod(in: trimmedRight) {
                return nil
            }
        }

        guard let extracted = extractCurrentSentence(from: precedingText, requireEndingPunctuation: true) else {
            return nil
        }

        // Full-width Chinese IME punctuation (。？！) triggers review whenever the sentence has >= 2 English words,
        // so forgetting to switch out of Chinese IME never causes dead silence.
        let minWords = (lastChar == "." || isFullWidthEnd) ? 2 : 1
        guard containsEnglishWords(extracted.sentence, minimumWords: minWords) else {
            return nil
        }

        // Allow embedded Chinese stuck words inside an predominantly English sentence (e.g. "We need to 权衡 speed and quality."),
        // while ignoring pure Chinese prose.
        if containsChineseCharacters(extracted.sentence) {
            let hanCount = countChineseCharacters(in: extracted.sentence)
            guard hanCount <= 8, containsEnglishWords(extracted.sentence, minimumWords: 2) else {
                return nil
            }
        }

        // Reject standalone URLs or file paths
        let trimmedSentence = extracted.sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSentence.contains(" "),
           trimmedSentence.contains(".") {
            return nil
        }

        return .sentenceEnd(
            sentence: extracted.sentence,
            sentenceRangeUTF16: extracted.rangeUTF16
        )
    }

    /// Detects an unpunctuated English clause (>= 3 English words, no Chinese) after a ~1.0s typing pause
    /// so users who type naturally without a trailing period (e.g. "I go to school yesterday") still get coaching.
    public static func detectPausedSentence(in precedingText: String) -> WritingIntent? {
        guard !precedingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        // Do not misfire on trailing abbreviations / decimals / URLs like "We support formats, e.g."
        let trimmedRight = precedingText
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"["'”’)\]）】」』]+$"#, with: "", options: .regularExpression)
        if trimmedRight.hasSuffix("."), isNonSentencePeriod(in: trimmedRight) {
            return nil
        }

        guard let extracted = extractCurrentSentence(from: precedingText, requireEndingPunctuation: false) else {
            return nil
        }

        let trimmedSentence = extracted.sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSentence.isEmpty,
              trimmedSentence.contains(" "),
              !containsChineseCharacters(trimmedSentence),
              containsEnglishWords(trimmedSentence, minimumWords: 3)
        else {
            return nil
        }

        return .sentenceEnd(
            sentence: extracted.sentence,
            sentenceRangeUTF16: extracted.rangeUTF16
        )
    }

    public static func isNonSentencePeriod(in textEndingWithDot: String) -> Bool {
        guard textEndingWithDot.hasSuffix(".") else { return true }

        if textEndingWithDot.hasSuffix("..") {
            return true
        }

        let withoutFinalDot = String(textEndingWithDot.dropLast())
        guard let lastTokenRaw = withoutFinalDot.split(whereSeparator: { $0.isWhitespace }).last else {
            return true
        }

        let token = String(lastTokenRaw).trimmingCharacters(in: CharacterSet(charactersIn: "(\"[{'“‘"))
        let lowerToken = token.lowercased()
        guard !lowerToken.isEmpty else { return true }

        if nonTerminatingAbbreviations.contains(lowerToken) {
            return true
        }

        if lowerToken.range(of: #"^[a-z](\.[a-z])+$"#, options: .regularExpression) != nil {
            return true
        }

        if token.count == 1, let c = token.first, c.isASCII && c.isUppercase {
            return true
        }

        if lowerToken.range(of: #"^v?\d+(\.\d+)*$"#, options: .regularExpression) != nil {
            return true
        }

        if lowerToken.hasPrefix("http://")
            || lowerToken.hasPrefix("https://")
            || lowerToken.hasPrefix("www.")
            || lowerToken.contains("@")
            || lowerToken.contains("/") {
            return true
        }
        if let dotIdx = lowerToken.lastIndex(of: ".") {
            let ext = String(lowerToken[lowerToken.index(after: dotIdx)...])
            if domainOrFileExtensions.contains(ext) {
                return true
            }
        }

        return false
    }

    // MARK: - Scene 1 Detection (Clause-End, Mid-Clause, and Pure-Chinese Practice Drafting)

    public static func detectMixedLanguage(
        in precedingText: String,
        allowPureChineseDraft: Bool = false
    ) -> WritingIntent? {
        let ns = precedingText as NSString
        guard ns.length > 0 else { return nil }

        let clauseBounds = activeMixedClauseBounds(in: precedingText)
        let clause = ns.substring(with: clauseBounds)
        let clauseNS = clause as NSString

        guard let regex = try? NSRegularExpression(pattern: #"([?？]?[\p{Han}]{1,20})"#) else {
            return nil
        }

        let matches = regex.matches(in: clause, range: NSRange(location: 0, length: clauseNS.length))
        guard let match = matches.last else {
            return nil
        }

        let matchedSpanRangeInClause = match.range(at: 1)
        let rawMatchedSpan = clauseNS.substring(with: matchedSpanRangeInClause)
        let hasExplicitQuestionPrefix = rawMatchedSpan.hasPrefix("?") || rawMatchedSpan.hasPrefix("？")
        let chineseWord = rawMatchedSpan.trimmingCharacters(in: CharacterSet(charactersIn: "?？ "))
        guard !chineseWord.isEmpty else { return nil }

        let beforeInClause = clauseNS.substring(to: matchedSpanRangeInClause.location)
        let afterEndInClause = matchedSpanRangeInClause.location + matchedSpanRangeInClause.length
        let afterInClause = afterEndInClause < clauseNS.length ? clauseNS.substring(from: afterEndInClause) : ""

        let hasEnglishContext = beforeInClause.range(of: #"[A-Za-z]+"#, options: .regularExpression) != nil
            || afterInClause.range(of: #"[A-Za-z]+"#, options: .regularExpression) != nil

        let totalHan = countChineseCharacters(in: clause)

        if hasExplicitQuestionPrefix || hasEnglishContext {
            // Ignore predominantly Chinese prose with an incidental English word (unless explicitly prefixed with `?`).
            if !hasExplicitQuestionPrefix && totalHan > 10 {
                return nil
            }

            let replaceRangeInFull = NSRange(
                location: clauseBounds.location + matchedSpanRangeInClause.location,
                length: matchedSpanRangeInClause.length
            )

            return .mixedLanguage(
                contextBefore: beforeInClause,
                chineseWord: chineseWord,
                contextAfter: afterInClause,
                replaceRangeUTF16: replaceRangeInFull,
                fullClause: clause
            )
        }

        // Pure-Chinese Sentence Drafting Rescue (active in Practice Window):
        // Lets a learner type a short Chinese thought (e.g. "我想把会议推迟到明天" or "今天很开心")
        // and get natural English phrasing instead of silence.
        guard allowPureChineseDraft, totalHan >= 2, totalHan <= 24 else {
            return nil
        }

        guard let draftRegex = try? NSRegularExpression(pattern: #"([\p{Han}][\p{Han}，、\s]{1,28}[\p{Han}])"#) else {
            return nil
        }
        let draftRangeInClause: NSRange
        if let draftMatch = draftRegex.matches(in: clause, range: NSRange(location: 0, length: clauseNS.length)).last {
            draftRangeInClause = draftMatch.range(at: 1)
        } else {
            draftRangeInClause = matchedSpanRangeInClause
        }

        let draftText = clauseNS.substring(with: draftRangeInClause).trimmingCharacters(in: .whitespacesAndNewlines)
        guard countChineseCharacters(in: draftText) >= 2 else { return nil }

        let draftBefore = clauseNS.substring(to: draftRangeInClause.location)
        let draftAfterStart = draftRangeInClause.location + draftRangeInClause.length
        let draftAfter = draftAfterStart < clauseNS.length ? clauseNS.substring(from: draftAfterStart) : ""

        let replaceRangeInFull = NSRange(
            location: clauseBounds.location + draftRangeInClause.location,
            length: draftRangeInClause.length
        )

        return .mixedLanguage(
            contextBefore: draftBefore,
            chineseWord: draftText,
            contextAfter: draftAfter,
            replaceRangeUTF16: replaceRangeInFull,
            fullClause: clause
        )
    }

    // MARK: - Sentence Extraction Helpers

    private static func activeMixedClauseBounds(in text: String) -> NSRange {
        let ns = text as NSString
        var idx = ns.length - 1
        while idx >= 0 {
            let u = ns.character(at: idx)
            if u == 10 || u == 13 {
                return NSRange(location: idx + 1, length: ns.length - (idx + 1))
            }
            if (u == 0x3002 || u == 0xFF1F || u == 0xFF01), idx + 1 < ns.length {
                var start = idx + 1
                while start < ns.length && (ns.character(at: start) == 32 || ns.character(at: start) == 9) {
                    start += 1
                }
                return NSRange(location: start, length: ns.length - start)
            }
            if (u == 46 || u == 63 || u == 33), idx + 1 < ns.length {
                let next = ns.character(at: idx + 1)
                if next == 32 || next == 9 {
                    let prefix = ns.substring(to: idx + 1)
                    if u != 46 || !isNonSentencePeriod(in: prefix) {
                        var start = idx + 1
                        while start < ns.length && (ns.character(at: start) == 32 || ns.character(at: start) == 9) {
                            start += 1
                        }
                        return NSRange(location: start, length: ns.length - start)
                    }
                }
            }
            idx -= 1
        }
        return NSRange(location: 0, length: ns.length)
    }

    public static func extractCurrentSentence(
        from precedingText: String,
        requireEndingPunctuation: Bool
    ) -> (sentence: String, rangeUTF16: NSRange)? {
        let ns = precedingText as NSString
        guard ns.length > 0 else { return nil }

        var endUTF16 = ns.length
        while endUTF16 > 0 {
            let ch = ns.character(at: endUTF16 - 1)
            if ch == 32 || ch == 9 {
                if requireEndingPunctuation {
                    return nil
                }
                endUTF16 -= 1
            } else {
                break
            }
        }
        guard endUTF16 > 0 else { return nil }

        var scanIdx = max(0, endUTF16 - 2)
        while scanIdx > 0 {
            let c = ns.character(at: scanIdx)
            if c == 34 || c == 39 || c == 41 || c == 0x201D || c == 0x2019
                || c == 0xFF09 || c == 0x3011 || c == 0x300D
                || c == 46 || c == 63 || c == 33
                || c == 0x3002 || c == 0xFF1F || c == 0xFF01 {
                scanIdx -= 1
            } else {
                break
            }
        }

        var sentenceStart = 0
        var idx = scanIdx
        while idx >= 0 {
            let u = ns.character(at: idx)
            if u == 10 || u == 13 {
                sentenceStart = idx + 1
                break
            }
            if (u == 0x3002 || u == 0xFF1F || u == 0xFF01), idx + 1 < endUTF16 {
                sentenceStart = idx + 1
                break
            }
            if (u == 46 || u == 63 || u == 33), idx + 1 < endUTF16 {
                let next = ns.character(at: idx + 1)
                if next == 32 || next == 9 {
                    let candidatePrefix = ns.substring(to: idx + 1)
                    if u != 46 || !isNonSentencePeriod(in: candidatePrefix) {
                        sentenceStart = idx + 1
                        break
                    }
                }
            }
            idx -= 1
        }

        while sentenceStart < endUTF16 {
            let u = ns.character(at: sentenceStart)
            if u == 32 || u == 9 {
                sentenceStart += 1
            } else {
                break
            }
        }

        guard sentenceStart < endUTF16 else { return nil }
        let range = NSRange(location: sentenceStart, length: endUTF16 - sentenceStart)
        let sentence = ns.substring(with: range)
        return (sentence, range)
    }

    private static func containsEnglishWords(_ text: String, minimumWords: Int) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: #"[A-Za-z]+(?:'[A-Za-z]+)?"#) else {
            return false
        }
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
        return matches.count >= minimumWords
    }

    public static func containsChineseCharacters(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    private static func countChineseCharacters(_ s: String) -> Int {
        s.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
    }

    private static func countChineseCharacters(in text: String) -> Int {
        text.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
    }
}
