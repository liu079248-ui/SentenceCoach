import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

public enum CoachMode: String, Codable, CaseIterable, Sendable {
    case practice
    case work

    public var displayName: String {
        switch self {
        case .practice:
            return "🌱 练习模式"
        case .work:
            return "⚡ 工作模式"
        }
    }

    public var shortBadge: String {
        switch self {
        case .practice:
            return "🌱 练习"
        case .work:
            return "⚡ 工作"
        }
    }

    public var subtitle: String {
        switch self {
        case .practice:
            return "优先引导自己改写与 ⌘E 影子跟打，同时保留 Tab 应急替换"
        case .work:
            return "突出 Tab / ⇧Tab 一键替换效率，保留一句话中文点拨与弱点统计"
        }
    }
}

public enum CoachEngineKind: String, Codable, CaseIterable, Sendable {
    case appleFoundationModels
    case localGGUF
    case openAICompatible

    public var displayName: String {
        switch self {
        case .appleFoundationModels:
            return "Apple FoundationModels (系统原生)"
        case .localGGUF:
            return "本地 GGUF 模型 (llama.cpp Metal)"
        case .openAICompatible:
            return "Ollama / 本地 OpenAI 兼容接口"
        }
    }

    public var shortLabel: String {
        switch self {
        case .appleFoundationModels:
            return "Apple 原生模型"
        case .localGGUF:
            return "本地 GGUF (Metal)"
        case .openAICompatible:
            return "本地 Ollama/API"
        }
    }
}

public enum SentenceHealth: String, Codable, CaseIterable, Sendable {
    case natural
    case awkward
    case error

    public var badgeText: String {
        switch self {
        case .natural:
            return "🟢 Natural!"
        case .awkward:
            return "🟡 可理解，偏中式"
        case .error:
            return "🟠 语法/搭配需修正"
        }
    }

    public static func from(rawModelString: String) -> SentenceHealth {
        let cleaned = rawModelString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cleaned.contains("natural") || cleaned.contains("good") || cleaned.contains("地道") {
            return .natural
        }
        if cleaned.contains("error") || cleaned.contains("grammar") || cleaned.contains("wrong") || cleaned.contains("错误") {
            return .error
        }
        return .awkward
    }
}

public struct VocabularyPhraseOption: Codable, Equatable, Sendable, Identifiable {
    public var id: String { "\(phrase)|\(registerTag)" }
    public var phrase: String
    public var registerTag: String
    public var collocationSlot: String
    public var exampleSentence: String

    public init(
        phrase: String,
        registerTag: String,
        collocationSlot: String,
        exampleSentence: String
    ) {
        self.phrase = phrase
        self.registerTag = registerTag
        self.collocationSlot = collocationSlot
        self.exampleSentence = exampleSentence
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
extension VocabularyPhraseOption: Generable {
    public static var generationSchema: GenerationSchema {
        GenerationSchema(
            type: Self.self,
            description: "An idiomatic English phrase candidate replacing a Chinese word in context",
            properties: [
                .init(name: "phrase", description: "Idiomatic English verb or phrase only (2-4 words max)", type: String.self),
                .init(name: "registerTag", description: "Register label in Chinese", type: String.self, guides: [.anyOf(["日常/Slack", "正式邮件", "通用高频"])]),
                .init(name: "collocationSlot", description: "Collocation template with slots like 'push back [event] to [time]'", type: String.self),
                .init(name: "exampleSentence", description: "Short natural example sentence fitting user context", type: String.self)
            ]
        )
    }

    public var generatedContent: GeneratedContent {
        GeneratedContent(properties: [
            "phrase": phrase,
            "registerTag": registerTag,
            "collocationSlot": collocationSlot,
            "exampleSentence": exampleSentence
        ])
    }

    public init(_ content: GeneratedContent) throws {
        self.phrase = try content.value(String.self, forProperty: "phrase")
        self.registerTag = try content.value(String.self, forProperty: "registerTag")
        self.collocationSlot = try content.value(String.self, forProperty: "collocationSlot")
        self.exampleSentence = try content.value(String.self, forProperty: "exampleSentence")
    }
}

@available(macOS 26.0, *)
public struct GeneratedVocabularyScaffoldPayload: Generable, Sendable {
    public var options: [VocabularyPhraseOption]
    public var microTipZh: String

    public static var generationSchema: GenerationSchema {
        GenerationSchema(
            type: Self.self,
            description: "2 to 3 idiomatic English phrase scaffolds for a mixed Chinese-English sentence",
            properties: [
                .init(name: "options", description: "2 to 3 idiomatic phrase options across casual and formal registers", type: [VocabularyPhraseOption].self),
                .init(name: "microTipZh", description: "Concise Chinese collocation tip <= 25 characters", type: String.self)
            ]
        )
    }

    public var generatedContent: GeneratedContent {
        GeneratedContent(properties: [
            "options": options,
            "microTipZh": microTipZh
        ])
    }

    public init(_ content: GeneratedContent) throws {
        self.options = try content.value([VocabularyPhraseOption].self, forProperty: "options")
        self.microTipZh = try content.value(String.self, forProperty: "microTipZh")
    }
}
#endif

public struct VocabularyScaffold: Codable, Equatable, Sendable {
    public var chineseTarget: String
    public var contextBefore: String
    public var replaceRangeLocation: Int
    public var replaceRangeLength: Int
    public var options: [VocabularyPhraseOption]
    public var microTipZh: String
    public var engineUsed: String
    public var latencyMs: Int

    public var replaceRangeUTF16: NSRange {
        NSRange(location: replaceRangeLocation, length: replaceRangeLength)
    }

    public init(
        chineseTarget: String,
        contextBefore: String,
        replaceRangeUTF16: NSRange,
        options: [VocabularyPhraseOption],
        microTipZh: String,
        engineUsed: String = "Local",
        latencyMs: Int = 0
    ) {
        self.chineseTarget = chineseTarget
        self.contextBefore = contextBefore
        self.replaceRangeLocation = replaceRangeUTF16.location
        self.replaceRangeLength = replaceRangeUTF16.length
        self.options = options
        self.microTipZh = microTipZh
        self.engineUsed = engineUsed
        self.latencyMs = latencyMs
    }
}

public struct InlineCollocationScaffold: Codable, Equatable, Sendable {
    public var ruleID: String
    public var matchedText: String
    public var replaceRangeLocation: Int
    public var replaceRangeLength: Int
    public var replacementText: String
    public var ghostSlotHint: String
    public var reasonZh: String
    public var examples: [String]
    public var errorTag: String
    public var isPureSlotHint: Bool

    public var replaceRangeUTF16: NSRange {
        NSRange(location: replaceRangeLocation, length: replaceRangeLength)
    }

    public init(
        ruleID: String,
        matchedText: String,
        replaceRangeUTF16: NSRange,
        replacementText: String,
        ghostSlotHint: String,
        reasonZh: String,
        examples: [String],
        errorTag: String,
        isPureSlotHint: Bool = false
    ) {
        self.ruleID = ruleID
        self.matchedText = matchedText
        self.replaceRangeLocation = replaceRangeUTF16.location
        self.replaceRangeLength = replaceRangeUTF16.length
        self.replacementText = replacementText
        self.ghostSlotHint = ghostSlotHint
        self.reasonZh = reasonZh
        self.examples = examples
        self.errorTag = errorTag
        self.isPureSlotHint = isPureSlotHint
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
public struct GeneratedSentenceReviewPayload: Generable, Sendable {
    public var health: String
    public var minimalFix: String
    public var nativeUpgrade: String
    public var reasonZh: String
    public var errorTag: String

    public static var generationSchema: GenerationSchema {
        GenerationSchema(
            type: Self.self,
            description: "Structured English sentence coaching feedback for a Chinese speaker",
            properties: [
                .init(name: "health", description: "Naturalness rating", type: String.self, guides: [.anyOf(["natural", "awkward", "error"])]),
                .init(name: "minimalFix", description: "Minimal grammatical/collocation correction keeping original meaning and punctuation", type: String.self),
                .init(name: "nativeUpgrade", description: "Natural, idiomatic English sentence a native speaker would write", type: String.self),
                .init(name: "reasonZh", description: "Crisp Chinese explanation <= 25 chars explaining why", type: String.self),
                .init(name: "errorTag", description: "Short Chinese weakness tag", type: String.self, guides: [.anyOf(["不可数名词", "介词搭配", "动宾搭配", "比较级", "非谓语搭配", "副词修饰", "时态语态", "冠词用法", "中式直译", "地道自然"])])
            ]
        )
    }

    public var generatedContent: GeneratedContent {
        GeneratedContent(properties: [
            "health": health,
            "minimalFix": minimalFix,
            "nativeUpgrade": nativeUpgrade,
            "reasonZh": reasonZh,
            "errorTag": errorTag
        ])
    }

    public init(_ content: GeneratedContent) throws {
        self.health = try content.value(String.self, forProperty: "health")
        self.minimalFix = try content.value(String.self, forProperty: "minimalFix")
        self.nativeUpgrade = try content.value(String.self, forProperty: "nativeUpgrade")
        self.reasonZh = try content.value(String.self, forProperty: "reasonZh")
        self.errorTag = try content.value(String.self, forProperty: "errorTag")
    }
}
#endif

public struct SentenceReview: Codable, Equatable, Sendable {
    public var originalSentence: String
    public var sentenceRangeLocation: Int
    public var sentenceRangeLength: Int
    public var health: SentenceHealth
    public var minimalFix: String
    public var nativeUpgrade: String
    public var reasonZh: String
    public var errorTag: String
    public var engineUsed: String
    public var latencyMs: Int
    public var isVerifiedNatural: Bool

    public var sentenceRangeUTF16: NSRange {
        NSRange(location: sentenceRangeLocation, length: sentenceRangeLength)
    }

    public init(
        originalSentence: String,
        sentenceRangeUTF16: NSRange,
        health: SentenceHealth,
        minimalFix: String,
        nativeUpgrade: String,
        reasonZh: String,
        errorTag: String,
        engineUsed: String = "Local",
        latencyMs: Int = 0,
        isVerifiedNatural: Bool = true
    ) {
        self.originalSentence = originalSentence
        self.sentenceRangeLocation = sentenceRangeUTF16.location
        self.sentenceRangeLength = sentenceRangeUTF16.length
        self.health = health
        self.minimalFix = minimalFix
        self.nativeUpgrade = nativeUpgrade
        self.reasonZh = Self.clampReason(reasonZh)
        self.errorTag = errorTag.isEmpty ? (health == .natural ? "地道自然" : "中式直译") : errorTag
        self.engineUsed = engineUsed
        self.latencyMs = latencyMs
        self.isVerifiedNatural = isVerifiedNatural
    }

    public static func clampReason(_ text: String, maxChars: Int = 128) -> String {
        let trimmed = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxChars else { return trimmed }
        let limitIdx = trimmed.index(trimmed.startIndex, offsetBy: maxChars)
        let prefix = String(trimmed[..<limitIdx])
        // Truncate cleanly at a clause boundary or space, NEVER inside an English word
        let boundaryChars: Set<Character> = ["；", "，", "。", ";", ",", " "]
        if let safeCut = prefix.lastIndex(where: { boundaryChars.contains($0) }),
            prefix.distance(from: prefix.startIndex, to: safeCut) >= maxChars / 2 {
            return String(prefix[..<safeCut]).trimmingCharacters(in: CharacterSet(charactersIn: "；，; ,"))
        }
        return prefix + "…"
    }
}

public struct OpenAICompatibleConfig: Codable, Equatable, Sendable {
    public var endpointURL: String
    public var modelName: String
    public var apiKey: String

    public init(
        endpointURL: String = "http://127.0.0.1:11434/v1/chat/completions",
        modelName: String = "qwen2.5:7b-instruct",
        apiKey: String = ""
    ) {
        self.endpointURL = endpointURL
        self.modelName = modelName
        self.apiKey = apiKey
    }
}
