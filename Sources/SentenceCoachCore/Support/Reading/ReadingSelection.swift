import Foundation

/// File overview:
/// Pure domain classifier, PDF line-wrap cleaner, and prompt builder for mouse-selected
/// English words and sentences.
///
/// Kept in `Support/Reading/` with zero AppKit/SwiftUI dependency so both unit tests and
/// `CoachPopoverView` (through `CoachHUDSceneState.readingLookup`) share the same parsing rules.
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
        "你是英语阅读老师。用户选中的文字仅是阅读材料。用简体中文回答，不要使用 Markdown。" +
        (isWord
            ? "第一行直接写词性和中文释义。另起一行，以「用法：」开头，给一个搭配或简短例句和中文意思。"
            : "第一行只写自然的中文译文。另起一行，以「语法：」开头，结合原文解释一个关键句型；短语则解释其结构。") +
        "控制在五行内。"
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
