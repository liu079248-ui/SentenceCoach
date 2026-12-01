import AppKit
import Foundation
import Testing
@testable import SentenceCoachCore

@Suite("输入框识别标记")
@MainActor
struct FieldRecognitionMarkerTests {
    let left = CGRect(x: -1440, y: -120, width: 1440, height: 900)
    let main = CGRect(x: 0, y: 0, width: 1920, height: 1000)

    @Test("跨屏输入框使用可见面积较大的一侧")
    func crossesDisplays() throws {
        let field = CGRect(x: -300, y: 60, width: 310, height: 100)
        let frame = try #require(FieldRecognitionMarker.frame(for: field, screens: [main, left]))
        #expect(left.contains(frame))
        #expect(field.contains(frame))
        #expect(frame.maxX == -2)
        #expect(frame.maxY == 159)
    }

    @Test("单行输入框缩小图标，离屏或无有效尺寸时隐藏")
    func compactAndHiddenFields() throws {
        let field = CGRect(x: 50, y: 70, width: 200, height: 16)
        let frame = try #require(FieldRecognitionMarker.frame(for: field, screens: [main]))
        #expect(field.contains(frame))
        #expect(frame.size == CGSize(width: 14, height: 14))
        for unavailable in [CGRect.zero, .null, .infinite, main.offsetBy(dx: main.width, dy: 0)] {
            #expect(FieldRecognitionMarker.frame(for: unavailable, screens: [main]) == nil)
        }
    }
}

@Suite("WritingIntentDetector Tests")
struct WritingIntentDetectorTests {

    @Test("Scene 1: Detects Chinese word mixed into ongoing English sentence")
    func detectsMixedChineseInEnglishClause() {
        let input = "Hi Alex, sorry I need to 推迟"
        let intent = WritingIntentDetector.detect(precedingText: input, isPausedForMixedLanguage: true)
        guard case .mixedLanguage(let contextBefore, let chineseWord, let contextAfter, let range, _) = intent else {
            Issue.record("Expected .mixedLanguage intent, got \(String(describing: intent))")
            return
        }
        #expect(chineseWord == "推迟")
        #expect(contextBefore == "Hi Alex, sorry I need to ")
        #expect(contextAfter == "")
        #expect((input as NSString).substring(with: range) == "推迟")
    }

    @Test("Scene 1 & 3: Supports mid-sentence Chinese followed by trailing English words")
    func detectsMidSentenceChineseWithTrailingEnglish() {
        let pausedMid = "We need to 权衡 speed and quality"
        let intentMid = WritingIntentDetector.detect(precedingText: pausedMid, isPausedForMixedLanguage: true)
        guard case .mixedLanguage(let before, let word, let after, let range, _) = intentMid else {
            Issue.record("Expected .mixedLanguage for mid-sentence Chinese")
            return
        }
        #expect(word == "权衡")
        #expect(before == "We need to ")
        #expect(after == " speed and quality")
        #expect((pausedMid as NSString).substring(with: range) == "权衡")

        // When completed with '.', routes to Scene 3 sentenceEnd to translate + polish full sentence!
        let completedMixed = "We need to 权衡 speed and quality."
        let intentEnd = WritingIntentDetector.detect(precedingText: completedMixed, isPausedForMixedLanguage: true)
        guard case .sentenceEnd(let sent, _) = intentEnd else {
            Issue.record("Expected .sentenceEnd for completed mixed sentence")
            return
        }
        #expect(sent == "We need to 权衡 speed and quality.")
    }

    @Test("Scene 1: Detects explicit ?中文 lookup even at start of clause")
    func detectsExplicitQuestionPrefixChineseLookup() {
        let input = "?报销"
        let intent = WritingIntentDetector.detect(precedingText: input, isPausedForMixedLanguage: true)
        guard case .mixedLanguage(_, let chineseWord, _, let range, _) = intent else {
            Issue.record("Expected .mixedLanguage for ?报销")
            return
        }
        #expect(chineseWord == "报销")
        #expect((input as NSString).substring(with: range) == "?报销")
    }

    @Test("Scene 1: Does NOT fire mid-keystroke before pause timer expires")
    func respectsMixedLanguagePauseFlag() {
        let input = "Let's 对齐"
        let unpaused = WritingIntentDetector.detect(precedingText: input, isPausedForMixedLanguage: false)
        #expect(unpaused == nil)

        let paused = WritingIntentDetector.detect(precedingText: input, isPausedForMixedLanguage: true)
        if case .mixedLanguage(_, let word, _, _, _) = paused {
            #expect(word == "对齐")
        } else {
            Issue.record("Expected .mixedLanguage once paused")
        }
    }

    @Test("Syntactic slot lexicon returns adjectives after copula 'is' and fixes unscripted Chinglish rules")
    func verifiesSyntacticSlotAndExtendedChinglishCatalog() {
        let oufa = ContextualBilingualLexicon.matchHighConfidenceScaffold(
            contextBefore: "This issue is ",
            chineseWord: "偶发的",
            contextAfter: "",
            replaceRangeUTF16: NSRange(location: 14, length: 3)
        )
        #expect(oufa?.options.first?.phrase == "intermittent")

        #expect(
            ChinglishDiagnosticCatalog.applyRuleFixes(to: "How to make our app startup more faster?")
                == "How can we make our app startup faster?"
        )
        #expect(
            ChinglishDiagnosticCatalog.applyRuleFixes(to: "Could you please suggest me how should I reply him?")
                == "Could you please advise me how I should reply to him?"
        )
        #expect(
            ChinglishDiagnosticCatalog.applyRuleFixes(to: "Although the network was slow, but the upload succeeded.")
                == "Although the network was slow, the upload succeeded."
        )
        #expect(
            ChinglishDiagnosticCatalog.applyRuleFixes(to: "There have three failing unit tests in CI.")
                == "There are three failing unit tests in CI."
        )
        #expect(
            ChinglishDiagnosticCatalog.applyRuleFixes(to: "Thanks for tell me about this bug.")
                == "Thanks for telling me about this bug."
        )
        #expect(
            ChinglishDiagnosticCatalog.applyRuleFixes(to: "Yesterday I have discussed about this requirement with product manager.")
                == "Yesterday I discussed this requirement with the product manager."
        )
        #expect(
            ChinglishDiagnosticCatalog.applyRuleFixes(to: "I will send you the report until Friday.")
                == "I will send you the report by Friday."
        )
        #expect(
            ChinglishDiagnosticCatalog.applyRuleFixes(to: "Please kindly find the attachment and revert me ASAP.")
                == "Please find the attachment and get back to me ASAP."
        )

        // Trailing object NP adapts phrasal verb preposition ("follow up" -> "follow up on")
        let genjin = ContextualBilingualLexicon.matchHighConfidenceScaffold(
            contextBefore: "Please ",
            chineseWord: "跟进",
            contextAfter: " this ticket with the vendor",
            replaceRangeUTF16: NSRange(location: 7, length: 2)
        )
        #expect(genjin?.options.first?.phrase == "follow up on")

        // Low-confidence 0.8B base model confidence gate
        #expect(LlamaGGUFCoachEngine.isHighConfidenceIdiomaticEnglish("Sounds great, let's ship this once CI is green.") == true)
        #expect(LlamaGGUFCoachEngine.isHighConfidenceIdiomaticEnglish("Maybe this config can work if server not busy tomorrow.") == false)
    }

    @Test("Scene 2: Detects real-time Chinglish collocation traps without completing whole sentence")
    func detectsInlineCollocationTraps() {
        let cases: [(input: String, expectedRule: String, expectedFix: String)] = [
            ("I look forward to see", "look_forward_to_ing", "seeing"),
            ("Let's discuss about", "discuss_about", "discuss"),
            ("Could you give me some advices", "uncountable_advice", "advice"),
            ("We need to make this query more fast", "comparative_fast", "faster"),
            ("I very appreciate", "very_plus_verb", "really appreciate"),
            ("Please open the camera", "open_close_appliance", "turn on the camera")
        ]

        for c in cases {
            let intent = WritingIntentDetector.detect(precedingText: c.input, isPausedForMixedLanguage: false)
            guard case .inlineCollocation(let scaffold) = intent else {
                Issue.record("Expected .inlineCollocation for '\(c.input)', got \(String(describing: intent))")
                continue
            }
            #expect(scaffold.ruleID == c.expectedRule)
            #expect(scaffold.replacementText == c.expectedFix)
            let replaced = (c.input as NSString).replacingCharacters(in: scaffold.replaceRangeUTF16, with: scaffold.replacementText)
            #expect(replaced.contains(c.expectedFix))
        }
    }

    @Test("Scene 3: Triggers on genuine sentence-ending '.', '?', '!' and extracts exact last sentence")
    func triggersOnRealSentenceEndings() {
        let text = "Hi Sarah. Can you give me some advices?"
        let intent = WritingIntentDetector.detect(precedingText: text)
        guard case .sentenceEnd(let sentence, let range) = intent else {
            Issue.record("Expected .sentenceEnd, got \(String(describing: intent))")
            return
        }
        #expect(sentence == "Can you give me some advices?")
        #expect((text as NSString).substring(with: range) == "Can you give me some advices?")
    }

    @Test("Scene 3: Smartly ignores abbreviations, decimals, versions, initials, and domains")
    func ignoresNonSentencePeriods() {
        let nonTerminatingInputs = [
            "We support multiple formats, e.g.",
            "Please check the spec, i.e.",
            "I spoke with Mr.",
            "Please ask Dr.",
            "Latency dropped from 4.5 to 3.",
            "3.14",
            "We just tagged v1.2.",
            "Check https://github.com.",
            "Edit main.swift.",
            "Wait..."
        ]

        for sample in nonTerminatingInputs {
            let intent = WritingIntentDetector.detectSentenceEnd(in: sample)
            #expect(intent == nil, "Should NOT trigger sentenceEnd for '\(sample)'")
        }
    }

    @Test("Scene 3: Keeps abbreviations inside a sentence intact when real final punctuation arrives")
    func extractsFullSentenceContainingInternalAbbreviation() {
        let input = "Done! I met Mr. Smith at 3.14 p.m. today."
        let intent = WritingIntentDetector.detect(precedingText: input)
        guard case .sentenceEnd(let sentence, _) = intent else {
            Issue.record("Expected .sentenceEnd for sentence containing Mr.")
            return
        }
        #expect(sentence == "I met Mr. Smith at 3.14 p.m. today.")
    }

    @Test("Manual Option+Space reviews incomplete sentence without ending punctuation")
    func manualForceReviewExtractsUnpunctuatedSentence() {
        let input = "Thanks! Let me discuss about this timeline"
        let intent = WritingIntentDetector.detect(
            precedingText: input,
            isPausedForMixedLanguage: true,
            forceSentenceReview: true
        )
        guard case .sentenceEnd(let sentence, _) = intent else {
            Issue.record("Expected .sentenceEnd on forceSentenceReview")
            return
        }
        #expect(sentence == "Let me discuss about this timeline")
    }

    @Test("Pause-triggered sentence review works without trailing period for >= 3 English words")
    func detectsPausedUnpunctuatedEnglishSentences() {
        let samples = [
            "I go to school yesterday",
            "How to fix this bug",
            "I want to learn English better"
        ]
        for sample in samples {
            let intent = WritingIntentDetector.detectPausedSentence(in: sample)
            guard case .sentenceEnd(let sentence, let range) = intent else {
                Issue.record("Expected .sentenceEnd on pause for '\(sample)', got \(String(describing: intent))")
                continue
            }
            #expect(sentence == sample)
            #expect((sample as NSString).substring(with: range) == sample)
        }

        // Must NOT trigger for fewer than 3 words, Chinese text, or abbreviations
        #expect(WritingIntentDetector.detectPausedSentence(in: "I go") == nil)
        #expect(WritingIntentDetector.detectPausedSentence(in: "We support formats, e.g.") == nil)
        #expect(WritingIntentDetector.detectPausedSentence(in: "I need to 推迟") == nil)

        // Past-time simple present rule catches "I go to school yesterday" deterministically
        #expect(
            ChinglishDiagnosticCatalog.applyRuleFixes(to: "I go to school yesterday")
                == "I went to school yesterday"
        )
    }

    @Test("Full-width Chinese IME punctuation (。？！) triggers sentence review on English sentences")
    func detectsFullWidthSentenceEndingsOnEnglish() {
        let cases: [(input: String, expected: String)] = [
            ("I go to school yesterday。", "I go to school yesterday。"),
            ("Can you give me some advices？", "Can you give me some advices？"),
            ("Hi Sarah。 Thanks for telling me about this bug！", "Thanks for telling me about this bug！")
        ]
        for c in cases {
            let intent = WritingIntentDetector.detectSentenceEnd(in: c.input)
            guard case .sentenceEnd(let sentence, let range) = intent else {
                Issue.record("Expected .sentenceEnd for full-width ending '\(c.input)', got \(String(describing: intent))")
                continue
            }
            #expect(sentence == c.expected)
            #expect((c.input as NSString).substring(with: range) == c.expected)
        }

        // Pure Chinese prose ending with 。 must NOT trigger English sentence review
        #expect(WritingIntentDetector.detectSentenceEnd(in: "今天天气真不错。") == nil)

        // Rule fix normalizes trailing full-width punctuation to ASCII
        #expect(
            ChinglishDiagnosticCatalog.applyRuleFixes(to: "I go to school yesterday。")
                == "I went to school yesterday."
        )
    }

    @Test("Pure-Chinese sentence drafting rescue works in Practice mode and with ? prefix anywhere")
    func detectsPureChineseDraftingInPracticeMode() {
        let thoughts = ["我想把会议推迟到明天", "今天很开心"]
        for thought in thoughts {
            // Ignored in external apps by default
            #expect(WritingIntentDetector.detectMixedLanguage(in: thought, allowPureChineseDraft: false) == nil)

            // Rescued in Practice Window (allowPureChineseDraft: true)
            let intent = WritingIntentDetector.detectMixedLanguage(in: thought, allowPureChineseDraft: true)
            guard case .mixedLanguage(let before, let zh, let after, let range, _) = intent else {
                Issue.record("Expected .mixedLanguage for pure-Chinese draft '\(thought)' in Practice mode")
                continue
            }
            #expect(before.isEmpty)
            #expect(after.isEmpty)
            #expect(zh == thought)
            #expect((thought as NSString).substring(with: range) == thought)
        }

        // `?` prefix rescues pure-Chinese thought even outside Practice mode
        let prefixed = "?我想把会议推迟到明天"
        let prefixedIntent = WritingIntentDetector.detectMixedLanguage(in: prefixed, allowPureChineseDraft: false)
        guard case .mixedLanguage(_, let zhPrefixed, _, let rangePrefixed, _) = prefixedIntent else {
            Issue.record("Expected .mixedLanguage for ?-prefixed Chinese thought")
            return
        }
        #expect(zhPrefixed == "我想把会议推迟到明天")
        #expect((prefixed as NSString).substring(with: rangePrefixed) == prefixed)
    }
}

@Suite("WordDiffEngine Tests")
struct WordDiffEngineTests {

    @Test("Computes clean word-level deletions and insertions while preserving punctuation")
    func computesWordLevelDiff() {
        let original = "Can you give me some advices to make this code more fast?"
        let revised = "Can you give me some advice to make this code faster?"

        let segments = WordDiffEngine.diff(original: original, revised: revised)
        #expect(segments.contains(.deleted("advices")))
        #expect(segments.contains(.inserted("advice")))
        #expect(segments.contains(.deleted("more fast")))
        #expect(segments.contains(.inserted("faster")))

        let markup = WordDiffEngine.inlineMarkup(for: segments)
        #expect(markup == "Can you give me some [-advices-] {+advice+} to make this code [-more fast-] {+faster+}?")
    }

    @Test("Returns single unchanged segment when sentences match")
    func identicalSentencesProduceUnchanged() {
        let text = "Sounds great, thanks for letting me know!"
        let segments = WordDiffEngine.diff(original: text, revised: text)
        #expect(segments == [.unchanged(text)])
    }
}

@Suite("ShadowTypingController Tests")
@MainActor
struct ShadowTypingControllerTests {

    @Test("Advances character-by-character, blocks mismatches, supports backspace, and completes")
    func fullShadowTypingLifecycle() {
        let controller = ShadowTypingController()
        controller.start(
            originalSentence: "Let's discuss about it.",
            targetSentence: "Let’s go over it.",
            sentenceRangeUTF16: NSRange(location: 10, length: 0),
            errorTag: "及物动词多加介词"
        )

        #expect(controller.isActive)
        #expect(controller.remainingGhostText == "Let’s go over it.")

        // Type "Let's" with ASCII apostrophe matching curly ’ in target!
        for ch in "Let's" {
            let res = controller.handleCharacter(ch)
            if case .advanced = res {
                // expected
            } else {
                Issue.record("Expected .advanced for '\(ch)', got \(res)")
            }
        }
        #expect(controller.typedText == "Let’s")
        #expect(controller.remainingGhostText == " go over it.")

        // Intentional wrong keystroke 'x' instead of ' '
        let mismatch = controller.handleCharacter("x")
        if case .mismatch(let expected, let actual, _, _) = mismatch {
            #expect(expected == " ")
            #expect(actual == "x")
        } else {
            Issue.record("Expected .mismatch")
        }
        #expect(controller.typedCharacterCount == 5)

        // Backspace steps back 1 char
        let back = controller.handleBackspace()
        if case .backspaced(let typed, _, _) = back {
            #expect(typed == "Let’")
        } else {
            Issue.record("Expected .backspaced")
        }

        // Type remaining "s go over it." to completion
        var finalOutcome: ShadowStepOutcome = .inactive
        for ch in "s go over it." {
            finalOutcome = controller.handleCharacter(ch)
        }
        #expect(finalOutcome == .completed(finalSentence: "Let’s go over it.", originalSentence: "Let's discuss about it."))
        #expect(!controller.isActive)
    }

    @Test("Esc cancellation restores original sentence and UTF-16 anchor")
    func cancelRestoresOriginalSentence() {
        let controller = ShadowTypingController()
        controller.start(
            originalSentence: "Please open the light.",
            targetSentence: "Please turn on the light.",
            sentenceRangeUTF16: NSRange(location: 4, length: 0)
        )
        _ = controller.handleCharacter("P")
        _ = controller.handleCharacter("l")

        let cancelled = controller.cancel()
        #expect(cancelled?.restoredSentence == "Please open the light.")
        #expect(cancelled?.anchorLocationUTF16 == 4)
        #expect(cancelled?.currentTypedUTF16Length == 2)
        #expect(!controller.isActive)
    }
}

@Suite("LearningLedgerStore Tests")
@MainActor
struct LearningLedgerStoreTests {

    @Test("Persists reviews, calculates naturalness rate, ranks top weaknesses, and exports Markdown")
    func ledgerMetricsPersistenceAndExport() throws {
        let tempDir = URL(fileURLWithPath: "/tmp/sentence-coach-unit-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("ledger.json")

        var fakeClock = Date(timeIntervalSince1970: 1_760_000_000)
        let store = LearningLedgerStore(fileURL: fileURL, nowProvider: { fakeClock })

        // 1 natural sentence + 2 uncountable noun sentences + 1 preposition sentence -> 4 total, 25% natural
        store.recordSentenceReview(SentenceReview(
            originalSentence: "Sounds good, thanks for the update!",
            sentenceRangeUTF16: NSRange(location: 0, length: 35),
            health: .natural,
            minimalFix: "Sounds good, thanks for the update!",
            nativeUpgrade: "Sounds good, thanks for the update!",
            reasonZh: "地道自然！",
            errorTag: "地道自然"
        ))

        fakeClock.addTimeInterval(60)
        let adviceReview = SentenceReview(
            originalSentence: "Can you give me some advices?",
            sentenceRangeUTF16: NSRange(location: 0, length: 29),
            health: .error,
            minimalFix: "Can you give me some advice?",
            nativeUpgrade: "Could I get your advice on this?",
            reasonZh: "advice 是不可数名词，不加 s",
            errorTag: "不可数名词"
        )
        store.recordSentenceReview(adviceReview)

        fakeClock.addTimeInterval(60)
        store.recordSentenceReview(SentenceReview(
            originalSentence: "Thanks for these useful informations.",
            sentenceRangeUTF16: NSRange(location: 0, length: 37),
            health: .error,
            minimalFix: "Thanks for this useful information.",
            nativeUpgrade: "Thanks for sharing these helpful details.",
            reasonZh: "information 不可数，不加 s",
            errorTag: "不可数名词"
        ))

        fakeClock.addTimeInterval(60)
        store.recordSentenceReview(SentenceReview(
            originalSentence: "Let's discuss about the API.",
            sentenceRangeUTF16: NSRange(location: 0, length: 28),
            health: .error,
            minimalFix: "Let's discuss the API.",
            nativeUpgrade: "Let's go over the API design.",
            reasonZh: "discuss 直接接宾语，不加 about",
            errorTag: "及物动词多加介词"
        ))

        store.recordShadowTypedCompleted(
            originalSentence: adviceReview.originalSentence,
            practicedSentence: adviceReview.nativeUpgrade,
            errorTag: "不可数名词"
        )
        store.recordManualSelfFix()
        let bookmarked = store.toggleBookmark(from: adviceReview)
        #expect(bookmarked == true)

        #expect(store.todaySentenceCount == 4)
        #expect(store.todayFirstTryNaturalRatePercent == 25)
        #expect(store.todayShadowTypedCount == 1)
        #expect(store.data.manualSelfFixCount == 1)

        let top = store.topWeaknesses(limit: 3)
        #expect(top.count == 2)
        #expect(top[0].errorTag == "不可数名词")
        #expect(top[0].count == 2)
        #expect(top[1].errorTag == "及物动词多加介词")
        #expect(top[1].count == 1)

        // Reload from disk into a fresh instance to verify JSON persistence
        let reloaded = LearningLedgerStore(fileURL: fileURL, nowProvider: { fakeClock })
        #expect(reloaded.todaySentenceCount == 4)
        #expect(reloaded.data.bookmarks.count == 1)

        let md = reloaded.exportMarkdown()
        #expect(md.contains("不可数名词"))
        #expect(md.contains("Could I get your advice on this?"))
    }
}

@Suite("External App Replacement & Accessibility Tests")
@MainActor
struct ExternalAppReplacementTests {

    @Test("ExternalReplacementPlan computes grapheme delete counts for long sentences, mid-sentence trailing text, emoji, and combining marks")
    func plansExternalReplacementsByGraphemeCount() {
        // 1. Long whole-sentence replacement (> 20 UTF-16 units)
        let longOriginal = "Yesterday I have discussed about this requirement with product manager."
        let longRevised = "Yesterday I discussed this requirement with the product manager."
        let longNS = longOriginal as NSString
        let longPlan = ExternalReplacementPlan.plan(
            fullText: longOriginal,
            selectionRangeUTF16: NSRange(location: longNS.length, length: 0),
            targetRangeUTF16: NSRange(location: 0, length: longNS.length),
            replacement: longRevised
        )
        #expect(longPlan.deleteCharacterCount == longOriginal.count)
        #expect(longPlan.textToInsert == longRevised)
        #expect(longPlan.resultingFullText == longRevised)
        #expect(longPlan.resultingCaretUTF16 == (longRevised as NSString).length)

        // 2. Mid-sentence Chinese span with trailing English text before caret
        let midText = "We need to 权衡 speed"
        let midNS = midText as NSString
        let zhRange = midNS.range(of: "权衡")
        let midPlan = ExternalReplacementPlan.plan(
            fullText: midText,
            selectionRangeUTF16: NSRange(location: midNS.length, length: 0),
            targetRangeUTF16: zhRange,
            replacement: "weigh up"
        )
        #expect(midPlan.deleteCharacterCount == "权衡 speed".count)
        #expect(midPlan.textToInsert == "weigh up speed")
        #expect(midPlan.resultingFullText == "We need to weigh up speed")
        #expect(midPlan.resultingCaretUTF16 == ("We need to weigh up speed" as NSString).length)

        // 3. Emoji surrogate pair + combining accent: UTF-16 length != Character count
        let emojiText = "Hi 🎉 cafe\u{0301}"
        let emojiNS = emojiText as NSString
        let targetSpan = NSRange(location: 3, length: emojiNS.length - 3) // "🎉 café" (UTF-16 len 8, grapheme count 6)
        #expect(targetSpan.length == 8)
        let emojiPlan = ExternalReplacementPlan.plan(
            fullText: emojiText,
            selectionRangeUTF16: NSRange(location: emojiNS.length, length: 0),
            targetRangeUTF16: targetSpan,
            replacement: "coffee"
        )
        #expect(emojiPlan.deleteCharacterCount == 6)
        #expect(emojiPlan.textToInsert == "coffee")
        #expect(emojiPlan.resultingFullText == "Hi coffee")
        #expect(emojiPlan.resultingCaretUTF16 == ("Hi coffee" as NSString).length)
    }

    @Test("Pasteboard snapshot & restore preserves multi-representation order and marks transient replacement items")
    func snapshotsAndRestoresPasteboardWithTransientMarkers() {
        let customType = NSPasteboard.PasteboardType("com.sentencecoach.test.rich")
        let richBytes = Data("<b>hello</b>".utf8)
        let originalItem = NSPasteboardItem()
        originalItem.setData(richBytes, forType: customType)
        originalItem.setString("hello", forType: .string)

        let snapshot = GlobalEventTapMonitor.snapshotItems([originalItem])
        #expect(snapshot.count == 1)
        #expect(snapshot[0].map(\.type) == [customType, .string])
        #expect(snapshot[0][0].data == richBytes)

        // Verify transient replacement item carries string + transient/concealed markers
        let transientItem = GlobalEventTapMonitor.transientPasteboardItem(for: "I went to school yesterday.")
        #expect(transientItem.string(forType: .string) == "I went to school yesterday.")
        #expect(transientItem.data(forType: GlobalEventTapMonitor.transientPasteboardType) != nil)
        #expect(transientItem.data(forType: GlobalEventTapMonitor.concealedPasteboardType) != nil)

        // Reconstruct items from snapshot and verify exact types & order are preserved
        let restoredItems = GlobalEventTapMonitor.buildPasteboardItems(from: snapshot)
        #expect(restoredItems.count == 1)
        #expect(restoredItems[0].types == [customType, .string])
        #expect(restoredItems[0].data(forType: customType) == richBytes)
        #expect(restoredItems[0].string(forType: .string) == "hello")
        #expect(restoredItems[0].data(forType: GlobalEventTapMonitor.transientPasteboardType) == nil)
    }

    @Test("ExternalAccessibilityTextSurface updates optimistic snapshot on replacement without stale caret drift")
    func externalSurfaceUpdatesOptimisticSnapshot() {
        let monitor = GlobalEventTapMonitor()
        let initialText = "Hello I go to school yesterday."
        let initialNS = initialText as NSString
        let snap = ExternalFieldSnapshot(
            applicationName: "Notes",
            bundleIdentifier: "com.apple.Notes",
            processIdentifier: 1234,
            fullText: initialText,
            precedingText: initialText,
            selectionRangeUTF16: NSRange(location: initialNS.length, length: 0),
            caretScreenRect: CGRect(x: 100, y: 100, width: 2, height: 18)
        )
        let surface = ExternalAccessibilityTextSurface(snapshot: snap, eventTap: monitor)
        let targetRange = initialNS.range(of: "I go to school yesterday.")
        let plan = ExternalReplacementPlan.plan(
            fullText: surface.fullText(),
            selectionRangeUTF16: surface.selectedRangeUTF16(),
            targetRangeUTF16: targetRange,
            replacement: "I went to school yesterday."
        )
        #expect(plan.deleteCharacterCount == "I go to school yesterday.".count)
        #expect(plan.resultingFullText == "Hello I went to school yesterday.")
        #expect(plan.resultingCaretUTF16 == ("Hello I went to school yesterday." as NSString).length)
    }

    @Test("WebEditorFocusLocator resumes across time slices, reuses cached editor, and invalidates on change")
    func findsOnlyFocusedComposer() {
        var locator = WebEditorFocusLocator<Int>()
        let children = [1: [2, 3], 2: [4], 3: [5], 10: [11]]
        let editors = [4, 5, 11]
        var focused = 4
        var time = Date()
        let adapter = WebEditorFocusLocator<Int>.Adapter(
            equals: { $0 == $1 },
            isStillFocused: { $0 == focused },
            matchesFocusedEditor: { editors.contains($0) && $0 == focused },
            directChildren: { children[$0] ?? [] }
        )
        // Force one visited node per poll slice, mimicking a deep desktop web tree.
        func tick() -> Date {
            time.addTimeInterval(WebEditorFocusLocator<Int>.Limits.default.timeBudgetPerPoll * 0.6)
            return time
        }
        #expect(locator.poll(in: 1, adapter: adapter, clock: tick) == nil)
        #expect(locator.isInProgress == true)
        for _ in 0..<3 { _ = locator.poll(in: 1, adapter: adapter, clock: tick) }
        #expect(locator.poll(in: 1, adapter: adapter, clock: tick) == .discovered(4))
        #expect(locator.poll(in: 1, adapter: adapter) == .cached(4))
        focused = 5
        #expect(locator.poll(in: 1, adapter: adapter) == .discovered(5))
        #expect(locator.poll(in: 10, adapter: adapter) == nil)
        focused = 3  // A focused container group is not an editable field.
        #expect(locator.poll(in: 1, adapter: adapter) == nil)
    }

    @Test("GlobalAccessibilityBridge identifies Paste menu items and strips Chromium address-bar inline autocomplete")
    func validatesPasteMenuAndChromiumAutocompleteHelpers() {
        #expect(GlobalAccessibilityBridge.isCommandVPasteMenuItem(cmdChar: "V", modifiers: 0) == true)
        #expect(GlobalAccessibilityBridge.isCommandVPasteMenuItem(cmdChar: "v", modifiers: 0) == true)
        #expect(GlobalAccessibilityBridge.isCommandVPasteMenuItem(cmdChar: "V", modifiers: 1) == false) // Shift+Cmd+V
        #expect(GlobalAccessibilityBridge.isCommandVPasteMenuItem(cmdChar: "V", modifiers: 8) == false) // No Cmd
        #expect(GlobalAccessibilityBridge.isCommandVPasteMenuItem(cmdChar: "V", modifiers: nil) == false)
        #expect(GlobalAccessibilityBridge.isLocalizedPasteTitle("Paste") == true)
        #expect(GlobalAccessibilityBridge.isLocalizedPasteTitle("粘贴") == true)
        #expect(GlobalAccessibilityBridge.isLocalizedPasteTitle("Paste and Match Style") == false)

        // Chromium address bar inline autocomplete (selection from caret to end) is stripped
        let (stripped, newSel) = GlobalAccessibilityBridge.strippingChromiumInlineAutocomplete(
            value: "github.com/apple/swift",
            selection: NSRange(location: 10, length: 12),
            role: kAXTextFieldRole as String,
            bundleIdentifier: "com.google.Chrome"
        )
        #expect(stripped == "github.com")
        #expect(newSel == NSRange(location: 10, length: 0))

        // Mid-text user selection in Chrome AXTextArea is NOT stripped
        let (untouched, untouchedSel) = GlobalAccessibilityBridge.strippingChromiumInlineAutocomplete(
            value: "I go to school yesterday",
            selection: NSRange(location: 2, length: 2),
            role: kAXTextAreaRole as String,
            bundleIdentifier: "com.google.Chrome"
        )
        #expect(untouched == "I go to school yesterday")
        #expect(untouchedSel == NSRange(location: 2, length: 2))
    }

    @Test("LlamaGGUFCoachEngine unload is idempotent and rejects post-shutdown ensureLoaded")
    func ggufEngineShutdownPreventsPostQuitLoad() {
        let engine = LlamaGGUFCoachEngine()
        engine.cancelInFlight()
        engine.unload()
        engine.unload() // idempotent

        do {
            try engine.ensureLoaded(modelURL: URL(fileURLWithPath: "/tmp/nonexistent-test.gguf"))
            Issue.record("Expected ensureLoaded to fail after unload()")
        } catch let error as NSError {
            #expect(error.domain == "LlamaGGUFCoachEngine")
            #expect(error.code == 10)
        }
    }
}

@MainActor
private final class MockCoachSurface: CoachTextSurface {
    var surfaceIdentifier: String
    var surfaceDisplayName: String
    var allowsPureChineseDrafting: Bool
    var text: String
    var selection: NSRange
    var caretRect: CGRect
    var usesChineseInput = false
    var composing: Bool = false
    var lastGhostHint: String?

    init(
        id: String = "builtin-practice-editor",
        name: String = "Mock Practice",
        allowsPureChinese: Bool = true,
        text: String = "",
        caretRect: CGRect = CGRect(x: 300, y: 500, width: 2, height: 22)
    ) {
        self.surfaceIdentifier = id
        self.surfaceDisplayName = name
        self.allowsPureChineseDrafting = allowsPureChinese
        self.text = text
        self.selection = NSRange(location: (text as NSString).length, length: 0)
        self.caretRect = caretRect
    }

    func isIMEComposing() -> Bool { composing }
    func fullText() -> String { text }
    func selectedRangeUTF16() -> NSRange { selection }
    func caretScreenRect() -> CGRect { caretRect }
    func clampingScreenBounds() -> CGRect? { CGRect(x: 100, y: 100, width: 960, height: 530) }

    func replaceCharacters(in rangeUTF16: NSRange, with replacement: String) {
        let ns = text as NSString
        text = ns.replacingCharacters(in: rangeUTF16, with: replacement)
        selection = NSRange(location: rangeUTF16.location + (replacement as NSString).length, length: 0)
    }

    func setInlineGhostHint(_ ghostText: String?) {
        lastGhostHint = ghostText
    }
}

@Suite("Bilingual drafting")
@MainActor
struct BilingualDraftTests {
    @Test("Pinyin lookup preserves UTF-16 ranges and surrounding English")
    func pinyinContext() throws {
        let text = "🎉 We need to ?tuichi the meeting"
        let draft = try #require(BilingualDraft.detect(in: text, caret: text.utf16.count, chineseInput: false))
        #expect(draft.kind == .pinyin && draft.source == "?tuichi")
        #expect(draft.after == " the meeting")
        #expect((text as NSString).replacingCharacters(in: draft.range, with: "postpone") == "🎉 We need to postpone the meeting")
        #expect(ContextualBilingualLexicon.knownPinyin(draft.source) == "推迟")
        #expect(BilingualDraft.detect(in: "site.com?q=x", caret: 12, chineseInput: false) == nil)
    }

    @Test("Translation backends may return structured JSON or one plain English line")
    func translationFormats() throws {
        #expect(try BilingualDraft.translation(from: #"{"english":"write","chinese":"写作"}"#).chinese == "写作")
        #expect(try BilingualDraft.translation(from: "We can meet tomorrow.").english == "We can meet tomorrow.")
        #expect(throws: (any Error).self) { try BilingualDraft.translation(from: #"{"english":"#) }
    }

    @Test("Chinese preview spans the whole current sentence, even in the middle")
    func chineseRange() throws {
        let doc = "前一句。我们把 API 会议推迟到明天。再见。"
        let caret = (doc as NSString).range(of: "会议").location
        let draft = try #require(BilingualDraft.detect(in: doc, caret: caret, chineseInput: true))
        #expect(draft.source == "我们把 API 会议推迟到明天。")
        #expect((doc as NSString).replacingCharacters(in: draft.range, with: "OK.") == "前一句。OK.再见。")
        #expect(BilingualDraft.detect(in: "di er", caret: 5, chineseInput: true) == nil)
    }

    @Test("Preview never consumes a candidate digit or Tab; insertion requires an explicit action")
    func previewShortcuts() {
        let coach = SentenceCoachCoordinator(engineRouter: CoachEngineRouter(probeSystemBackends: false),
            overlayController: CoachOverlayPanelController(isHeadless: true))
        let surface = MockCoachSurface(text: "上一句。好。")
        surface.usesChineseInput = true
        let span = (surface.text as NSString).range(of: "好。")
        coach.overlayController.present(.translation(source: "好。", english: "OK.", range: span), atCaretRect: .zero)
        #expect(!coach.handleShortcut(.selectOption(0), on: surface))
        #expect(!coach.handleShortcut(.tab, on: surface))
        #expect(surface.text == "上一句。好。")
        #expect(coach.handleShortcut(.insertTranslation, on: surface))
        #expect(surface.text == "上一句。OK.")
    }

    @Test("Native typing leaves mistakes editable and Esc restores only the practice span")
    func nativeShadowEditing() throws {
        let coach = SentenceCoachCoordinator(engineRouter: CoachEngineRouter(probeSystemBackends: false),
            overlayController: CoachOverlayPanelController(isHeadless: true))
        let surface = MockCoachSurface(text: "前。你好。后。")
        let span = (surface.text as NSString).range(of: "你好。")
        let review = SentenceReview(originalSentence: "你好。", sentenceRangeUTF16: span, health: .awkward,
            minimalFix: "Hello.", nativeUpgrade: "Hello.", reasonZh: "", errorTag: "")
        #expect(coach.startShadowTyping(for: review, on: surface))
        #expect(!coach.handleShortcut(.typedCharacter("H"), on: surface))
        surface.replaceCharacters(in: surface.selection, with: "Hx")
        coach.evaluateLiveEditing(on: surface)
        #expect(surface.text == "前。Hx后。")
        #expect(coach.shadowController.lastMismatchExpected == "e")
        #expect(!coach.handleShortcut(.backspace, on: surface))
        #expect(coach.handleShortcut(.escape, on: surface))
        #expect(surface.text == "前。你好。后。")
    }

    @Test("?pinyin and full-width ？pinyin work under Chinese IME English mode and accept Tab / 1 / Cmd+Opt+Return")
    func pinyinLookupAcceptsShortcutsAcrossIMEs() throws {
        // Full-width ？pinyin and ASCII ?pinyin both work even when macOS input source is Chinese IME
        let fullWidth = "We need to ？tuichi the meeting"
        let fwDraft = try #require(BilingualDraft.detect(in: fullWidth, caret: fullWidth.utf16.count, chineseInput: true))
        #expect(fwDraft.kind == .pinyin && fwDraft.source == "？tuichi")

        let coach = SentenceCoachCoordinator(
            engineRouter: CoachEngineRouter(probeSystemBackends: false),
            overlayController: CoachOverlayPanelController(isHeadless: true)
        )

        // 1. Accept via Tab under Chinese IME English mode (even with trailing space)
        let surface1 = MockCoachSurface(text: "We need to ?tuichi ")
        surface1.usesChineseInput = true
        let range1 = (surface1.text as NSString).range(of: "?tuichi")
        let scaffold1 = VocabularyScaffold(
            chineseTarget: "?tuichi",
            contextBefore: "We need to ",
            replaceRangeUTF16: range1,
            options: [VocabularyPhraseOption(phrase: "postpone", registerTag: "正式邮件", collocationSlot: "", exampleSentence: "")],
            microTipZh: "Tab 填入译法"
        )
        coach.overlayController.present(.mixedLanguage(scaffold: scaffold1, mode: .practice), atCaretRect: .zero)
        #expect(coach.handleShortcut(.tab, on: surface1) == true)
        #expect(surface1.text == "We need to postpone ")

        // 2. Accept via Cmd+Opt+Return (.insertTranslation) on full-width ？pinyin
        let surface2 = MockCoachSurface(text: "I want to ？buhuidedanci")
        surface2.usesChineseInput = true
        let range2 = (surface2.text as NSString).range(of: "？buhuidedanci")
        let scaffold2 = VocabularyScaffold(
            chineseTarget: "？buhuidedanci",
            contextBefore: "I want to ",
            replaceRangeUTF16: range2,
            options: [VocabularyPhraseOption(phrase: "express", registerTag: "语境译法", collocationSlot: "", exampleSentence: "")],
            microTipZh: "Tab 填入译法"
        )
        coach.overlayController.present(.mixedLanguage(scaffold: scaffold2, mode: .practice), atCaretRect: .zero)
        #expect(coach.handleShortcut(.insertTranslation, on: surface2) == true)
        #expect(surface2.text == "I want to express")

        // 3. Multi-word English collocation works under Chinese IME English mode, while single-word pinyin stays quiet
        let pinyinSurface = MockCoachSurface(text: "woxiang")
        pinyinSurface.usesChineseInput = true
        coach.evaluateLiveEditing(on: pinyinSurface)
        #expect(coach.overlayController.isVisible == false)

        let englishUnderChineseIME = MockCoachSurface(text: "I look forward to see")
        englishUnderChineseIME.usesChineseInput = true
        coach.evaluateLiveEditing(on: englishUnderChineseIME)
        if case .inlineCollocation = coach.overlayController.hudState {
            #expect(coach.handleShortcut(.tab, on: englishUnderChineseIME) == true)
            #expect(englishUnderChineseIME.text == "I look forward to seeing")
        } else {
            Issue.record("Expected inlineCollocation HUD when typing English under Chinese IME English mode")
        }
    }
}

@Suite("Overlay Focus & IME Safety Tests")
@MainActor
struct OverlayFocusAndIMESafetyTests {

    @Test("CoachOverlayPanelController uses floating level, 14pt/44pt vertical clearance, and above-caret fallback")
    func panelLevelClearanceAndFallback() {
        #expect(CoachNonActivatingPanel.coachLevel == NSWindow.Level.floating)
        #expect(CoachOverlayPanelController.normalVerticalOffset == 14)
        #expect(CoachOverlayPanelController.imeSafeVerticalOffset == 44)

        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let panelSize = CGSize(width: 380, height: 150)
        let midCaret = CGRect(x: 300, y: 500, width: 2, height: 22)

        // 1. Standard non-CJK, non-mixedLanguage state -> 14pt below caret
        let normalOrigin = CoachOverlayPanelController.computePanelOrigin(
            forCaretRect: midCaret,
            panelSize: panelSize,
            state: .loading(message: "test"),
            isCJKIMEActive: false,
            visibleScreenFrame: screen
        )
        #expect(normalOrigin.y == midCaret.minY - panelSize.height - 14)

        // 2. Active CJK IME -> 44pt below caret for Pinyin candidate bar breathing room
        let cjkOrigin = CoachOverlayPanelController.computePanelOrigin(
            forCaretRect: midCaret,
            panelSize: panelSize,
            state: .loading(message: "test"),
            isCJKIMEActive: true,
            visibleScreenFrame: screen
        )
        #expect(cjkOrigin.y == midCaret.minY - panelSize.height - 44)

        // 3. `.mixedLanguage` state -> 44pt below caret even if keyboard layout isn't currently CJK
        let dummyScaffold = VocabularyScaffold(
            chineseTarget: "推迟",
            contextBefore: "I need to ",
            replaceRangeUTF16: NSRange(location: 10, length: 2),
            options: [],
            microTipZh: "tip"
        )
        let mixedOrigin = CoachOverlayPanelController.computePanelOrigin(
            forCaretRect: midCaret,
            panelSize: panelSize,
            state: .mixedLanguage(scaffold: dummyScaffold, mode: .practice),
            isCJKIMEActive: false,
            visibleScreenFrame: screen
        )
        #expect(mixedOrigin.y == midCaret.minY - panelSize.height - 44)

        // 4. Insufficient room below caret -> falls back to placing 14pt ABOVE caret line
        let lowCaret = CGRect(x: 300, y: 180, width: 2, height: 22)
        let fallbackOrigin = CoachOverlayPanelController.computePanelOrigin(
            forCaretRect: lowCaret,
            panelSize: panelSize,
            state: .mixedLanguage(scaffold: dummyScaffold, mode: .practice),
            isCJKIMEActive: true,
            visibleScreenFrame: screen
        )
        #expect(fallbackOrigin.y == lowCaret.maxY + 14)
    }

    @Test("SentenceCoachCoordinator.handleSurfaceDeactivated hides Practice HUD and cancels pending pause timers")
    func surfaceDeactivatedHidesHUDAndCancelsTimers() async {
        let tempLedger = URL(fileURLWithPath: "/tmp/sentence-coach-deact-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempLedger) }
        let coordinator = SentenceCoachCoordinator(
            engineRouter: CoachEngineRouter(probeSystemBackends: false),
            ledgerStore: LearningLedgerStore(fileURL: tempLedger),
            overlayController: CoachOverlayPanelController(isHeadless: true)
        )
        let surface = MockCoachSurface(text: "I look forward to see")
        coordinator.attachPracticeSurface(surface)

        // Trigger immediate Scene 2 inline collocation HUD
        coordinator.evaluateLiveEditing(on: surface)
        #expect(coordinator.overlayController.hudState.isVisible == true)
        #expect(coordinator.hudOwnerSurfaceID == surface.surfaceIdentifier)

        // Deactivating an unrelated surface does NOT hide Practice HUD
        coordinator.handleSurfaceDeactivated(surfaceID: "external:com.apple.Notes:999")
        #expect(coordinator.overlayController.hudState.isVisible == true)

        // Deactivating Practice surface immediately hides HUD & clears ownership
        coordinator.handleSurfaceDeactivated(surfaceID: surface.surfaceIdentifier)
        #expect(coordinator.overlayController.hudState == .hidden)
        #expect(coordinator.overlayController.isVisible == false)
        #expect(coordinator.hudOwnerSurfaceID == nil)

        // Schedule a mixed-language pause timer, then deactivate before it fires
        surface.text = "Hi Alex, sorry I need to 推迟"
        surface.selection = NSRange(location: (surface.text as NSString).length, length: 0)
        coordinator.evaluateLiveEditing(on: surface)
        coordinator.handleSurfaceDeactivated(surfaceID: surface.surfaceIdentifier)

        try? await Task.sleep(nanoseconds: 450_000_000)
        #expect(coordinator.overlayController.hudState == .hidden)
    }

    @Test("handleIMECompositionStarted cancels timers & hides HUD immediately, and pure-Chinese pause is 0.95s")
    func imeCompositionCancelsTimersAndHidesHUD() async {
        #expect(SentenceCoachCoordinator.pureChineseDraftPauseSeconds == 0.95)

        let tempLedger = URL(fileURLWithPath: "/tmp/sentence-coach-ime-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempLedger) }
        let coordinator = SentenceCoachCoordinator(
            engineRouter: CoachEngineRouter(probeSystemBackends: false),
            ledgerStore: LearningLedgerStore(fileURL: tempLedger),
            overlayController: CoachOverlayPanelController(isHeadless: true)
        )
        let surface = MockCoachSurface(text: "I look forward to see")
        coordinator.attachPracticeSurface(surface)

        coordinator.evaluateLiveEditing(on: surface)
        #expect(coordinator.overlayController.hudState.isVisible == true)

        // IME composition starts -> HUD immediately hides & ghost hint clears
        surface.composing = true
        coordinator.handleIMECompositionStarted(on: surface)
        #expect(coordinator.overlayController.hudState == .hidden)
        #expect(surface.lastGhostHint == nil)

        // While isIMEComposing() is true, evaluateLiveEditing never re-presents HUD
        coordinator.evaluateLiveEditing(on: surface)
        #expect(coordinator.overlayController.hudState == .hidden)

        // Schedule mixed-language pause timer, then start IME composition before it fires
        surface.composing = false
        surface.text = "Hi Alex, sorry I need to 推迟"
        surface.selection = NSRange(location: (surface.text as NSString).length, length: 0)
        coordinator.evaluateLiveEditing(on: surface)

        surface.composing = true
        coordinator.handleIMECompositionStarted(on: surface)

        try? await Task.sleep(nanoseconds: 450_000_000)
        #expect(coordinator.overlayController.hudState == .hidden)
    }

    @Test("LlamaGGUFCoachEngine vocabulary prompt forbids Chinese in phrases and parser filters leaked Hanzi")
    func vocabPromptAndParserRejectLeakedChinese() throws {
        let prompt = LlamaGGUFCoachEngine.makeVocabularyPrompt(
            contextBefore: "China built ",
            chineseWord: "北斗",
            contextAfter: "",
            isBaseModel: true
        )
        #expect(prompt.contains("Never keep Chinese characters inside the English phrase"))

        let rawJSON = """
        {"options":[{"phrase":"the北斗","registerTag":"日常/Slack","collocationSlot":"the 北斗 system","exampleSentence":"China built the北斗."},{"phrase":"BeiDou","registerTag":"通用高频","collocationSlot":"the BeiDou Navigation Satellite System","exampleSentence":"China built the BeiDou system."}],"microTipZh":"北斗专有名词译作 BeiDou"}
        """
        let scaffold = try LlamaGGUFCoachEngine.parseVocabularyJSON(
            rawJSON,
            chineseWord: "北斗",
            contextBefore: "China built ",
            replaceRangeUTF16: NSRange(location: 12, length: 2),
            engineLabel: "test",
            latencyMs: 10
        )
        #expect(scaffold.options.count == 1)
        #expect(scaffold.options[0].phrase == "BeiDou")
    }
}

@Suite("Qwen3-4B Instruct Upgrade & Memory Safeguard Tests")
struct QwenInstructUpgradeAndMemoryTests {

    @Test("Model sorting prioritizes Qwen3-4B-Instruct-2507 and preserves explicit 0.8B Base selection")
    func sortsAndAutoSelectsQwenInstructModel() {
        let baseModel = DiscoveredGGUFModel(
            filename: "Qwen3.5-0.8B-Base.i1-Q6_K.gguf",
            url: URL(fileURLWithPath: "/Users/test/SentenceCoach/models/Qwen3.5-0.8B-Base.i1-Q6_K.gguf"),
            sizeMB: 812
        )
        let qwen2507 = DiscoveredGGUFModel(
            filename: "Qwen3-4B-Instruct-2507-Q4_K_M.gguf",
            url: URL(fileURLWithPath: "/Users/test/Library/Application Support/SentenceCoach/LlamaRuntime/Qwen3-4B-Instruct-2507-Q4_K_M.gguf"),
            sizeMB: 2381
        )
        let otherInstruct = DiscoveredGGUFModel(
            filename: "Qwen2.5-3B-Instruct-Q4_K_M.gguf",
            url: URL(fileURLWithPath: "/Users/test/.lmstudio/models/Qwen2.5-3B-Instruct-Q4_K_M.gguf"),
            sizeMB: 1980
        )
        let oversized = DiscoveredGGUFModel(
            filename: "Qwen2.5-14B-Instruct-Q4_K_M.gguf",
            url: URL(fileURLWithPath: "/Users/test/.lmstudio/models/Qwen2.5-14B-Instruct-Q4_K_M.gguf"),
            sizeMB: 8900
        )

        #expect(qwen2507.isBaseModel == false)
        #expect(qwen2507.isRecommendedCoachInstructModel == true)
        #expect(qwen2507.isQwenThinkingModel == false)
        #expect(baseModel.isLowConfidenceSmallBaseModel == true)

        let sorted = LlamaGGUFCoachEngine.sortModels([baseModel, oversized, otherInstruct, qwen2507])
        #expect(sorted.map(\.filename) == [
            "Qwen3-4B-Instruct-2507-Q4_K_M.gguf",
            "Qwen2.5-3B-Instruct-Q4_K_M.gguf",
            "Qwen2.5-14B-Instruct-Q4_K_M.gguf",
            "Qwen3.5-0.8B-Base.i1-Q6_K.gguf"
        ])

        // Missing preferences fall back to the recommendation; explicit selections survive refresh.
        #expect(CoachEngineRouter.resolveSelectedGGUFFilename(savedFilename: nil, discovered: sorted) == qwen2507.filename)
        #expect(CoachEngineRouter.resolveSelectedGGUFFilename(savedFilename: "", discovered: sorted) == qwen2507.filename)
        #expect(CoachEngineRouter.resolveSelectedGGUFFilename(savedFilename: baseModel.filename, discovered: sorted) == baseModel.filename)

        // Preserves explicit user selection of another valid Instruct model
        #expect(CoachEngineRouter.resolveSelectedGGUFFilename(savedFilename: otherInstruct.filename, discovered: sorted) == otherInstruct.filename)
    }

    @Test("Instruct prompts stay concise, handle non-thinking vs thinking Qwen tags, and trust 4B grammar fixes")
    func instructPromptsAndReviewParserTrustModelFixes() throws {
        let prompt2507 = LlamaGGUFCoachEngine.makeSentenceReviewPrompt(
            sentence: "He don't know how to fix it.",
            diagnosticHints: [],
            isBaseModel: false,
            isThinkingModel: false
        )
        #expect(prompt2507.contains("<|im_start|>assistant\n"))
        #expect(!prompt2507.contains("<think>"))
        #expect(prompt2507.count < 950) // concise ~180 tokens

        let promptThinking = LlamaGGUFCoachEngine.makeSentenceReviewPrompt(
            sentence: "He don't know how to fix it.",
            diagnosticHints: [],
            isBaseModel: false,
            isThinkingModel: true
        )
        #expect(promptThinking.hasSuffix("<|im_start|>assistant\n<think>\n\n</think>\n\n"))

        // 1. Arbitrary non-catalog grammar fix is trusted
        let nonCatalogRaw = """
        {"health":"error","minimalFix":"He doesn't know how to fix it.","nativeUpgrade":"He isn't sure how to fix this.","reasonZh":"第三人称单数 He 后否定用 doesn't","errorTag":"主谓一致"}
        """
        let rev1 = try LlamaGGUFCoachEngine.parseSentenceReviewJSON(
            nonCatalogRaw,
            originalSentence: "He don't know how to fix it.",
            sentenceRangeUTF16: NSRange(location: 0, length: 28),
            diagnosticHints: [],
            isBaseModel: false,
            isLowConfidenceBaseModel: false,
            engineLabel: "GGUF · Qwen3-4B-Instruct-2507",
            latencyMs: 320
        )
        #expect(rev1.health == .error)
        #expect(rev1.minimalFix == "He doesn't know how to fix it.")
        #expect(rev1.nativeUpgrade == "He isn't sure how to fix this.")
        #expect(rev1.errorTag == "主谓一致")

        // 2. Combined catalog hint + non-catalog 4B grammar fix preserves BOTH fixes!
        let combinedSentence = "She married with a doctor and he don't know it."
        let hints = ChinglishDiagnosticCatalog.diagnosticNotes(for: combinedSentence)
        #expect(!hints.isEmpty)
        let combinedRaw = """
        {"health":"error","minimalFix":"She married a doctor and he doesn't know it.","nativeUpgrade":"She married a doctor, and he doesn't know about it.","reasonZh":"marry 直接接人；he 后用 doesn't","errorTag":"及物动词多加介词"}
        """
        let rev2 = try LlamaGGUFCoachEngine.parseSentenceReviewJSON(
            combinedRaw,
            originalSentence: combinedSentence,
            sentenceRangeUTF16: NSRange(location: 0, length: combinedSentence.count),
            diagnosticHints: hints,
            isBaseModel: false,
            isLowConfidenceBaseModel: false,
            engineLabel: "GGUF · Qwen3-4B-Instruct-2507",
            latencyMs: 340
        )
        #expect(rev2.minimalFix == "She married a doctor and he doesn't know it.")
    }

    @Test("Memory safeguards: 1024 context, 150 maxTokens, 5-min idle unload, lazy launch, and instant memory-pressure eviction")
    @MainActor
    func verifiesMemorySafeguardDefaultsAndLifecycle() async throws {
        #expect(LlamaGGUFCoachEngine.defaultContextSize == 1024)
        #expect(LlamaGGUFCoachEngine.defaultMaxOutputTokens == 150)
        #expect(LlamaGGUFCoachEngine.defaultIdleUnloadSeconds == 300.0)

        let router = CoachEngineRouter(probeSystemBackends: false)
        router.prewarmBackground()
        // Lazy load guarantee: app launch prewarm must NOT eagerly load GGUF into RAM
        #expect(router.ggufEngine.isModelLoaded == false)

        final class MockHandleCounter: @unchecked Sendable {
            private let lock = NSLock()
            var createCalls = 0
            var destroyCalls = 0
            var lastGPUOffload: Int32 = 0
            var lastCtxSize: UInt32 = 0
            func recordCreate(gpu: Int32, ctx: UInt32) -> OpaquePointer {
                lock.lock()
                defer { lock.unlock() }
                createCalls += 1
                lastGPUOffload = gpu
                lastCtxSize = ctx
                return OpaquePointer(bitPattern: 0x1000 + createCalls)!
            }
            func recordDestroy() {
                lock.lock()
                defer { lock.unlock() }
                destroyCalls += 1
            }
        }

        let tracker = MockHandleCounter()
        let engine = LlamaGGUFCoachEngine(
            idleUnloadSeconds: 0.08,
            installSystemMemoryPressureMonitor: true,
            createHandle: { _, gpuLayers, ctxSize, _ in
                tracker.recordCreate(gpu: gpuLayers, ctx: ctxSize)
            },
            destroyHandle: { _ in
                tracker.recordDestroy()
            }
        )
        defer { engine.unload() }
        #expect(engine.isModelLoaded == false)
        #expect(engine.unloadIdleModel() == false)
        #expect(engine.evictForMemoryPressure() == false)

        let dummyURL = URL(fileURLWithPath: "/tmp/Qwen3-4B-Instruct-2507-Q4_K_M.gguf")
        try engine.ensureLoaded(modelURL: dummyURL)
        #expect(engine.isModelLoaded == true)
        #expect(tracker.lastGPUOffload == -1) // 100% Metal GPU layers
        #expect(tracker.lastCtxSize == 1024)  // 1024 KV context window

        // 1. Instant eviction on macOS memory pressure
        #expect(engine.evictForMemoryPressure() == true)
        #expect(engine.isModelLoaded == false)
        #expect(engine.memoryPressureUnloadCount == 1)
        #expect(tracker.destroyCalls == 1)

        // 2. Manual idle unload + transparent reload + automatic idle timer eviction
        try engine.ensureLoaded(modelURL: dummyURL)
        #expect(engine.isModelLoaded == true)
        #expect(engine.unloadIdleModel() == true)
        #expect(engine.isModelLoaded == false)
        #expect(engine.idleUnloadCount == 1)
        #expect(tracker.destroyCalls == 2)

        try engine.ensureLoaded(modelURL: dummyURL)
        #expect(engine.isModelLoaded == true)
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(engine.isModelLoaded == false)
        #expect(engine.idleUnloadCount == 2)
        #expect(tracker.destroyCalls == 3)
    }
}

@Suite("英文划选阅读")
struct ReadingSelectionTests {
    @Test func classifiesSelectedEnglish() {
        for word in ["schedule", "  “schedule” ", "doesn’t", "well-known"] {
            #expect(ReadingSelection(word)?.isWord == true)
        }
        for phrase in ["set off", "What does it mean?"] {
            #expect(ReadingSelection(phrase)?.isWord == false)
        }
        for unsupported in ["", "123", "中文", String(repeating: "x", count: 1501)] {
            #expect(ReadingSelection(unsupported) == nil)
        }
    }
}
