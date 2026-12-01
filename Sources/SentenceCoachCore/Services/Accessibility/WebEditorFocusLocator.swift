import Foundation

/// File overview:
/// Locates the currently focused editable field inside desktop shells (such as web/Electron wrappers)
/// whose top-level `AXFocusedUIElement` reports the window or conversation container instead of the
/// nested composer input.
///
/// Why this file exists as its own boundary:
/// Walking an Accessibility tree synchronously in one shot would stall typing when a window holds
/// thousands of nodes. Keeping the traversal algorithm generic over `Element` and driven by a small
/// `Adapter` closure table lets `GlobalAccessibilityBridge` supply live `AXUIElement` calls while
/// unit tests exercise time-slicing, caching, and cooldown behavior deterministically.
public struct WebEditorFocusLocator<Element> {
    public struct Adapter {
        public let equals: (Element, Element) -> Bool
        public let isStillFocused: (Element) -> Bool
        public let matchesFocusedEditor: (Element) -> Bool
        public let directChildren: (Element) -> [Element]

        public init(
            equals: @escaping (Element, Element) -> Bool,
            isStillFocused: @escaping (Element) -> Bool,
            matchesFocusedEditor: @escaping (Element) -> Bool,
            directChildren: @escaping (Element) -> [Element]
        ) {
            self.equals = equals
            self.isStillFocused = isStillFocused
            self.matchesFocusedEditor = matchesFocusedEditor
            self.directChildren = directChildren
        }
    }

    public enum Match {
        case cached(Element)
        case discovered(Element)

        public var element: Element {
            switch self {
            case .cached(let el), .discovered(let el):
                return el
            }
        }
    }

    public struct Limits: Sendable {
        public let maxVisitedNodes: Int
        public let maxDepth: Int
        public let timeBudgetPerPoll: TimeInterval
        public let missCooldownSeconds: TimeInterval

        public static var `default`: Limits {
            Limits(
                maxVisitedNodes: 2000,
                maxDepth: 40,
                timeBudgetPerPoll: 0.015,
                missCooldownSeconds: 1.0
            )
        }

        public init(
            maxVisitedNodes: Int,
            maxDepth: Int,
            timeBudgetPerPoll: TimeInterval,
            missCooldownSeconds: TimeInterval
        ) {
            self.maxVisitedNodes = maxVisitedNodes
            self.maxDepth = maxDepth
            self.timeBudgetPerPoll = timeBudgetPerPoll
            self.missCooldownSeconds = missCooldownSeconds
        }
    }

    private struct TraversalFrame {
        let element: Element
        let depth: Int
    }

    private enum Phase {
        case idle
        case traversing(rootWindow: Element, frontier: [TraversalFrame], visitedCount: Int)
        case cachedEditor(rootWindow: Element, editor: Element)
        case cooledDown(rootWindow: Element, resumeAfter: Date)

        var rootWindow: Element? {
            switch self {
            case .idle:
                return nil
            case .traversing(let window, _, _),
                 .cachedEditor(let window, _),
                 .cooledDown(let window, _):
                return window
            }
        }
    }

    public let limits: Limits
    private var phase: Phase = .idle

    public init(limits: Limits = .default) {
        self.limits = limits
    }

    /// True while a multi-slice tree walk is actively mid-flight and needs follow-up polls.
    public var isInProgress: Bool {
        if case .traversing = phase { return true }
        return false
    }

    /// Clears all remembered window/editor state when focus leaves a nested-web shell.
    public mutating func reset() {
        phase = .idle
    }

    /// Runs up to one time-sliced poll against `rootWindow`, returning a verified cached editor
    /// immediately or advancing the depth-first scan until `limits.timeBudgetPerPoll` elapses.
    public mutating func poll(
        in rootWindow: Element,
        adapter: Adapter,
        clock: () -> Date = Date.init
    ) -> Match? {
        if let trackedWindow = phase.rootWindow, adapter.equals(trackedWindow, rootWindow) {
            switch phase {
            case .cachedEditor(_, let editor):
                if adapter.isStillFocused(editor) {
                    return .cached(editor)
                }
                beginTraversal(from: rootWindow)
            case .cooledDown(_, let resumeAfter):
                guard clock() >= resumeAfter else { return nil }
                beginTraversal(from: rootWindow)
            case .traversing, .idle:
                break
            }
        } else {
            beginTraversal(from: rootWindow)
        }

        return stepTraversal(adapter: adapter, clock: clock)
    }

    private mutating func beginTraversal(from rootWindow: Element) {
        phase = .traversing(
            rootWindow: rootWindow,
            frontier: [TraversalFrame(element: rootWindow, depth: 0)],
            visitedCount: 0
        )
    }

    private mutating func stepTraversal(adapter: Adapter, clock: () -> Date) -> Match? {
        guard case .traversing(let rootWindow, var frontier, var visitedCount) = phase else {
            return nil
        }

        let stopAt = clock().addingTimeInterval(limits.timeBudgetPerPoll)
        while let current = frontier.last,
              visitedCount < limits.maxVisitedNodes,
              clock() < stopAt {
            frontier.removeLast()
            visitedCount += 1
            if adapter.matchesFocusedEditor(current.element) {
                phase = .cachedEditor(rootWindow: rootWindow, editor: current.element)
                return .discovered(current.element)
            }
            if current.depth < limits.maxDepth {
                let nextDepth = current.depth + 1
                let kids = adapter.directChildren(current.element)
                for kid in kids {
                    frontier.append(TraversalFrame(element: kid, depth: nextDepth))
                }
            }
        }

        if frontier.isEmpty || visitedCount >= limits.maxVisitedNodes {
            phase = .cooledDown(
                rootWindow: rootWindow,
                resumeAfter: clock().addingTimeInterval(limits.missCooldownSeconds)
            )
        } else {
            phase = .traversing(
                rootWindow: rootWindow,
                frontier: frontier,
                visitedCount: visitedCount
            )
        }
        return nil
    }
}

extension WebEditorFocusLocator.Match: Equatable where Element: Equatable {}
