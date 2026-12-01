import Foundation

public enum WordDiffSegment: Equatable, Sendable, Codable {
    case unchanged(String)
    case deleted(String)
    case inserted(String)

    public var text: String {
        switch self {
        case .unchanged(let s), .deleted(let s), .inserted(let s):
            return s
        }
    }

    public var isChange: Bool {
        switch self {
        case .unchanged:
            return false
        case .deleted, .inserted:
            return true
        }
    }
}

public enum WordDiffEngine {
    /// Computes a clean word-level LCS diff between `original` and `revised`.
    /// Adjacent segments of the same kind are coalesced with natural English punctuation spacing.
    public static func diff(original: String, revised: String) -> [WordDiffSegment] {
        let origTokens = tokenize(original)
        let revTokens = tokenize(revised)

        if origTokens == revTokens {
            let trimmed = revised.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? [] : [.unchanged(trimmed)]
        }

        let m = origTokens.count
        let n = revTokens.count

        // Standard DP table for LCS over word/punctuation tokens.
        var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        if m > 0 && n > 0 {
            for i in stride(from: m - 1, through: 0, by: -1) {
                for j in stride(from: n - 1, through: 0, by: -1) {
                    if origTokens[i] == revTokens[j] {
                        dp[i][j] = 1 + dp[i + 1][j + 1]
                    } else {
                        dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                    }
                }
            }
        }

        enum RawOp {
            case same(String)
            case del(String)
            case ins(String)
        }

        var ops: [RawOp] = []
        var i = 0
        var j = 0
        while i < m && j < n {
            if origTokens[i] == revTokens[j] {
                ops.append(.same(origTokens[i]))
                i += 1
                j += 1
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                ops.append(.del(origTokens[i]))
                i += 1
            } else {
                ops.append(.ins(revTokens[j]))
                j += 1
            }
        }
        while i < m {
            ops.append(.del(origTokens[i]))
            i += 1
        }
        while j < n {
            ops.append(.ins(revTokens[j]))
            j += 1
        }

        // Reorder contiguous del/ins runs so deletions always precede insertions within a single edit hunk.
        var normalizedOps: [RawOp] = []
        var idx = 0
        while idx < ops.count {
            switch ops[idx] {
            case .same(let t):
                normalizedOps.append(.same(t))
                idx += 1
            case .del, .ins:
                var dels: [String] = []
                var inss: [String] = []
                while idx < ops.count {
                    switch ops[idx] {
                    case .del(let d):
                        dels.append(d)
                        idx += 1
                    case .ins(let a):
                        inss.append(a)
                        idx += 1
                    case .same:
                        break
                    }
                    if case .same = (idx < ops.count ? ops[idx] : nil) {
                        break
                    }
                }
                if !dels.isEmpty {
                    normalizedOps.append(.del(joinTokens(dels)))
                }
                if !inss.isEmpty {
                    normalizedOps.append(.ins(joinTokens(inss)))
                }
            }
        }

        // Coalesce consecutive `.same` tokens too.
        var segments: [WordDiffSegment] = []
        var sameBuffer: [String] = []

        func flushSame() {
            guard !sameBuffer.isEmpty else { return }
            segments.append(.unchanged(joinTokens(sameBuffer)))
            sameBuffer.removeAll(keepingCapacity: true)
        }

        for op in normalizedOps {
            switch op {
            case .same(let token):
                sameBuffer.append(token)
            case .del(let text):
                flushSame()
                segments.append(.deleted(text))
            case .ins(let text):
                flushSame()
                segments.append(.inserted(text))
            }
        }
        flushSame()
        return segments
    }

    /// Formats segments as a compact human-readable inline diff string (e.g., for CLI `--ctl state` and tests).
    public static func inlineMarkup(for segments: [WordDiffSegment]) -> String {
        var result = ""
        for seg in segments {
            let token: String
            switch seg {
            case .unchanged(let s):
                token = s
            case .deleted(let s):
                token = "[-\(s)-]"
            case .inserted(let s):
                token = "{+\(s)+}"
            }
            if result.isEmpty {
                result = token
            } else if case .unchanged(let s) = seg, isAttachingTrailingPunctuation(s) {
                result += token
            } else {
                result += " " + token
            }
        }
        return result
    }

    public static func needsSpaceBetween(previous: WordDiffSegment, next: WordDiffSegment) -> Bool {
        if case .unchanged(let s) = next, isAttachingTrailingPunctuation(s) {
            return false
        }
        if case .unchanged(let prev) = previous, prev == "(" || prev == "\"" || prev == "“" {
            return false
        }
        return true
    }

    public static func tokenize(_ text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var tokens: [String] = []
        var current = ""

        let standalonePunctuation: Set<Character> = [".", ",", "?", "!", ";", ":", "(", ")", "\"", "“", "”"]

        for ch in trimmed {
            if ch.isWhitespace {
                if !current.isEmpty {
                    tokens.append(current)
                    current.removeAll(keepingCapacity: true)
                }
            } else if standalonePunctuation.contains(ch) {
                // Keep decimal numbers like 3.14 together
                if ch == ".", let last = current.last, last.isNumber {
                    current.append(ch)
                } else {
                    if !current.isEmpty {
                        tokens.append(current)
                        current.removeAll(keepingCapacity: true)
                    }
                    tokens.append(String(ch))
                }
            } else {
                // If current is "." and next isn't part of number, flush "."
                if current.hasSuffix("."), let beforeDot = current.dropLast().last, beforeDot.isNumber, !ch.isNumber {
                    let numPart = String(current.dropLast())
                    tokens.append(numPart)
                    tokens.append(".")
                    current = String(ch)
                } else {
                    current.append(ch)
                }
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    private static func isAttachingTrailingPunctuation(_ token: String) -> Bool {
        switch token {
        case ".", ",", "?", "!", ";", ":", ")", "”":
            return true
        default:
            return false
        }
    }

    private static func joinTokens(_ tokens: [String]) -> String {
        var out = ""
        for token in tokens {
            if out.isEmpty {
                out = token
            } else if isAttachingTrailingPunctuation(token) {
                out += token
            } else if out.hasSuffix("(") || out.hasSuffix("“") {
                out += token
            } else {
                out += " " + token
            }
        }
        return out
    }
}
