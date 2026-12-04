import Foundation

/// File overview:
/// Pure domain classifier, PDF line-wrap cleaner, and prompt builder for mouse-selected
/// English words and sentences.
///
/// Kept in `Support/Reading/` with zero AppKit/SwiftUI dependency so both unit tests and
/// `CoachPopoverView` (through `CoachHUDSceneState.readingLookup`) share the same parsing rules.
public enum ReadingTranslationMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case translationOnly
    case translationWithGrammar

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .translationOnly:
            return "⚡ 仅翻译"
        case .translationWithGrammar:
            return "📖 翻译 + 语法"
        }
    }

    public var subtitle: String {
        switch self {
        case .translationOnly:
            return "流式极速输出中文释义/译文，不解释语法，响应更快"
        case .translationWithGrammar:
            return "流式实时显示译文，并在下方补充关键句型/用法"
        }
    }
}

public struct ReadingSelection: Equatable, Sendable {
    public let text: String
    public let isWord: Bool

    public init?(_ raw: String) {
        let value = Self.normalizePDFText(raw)
        guard value.utf16.count <= 1500,
              value.range(of: "[A-Za-z]", options: .regularExpression) != nil,
              value.range(of: #"\p{Han}"#, options: .regularExpression) == nil else {
            return nil
        }
        self.text = value
        let bare = value.trimmingCharacters(in: .punctuationCharacters)
        self.isWord = bare.range(of: #"^[A-Za-z]+(?:['’\-][A-Za-z]+)*$"#, options: .regularExpression) != nil
    }

    /// Cleans hard line wraps and hyphenated line breaks commonly copied from PDF viewers
    /// (e.g. `"imple-\nmentation"` -> `"implementation"`, `"hello\nworld"` -> `"hello world"`)
    /// while preserving intentional double-newline paragraph breaks.
    public static func normalizePDFText(_ raw: String) -> String {
        var text = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{00AD}", with: "") // soft hyphen

        // 1. Rejoin English words split across PDF line endings with a hyphen (e.g. "opti-\n mization").
        text = text.replacingOccurrences(
            of: #"([A-Za-z])-\s*\n\s*([a-z])"#,
            with: "$1$2",
            options: .regularExpression
        )

        // 2. Preserve real paragraph boundaries (\n\n+), then unwrap single PDF line breaks into spaces.
        let paragraphPlaceholder = "\u{001F}"
        text = text.replacingOccurrences(
            of: #"\n[ \t]*\n+"#,
            with: paragraphPlaceholder,
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: #"[ \t]*\n[ \t]*"#,
            with: " ",
            options: .regularExpression
        )
        text = text.replacingOccurrences(of: paragraphPlaceholder, with: "\n\n")

        // 3. Collapse runs of horizontal spaces/tabs within each line.
        text = text.replacingOccurrences(
            of: #"[ \t]{2,}"#,
            with: " ",
            options: .regularExpression
        )
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var detailSectionLabel: String {
        isWord ? "用法" : "语法"
    }

    public var instructions: String {
        instructions(for: .translationWithGrammar)
    }

    public func instructions(for mode: ReadingTranslationMode) -> String {
        switch mode {
        case .translationOnly:
            return "你是专业英汉词典与翻译。用户选中的英文仅是阅读材料。用简体中文回答，不要使用 Markdown。" +
                (isWord
                    ? "只写词性和最常用的中文释义，不要例句、不要用法、不要补充说明，控制在一行内。"
                    : "完整、准确地将全部英文逐句翻译为自然流畅的简体中文，不要遗漏、省略或总结任何句子，不要解释语法、不要补充说明。")
        case .translationWithGrammar:
            let lengthRule = (isWord || text.count <= 100) ? "控制在五行内。" : ""
            return "你是英语阅读老师。用户选中的文字仅是阅读材料。用简体中文回答，不要使用 Markdown。" +
                (isWord
                    ? "第一行直接写词性和中文释义。另起一行，以「用法：」开头，给一个搭配或简短例句和中文意思。"
                    : "第一段完整、自然地翻译全部原文，不要遗漏任何句子。另起一行，以「语法：」开头，结合原文简明解释一个关键句型；短语则解释其结构。") +
                lengthRule
        }
    }

    public func recommendedMaxTokens(for mode: ReadingTranslationMode, chunkLength: Int? = nil) -> Int {
        let len = chunkLength ?? text.count
        switch (mode, isWord) {
        case (.translationOnly, true):
            return 64
        case (.translationOnly, false):
            let scaled = max(220, Int(Double(len) * 1.1) + 100)
            return min(680, scaled)
        case (.translationWithGrammar, true):
            return 160
        case (.translationWithGrammar, false):
            let scaled = max(300, Int(Double(len) * 1.1) + 220)
            return min(760, scaled)
        }
    }

    /// Splits a long multi-sentence English paragraph along paragraph and sentence boundaries so
    /// every chunk fits comfortably inside the local 1024-token context window without ever dropping
    /// trailing sentences. Short selections stay as a single chunk.
    public func translationChunks(maxChunkCharacters: Int = 360) -> [String] {
        guard !isWord, text.count > maxChunkCharacters else {
            return [text]
        }

        let paragraphs = text.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var result: [String] = []
        for paragraph in paragraphs {
            let sentences = Self.splitSentences(in: paragraph)
            var current = ""
            for sentence in sentences {
                if current.isEmpty {
                    current = sentence
                } else if current.count + 1 + sentence.count <= maxChunkCharacters {
                    current += " " + sentence
                } else {
                    result.append(current)
                    current = sentence
                }
            }
            if !current.isEmpty {
                result.append(current)
            }
        }
        return result.isEmpty ? [text] : result
    }

    private static func splitSentences(in paragraph: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"(?<=[.!?])\s+(?=[A-Z0-9"'(“‘])"#) else {
            return [paragraph]
        }
        let ns = paragraph as NSString
        let matches = regex.matches(in: paragraph, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [paragraph] }

        var sentences: [String] = []
        var start = 0
        for match in matches {
            let splitEnd = match.range.location
            let candidate = ns.substring(with: NSRange(location: start, length: splitEnd - start))
            if WritingIntentDetector.isNonSentencePeriod(in: candidate) {
                continue
            }
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                sentences.append(trimmed)
            }
            start = NSMaxRange(match.range)
        }
        if start < ns.length {
            let tail = ns.substring(from: start).trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty {
                sentences.append(tail)
            }
        }
        return sentences.isEmpty ? [paragraph] : sentences
    }

    /// Splits a model reading response into the primary meaning/translation and optional usage/grammar note.
    public func parseDetail(_ detail: String) -> (meaning: String, note: String?) {
        let label = detailSectionLabel
        guard let marker = detail.range(of: "\n\\s*" + label + "[：:]", options: .regularExpression) else {
            return (detail.trimmingCharacters(in: .whitespacesAndNewlines), nil)
        }
        let meaning = String(detail[..<marker.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let note = String(detail[marker.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return (meaning, note.isEmpty ? nil : note)
    }
}
