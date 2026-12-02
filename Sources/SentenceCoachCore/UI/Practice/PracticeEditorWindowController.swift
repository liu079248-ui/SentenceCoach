import AppKit
import Combine
import SwiftUI

/// Custom `NSTextView` that:
/// 1. Intercepts `Tab`, `⇧Tab`, `⌘E`, `⌘S`, `Esc`, `⌥Space`, `1`/`2`/`3` (in Scene 1), and Shadow Typing keys.
/// 2. Draws faint inline ghost text right at the live caret during Shadow Typing & Scene 2 slot hints.
/// 3. Computes exact screen-space caret rectangles (`CGRect`) so `CoachOverlayPanel` floats right below the caret.
public final class PracticeTextView: NSTextView {
    var onReadSelection: ((String) -> Void)?
    var onDismissReading: (() -> Void)?

    public override func mouseDown(with event: NSEvent) {
        onDismissReading?()
        super.mouseDown(with: event)
        let range = selectedRange()
        if range.length > 0 { onReadSelection?((string as NSString).substring(with: range)) }
    }

    public var onShortcutKey: ((GlobalCoachShortcut) -> Bool)?
    /// Optional hook for Quick Composer commit (`⌘ + Return`).
    public var onCommitCommandReturn: (() -> Bool)?
    /// Notifies the coordinator whenever macOS IME marked-text composition starts (`true`)
    /// or finishes (`false`), so floating HUDs immediately hide before overlapping the IME bar.
    public var onIMECompositionChanged: ((Bool) -> Void)?
    public var placeholderText: String = "在这里直接试写英文句子（支持中英混输如 I need to 推迟；输入停顿 1 秒、敲 . ? ! 或按 ⌥Space 自动弹出实时点拨）" {
        didSet {
            if oldValue != placeholderText {
                needsDisplay = true
            }
        }
    }
    public var inlineGhostText: String? {
        didSet {
            if oldValue != inlineGhostText {
                needsDisplay = true
            }
        }
    }

    public override func keyDown(with event: NSEvent) {
        onDismissReading?()
        // Never hijack keys while macOS Pinyin/CJK IME is actively composing marked text
        // so candidate selection (1/2/3/Space/Esc/Backspace) works natively.
        if hasMarkedText() {
            super.keyDown(with: event)
            return
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let cmd = flags.contains(.command)
        let opt = flags.contains(.option)
        let shift = flags.contains(.shift)
        let ctrl = flags.contains(.control)
        let keyCode = event.keyCode

        if cmd && !opt && !shift && !ctrl && keyCode == 36,
           onCommitCommandReturn?() == true { return }
        if cmd && opt && !shift && !ctrl && keyCode == 36,
           onShortcutKey?(.insertTranslation) == true { return }
        if BilingualDraft.usesChineseInput {
            if cmd && !opt && !shift && !ctrl && keyCode == 14,
               onShortcutKey?(.shadowType) == true { return }
            if !cmd && !opt && !ctrl && keyCode == 48 {
                let sc: GlobalCoachShortcut = shift ? .shiftTab : .tab
                if onShortcutKey?(sc) == true { return }
            }
            if keyCode == 53, onShortcutKey?(.escape) == true { return }
            if cmd && !opt && !ctrl && !shift && keyCode == 1,
               onShortcutKey?(.bookmark) == true { return }
            super.keyDown(with: event)
            return
        }

        // Option + Space (keyCode 49): explicit manual sentence review
        if opt && !cmd && !ctrl && keyCode == 49 {
            if onShortcutKey?(.manualReview) == true { return }
        }

        // Cmd + E (keyCode 14): start Shadow Typing
        if cmd && !opt && !ctrl && !shift && keyCode == 14 {
            if onShortcutKey?(.shadowType) == true { return }
        }

        // Cmd + S (keyCode 1): bookmark sentence
        if cmd && !opt && !ctrl && !shift && keyCode == 1 {
            if onShortcutKey?(.bookmark) == true { return }
        }

        // Tab / Shift+Tab (keyCode 48)
        if !cmd && !opt && !ctrl && keyCode == 48 {
            let sc: GlobalCoachShortcut = shift ? .shiftTab : .tab
            if onShortcutKey?(sc) == true { return }
        }

        // Esc (keyCode 53)
        if keyCode == 53 {
            if onShortcutKey?(.escape) == true { return }
        }

        // Backspace (keyCode 51) — intercepted when Shadow Typing is active
        if !cmd && !opt && !ctrl && keyCode == 51 {
            if onShortcutKey?(.backspace) == true { return }
        }

        // Number options 1, 2, 3 (when Scene 1 vocab scaffold is active; if Shadow Typing is active, pass as typedCharacter first!)
        if !cmd && !opt && !ctrl, let chars = event.characters, chars.count == 1, let ch = chars.first {
            // Let active Shadow Typing consume any printable character first
            if !shift && (ch == "1" || ch == "2" || ch == "3") {
                let idx = Int(String(ch))! - 1
                if onShortcutKey?(.selectOption(idx)) == true { return }
            }
        }

        super.keyDown(with: event)
    }

    public override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let wasComposing = hasMarkedText()
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        let isComposing = hasMarkedText()
        if isComposing {
            onIMECompositionChanged?(true)
        } else if wasComposing {
            onIMECompositionChanged?(false)
        }
    }

    public override func unmarkText() {
        let wasComposing = hasMarkedText()
        super.unmarkText()
        if wasComposing && !hasMarkedText() {
            onIMECompositionChanged?(false)
        }
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        // Draw subtle gray placeholder when the editor is empty and not composing IME marked text.
        if self.string.isEmpty && !self.hasMarkedText() && (inlineGhostText == nil || inlineGhostText!.isEmpty) {
            let origin = textContainerOrigin
            let padding = textContainer?.lineFragmentPadding ?? 6
            let availableWidth = max(200, (textContainer?.containerSize.width ?? bounds.width) - padding * 2)
            let placeholderRect = NSRect(
                x: origin.x + padding,
                y: origin.y,
                width: availableWidth,
                height: max(60, bounds.height - origin.y * 2)
            )
            let paragraph = (self.defaultParagraphStyle?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            let placeholderAttrs: [NSAttributedString.Key: Any] = [
                .font: self.font ?? NSFont.systemFont(ofSize: 16.5),
                .foregroundColor: NSColor.placeholderTextColor,
                .paragraphStyle: paragraph
            ]
            (placeholderText as NSString).draw(
                with: placeholderRect,
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: placeholderAttrs
            )
            return
        }

        guard let ghost = inlineGhostText, !ghost.isEmpty,
              let layoutManager = self.layoutManager,
              let textContainer = self.textContainer
        else {
            return
        }

        let caretPoint = localCaretInsertionPoint(layoutManager: layoutManager, textContainer: textContainer)
        // Offset 4.5pt right of the insertion caret so the blue caret bar never covers 'I' or 'l',
        // and render in an unmistakable soft silver-gray ("浅色幽灵底纹") clearly distinct from typed text!
        let ghostDrawPoint = NSPoint(x: caretPoint.x + 4.5, y: caretPoint.y)
        let ghostFont = self.font ?? NSFont.systemFont(ofSize: 16.5)
        let ghostColor = NSColor(calibratedRed: 0.56, green: 0.60, blue: 0.67, alpha: 0.72)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: ghostFont,
            .foregroundColor: ghostColor
        ]
        (ghost as NSString).draw(at: ghostDrawPoint, withAttributes: attrs)
    }

    /// Computes the local top-left glyph point right at the current insertion caret inside `PracticeTextView`.
    public func localCaretInsertionPoint(layoutManager: NSLayoutManager, textContainer: NSTextContainer) -> NSPoint {
        let origin = textContainerOrigin
        let nsStr = self.string as NSString
        let caretLoc = min(selectedRange().location, nsStr.length)

        if nsStr.length == 0 {
            return NSPoint(x: origin.x + textContainer.lineFragmentPadding, y: origin.y)
        }

        if caretLoc > 0 {
            let prevCharIndex = caretLoc - 1
            if nsStr.character(at: prevCharIndex) == 10 { // right after '\n'
                let lineHeight = layoutManager.defaultLineHeight(for: self.font ?? .systemFont(ofSize: 16))
                let prevGlyph = layoutManager.glyphIndexForCharacter(at: prevCharIndex)
                let prevLineRect = layoutManager.lineFragmentRect(forGlyphAt: prevGlyph, effectiveRange: nil)
                return NSPoint(
                    x: origin.x + textContainer.lineFragmentPadding,
                    y: origin.y + prevLineRect.maxY + (lineHeight * 0.12)
                )
            }
            let glyphIdx = layoutManager.glyphIndexForCharacter(at: prevCharIndex)
            let glyphRect = layoutManager.boundingRect(
                forGlyphRange: NSRange(location: glyphIdx, length: 1),
                in: textContainer
            )
            return NSPoint(x: origin.x + glyphRect.maxX, y: origin.y + glyphRect.minY)
        }

        let firstGlyphRect = layoutManager.boundingRect(
            forGlyphRange: NSRange(location: 0, length: 1),
            in: textContainer
        )
        return NSPoint(x: origin.x + firstGlyphRect.minX, y: origin.y + firstGlyphRect.minY)
    }

    /// Computes exact Cocoa screen coordinates (`CGRect`) of the live insertion caret.
    public func currentCaretScreenRect() -> CGRect {
        guard let window = self.window else {
            return CGRect(x: 420, y: 480, width: 2, height: 22)
        }

        let sel = selectedRange()
        var actual = NSRange(location: 0, length: 0)
        let first = firstRect(forCharacterRange: NSRange(location: sel.location, length: 0), actualRange: &actual)
        if first.width >= 0 && first.height > 0 && first.origin != .zero {
            return CGRect(x: first.minX, y: first.minY, width: max(2, first.width), height: max(20, first.height))
        }

        if let lm = layoutManager, let tc = textContainer {
            let pt = localCaretInsertionPoint(layoutManager: lm, textContainer: tc)
            let lineH = max(20, lm.defaultLineHeight(for: self.font ?? .systemFont(ofSize: 16)))
            let localRect = NSRect(x: pt.x, y: pt.y, width: 2, height: lineH)
            let winRect = convert(localRect, to: nil)
            return window.convertToScreen(winRect)
        }

        let fallbackInWin = convert(NSRect(x: 24, y: 24, width: 2, height: 22), to: nil)
        return window.convertToScreen(fallbackInWin)
    }
}

/// Built-in "实战写作练习板" window controller implementing `CoachTextSurface`.
/// Gives users an instant, zero-permission place to write English sentences with live cursor-following HUD,
/// while external apps are simultaneously supported via `GlobalAccessibilityBridge`.
@MainActor
public final class PracticeEditorWindowController: NSWindowController, NSWindowDelegate, NSTextViewDelegate, CoachTextSurface {
    public unowned let coordinator: SentenceCoachCoordinator
    public let textView: PracticeTextView
    public var onOpenWeaknessLedger: (() -> Void)?

    private var headerHostingView: NSHostingView<PracticeToolbarHeaderView>?
    private var footerHostingView: NSHostingView<PracticeStatusFooterView>?

    public init(coordinator: SentenceCoachCoordinator) {
        self.coordinator = coordinator

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 530),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "写句子 · 实战写作练习板"
        window.minSize = NSSize(width: 820, height: 420)
        window.isReleasedWhenClosed = false
        window.center()

        // Configure scroll view + PracticeTextView
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)
        let textContainer = NSTextContainer(containerSize: NSSize(width: 720, height: CGFloat.greatestFiniteMagnitude))
        textContainer.widthTracksTextView = true
        textContainer.lineFragmentPadding = 6
        layoutManager.addTextContainer(textContainer)

        let tv = PracticeTextView(frame: NSRect(x: 0, y: 0, width: 720, height: 340), textContainer: textContainer)
        tv.minSize = NSSize(width: 0, height: 300)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.font = NSFont.systemFont(ofSize: 16.5, weight: .regular)
        tv.textColor = .textColor
        tv.backgroundColor = .textBackgroundColor
        tv.insertionPointColor = .controlAccentColor
        tv.textContainerInset = NSSize(width: 22, height: 20)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 6
        tv.defaultParagraphStyle = paragraph
        tv.typingAttributes = [
            .font: NSFont.systemFont(ofSize: 16.5, weight: .regular),
            .foregroundColor: NSColor.textColor,
            .paragraphStyle: paragraph
        ]

        scrollView.documentView = tv
        self.textView = tv

        super.init(window: window)
        window.delegate = self
        tv.delegate = self

        tv.onDismissReading = { [weak coordinator] in coordinator?.dismissReading() }
        tv.onReadSelection = { [weak coordinator] text in
            coordinator?.readSelection(at: NSEvent.mouseLocation) { text }
        }
        tv.onShortcutKey = { [weak self] shortcut in
            guard let self else { return false }
            return self.coordinator.handleShortcut(shortcut, on: self)
        }
        tv.onIMECompositionChanged = { [weak self] isComposing in
            guard let self else { return }
            if isComposing {
                self.coordinator.handleIMECompositionStarted(on: self)
            } else {
                self.coordinator.handlePracticeTextChanged()
            }
        }

        // Assemble container layout: SwiftUI Header + Native NSTextView + SwiftUI Footer
        let rootContainer = NSView()
        rootContainer.wantsLayer = true

        let headerView = PracticeToolbarHeaderView(
            coordinator: coordinator,
            onInsertSample: { [weak self] sample in
                self?.insertStarterSample(sample)
            },
            onManualReview: { [weak self] in
                guard let self else { return }
                _ = self.coordinator.triggerManualReviewNow(on: self)
            },
            onClear: { [weak self] in
                self?.coordinator.clearEditorAndDismiss()
                self?.focusEditor()
            },
            onOpenLedger: { [weak self] in
                self?.onOpenWeaknessLedger?()
            }
        )
        let headerHost = NSHostingView(rootView: headerView)
        headerHost.translatesAutoresizingMaskIntoConstraints = false
        self.headerHostingView = headerHost

        let footerView = PracticeStatusFooterView(coordinator: coordinator)
        let footerHost = NSHostingView(rootView: footerView)
        footerHost.translatesAutoresizingMaskIntoConstraints = false
        self.footerHostingView = footerHost

        let topDivider = NSBox()
        topDivider.boxType = .separator
        topDivider.translatesAutoresizingMaskIntoConstraints = false

        let bottomDivider = NSBox()
        bottomDivider.boxType = .separator
        bottomDivider.translatesAutoresizingMaskIntoConstraints = false

        rootContainer.addSubview(headerHost)
        rootContainer.addSubview(topDivider)
        rootContainer.addSubview(scrollView)
        rootContainer.addSubview(bottomDivider)
        rootContainer.addSubview(footerHost)

        NSLayoutConstraint.activate([
            headerHost.topAnchor.constraint(equalTo: rootContainer.topAnchor),
            headerHost.leadingAnchor.constraint(equalTo: rootContainer.leadingAnchor),
            headerHost.trailingAnchor.constraint(equalTo: rootContainer.trailingAnchor),

            topDivider.topAnchor.constraint(equalTo: headerHost.bottomAnchor),
            topDivider.leadingAnchor.constraint(equalTo: rootContainer.leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: rootContainer.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: topDivider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: rootContainer.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: rootContainer.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomDivider.topAnchor),

            bottomDivider.leadingAnchor.constraint(equalTo: rootContainer.leadingAnchor),
            bottomDivider.trailingAnchor.constraint(equalTo: rootContainer.trailingAnchor),
            bottomDivider.bottomAnchor.constraint(equalTo: footerHost.topAnchor),

            footerHost.leadingAnchor.constraint(equalTo: rootContainer.leadingAnchor),
            footerHost.trailingAnchor.constraint(equalTo: rootContainer.trailingAnchor),
            footerHost.bottomAnchor.constraint(equalTo: rootContainer.bottomAnchor)
        ])

        window.contentView = rootContainer
        coordinator.attachPracticeSurface(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func showAndFocus() {
        guard let window else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        focusEditor()
    }

    public func focusEditor() {
        window?.makeFirstResponder(textView)
        coordinator.refreshFieldMarker()
    }

    public func insertStarterSample(_ text: String) {
        coordinator.clearEditorAndDismiss()
        focusEditor()
        replaceCharacters(in: NSRange(location: 0, length: 0), with: text)
        coordinator.handlePracticeTextChanged()
    }

    // MARK: - NSTextViewDelegate & NSWindowDelegate

    public func textDidChange(_ notification: Notification) {
        textView.needsDisplay = true
        // Ignore intermediate Pinyin/CJK IME marked text (e.g. "tuichi") until committed ("推迟")
        if textView.hasMarkedText() {
            coordinator.handleIMECompositionStarted(on: self)
            return
        }
        coordinator.handlePracticeTextChanged()
    }

    public func windowDidBecomeKey(_ notification: Notification) {
        coordinator.refreshFieldMarker()
        if coordinator.overlayController.isVisible,
           coordinator.hudOwnerSurfaceID == surfaceIdentifier,
           !isIMEComposing() {
            coordinator.overlayController.panel.orderFrontRegardless()
        }
    }

    public func windowDidResignKey(_ notification: Notification) {
        coordinator.dismissReading()
        coordinator.refreshFieldMarker()
        coordinator.handleSurfaceDeactivated(surfaceID: surfaceIdentifier)
    }

    public func windowDidResignMain(_ notification: Notification) {
        coordinator.handleSurfaceDeactivated(surfaceID: surfaceIdentifier)
    }

    public func windowWillClose(_ notification: Notification) {
        coordinator.handleSurfaceDeactivated(surfaceID: surfaceIdentifier)
    }

    public func windowDidMiniaturize(_ notification: Notification) {
        coordinator.handleSurfaceDeactivated(surfaceID: surfaceIdentifier)
    }

    public func windowDidMove(_ notification: Notification) {
        repositionOverlayIfVisible()
    }

    public func windowDidResize(_ notification: Notification) {
        repositionOverlayIfVisible()
    }

    private func repositionOverlayIfVisible() {
        coordinator.refreshFieldMarker()
        let overlay = coordinator.overlayController
        guard overlay.isVisible,
              coordinator.hudOwnerSurfaceID == surfaceIdentifier,
              !isIMEComposing()
        else { return }
        overlay.present(
            overlay.hudState,
            atCaretRect: caretScreenRect(),
            clampingBounds: clampingScreenBounds()
        )
    }

    // MARK: - CoachTextSurface Conformance

    public var surfaceIdentifier: String { "builtin-practice-editor" }
    public var surfaceDisplayName: String { "内置实战练习板" }
    public var allowsPureChineseDrafting: Bool { true }
    public var focusedEditorFrame: CGRect? {
        guard let window, window.isKeyWindow, window.firstResponder === textView, window.isVisible,
              !window.isMiniaturized else { return nil }
        return window.convertToScreen(textView.convert(textView.visibleRect, to: nil))
    }

    public func isIMEComposing() -> Bool {
        textView.hasMarkedText()
    }

    public func fullText() -> String {
        textView.string
    }

    public func selectedRangeUTF16() -> NSRange {
        textView.selectedRange()
    }

    public func caretScreenRect() -> CGRect {
        textView.currentCaretScreenRect()
    }

    public func clampingScreenBounds() -> CGRect? {
        window?.frame
    }

    public func replaceCharacters(in rangeUTF16: NSRange, with replacement: String) {
        let ns = textView.string as NSString
        let safeLoc = min(max(0, rangeUTF16.location), ns.length)
        let safeLen = min(max(0, rangeUTF16.length), ns.length - safeLoc)
        let safeRange = NSRange(location: safeLoc, length: safeLen)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 6
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 16.5, weight: .regular),
            .foregroundColor: NSColor.textColor,
            .paragraphStyle: paragraph
        ]

        textView.textStorage?.replaceCharacters(in: safeRange, with: NSAttributedString(string: replacement, attributes: attrs))
        let newCaret = safeLoc + (replacement as NSString).length
        textView.setSelectedRange(NSRange(location: newCaret, length: 0))
        textView.scrollRangeToVisible(NSRange(location: newCaret, length: 0))
        textView.needsDisplay = true
    }

    public func setInlineGhostHint(_ ghostText: String?) {
        textView.inlineGhostText = ghostText
    }
}

// MARK: - SwiftUI Toolbar & Footer inside Practice Window

private struct PracticeToolbarHeaderView: View {
    @ObservedObject var coordinator: SentenceCoachCoordinator
    @ObservedObject var engineRouter: CoachEngineRouter
    var onInsertSample: (String) -> Void
    var onManualReview: () -> Void
    var onClear: () -> Void
    var onOpenLedger: () -> Void

    init(
        coordinator: SentenceCoachCoordinator,
        onInsertSample: @escaping (String) -> Void,
        onManualReview: @escaping () -> Void,
        onClear: @escaping () -> Void,
        onOpenLedger: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.engineRouter = coordinator.engineRouter
        self.onInsertSample = onInsertSample
        self.onManualReview = onManualReview
        self.onClear = onClear
        self.onOpenLedger = onOpenLedger
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("✍️ 写句子 · 边打字边学写地道英文")
                        .font(.system(size: 14, weight: .bold))
                    Text(coordinator.mode.subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Picker("", selection: $coordinator.mode) {
                    ForEach(CoachMode.allCases, id: \.self) { m in
                        Text(m.displayName).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 210)

                Menu {
                    Picker("推理引擎", selection: $engineRouter.preferredEngine) {
                        ForEach(CoachEngineKind.allCases, id: \.self) { kind in
                            if kind == .appleFoundationModels && !engineRouter.isAppleModelAvailable {
                                Text("Apple FoundationModels (未开启 → 自动回退本地 GGUF)").tag(kind)
                            } else {
                                Text(kind.displayName).tag(kind)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(engineRouter.toolbarEngineLabel)
                            .font(.system(size: 11.5, weight: .medium))
                    }
                }
                .frame(width: 170)

                Button(action: onOpenLedger) {
                    Label("个人弱点本", systemImage: "chart.bar.doc.horizontal")
                        .font(.system(size: 11.5, weight: .medium))
                }
            }

            HStack(spacing: 6) {
                Text("快速体验场景：")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)

                sampleChip("① 卡词搭桥：I need to 推迟") {
                    onInsertSample("Hi Alex, sorry I need to 推迟")
                }
                sampleChip("② 句中纠偏：look forward to see") {
                    onInsertSample("I look forward to see")
                }
                sampleChip("③ 句末复盘：some advices / more fast?") {
                    onInsertSample("Can you give me some advices to make this code more fast?")
                }

                Spacer()

                Button("⌥Space 立即复盘", action: onManualReview)
                    .font(.system(size: 11))
                    .controlSize(.small)

                Button("清空", action: onClear)
                    .font(.system(size: 11))
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func sampleChip(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.accentColor.opacity(0.1))
                )
        }
        .buttonStyle(.plain)
    }
}

private struct PracticeStatusFooterView: View {
    @ObservedObject var coordinator: SentenceCoachCoordinator
    @ObservedObject var ledger: LearningLedgerStore
    @ObservedObject var router: CoachEngineRouter

    init(coordinator: SentenceCoachCoordinator) {
        self.coordinator = coordinator
        self.ledger = coordinator.ledgerStore
        self.router = coordinator.engineRouter
    }

    private var liveActivityLabel: (text: String, color: Color) {
        if coordinator.isInferring {
            return ("🧠 正在分析…", .blue)
        }
        if coordinator.shadowController.isActive {
            return ("✍️ 影子跟打中", .purple)
        }
        if coordinator.overlayController.isVisible {
            return ("💡 点拨已弹出", .green)
        }
        return ("✍️ 监听中", .secondary)
    }

    var body: some View {
        let activity = liveActivityLabel
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Circle()
                    .fill((router.isAppleModelAvailable || router.resolvedGGUFModel != nil) ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(router.compactFooterBanner)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let ms = router.lastInferenceLatencyMs {
                    Text("(\(ms)ms)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }

            Divider().frame(height: 12)

            Text(activity.text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(activity.color)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(activity.color.opacity(0.12))
                )
                .lineLimit(1)

            Divider().frame(height: 12)

            Text("今日 \(ledger.todaySentenceCount) 句 · 地道率 \(ledger.todayFirstTryNaturalRatePercent)% · 跟打 \(ledger.todayShadowTypedCount) 次 · 自主纠偏 \(ledger.data.manualSelfFixCount) 次")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 6)

            Text("停顿 1s / . ? ! 自动点拨 · ⇥ Tab · ⇧Tab · ⌘E · Esc")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
