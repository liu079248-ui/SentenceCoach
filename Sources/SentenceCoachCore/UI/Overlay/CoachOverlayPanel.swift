import AppKit
import Carbon
import SwiftUI

public enum CoachHUDSceneState: Equatable, Sendable {
    case hidden
    case loading(message: String)
    case translation(source: String, english: String, range: NSRange)
    case readingLookup(selection: ReadingSelection, detail: String, isLoading: Bool)
    case mixedLanguage(scaffold: VocabularyScaffold, mode: CoachMode)
    case inlineCollocation(scaffold: InlineCollocationScaffold, mode: CoachMode)
    case sentenceReview(
        review: SentenceReview,
        diffSegments: [WordDiffSegment],
        mode: CoachMode,
        isBookmarked: Bool
    )
    case shadowTyping(
        originalSentence: String,
        typedText: String,
        remainingGhostText: String,
        progress: Double,
        mismatchExpected: Character?
    )
    case toast(icon: String, message: String, isSuccess: Bool)

    public var isVisible: Bool {
        if case .hidden = self { return false }
        return true
    }

    /// Passive read-only popups stay clickable when interactive actions (such as Copy) are presented.
    public var ignoresMouseEvents: Bool {
        false
    }

    public var kindLabel: String {
        switch self {
        case .hidden: return "hidden"
        case .loading: return "loading"
        case .translation: return "translation"
        case .readingLookup: return "readingLookup"
        case .mixedLanguage: return "mixedLanguage"
        case .inlineCollocation: return "inlineCollocation"
        case .sentenceReview: return "sentenceReview"
        case .shadowTyping: return "shadowTyping"
        case .toast: return "toast"
        }
    }

    /// Human-readable text summary of everything currently displayed on the HUD card.
    public var visibleSummaryText: String {
        switch self {
        case .hidden:
            return ""
        case .translation(_, let english, _):
            return english
        case .readingLookup(let selection, let detail, _):
            return "📖 划词解读 (\(selection.text)): \(detail)"
        case .loading(let msg):
            return msg
        case .mixedLanguage(let scaffold, _):
            let opts = scaffold.options.enumerated().map { idx, opt in
                "[\(idx + 1)] \(opt.phrase) (\(opt.registerTag)) — \(opt.collocationSlot)"
            }.joined(separator: " | ")
            return "💡 卡词搭桥 (\(scaffold.chineseTarget)): \(opts) · 点拨: \(scaffold.microTipZh)"
        case .inlineCollocation(let sc, _):
            return "⚡ 搭配纠偏: \(sc.ghostSlotHint) · \(sc.reasonZh)"
        case .sentenceReview(let rev, let diff, _, let bookmarked):
            if rev.health == .natural {
                if rev.isVerifiedNatural {
                    return "\(rev.health.badgeText) \(rev.reasonZh)"
                } else {
                    return "⚪ 基础检查通过 · \(rev.reasonZh)"
                }
            }
            let diffStr = WordDiffEngine.inlineMarkup(for: diff)
            let star = bookmarked ? " [★已收藏]" : ""
            return "\(rev.health.badgeText) [\(rev.errorTag)] \(rev.reasonZh)\(star) | 基础修正: \(diffStr) | ✨ 母语地道: \(rev.nativeUpgrade)"
        case .shadowTyping(_, let typed, let rem, let prog, let mismatch):
            let pct = Int((prog * 100).rounded())
            let err = mismatch.map { " (提示: 下一个字符为 '\($0)')" } ?? ""
            return "✍️ 影子跟打 (\(pct)%): [已敲: \(typed)][待敲: \(rem)]\(err)"
        case .toast(let icon, let msg, _):
            return "\(icon) \(msg)"
        }
    }
}

/// Non-activating floating NSPanel for cursor-following coaching cards.
/// Never steals keyboard focus from the active editor while allowing optional button clicks.
public final class CoachNonActivatingPanel: NSPanel {
    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    /// Floats above standard document windows while staying safely below macOS IME candidate popups
    /// and status-bar menus so Pinyin/CJK candidate bars are never covered by our HUD card.
    public static let coachLevel = NSWindow.Level.floating

    public static func makeFloatingHUD() -> CoachNonActivatingPanel {
        let panel = CoachNonActivatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 120),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.level = coachLevel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }
}

@MainActor
public final class CoachOverlayPanelController: ObservableObject {
    @Published public private(set) var hudState: CoachHUDSceneState = .hidden
    @Published public private(set) var lastAnchorCaretRect: CGRect = .zero

    @Published public private(set) var lastClampingBounds: CGRect?
    @Published public private(set) var copiedFeedbackID: String?

    /// True when running in a headless test runner without an `NSApplication` / WindowServer
    /// session, allowing state-machine and timer tests to verify HUD visibility without creating
    /// an AppKit `NSPanel`.
    public let isHeadless: Bool
    private var _panel: CoachNonActivatingPanel?
    public var panel: CoachNonActivatingPanel {
        if let existing = _panel { return existing }
        let created = CoachNonActivatingPanel.makeFloatingHUD()
        _panel = created
        return created
    }
    private var hostingView: NSHostingView<CoachPopoverView>?
    private var autoDismissWorkItem: DispatchWorkItem?
    private var copiedFeedbackWorkItem: DispatchWorkItem?

    public var onSelectVocabOption: ((Int) -> Void)?
    public var onAcceptMinimalFix: (() -> Void)?
    public var onAcceptNativeUpgrade: (() -> Void)?
    public var onStartShadowTyping: (() -> Void)?
    public var onToggleBookmark: (() -> Void)?
    public var onCopyText: ((String, String) -> Void)?
    public var onDismiss: (() -> Void)?
    public var onDidHide: (() -> Void)?

    /// Returns `true` when `cgPoint` (Quartz top-left screen coordinates from `CGEvent.location`)
    /// lies inside the currently visible HUD panel, so clicks on HUD buttons (like Copy) do not
    /// trigger outside-click dismissal.
    public func containsScreenPoint(_ cgPoint: CGPoint) -> Bool {
        guard isVisible, let panel = _panel, let primary = NSScreen.screens.first else { return false }
        let cocoaPoint = CGPoint(x: cgPoint.x, y: primary.frame.maxY - cgPoint.y)
        return panel.frame.contains(cocoaPoint)
    }

    public func copyToPasteboard(_ text: String, feedbackID: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(trimmed, forType: .string)
        copiedFeedbackWorkItem?.cancel()
        copiedFeedbackID = feedbackID
        refreshHostedView()
        let reset = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.copiedFeedbackID = nil
            self.refreshHostedView()
        }
        copiedFeedbackWorkItem = reset
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: reset)
    }

    private func refreshHostedView() {
        guard !isHeadless, hudState.isVisible, let existing = hostingView else { return }
        existing.rootView = makePopoverView(for: hudState)
    }

    private func makePopoverView(for state: CoachHUDSceneState) -> CoachPopoverView {
        CoachPopoverView(
            state: state,
            copiedFeedbackID: copiedFeedbackID,
            onSelectVocabOption: { [weak self] idx in self?.onSelectVocabOption?(idx) },
            onAcceptMinimalFix: { [weak self] in self?.onAcceptMinimalFix?() },
            onAcceptNativeUpgrade: { [weak self] in self?.onAcceptNativeUpgrade?() },
            onStartShadowTyping: { [weak self] in self?.onStartShadowTyping?() },
            onToggleBookmark: { [weak self] in self?.onToggleBookmark?() },
            onCopyText: { [weak self] text, feedbackID in
                if let custom = self?.onCopyText {
                    custom(text, feedbackID)
                } else {
                    self?.copyToPasteboard(text, feedbackID: feedbackID)
                }
            },
            onDismiss: { [weak self] in self?.onDismiss?() }
        )
    }

    public static let normalVerticalOffset: CGFloat = 14
    public static let imeSafeVerticalOffset: CGFloat = 44

    public init(isHeadless: Bool? = nil) {
        let resolvedHeadless = isHeadless ?? (NSApp == nil)
        self.isHeadless = resolvedHeadless
        if !resolvedHeadless {
            self._panel = CoachNonActivatingPanel.makeFloatingHUD()
        }
    }

    public var isVisible: Bool {
        if isHeadless {
            return hudState.isVisible
        }
        return (_panel?.isVisible ?? false) && hudState.isVisible
    }

    public func present(
        _ state: CoachHUDSceneState,
        atCaretRect caretRect: CGRect,
        clampingBounds: CGRect? = nil,
        autoDismissAfter: TimeInterval? = nil
    ) {
        autoDismissWorkItem?.cancel()
        autoDismissWorkItem = nil

        guard state.isVisible else {
            hide()
            return
        }

        if hudState.kindLabel != state.kindLabel {
            copiedFeedbackWorkItem?.cancel()
            copiedFeedbackWorkItem = nil
            copiedFeedbackID = nil
        }
        self.hudState = state
        self.lastAnchorCaretRect = caretRect
        self.lastClampingBounds = clampingBounds

        if !isHeadless {
            let rootView = makePopoverView(for: state)

            if let existing = hostingView {
                existing.rootView = rootView
            } else {
                let host = NSHostingView(rootView: rootView)
                host.wantsLayer = true
                host.layer?.backgroundColor = NSColor.clear.cgColor
                panel.contentView = host
                hostingView = host
            }

            if let host = hostingView {
                host.invalidateIntrinsicContentSize()
                host.layoutSubtreeIfNeeded()
                let rawFitting = host.fittingSize
                let fittingWidth = rawFitting.width.isFinite && rawFitting.width > 0 ? rawFitting.width : 360
                let fittingHeight = rawFitting.height.isFinite && rawFitting.height > 0 ? rawFitting.height : 64
                let width = min(max(fittingWidth, 240), 500)
                let height = min(max(fittingHeight, 36), 560)
                let size = CGSize(width: ceil(width), height: ceil(height))

                let origin = Self.computePanelOrigin(
                    forCaretRect: caretRect,
                    panelSize: size,
                    clampingBounds: clampingBounds,
                    state: state
                )
                host.frame = NSRect(origin: .zero, size: size)
                panel.ignoresMouseEvents = state.ignoresMouseEvents
                panel.level = CoachNonActivatingPanel.coachLevel
                panel.setFrame(NSRect(origin: origin, size: size), display: true)
                panel.alphaValue = 1.0
                panel.orderFrontRegardless()
                host.layoutSubtreeIfNeeded()
                host.displayIfNeeded()
            }
        }

        if let delay = autoDismissAfter {
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.hide()
            }
            autoDismissWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        }
    }

    public func hide() {
        autoDismissWorkItem?.cancel()
        autoDismissWorkItem = nil
        copiedFeedbackWorkItem?.cancel()
        copiedFeedbackWorkItem = nil
        copiedFeedbackID = nil
        hudState = .hidden
        _panel?.orderOut(nil)
        onDidHide?()
    }

    /// Detects whether the current macOS keyboard input source is an active composing IME
    /// (such as Chinese Pinyin, Wubi, Shuangpin, Zhuyin, Japanese, or Korean input modes)
    /// that displays a floating candidate bar beneath the caret.
    public static func isActiveInputSourceCJKComposingIME() -> Bool {
        // Core Foundation Create/Copy rule: TISCopyCurrentKeyboardInputSource returns a retained object.
        guard let unmanagedSource = TISCopyCurrentKeyboardInputSource() else {
            return false
        }
        let source = unmanagedSource.takeRetainedValue()

        // Core Foundation Get rule: TISGetInputSourceProperty returns an unretained pointer.
        if let typePtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceType) {
            let sourceType = Unmanaged<CFString>.fromOpaque(typePtr).takeUnretainedValue() as String
            if sourceType == (kTISTypeKeyboardInputMode as String)
                || sourceType == (kTISTypeKeyboardInputMethodWithoutModes as String) {
                return true
            }
        }
        if let idPtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) {
            let sourceID = (Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String).lowercased()
            if sourceID.contains("inputmethod")
                || sourceID.contains("pinyin")
                || sourceID.contains("zhuyin")
                || sourceID.contains("wubi") {
                return true
            }
        }
        return false
    }

    public static func computePanelOrigin(
        forCaretRect caretRect: CGRect,
        panelSize: CGSize,
        clampingBounds: CGRect? = nil,
        state: CoachHUDSceneState? = nil,
        isCJKIMEActive: Bool? = nil,
        visibleScreenFrame: CGRect? = nil
    ) -> CGPoint {
        let mid = CGPoint(x: caretRect.midX, y: caretRect.midY)
        let baseVisible: CGRect
        if let explicitVisible = visibleScreenFrame {
            baseVisible = explicitVisible
        } else {
            let screen = NSScreen.screens.first(where: { $0.visibleFrame.contains(mid) })
                ?? NSScreen.screens.first(where: { $0.frame.intersects(caretRect) })
                ?? NSScreen.main
            baseVisible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        }
        let visible = baseVisible.insetBy(dx: 12, dy: 12)

        // Clamp horizontally within editor window bounds if provided (prevents overhang past window right edge!)
        let minXBound: CGFloat
        let maxXBound: CGFloat
        if let box = clampingBounds, box.width >= panelSize.width + 24 {
            let insetBox = box.insetBy(dx: 14, dy: 0)
            minXBound = max(visible.minX, insetBox.minX)
            maxXBound = min(visible.maxX, insetBox.maxX)
        } else {
            minXBound = visible.minX
            maxXBound = visible.maxX
        }

        var x = caretRect.minX - 8
        if x + panelSize.width > maxXBound {
            x = maxXBound - panelSize.width
        }
        if x < minXBound {
            x = minXBound
        }

        // Give macOS Chinese/CJK IME candidate boxes generous vertical breathing room (44pt vs 14pt)
        // whenever a composing IME is active or when rendering a `.mixedLanguage` card; fall back
        // to placing the card cleanly ABOVE the caret line if there is insufficient room below.
        let isMixedLanguage: Bool
        if case .mixedLanguage = state {
            isMixedLanguage = true
        } else {
            isMixedLanguage = false
        }
        let needsIMEClearance = isMixedLanguage || (isCJKIMEActive ?? isActiveInputSourceCJKComposingIME())
        let belowOffset: CGFloat = needsIMEClearance ? Self.imeSafeVerticalOffset : Self.normalVerticalOffset
        let aboveOffset: CGFloat = Self.normalVerticalOffset

        let belowY = caretRect.minY - panelSize.height - belowOffset
        let maxYOrigin = max(visible.minY, visible.maxY - panelSize.height)
        let y: CGFloat
        if belowY >= visible.minY {
            y = min(belowY, maxYOrigin)
        } else {
            y = max(visible.minY, min(caretRect.maxY + aboveOffset, maxYOrigin))
        }

        return CGPoint(x: round(x), y: round(y))
    }
}
