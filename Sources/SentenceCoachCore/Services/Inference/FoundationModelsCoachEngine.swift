import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// File overview:
/// Wraps Apple's on-device `FoundationModels` framework behind `@available(macOS 26.0, *)`
/// so SentenceCoach can deploy cleanly to macOS 14.0+ while unlocking zero-download Apple
/// Intelligence inference on supported macOS 26+ Macs.
@MainActor
public final class FoundationModelsCoachEngine {
    public enum AvailabilityStatus: Equatable, Sendable {
        case available
        case unavailable(reason: String)

        public var isAvailable: Bool {
            if case .available = self { return true }
            return false
        }

        public var summaryText: String {
            switch self {
            case .available:
                return "Apple Intelligence 本地模型已就绪"
            case .unavailable(let reason):
                return reason
            }
        }
    }

    private var backendBox: AnyObject?

    public init() {}

    #if canImport(FoundationModels)
    @available(macOS 26.0, *)
    private var backend: FoundationModelsBackend26 {
        if let existing = backendBox as? FoundationModelsBackend26 {
            return existing
        }
        let created = FoundationModelsBackend26()
        backendBox = created
        return created
    }
    #endif

    public var availabilityStatus: AvailabilityStatus {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return backend.availabilityStatus
        }
        #endif
        return .unavailable(reason: "需要 macOS 26 及以上系统才支持 Apple Intelligence，当前推荐使用本地 GGUF 模型")
    }

    public func prewarmIfAvailable() {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            backend.prewarmIfAvailable()
        }
        #endif
    }

    func generateText(instructions: String, input: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return try await backend.generateText(instructions: instructions, input: input)
        }
        #endif
        throw Self.unavailableError(availabilityStatus.summaryText)
    }

    func generateTextStream(
        instructions: String,
        input: String,
        onPartial: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return try await backend.generateTextStream(instructions: instructions, input: input, onPartial: onPartial)
        }
        #endif
        throw Self.unavailableError(availabilityStatus.summaryText)
    }

    public func generateVocabularyScaffold(
        contextBefore: String,
        chineseWord: String,
        replaceRangeUTF16: NSRange
    ) async throws -> VocabularyScaffold {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return try await backend.generateVocabularyScaffold(
                contextBefore: contextBefore,
                chineseWord: chineseWord,
                replaceRangeUTF16: replaceRangeUTF16
            )
        }
        #endif
        throw Self.unavailableError(availabilityStatus.summaryText)
    }

    public func reviewSentence(
        sentence: String,
        sentenceRangeUTF16: NSRange,
        diagnosticHints: [ChinglishDiagnosticMatch]
    ) async throws -> SentenceReview {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return try await backend.reviewSentence(
                sentence: sentence,
                sentenceRangeUTF16: sentenceRangeUTF16,
                diagnosticHints: diagnosticHints
            )
        }
        #endif
        throw Self.unavailableError(availabilityStatus.summaryText)
    }

    fileprivate static func unavailableError(_ message: String) -> NSError {
        NSError(
            domain: "FoundationModelsCoachEngine",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@MainActor
private final class FoundationModelsBackend26 {
    private lazy var model: SystemLanguageModel = SystemLanguageModel(
        useCase: .general,
        guardrails: .permissiveContentTransformations
    )
    private var prewarmedReviewSession: LanguageModelSession?

    var availabilityStatus: FoundationModelsCoachEngine.AvailabilityStatus {
        switch model.availability {
        case .available:
            return .available
        case .unavailable(.deviceNotEligible):
            return .unavailable(reason: "当前 Mac 机型/区域暂未开放 Apple Intelligence (deviceNotEligible)")
        case .unavailable(.appleIntelligenceNotEnabled):
            return .unavailable(reason: "系统设置中尚未开启 Apple Intelligence")
        case .unavailable(.modelNotReady):
            return .unavailable(reason: "Apple 本地模型正在后台准备中")
        @unknown default:
            return .unavailable(reason: "Apple 本地模型当前不可用")
        }
    }

    func prewarmIfAvailable() {
        guard availabilityStatus.isAvailable else { return }
        let session = LanguageModelSession(model: model, instructions: Self.reviewInstructions)
        session.prewarm()
        prewarmedReviewSession = session
    }

    func generateText(instructions: String, input: String) async throws -> String {
        guard availabilityStatus.isAvailable else {
            throw FoundationModelsCoachEngine.unavailableError(availabilityStatus.summaryText)
        }
        let session = LanguageModelSession(model: model, instructions: instructions)
        return try await session.respond(to: input).content
    }

    func generateTextStream(
        instructions: String,
        input: String,
        onPartial: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        guard availabilityStatus.isAvailable else {
            throw FoundationModelsCoachEngine.unavailableError(availabilityStatus.summaryText)
        }
        let session = LanguageModelSession(model: model, instructions: instructions)
        var latest = ""
        let stream = session.streamResponse(to: input)
        for try await snapshot in stream {
            let content = snapshot.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !content.isEmpty && content != latest {
                latest = content
                onPartial(content)
            }
        }
        return latest
    }

    func generateVocabularyScaffold(
        contextBefore: String,
        chineseWord: String,
        replaceRangeUTF16: NSRange
    ) async throws -> VocabularyScaffold {
        let status = availabilityStatus
        guard status.isAvailable else {
            throw FoundationModelsCoachEngine.unavailableError(status.summaryText)
        }

        let start = Date()
        let session = LanguageModelSession(model: model, instructions: Self.vocabularyInstructions)
        let isPureChineseThought = contextBefore.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && chineseWord.count >= 4
        let prompt: String
        if isPureChineseThought {
            prompt = """
            The Chinese learner typed a full Chinese thought they want to express in English: "\(chineseWord)"
            Provide 2 to 3 natural, idiomatic English sentences/expressions (covering casual Slack/daily and formal email registers) in `phrase`, plus key collocation patterns in `collocationSlot` and a short Chinese tip in `microTipZh`.
            """
        } else {
            prompt = """
            English context before stuck word: "\(contextBefore)"
            Chinese stuck word to express in English: "\(chineseWord)"
            Provide 2 to 3 idiomatic English verb/phrase scaffolds (covering casual Slack and formal email registers) with collocation slot templates. Do NOT write out the user's whole business sentence in `phrase`.
            """
        }

        let response = try await session.respond(
            to: prompt,
            generating: GeneratedVocabularyScaffoldPayload.self,
            options: GenerationOptions(
                sampling: .greedy,
                temperature: 0.1,
                maximumResponseTokens: 260
            )
        )

        let latencyMs = Int(Date().timeIntervalSince(start) * 1000)
        let payload = response.content
        return VocabularyScaffold(
            chineseTarget: chineseWord,
            contextBefore: contextBefore,
            replaceRangeUTF16: replaceRangeUTF16,
            options: Array(payload.options.prefix(3)),
            microTipZh: SentenceReview.clampReason(payload.microTipZh, maxChars: 28),
            engineUsed: "Apple FoundationModels",
            latencyMs: latencyMs
        )
    }

    func reviewSentence(
        sentence: String,
        sentenceRangeUTF16: NSRange,
        diagnosticHints: [ChinglishDiagnosticMatch]
    ) async throws -> SentenceReview {
        let status = availabilityStatus
        guard status.isAvailable else {
            throw FoundationModelsCoachEngine.unavailableError(status.summaryText)
        }

        let start = Date()
        let session: LanguageModelSession
        if let cached = prewarmedReviewSession, !cached.isResponding, cached.transcript.count <= 1 {
            session = cached
            prewarmedReviewSession = nil
        } else {
            session = LanguageModelSession(model: model, instructions: Self.reviewInstructions)
        }

        var prompt = "User English sentence: \"\(sentence)\""
        if !diagnosticHints.isEmpty {
            let notes = diagnosticHints.map { "\($0.matchedText) -> \($0.replacementText) (\($0.errorTag))" }.joined(separator: "; ")
            prompt += "\nDetected grammar/collocation notes: \(notes)"
        }

        let response = try await session.respond(
            to: prompt,
            generating: GeneratedSentenceReviewPayload.self,
            options: GenerationOptions(
                sampling: .greedy,
                temperature: 0.1,
                maximumResponseTokens: 240
            )
        )

        let latencyMs = Int(Date().timeIntervalSince(start) * 1000)
        let payload = response.content
        return SentenceReview(
            originalSentence: sentence,
            sentenceRangeUTF16: sentenceRangeUTF16,
            health: SentenceHealth.from(rawModelString: payload.health),
            minimalFix: payload.minimalFix.trimmingCharacters(in: .whitespacesAndNewlines),
            nativeUpgrade: payload.nativeUpgrade.trimmingCharacters(in: .whitespacesAndNewlines),
            reasonZh: payload.reasonZh,
            errorTag: payload.errorTag,
            engineUsed: "Apple FoundationModels",
            latencyMs: latencyMs
        )
    }

    private static let vocabularyInstructions = """
    You are an in-flow English writing coach for native Chinese professionals.
    When the user types a Chinese word inside an English sentence:
    - Return 2 to 3 natural, idiomatic English phrases (`phrase` must ONLY be the replaceable phrase like "push back" or "reschedule", NOT a full sentence).
    - Label each with `registerTag`: "日常/Slack", "正式邮件", or "通用高频".
    - Show the preposition/object structure in `collocationSlot`, e.g. "push back [event] to [time]".
    - Provide a short natural `exampleSentence` and a concise Chinese `microTipZh` (<= 25 chars).
    """

    private static let reviewInstructions = """
    You are a concise, encouraging English sentence writing coach for Chinese speakers.
    Evaluate the user's finished sentence:
    - `health`: "natural" if already grammatical and idiomatic; "awkward" if understandable Chinglish; "error" if clear grammar/collocation mistake.
    - `minimalFix`: smallest grammatical and collocation fix preserving the user's original structure and final punctuation. If already natural, repeat the original sentence.
    - `nativeUpgrade`: how an articulate native colleague would naturally write it in Slack/email/PR review.
    - `reasonZh`: Simplified Chinese explanation <= 25 chars explaining WHY (no fluff).
    - `errorTag`: one concise Chinese tag such as 不可数名词, 介词搭配, 及物动词多加介词, 动宾搭配, 比较级, 非谓语搭配, 副词修饰, 时态语态, 中式直译, or 地道自然.
    """
}
#endif
