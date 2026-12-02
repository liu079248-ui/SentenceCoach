import AppKit
import Combine
import SwiftUI

/// File overview:
/// Floating Quick Composer bar (`⌥ + ⇧ + Space`) that works inside apps blocking macOS
/// Accessibility text inspection (such as WeChat, terminals, or remote desktop windows).
///
/// Reuses `PracticeTextView` + `CoachTextSurface` so users get the full SentenceCoach loop
/// (`?pinyin`, Chinese-to-English preview, Chinglish collocation fix, sentence-end review,
/// and shadow typing), then presses `⌘ + Return` to paste the finished English cleanly back
/// into the previously active app while preserving the user's clipboard.
private final class QuickComposerKeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class QuickComposerHeaderModel: ObservableObject {
    @Published var targetAppName: String = "目标应用"
    @Published var engineBanner: String = ""
    @Published var canCommit: Bool = false
}

private struct QuickComposerHeaderView: View {
    @ObservedObject var model: QuickComposerHeaderModel
    let onCommit: () -> Void
    let onCopyOnly: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text("✍️ 悬浮速写框")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.primary)
            CoachTagBadge("⌥⇧Space", tint: .accentColor)
            Text("→ \(model.targetAppName)")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 6)
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("关闭速写框 (Esc)")
        }
        .padding(.horizontal, 14)
        .padding(.top, 11)
        .padding(.bottom, 6)
    }
}

private struct QuickComposerFooterView: View {
    @ObservedObject var model: QuickComposerHeaderModel
    let onCommit: () -> Void
    let onCopyOnly: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(model.engineBanner)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 6)
            CoachActionButton(label: "📋 仅复制", emphasized: false, action: onCopyOnly)
                .disabled(!model.canCommit)
                .opacity(model.canCommit ? 1.0 : 0.5)
            CoachActionButton(label: "↵ ⌘↩ 粘贴回\(model.targetAppName)", emphasized: true, action: onCommit)
                .disabled(!model.canCommit)
                .opacity(model.canCommit ? 1.0 : 0.5)
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }
}

@MainActor
public final class QuickComposerPanelController: NSObject, NSTextViewDelegate, CoachTextSurface {
    public static let panelSize = NSSize(width: 560, height: 176)

    public unowned let coordinator: SentenceCoachCoordinator
    public let textView: PracticeTextView
    public private(set) var panel: NSPanel

    private let headerModel = QuickComposerHeaderModel()
    private weak var targetApp: NSRunningApplication?
    private var cancellables = Set<AnyCancellable>()

    public init(coordinator: SentenceCoachCoordinator) {
        self.coordinator = coordinator

        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)
        let textContainer = NSTextContainer(containerSize: NSSize(width: 532, height: CGFloat.greatestFiniteMagnitude))
        textContainer.widthTracksTextView = true
        textContainer.lineFragmentPadding = 6
        layoutManager.addTextContainer(textContainer)
        self.textView = PracticeTextView(frame: NSRect(x: 0, y: 0, width: 532, height: 84), textContainer: textContainer)

        let p = QuickComposerKeyablePanel(
            contentRect: NSRect(origin: .zero, size: Self.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isReleasedWhenClosed = false
        p.isFloatingPanel = true
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.level = .floating
        // Note: `.canJoinAllSpaces` and `.moveToActiveSpace` are mutually exclusive in AppKit.
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.panel = p

        super.init()
        configureContent()
        observeEngineStatus()
    }

    private func observeEngineStatus() {
        headerModel.engineBanner = coordinator.engineRouter.compactFooterBanner
        coordinator.engineRouter.$compactFooterBanner
            .sink { [weak self] banner in
                self?.headerModel.engineBanner = banner
            }
            .store(in: &cancellables)
    }

    private func configureContent() {
        let container = NSView(frame: NSRect(origin: .zero, size: Self.panelSize))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        container.layer?.cornerRadius = 12
        container.layer?.borderWidth = 1.25
        container.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.55).cgColor
        container.layer?.masksToBounds = true

        let headerHost = NSHostingView(rootView: QuickComposerHeaderView(
            model: headerModel,
            onCommit: { [weak self] in self?.commitAndPasteToTargetApp() },
            onCopyOnly: { [weak self] in self?.copyOnlyAndDismiss() },
            onClose: { [weak self] in self?.dismiss(restoreFocus: true) }
        ))
        headerHost.translatesAutoresizingMaskIntoConstraints = false

        let topDivider = NSBox()
        topDivider.boxType = .separator
        topDivider.translatesAutoresizingMaskIntoConstraints = false

        textView.delegate = self
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.font = NSFont.systemFont(ofSize: 15, weight: .regular)
        textView.textColor = .labelColor
        textView.backgroundColor = .clear
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 10, height: 8)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.placeholderText = "直接写英文或中文（支持 ?拼音查词 / 中译英 / 纠偏 / ⌘E 跟打；写完按 ⌘↩ 自动粘贴回原窗口）"

        textView.onIMECompositionChanged = { [weak self] isComposing in
            guard let self else { return }
            if isComposing {
                self.coordinator.handleIMECompositionStarted(on: self)
            } else {
                self.coordinator.evaluateLiveEditing(on: self)
            }
        }
        textView.onShortcutKey = { [weak self] shortcut in
            guard let self else { return false }
            if shortcut == .escape && !self.coordinator.overlayController.isVisible && !self.coordinator.shadowController.isActive {
                self.dismiss(restoreFocus: true)
                return true
            }
            return self.coordinator.handleShortcut(shortcut, on: self)
        }
        textView.onCommitCommandReturn = { [weak self] in
            self?.commitAndPasteToTargetApp()
            return true
        }
        textView.onDismissReading = { [weak self] in
            self?.coordinator.dismissReading()
        }
        textView.onReadSelection = { [weak self] selected in
            guard let self else { return }
            let caret = self.caretScreenRect()
            self.coordinator.readSelection(at: CGPoint(x: caret.minX, y: caret.minY)) { selected }
        }

        let scrollView = NSScrollView()
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        let bottomDivider = NSBox()
        bottomDivider.boxType = .separator
        bottomDivider.translatesAutoresizingMaskIntoConstraints = false

        let footerHost = NSHostingView(rootView: QuickComposerFooterView(
            model: headerModel,
            onCommit: { [weak self] in self?.commitAndPasteToTargetApp() },
            onCopyOnly: { [weak self] in self?.copyOnlyAndDismiss() }
        ))
        footerHost.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(headerHost)
        container.addSubview(topDivider)
        container.addSubview(scrollView)
        container.addSubview(bottomDivider)
        container.addSubview(footerHost)

        NSLayoutConstraint.activate([
            headerHost.topAnchor.constraint(equalTo: container.topAnchor),
            headerHost.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            headerHost.trailingAnchor.constraint(equalTo: container.trailingAnchor),

            topDivider.topAnchor.constraint(equalTo: headerHost.bottomAnchor),
            topDivider.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: container.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: topDivider.bottomAnchor, constant: 2),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 4),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -4),
            scrollView.bottomAnchor.constraint(equalTo: bottomDivider.topAnchor, constant: -2),

            bottomDivider.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            bottomDivider.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            bottomDivider.bottomAnchor.constraint(equalTo: footerHost.topAnchor),

            footerHost.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            footerHost.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            footerHost.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        panel.contentView = container
    }

    // MARK: - Show / Toggle / Commit

    public func toggle() {
        if panel.isVisible {
            dismiss(restoreFocus: true)
        } else {
            show()
        }
    }

    @discardableResult
    public func show() -> NSPanel {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            targetApp = front
            headerModel.targetAppName = front.localizedName ?? "目标应用"
        } else if targetApp == nil {
            headerModel.targetAppName = "剪贴板"
        }

        headerModel.engineBanner = coordinator.engineRouter.compactFooterBanner
        positionNearActiveScreen()

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(textView)
        coordinator.activateSurface(self)
        headerModel.canCommit = !textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return panel
    }

    public func dismiss(restoreFocus: Bool) {
        coordinator.handleSurfaceDeactivated(surfaceID: surfaceIdentifier)
        panel.orderOut(nil)
        if restoreFocus, let targetApp, !targetApp.isTerminated {
            targetApp.activate(options: [])
        }
    }

    public func commitAndPasteToTargetApp() {
        let finalText = textView.string.trimmingCharacters(in: .newlines)
        guard !finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            dismiss(restoreFocus: true)
            return
        }

        let destination = targetApp
        textView.string = ""
        textView.inlineGhostText = nil
        headerModel.canCommit = false
        coordinator.handleSurfaceDeactivated(surfaceID: surfaceIdentifier)
        panel.orderOut(nil)

        if let destination, !destination.isTerminated {
            destination.activate(options: [])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) { [weak self] in
                guard let self else { return }
                let pasted = self.coordinator.eventTapMonitor.replaceInExternalApp(
                    deletingCharacterCount: 0,
                    with: finalText
                )
                if !pasted {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(finalText, forType: .string)
                }
            }
        } else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(finalText, forType: .string)
        }
    }

    public func copyOnlyAndDismiss() {
        let finalText = textView.string.trimmingCharacters(in: .newlines)
        guard !finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(finalText, forType: .string)
        textView.string = ""
        textView.inlineGhostText = nil
        headerModel.canCommit = false
        dismiss(restoreFocus: true)
    }

    private func positionNearActiveScreen() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let x = round(visible.midX - Self.panelSize.width / 2)
        // Place comfortably in the upper-middle third so coaching HUDs fit cleanly below the caret.
        let y = round(visible.minY + visible.height * 0.56)
        let clampedY = min(max(visible.minY + 40, y), visible.maxY - Self.panelSize.height - 20)
        panel.setFrame(NSRect(origin: NSPoint(x: x, y: clampedY), size: Self.panelSize), display: true)
    }

    // MARK: - NSTextViewDelegate

    public func textDidChange(_ notification: Notification) {
        headerModel.canCommit = !textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if textView.hasMarkedText() {
            coordinator.handleIMECompositionStarted(on: self)
            return
        }
        coordinator.evaluateLiveEditing(on: self)
    }

    // MARK: - CoachTextSurface

    public var surfaceIdentifier: String { "quick-composer" }
    public var surfaceDisplayName: String { "悬浮速写框" }
    public var allowsPureChineseDrafting: Bool { true }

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
        let sel = textView.selectedRange()
        guard let lm = textView.layoutManager, let tc = textView.textContainer else {
            return CGRect(x: panel.frame.minX + 24, y: panel.frame.minY + 54, width: 2, height: 18)
        }
        let glyphIdx = lm.glyphIndexForCharacter(at: min(sel.location, max(0, (textView.string as NSString).length)))
        var rect: NSRect
        if (textView.string as NSString).length == 0 {
            rect = NSRect(x: textView.textContainerInset.width, y: textView.textContainerInset.height, width: 2, height: 18)
        } else if sel.location >= (textView.string as NSString).length {
            let extra = lm.extraLineFragmentRect
            if extra.height > 0 {
                rect = NSRect(x: extra.minX + textView.textContainerInset.width, y: extra.minY + textView.textContainerInset.height, width: 2, height: extra.height)
            } else {
                let lastGlyph = max(0, lm.numberOfGlyphs - 1)
                let used = lm.boundingRect(forGlyphRange: NSRange(location: lastGlyph, length: 1), in: tc)
                rect = NSRect(x: used.maxX + textView.textContainerInset.width, y: used.minY + textView.textContainerInset.height, width: 2, height: max(18, used.height))
            }
        } else {
            let bounding = lm.boundingRect(forGlyphRange: NSRange(location: glyphIdx, length: 1), in: tc)
            rect = NSRect(x: bounding.minX + textView.textContainerInset.width, y: bounding.minY + textView.textContainerInset.height, width: 2, height: max(18, bounding.height))
        }
        let inWindow = textView.convert(rect, to: nil)
        return panel.convertToScreen(inWindow)
    }

    public func clampingScreenBounds() -> CGRect? {
        nil
    }

    public func replaceCharacters(in rangeUTF16: NSRange, with replacement: String) {
        let ns = textView.string as NSString
        guard rangeUTF16.location >= 0,
              rangeUTF16.location + rangeUTF16.length <= ns.length else { return }
        if textView.shouldChangeText(in: rangeUTF16, replacementString: replacement) {
            textView.textStorage?.replaceCharacters(in: rangeUTF16, with: replacement)
            textView.didChangeText()
            let newCaret = rangeUTF16.location + (replacement as NSString).length
            textView.setSelectedRange(NSRange(location: newCaret, length: 0))
        }
        headerModel.canCommit = !textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func setInlineGhostHint(_ ghostText: String?) {
        textView.inlineGhostText = ghostText
    }
}
