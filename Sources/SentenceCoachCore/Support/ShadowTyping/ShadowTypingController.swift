import Carbon
import Foundation

public enum ShadowStepOutcome: Equatable, Sendable {
    case inactive
    case advanced(typedText: String, remainingGhostText: String, progress: Double)
    case completed(finalSentence: String, originalSentence: String)
    case mismatch(expected: Character, actual: Character, typedText: String, remainingGhostText: String)
    case backspaced(typedText: String, remainingGhostText: String, progress: Double)
}

@MainActor
public final class ShadowTypingController: ObservableObject {
    @Published public private(set) var isActive: Bool = false
    @Published public private(set) var originalSentence: String = ""
    @Published public private(set) var targetSentence: String = ""
    @Published public private(set) var typedCharacterCount: Int = 0
    @Published public private(set) var sentenceRangeUTF16: NSRange = NSRange(location: 0, length: 0)
    @Published public private(set) var lastMismatchExpected: Character?
    @Published public private(set) var errorTag: String?

    private var prefix = ""
    private var suffix = ""
    private var observedText = ""

    private var originalInput: TISInputSource?
    private var practiceInput: TISInputSource?

    func switchToEnglishForPractice() {
        guard BilingualDraft.usesChineseInput,
              let original = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let layout = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              TISSelectInputSource(layout) == noErr else { return }
        originalInput = original
        practiceInput = layout
    }

    func forgetInputSource() {
        originalInput = nil
        practiceInput = nil
    }

    private var targetCharacters: [Character] = []

    public init() {}

    public var typedText: String {
        guard isActive, typedCharacterCount > 0 else { return "" }
        return String(targetCharacters.prefix(typedCharacterCount))
    }

    public var remainingGhostText: String {
        guard isActive else { return "" }
        guard typedCharacterCount < targetCharacters.count else { return "" }
        return String(targetCharacters.suffix(from: typedCharacterCount))
    }

    public var progress: Double {
        guard isActive, !targetCharacters.isEmpty else { return 0 }
        return Double(typedCharacterCount) / Double(targetCharacters.count)
    }

    public func start(
        originalSentence: String,
        targetSentence: String,
        sentenceRangeUTF16: NSRange,
        errorTag: String? = nil,
        prefix: String = "",
        suffix: String = ""
    ) {
        let cleanedTarget = targetSentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedTarget.isEmpty else { return }

        self.prefix = prefix
        self.suffix = suffix
        self.observedText = ""
        self.originalSentence = originalSentence
        self.targetSentence = cleanedTarget
        self.targetCharacters = Array(cleanedTarget)
        self.typedCharacterCount = 0
        self.sentenceRangeUTF16 = sentenceRangeUTF16
        self.lastMismatchExpected = nil
        self.errorTag = errorTag
        self.isActive = true
    }

    // The host owns regular typing, deletion, paste and input-method composition.
    // Only track the changing span while both sides of the original edit are intact.
    func editedRange(in document: String) -> NSRange? {
        let start = prefix.utf16.count
        let end = document.utf16.count - suffix.utf16.count
        guard isActive, end >= start, document.hasPrefix(prefix), document.hasSuffix(suffix) else { return nil }
        return NSRange(location: start, length: end - start)
    }

    func observe(document: String) -> ShadowStepOutcome {
        guard let range = editedRange(in: document) else {
            reset()
            return .inactive
        }
        observedText = (document as NSString).substring(with: range)
        let actual = Array(observedText)
        typedCharacterCount = zip(targetCharacters, actual).prefix {
            Self.charactersMatch(expected: $0.0, actual: $0.1)
        }.count
        if typedCharacterCount == targetCharacters.count && actual.count == targetCharacters.count {
            let result = ShadowStepOutcome.completed(finalSentence: observedText, originalSentence: originalSentence)
            reset()
            return result
        }
        if typedCharacterCount < actual.count {
            lastMismatchExpected = targetCharacters.indices.contains(typedCharacterCount) ? targetCharacters[typedCharacterCount] : nil
        } else {
            lastMismatchExpected = nil
        }
        return .advanced(typedText: typedText, remainingGhostText: remainingGhostText, progress: progress)
    }

    @discardableResult
    public func handleCharacter(_ input: Character) -> ShadowStepOutcome {
        guard isActive, typedCharacterCount < targetCharacters.count else {
            return .inactive
        }

        let expected = targetCharacters[typedCharacterCount]
        if Self.charactersMatch(expected: expected, actual: input) {
            typedCharacterCount += 1
            lastMismatchExpected = nil

            if typedCharacterCount >= targetCharacters.count {
                let finalText = targetSentence
                let original = originalSentence
                reset()
                return .completed(finalSentence: finalText, originalSentence: original)
            }

            return .advanced(
                typedText: typedText,
                remainingGhostText: remainingGhostText,
                progress: progress
            )
        } else {
            lastMismatchExpected = expected
            return .mismatch(
                expected: expected,
                actual: input,
                typedText: typedText,
                remainingGhostText: remainingGhostText
            )
        }
    }

    @discardableResult
    public func handleBackspace() -> ShadowStepOutcome {
        guard isActive else { return .inactive }
        if typedCharacterCount > 0 {
            typedCharacterCount -= 1
        }
        lastMismatchExpected = nil
        return .backspaced(
            typedText: typedText,
            remainingGhostText: remainingGhostText,
            progress: progress
        )
    }

    /// Cancels active shadow typing (`Esc`) and returns the original sentence & anchor location to restore.
    public func cancel() -> (restoredSentence: String, anchorLocationUTF16: Int, currentTypedUTF16Length: Int)? {
        guard isActive else { return nil }
        let restored = originalSentence
        let anchor = sentenceRangeUTF16.location
        let typedUTF16 = (observedText.isEmpty ? typedText : observedText).utf16.count
        reset()
        return (restored, anchor, typedUTF16)
    }

    public func reset() {
        if let originalInput, let practiceInput, let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
           CFEqual(current, practiceInput) {
            TISSelectInputSource(originalInput)
        }
        forgetInputSource()
        prefix = ""
        suffix = ""
        observedText = ""
        isActive = false
        originalSentence = ""
        targetSentence = ""
        targetCharacters = []
        typedCharacterCount = 0
        lastMismatchExpected = nil
        errorTag = nil
    }

    private static func charactersMatch(expected: Character, actual: Character) -> Bool {
        if expected == actual { return true }
        let normExpected = normalizeTypographicCharacter(expected)
        let normActual = normalizeTypographicCharacter(actual)
        return normExpected == normActual
    }

    private static func normalizeTypographicCharacter(_ ch: Character) -> Character {
        switch ch {
        case "’", "‘", "`":
            return "'"
        case "“", "”":
            return "\""
        case "—", "–":
            return "-"
        case "\u{00A0}":
            return " "
        default:
            return ch
        }
    }
}
