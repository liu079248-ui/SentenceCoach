import Combine
import Foundation

@MainActor
public final class CoachEngineRouter: ObservableObject {
    @Published public var preferredEngine: CoachEngineKind {
        didSet {
            UserDefaults.standard.set(preferredEngine.rawValue, forKey: Self.preferredEngineKey)
            applyStatus(discovered: discoveredGGUFModels)
        }
    }

    @Published public var selectedGGUFFilename: String? {
        didSet {
            UserDefaults.standard.set(selectedGGUFFilename, forKey: Self.selectedGGUFKey)
            applyStatus(discovered: discoveredGGUFModels)
        }
    }

    @Published public var openAIConfig: OpenAICompatibleConfig {
        didSet {
            if let encoded = try? JSONEncoder().encode(openAIConfig) {
                UserDefaults.standard.set(encoded, forKey: Self.openAIConfigKey)
            }
            applyStatus(discovered: discoveredGGUFModels)
        }
    }

    @Published public private(set) var discoveredGGUFModels: [DiscoveredGGUFModel] = []
    @Published public private(set) var appleAvailabilitySummary: String = ""
    @Published public private(set) var isAppleModelAvailable: Bool = false
    @Published public private(set) var activeBackendBanner: String = ""
    @Published public private(set) var compactFooterBanner: String = ""
    @Published public private(set) var toolbarEngineLabel: String = ""
    @Published public private(set) var lastInferenceLatencyMs: Int?
    @Published public private(set) var lastEngineUsedLabel: String = ""

    public let foundationEngine = FoundationModelsCoachEngine()
    public let ggufEngine = LlamaGGUFCoachEngine()
    public let openAIEngine = OpenAICompatibleCoachEngine()

    private static let preferredEngineKey = "SentenceCoach.preferredEngine"
    private static let selectedGGUFKey = "SentenceCoach.selectedGGUFFilename"
    private static let openAIConfigKey = "SentenceCoach.openAIConfig"
    private var readingResultCache: [(key: String, value: String)] = []
    private static let maxReadingCacheEntries = 40
    public init(probeSystemBackends: Bool = true) {
        if let raw = UserDefaults.standard.string(forKey: Self.preferredEngineKey),
           let kind = CoachEngineKind(rawValue: raw) {
            self.preferredEngine = kind
        } else {
            self.preferredEngine = .appleFoundationModels
        }

        self.selectedGGUFFilename = UserDefaults.standard.string(forKey: Self.selectedGGUFKey)

        if let data = UserDefaults.standard.data(forKey: Self.openAIConfigKey),
           let cfg = try? JSONDecoder().decode(OpenAICompatibleConfig.self, from: data) {
            self.openAIConfig = cfg
        } else {
            self.openAIConfig = OpenAICompatibleConfig()
        }

        if probeSystemBackends {
            refreshStatus()
        }
    }

    public func cancelInFlight() {
        ggufEngine.cancelInFlight()
    }

    /// Synchronously cancels in-flight inference and releases native GGUF/Metal resources
    /// before process termination so `ggml_metal`'s global destructor does not abort.
    public func shutdown() {
        cancelInFlight()
        ggufEngine.unload()
    }

    public func refreshStatus() {
        applyStatus(discovered: LlamaGGUFCoachEngine.discoverModels())
    }

    /// Runs `.gguf` directory discovery on a background thread in two stages:
    /// 1) Non-TCC runtime directories (`Application Support/SentenceCoach/LlamaRuntime`, etc.) so
    ///    the backend banner is populated within milliseconds even if a Desktop/Downloads TCC prompt is pending.
    /// 2) Project-relative `models/` directories merged in afterward.
    public func refreshStatusAsync() async {
        let safeModels = await Task.detached(priority: .userInitiated) {
            LlamaGGUFCoachEngine.discoverNonTCCModels()
        }.value
        applyStatus(discovered: safeModels)

        let projectModels = await Task.detached(priority: .utility) {
            LlamaGGUFCoachEngine.discoverProjectRelativeModels()
        }.value
        if !projectModels.isEmpty {
            applyStatus(discovered: LlamaGGUFCoachEngine.mergeModels(safeModels, projectModels))
        }
    }

    private func applyStatus(discovered: [DiscoveredGGUFModel]) {
        let appleStatus = foundationEngine.availabilityStatus
        isAppleModelAvailable = appleStatus.isAvailable
        appleAvailabilitySummary = appleStatus.summaryText

        discoveredGGUFModels = discovered
        let resolvedSelection = Self.resolveSelectedGGUFFilename(
            savedFilename: selectedGGUFFilename,
            discovered: discoveredGGUFModels
        )
        if selectedGGUFFilename != resolvedSelection {
            selectedGGUFFilename = resolvedSelection
            return
        }

        let shortGGUF = resolvedGGUFModel.map { Self.abbreviateModelFilename($0.filename) }

        switch preferredEngine {
        case .appleFoundationModels:
            if isAppleModelAvailable {
                activeBackendBanner = "🧠 Apple FoundationModels 本地就绪"
                compactFooterBanner = "🧠 Apple 原生模型"
                toolbarEngineLabel = "Apple 原生模型"
                foundationEngine.prewarmIfAvailable()
            } else if let gguf = resolvedGGUFModel, let shortGGUF {
                activeBackendBanner = "🦙 Apple 原生未开启 → 已自动启用本地 \(gguf.filename)"
                compactFooterBanner = "🦙 本地 GGUF (\(shortGGUF))"
                toolbarEngineLabel = "自动回退: 本地 GGUF"
            } else {
                activeBackendBanner = "⚡ Apple 原生未开启 → 本地规则引擎就绪"
                compactFooterBanner = "⚡ 本地混合引擎"
                toolbarEngineLabel = "本地混合引擎"
            }
        case .localGGUF:
            if !LlamaGGUFCoachEngine.isFrameworkAvailable {
                activeBackendBanner = "⚠️ 本地推理框架 (llama.framework) 未加载或版本不兼容"
                compactFooterBanner = "⚠️ 推理框架未加载"
                toolbarEngineLabel = "本地 GGUF (框架未就绪)"
            } else if let gguf = resolvedGGUFModel, let shortGGUF {
                activeBackendBanner = "🦙 本地 GGUF Metal：\(gguf.filename)"
                compactFooterBanner = "🦙 本地 GGUF (\(shortGGUF))"
                toolbarEngineLabel = "本地 GGUF (\(shortGGUF))"
            } else {
                activeBackendBanner = "⚠️ 未发现本地 .gguf 模型文件"
                compactFooterBanner = "⚠️ 未发现 GGUF 模型"
                toolbarEngineLabel = "本地 GGUF (未就绪)"
            }
        case .openAICompatible:
            activeBackendBanner = "🔌 本地接口：\(openAIConfig.modelName)"
            compactFooterBanner = "🔌 \(openAIConfig.modelName)"
            toolbarEngineLabel = "本地 Ollama/API"
        }
    }

    private static func abbreviateModelFilename(_ filename: String) -> String {
        let base = filename.replacingOccurrences(of: ".gguf", with: "", options: .caseInsensitive)
        let parts = base.components(separatedBy: ".i1-")
        if let first = parts.first, first.count <= 22 {
            return first.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        }
        return String(base.prefix(18)).trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    /// Use the recommended model only when the saved selection is unavailable.
    nonisolated public static func resolveSelectedGGUFFilename(
        savedFilename: String?,
        discovered: [DiscoveredGGUFModel]
    ) -> String? {
        guard let topModel = discovered.first else { return nil }
        guard let trimmed = savedFilename?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              let savedMatch = discovered.first(where: { $0.filename == trimmed })
        else {
            return topModel.filename
        }
        return savedMatch.filename
    }

    public var resolvedGGUFModel: DiscoveredGGUFModel? {
        guard LlamaGGUFCoachEngine.isFrameworkAvailable else { return nil }
        if let name = selectedGGUFFilename,
           let match = discoveredGGUFModels.first(where: { $0.filename == name }) {
            return match
        }
        return discoveredGGUFModels.first
    }

    /// Prewarms lightweight Apple system sessions when available.
    /// Deliberately does NOT eagerly load multi-GB GGUF weights into Metal RAM at app launch,
    /// keeping idle launch memory < 40 MB until the user actually types a sentence.
    public func prewarmBackground() {
        if isAppleModelAvailable && preferredEngine == .appleFoundationModels {
            foundationEngine.prewarmIfAvailable()
        }
    }

    // MARK: - Unified Inference with Syntactic-Slot Precision & Automatic Local Fallback

    public func generateVocabularyScaffold(
        contextBefore: String,
        chineseWord: String,
        contextAfter: String = "",
        replaceRangeUTF16: NSRange
    ) async -> VocabularyScaffold {
        // When Apple FoundationModels isn't active and we're running on a tiny 0.8B base GGUF,
        // consult our syntactic-slot-aware bilingual lexicon first for high-frequency workplace expressions
        // so "This issue is 偶发的" immediately returns adjectives (intermittent / sporadic) instead of verbs!
        let appleWillRunFirst = (preferredEngine == .appleFoundationModels && isAppleModelAvailable)
        if !appleWillRunFirst,
           let curated = ContextualBilingualLexicon.matchHighConfidenceScaffold(
               contextBefore: contextBefore,
               chineseWord: chineseWord,
               contextAfter: contextAfter,
               replaceRangeUTF16: replaceRangeUTF16
           ) {
            lastInferenceLatencyMs = curated.latencyMs
            lastEngineUsedLabel = curated.engineUsed
            return curated
        }

        let order = executionOrder()
        for backend in order {
            do {
                try Task.checkCancellation()
                let result: VocabularyScaffold
                switch backend {
                case .appleFoundationModels:
                    guard isAppleModelAvailable else { continue }
                    result = try await foundationEngine.generateVocabularyScaffold(
                        contextBefore: contextBefore,
                        chineseWord: chineseWord,
                        replaceRangeUTF16: replaceRangeUTF16
                    )
                case .localGGUF:
                    guard let model = resolvedGGUFModel else { continue }
                    result = try await ggufEngine.generateVocabularyScaffold(
                        model: model,
                        contextBefore: contextBefore,
                        chineseWord: chineseWord,
                        contextAfter: contextAfter,
                        replaceRangeUTF16: replaceRangeUTF16
                    )
                case .openAICompatible:
                    result = try await openAIEngine.generateVocabularyScaffold(
                        config: openAIConfig,
                        contextBefore: contextBefore,
                        chineseWord: chineseWord,
                        replaceRangeUTF16: replaceRangeUTF16
                    )
                }
                lastInferenceLatencyMs = result.latencyMs
                lastEngineUsedLabel = result.engineUsed
                return result
            } catch {
                continue
            }
        }

        if let curated = ContextualBilingualLexicon.matchHighConfidenceScaffold(
            contextBefore: contextBefore,
            chineseWord: chineseWord,
            contextAfter: contextAfter,
            replaceRangeUTF16: replaceRangeUTF16
        ) {
            lastInferenceLatencyMs = curated.latencyMs
            lastEngineUsedLabel = curated.engineUsed
            return curated
        }

        let fallback = OfflineLexicalFallback.vocabularyScaffold(
            contextBefore: contextBefore,
            chineseWord: chineseWord,
            contextAfter: contextAfter,
            replaceRangeUTF16: replaceRangeUTF16
        )
        lastInferenceLatencyMs = fallback.latencyMs
        lastEngineUsedLabel = fallback.engineUsed
        return fallback
    }

    public func reviewSentence(
        sentence: String,
        sentenceRangeUTF16: NSRange
    ) async -> SentenceReview {
        // Step 1: If `sentence` contains embedded Chinese words (e.g. "We need to 权衡 speed and quality."),
        // bridge the Chinese word(s) into English first so Scene 3 can both translate AND polish the whole sentence!
        var workingEnglishSentence = sentence
        var embeddedChineseNotes: [String] = []

        if WritingIntentDetector.containsChineseCharacters(sentence) {
            if let bridged = ContextualBilingualLexicon.replaceEmbeddedChineseForReview(in: sentence) {
                workingEnglishSentence = bridged.englishSentence
                embeddedChineseNotes = bridged.notes
            } else if resolvedGGUFModel?.isBaseModel == true,
                      !(preferredEngine == .appleFoundationModels && isAppleModelAvailable),
                      preferredEngine != .openAICompatible,
                      let mixed = WritingIntentDetector.detectMixedLanguage(in: sentence),
                      case .mixedLanguage(let before, let zhWord, let after, _, _) = mixed {
                // Only raw Base GGUF models need a separate vocabulary pre-pass before sentence review;
                // Instruct models (e.g. Qwen3-4B-Instruct-2507) translate inline Chinese & polish in 1 pass!
                let vocab = await generateVocabularyScaffold(
                    contextBefore: before,
                    chineseWord: zhWord,
                    contextAfter: after,
                    replaceRangeUTF16: NSRange(location: 0, length: 0)
                )
                if let top = vocab.options.first {
                    let replaced = sentence.replacingOccurrences(of: "?\(zhWord)", with: top.phrase)
                        .replacingOccurrences(of: "？\(zhWord)", with: top.phrase)
                        .replacingOccurrences(of: zhWord, with: top.phrase)
                    workingEnglishSentence = replaced
                    embeddedChineseNotes = ["「\(zhWord)」推荐译为 \(top.phrase)"]
                }
            }
        }

        let hints = ChinglishDiagnosticCatalog.diagnosticNotes(for: workingEnglishSentence)
        let order = executionOrder()

        for backend in order {
            do {
                try Task.checkCancellation()
                let review: SentenceReview
                switch backend {
                case .appleFoundationModels:
                    guard isAppleModelAvailable else { continue }
                    let rawReview = try await foundationEngine.reviewSentence(
                        sentence: workingEnglishSentence,
                        sentenceRangeUTF16: sentenceRangeUTF16,
                        diagnosticHints: hints
                    )
                    review = Self.mergeEmbeddedChineseIntoReview(
                        rawReview,
                        originalSentence: sentence,
                        workingEnglishSentence: workingEnglishSentence,
                        embeddedNotes: embeddedChineseNotes,
                        hints: hints
                    )
                case .localGGUF:
                    guard let model = resolvedGGUFModel else { continue }
                    let rawReview = try await ggufEngine.reviewSentence(
                        model: model,
                        sentence: workingEnglishSentence,
                        sentenceRangeUTF16: sentenceRangeUTF16,
                        diagnosticHints: hints
                    )
                    review = Self.mergeEmbeddedChineseIntoReview(
                        rawReview,
                        originalSentence: sentence,
                        workingEnglishSentence: workingEnglishSentence,
                        embeddedNotes: embeddedChineseNotes,
                        hints: hints
                    )
                case .openAICompatible:
                    let rawReview = try await openAIEngine.reviewSentence(
                        config: openAIConfig,
                        sentence: workingEnglishSentence,
                        sentenceRangeUTF16: sentenceRangeUTF16,
                        diagnosticHints: hints
                    )
                    review = Self.mergeEmbeddedChineseIntoReview(
                        rawReview,
                        originalSentence: sentence,
                        workingEnglishSentence: workingEnglishSentence,
                        embeddedNotes: embeddedChineseNotes,
                        hints: hints
                    )
                }
                lastInferenceLatencyMs = review.latencyMs
                lastEngineUsedLabel = review.engineUsed
                return review
            } catch {
                continue
            }
        }

        let fallback = OfflineLexicalFallback.reviewSentence(
            sentence: sentence,
            workingEnglishSentence: workingEnglishSentence,
            embeddedChineseNotes: embeddedChineseNotes,
            sentenceRangeUTF16: sentenceRangeUTF16,
            diagnosticHints: hints
        )
        lastInferenceLatencyMs = fallback.latencyMs
        lastEngineUsedLabel = fallback.engineUsed
        return fallback
    }

    private static func mergeEmbeddedChineseIntoReview(
        _ review: SentenceReview,
        originalSentence: String,
        workingEnglishSentence: String,
        embeddedNotes: [String],
        hints: [ChinglishDiagnosticMatch]
    ) -> SentenceReview {
        guard originalSentence != workingEnglishSentence || !embeddedNotes.isEmpty else {
            return review
        }
        let deterministicMin = ChinglishDiagnosticCatalog.applyRuleFixes(to: workingEnglishSentence)
        let resolvedMinimal: String
        if review.minimalFix.isEmpty
            || review.minimalFix == originalSentence
            || WritingIntentDetector.containsChineseCharacters(review.minimalFix) {
            resolvedMinimal = deterministicMin
        } else {
            resolvedMinimal = ChinglishDiagnosticCatalog.applyRuleFixes(to: review.minimalFix)
        }
        let upgraded: String
        if review.nativeUpgrade.isEmpty || review.nativeUpgrade == originalSentence || WritingIntentDetector.containsChineseCharacters(review.nativeUpgrade) {
            upgraded = LlamaGGUFCoachEngine.polishIdiomaticNativeUpgrade(from: resolvedMinimal)
        } else {
            upgraded = ChinglishDiagnosticCatalog.applyRuleFixes(to: review.nativeUpgrade)
        }
        var reasonParts = embeddedNotes
        if !hints.isEmpty {
            reasonParts.append(ChinglishDiagnosticCatalog.combinedReasonZh(for: hints))
        } else if !review.reasonZh.isEmpty && !embeddedNotes.contains(review.reasonZh) {
            reasonParts.append(review.reasonZh)
        }
        return SentenceReview(
            originalSentence: originalSentence,
            sentenceRangeUTF16: review.sentenceRangeUTF16,
            health: hints.isEmpty ? .awkward : .error,
            minimalFix: resolvedMinimal,
            nativeUpgrade: upgraded,
            reasonZh: reasonParts.joined(separator: "；"),
            errorTag: hints.first?.errorTag ?? "中英混写搭桥",
            engineUsed: review.engineUsed,
            latencyMs: review.latencyMs
        )
    }

    func renderDraft(_ draft: BilingualDraft) async throws -> BilingualDraft.Translation {
        try await generateText(
            instructions: draft.instructions,
            input: draft.prompt,
            maxTokens: draft.kind == .pinyin ? 80 : 180,
            parse: BilingualDraft.translation(from:)
        )
    }

    func explainSelection(
        _ selection: ReadingSelection,
        mode: ReadingTranslationMode = .translationWithGrammar,
        onPartial: (@MainActor (String) -> Void)? = nil
    ) async throws -> String {
        let cacheKey = "\(mode.rawValue)|\(selection.text)"
        if let hit = readingResultCache.first(where: { $0.key == cacheKey }) {
            return hit.value
        }

        let chunks = selection.translationChunks()
        let shouldStream = (onPartial != nil)

        let resolved: String
        if chunks.count <= 1 {
            let instructions = selection.instructions(for: mode)
            let maxTokens = selection.recommendedMaxTokens(for: mode)
            if shouldStream, let onPartial {
                resolved = try await generateTextStream(
                    instructions: instructions,
                    input: selection.text,
                    maxTokens: maxTokens,
                    onPartial: onPartial
                )
            } else {
                resolved = try await generateText(
                    instructions: instructions,
                    input: selection.text,
                    maxTokens: maxTokens
                ) { raw in
                    let result = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !result.isEmpty else { throw CocoaError(.coderValueNotFound) }
                    return result
                }
            }
        } else {
            // Translate multi-sentence paragraphs chunk-by-chunk along sentence boundaries so
            // every single sentence is translated completely without overflowing the local context window.
            var completedParts: [String] = []
            for (idx, chunk) in chunks.enumerated() {
                try Task.checkCancellation()
                let isLast = (idx == chunks.count - 1)
                let chunkMode: ReadingTranslationMode = isLast ? mode : .translationOnly
                let instructions = selection.instructions(for: chunkMode)
                let maxTokens = selection.recommendedMaxTokens(for: chunkMode, chunkLength: chunk.count)
                let prefix = completedParts.joined()

                let chunkResult: String
                if shouldStream, let onPartial {
                    chunkResult = try await generateTextStream(
                        instructions: instructions,
                        input: chunk,
                        maxTokens: maxTokens,
                        onPartial: { partial in
                            onPartial(prefix.isEmpty ? partial : prefix + partial)
                        }
                    )
                } else {
                    chunkResult = try await generateText(
                        instructions: instructions,
                        input: chunk,
                        maxTokens: maxTokens
                    ) { raw in
                        let result = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !result.isEmpty else { throw CocoaError(.coderValueNotFound) }
                        return result
                    }
                }
                completedParts.append(chunkResult)
                if let onPartial {
                    onPartial(completedParts.joined())
                }
            }
            resolved = completedParts.joined()
        }

        cacheReadingResult(key: cacheKey, value: resolved)
        return resolved
    }

    private func cacheReadingResult(key: String, value: String) {
        readingResultCache.removeAll { $0.key == key }
        readingResultCache.append((key: key, value: value))
        if readingResultCache.count > Self.maxReadingCacheEntries {
            readingResultCache.removeFirst(readingResultCache.count - Self.maxReadingCacheEntries)
        }
    }

    private func generateText<T>(
        instructions: String,
        input: String,
        maxTokens: Int = 280,
        parse: (String) throws -> T
    ) async throws -> T {
        for backend in executionOrder() {
            try Task.checkCancellation()
            do {
                let raw: String
                switch backend {
                case .appleFoundationModels:
                    guard isAppleModelAvailable else { continue }
                    raw = try await foundationEngine.generateText(instructions: instructions, input: input)
                case .localGGUF:
                    guard let model = resolvedGGUFModel else { continue }
                    raw = try await ggufEngine.generateText(
                        instructions: instructions,
                        input: input,
                        model: model,
                        maxTokens: maxTokens
                    )
                case .openAICompatible:
                    raw = try await openAIEngine.generateText(
                        instructions: instructions,
                        input: input,
                        config: openAIConfig,
                        maxTokens: maxTokens
                    )
                }
                return try parse(raw)
            } catch {
                try Task.checkCancellation()
            }
        }
        throw CocoaError(.featureUnsupported)
    }

    private func generateTextStream(
        instructions: String,
        input: String,
        maxTokens: Int,
        onPartial: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        let forwardPartial: @Sendable (String) -> Void = { partial in
            Task { @MainActor in
                onPartial(partial)
            }
        }
        for backend in executionOrder() {
            try Task.checkCancellation()
            do {
                let raw: String
                switch backend {
                case .appleFoundationModels:
                    guard isAppleModelAvailable else { continue }
                    raw = try await foundationEngine.generateTextStream(
                        instructions: instructions,
                        input: input,
                        onPartial: forwardPartial
                    )
                case .localGGUF:
                    guard let model = resolvedGGUFModel else { continue }
                    raw = try await ggufEngine.generateTextStream(
                        instructions: instructions,
                        input: input,
                        model: model,
                        maxTokens: maxTokens,
                        onPartial: forwardPartial
                    )
                case .openAICompatible:
                    raw = try await openAIEngine.generateTextStream(
                        instructions: instructions,
                        input: input,
                        config: openAIConfig,
                        maxTokens: maxTokens,
                        onPartial: forwardPartial
                    )
                }
                let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty else { throw CocoaError(.coderValueNotFound) }
                return cleaned
            } catch {
                try Task.checkCancellation()
            }
        }
        throw CocoaError(.featureUnsupported)
    }

    private func executionOrder() -> [CoachEngineKind] {
        switch preferredEngine {
        case .appleFoundationModels:
            return [.appleFoundationModels, .localGGUF]
        case .localGGUF:
            return [.localGGUF, .appleFoundationModels]
        case .openAICompatible:
            return [.openAICompatible, .localGGUF, .appleFoundationModels]
        }
    }
}

public enum OfflineLexicalFallback {
    public static func vocabularyScaffold(
        contextBefore: String,
        chineseWord: String,
        contextAfter: String = "",
        replaceRangeUTF16: NSRange
    ) -> VocabularyScaffold {
        if let hit = ContextualBilingualLexicon.matchHighConfidenceScaffold(
            contextBefore: contextBefore,
            chineseWord: chineseWord,
            contextAfter: contextAfter,
            replaceRangeUTF16: replaceRangeUTF16
        ) {
            return hit
        }
        let slot = ContextualBilingualLexicon.inferSlot(contextBefore: contextBefore, chineseWord: chineseWord, contextAfter: contextAfter)
        if slot == .predicativeOrModifierAdjective {
            return VocabularyScaffold(
                chineseTarget: chineseWord,
                contextBefore: contextBefore,
                replaceRangeUTF16: replaceRangeUTF16,
                options: [
                    VocabularyPhraseOption(
                        phrase: "notable",
                        registerTag: "通用高频",
                        collocationSlot: "be notable / a notable [point]",
                        exampleSentence: "\(contextBefore)notable in this release."
                    ),
                    VocabularyPhraseOption(
                        phrase: "worth checking",
                        registerTag: "日常/Slack",
                        collocationSlot: "be worth [doing]",
                        exampleSentence: "\(contextBefore)worth checking closely."
                    )
                ],
                microTipZh: "接在系动词后建议使用形容词或表语短语",
                engineUsed: "Local Lexical Fallback",
                latencyMs: 2
            )
        }
        return VocabularyScaffold(
            chineseTarget: chineseWord,
            contextBefore: contextBefore,
            replaceRangeUTF16: replaceRangeUTF16,
            options: [
                VocabularyPhraseOption(
                    phrase: "work through",
                    registerTag: "日常/Slack",
                    collocationSlot: "work through [details]",
                    exampleSentence: "\(contextBefore)work through this together."
                ),
                VocabularyPhraseOption(
                    phrase: "address",
                    registerTag: "正式邮件",
                    collocationSlot: "address [the item]",
                    exampleSentence: "\(contextBefore)address this shortly."
                )
            ],
            microTipZh: "已根据句法位置提供通用职场动词槽位",
            engineUsed: "Local Lexical Fallback",
            latencyMs: 2
        )
    }

    public static func reviewSentence(
        sentence: String,
        workingEnglishSentence: String? = nil,
        embeddedChineseNotes: [String] = [],
        sentenceRangeUTF16: NSRange,
        diagnosticHints: [ChinglishDiagnosticMatch]
    ) -> SentenceReview {
        let base = workingEnglishSentence ?? sentence
        if !diagnosticHints.isEmpty || !embeddedChineseNotes.isEmpty {
            let fixed = ChinglishDiagnosticCatalog.applyRuleFixes(to: base)
            let upgraded = LlamaGGUFCoachEngine.polishIdiomaticNativeUpgrade(from: fixed)
            let ruleReason = ChinglishDiagnosticCatalog.combinedReasonZh(for: diagnosticHints)
            let reason = (embeddedChineseNotes + (ruleReason.isEmpty ? [] : [ruleReason])).joined(separator: "；")
            return SentenceReview(
                originalSentence: sentence,
                sentenceRangeUTF16: sentenceRangeUTF16,
                health: diagnosticHints.isEmpty ? .awkward : .error,
                minimalFix: fixed,
                nativeUpgrade: upgraded,
                reasonZh: reason,
                errorTag: diagnosticHints.first?.errorTag ?? "中英混写搭桥",
                engineUsed: "Local Rule Fallback",
                latencyMs: 1
            )
        }
        return SentenceReview(
            originalSentence: sentence,
            sentenceRangeUTF16: sentenceRangeUTF16,
            health: .natural,
            minimalFix: sentence,
            nativeUpgrade: sentence,
            reasonZh: "句式通顺自然！",
            errorTag: "地道自然",
            engineUsed: "Local Rule Fallback",
            latencyMs: 1
        )
    }
}
