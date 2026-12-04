import AppKit
import Combine
import Foundation

@MainActor
public protocol CoachTextSurface: AnyObject {
    var surfaceIdentifier: String { get }
    var surfaceDisplayName: String { get }
    var allowsPureChineseDrafting: Bool { get }
    var usesChineseInput: Bool { get }
    var focusedEditorFrame: CGRect? { get }
    func isIMEComposing() -> Bool
    func fullText() -> String
    func selectedRangeUTF16() -> NSRange
    func caretScreenRect() -> CGRect
    func clampingScreenBounds() -> CGRect?
    func replaceCharacters(in rangeUTF16: NSRange, with replacement: String)
    func setInlineGhostHint(_ ghostText: String?)
}

public extension CoachTextSurface {
    var focusedEditorFrame: CGRect? { nil }
    var usesChineseInput: Bool { BilingualDraft.usesChineseInput }
    var allowsPureChineseDrafting: Bool { false }
    func isIMEComposing() -> Bool { false }
}

@MainActor
public final class ExternalAccessibilityTextSurface: CoachTextSurface {
    private var snapshot: ExternalFieldSnapshot
    private unowned let eventTap: GlobalEventTapMonitor

    public init(snapshot: ExternalFieldSnapshot, eventTap: GlobalEventTapMonitor) {
        self.snapshot = snapshot
        self.eventTap = eventTap
    }

    public func updateSnapshot(_ latest: ExternalFieldSnapshot) {
        self.snapshot = latest
    }

    public func currentSnapshot() -> ExternalFieldSnapshot {
        snapshot
    }

    public var surfaceIdentifier: String {
        "external:\(snapshot.bundleIdentifier):\(snapshot.processIdentifier)"
    }

    public var surfaceDisplayName: String {
        "外部应用 · \(snapshot.applicationName)"
    }

    public func isIMEComposing() -> Bool { snapshot.hasMarkedText }

    public func fullText() -> String {
        snapshot.fullText
    }

    public func selectedRangeUTF16() -> NSRange {
        snapshot.selectionRangeUTF16
    }

    public func caretScreenRect() -> CGRect {
        snapshot.caretScreenRect
    }

    public func clampingScreenBounds() -> CGRect? {
        nil
    }

    func selectForNativeTyping(_ range: NSRange) -> Bool {
        GlobalAccessibilityBridge.select(range, in: snapshot)
    }

    // With an AX selection, Paste replaces exactly that span. An end-of-span caret
    // can also use the ordinary replacement path on editors without AX selection writes.
    func replaceVerifiedSpan(_ range: NSRange, with replacement: String) -> Bool {
        if selectForNativeTyping(range) {
            return eventTap.replaceInExternalApp(deletingCharacterCount: replacement.isEmpty && range.length > 0 ? 1 : 0, with: replacement)
        }
        guard snapshot.selectionRangeUTF16.length == 0,
              snapshot.selectionRangeUTF16.location == NSMaxRange(range) else { return false }
        replaceCharacters(in: range, with: replacement)
        return true
    }

    public func replaceCharacters(in rangeUTF16: NSRange, with replacement: String) {
        let plan = ExternalReplacementPlan.plan(
            fullText: snapshot.fullText,
            selectionRangeUTF16: snapshot.selectionRangeUTF16,
            targetRangeUTF16: rangeUTF16,
            replacement: replacement
        )
        let nsResult = plan.resultingFullText as NSString
        let safeCaret = min(max(0, plan.resultingCaretUTF16), nsResult.length)
        snapshot = ExternalFieldSnapshot(
            applicationName: snapshot.applicationName,
            bundleIdentifier: snapshot.bundleIdentifier,
            processIdentifier: snapshot.processIdentifier,
            fullText: plan.resultingFullText,
            precedingText: nsResult.substring(to: safeCaret),
            selectionRangeUTF16: NSRange(location: safeCaret, length: 0),
            caretScreenRect: snapshot.caretScreenRect,
            fieldIdentifier: snapshot.fieldIdentifier
        )
        _ = eventTap.replaceInExternalApp(
            deletingCharacterCount: plan.deleteCharacterCount,
            with: plan.textToInsert
        )
    }

    public func setInlineGhostHint(_ ghostText: String?) {}
}

@MainActor
public final class SentenceCoachCoordinator: ObservableObject {
    @Published public var mode: CoachMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: Self.modeDefaultsKey)
            refreshHUDForModeChange()
        }
    }

    @Published public var isGlobalMonitoringEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isGlobalMonitoringEnabled, forKey: Self.globalEnabledKey)
            dismissReading()
            configureExternalMonitoring()
        }
    }

    @Published public var showsFieldMarker: Bool {
        didSet {
            UserDefaults.standard.set(showsFieldMarker, forKey: Self.fieldMarkerKey)
            refreshFieldMarker()
        }
    }
    @Published public var readingEnabled: Bool = UserDefaults.standard.object(forKey: "SentenceCoach.readingEnabled") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(readingEnabled, forKey: "SentenceCoach.readingEnabled")
            if !readingEnabled { dismissReading() }
        }
    }
    @Published public var readingTranslationMode: ReadingTranslationMode = {
        if let raw = UserDefaults.standard.string(forKey: "SentenceCoach.readingTranslationMode"),
           let parsed = ReadingTranslationMode(rawValue: raw) {
            return parsed
        }
        return .translationOnly
    }() {
        didSet {
            UserDefaults.standard.set(readingTranslationMode.rawValue, forKey: "SentenceCoach.readingTranslationMode")
        }
    }
    @Published public var menuBarSettingsSubTab: Int = 0
    @Published public var pdfClipboardReadingEnabled: Bool = UserDefaults.standard.object(forKey: "SentenceCoach.pdfClipboardReadingEnabled") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(pdfClipboardReadingEnabled, forKey: "SentenceCoach.pdfClipboardReadingEnabled")
        }
    }
    @Published public var externalChinesePreviewEnabled: Bool = UserDefaults.standard.object(forKey: "SentenceCoach.externalChinesePreviewEnabled") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(externalChinesePreviewEnabled, forKey: "SentenceCoach.externalChinesePreviewEnabled")
            if !externalChinesePreviewEnabled, case .translation = overlayController.hudState,
               hudOwnerSurfaceID == externalSurface?.surfaceIdentifier {
                hideHUD()
            }
        }
    }
    public var onToggleQuickComposer: (() -> Void)?
    private var readingTask: Task<Void, Never>?
    private let fieldMarker = FieldRecognitionMarker()
    @Published public private(set) var isAccessibilityTrusted: Bool = false
    @Published public private(set) var isEventTapActive: Bool = false
    @Published public private(set) var lastExternalAppName: String?
    @Published public private(set) var activeSurfaceLabel: String = "内置实战练习板"
    @Published public private(set) var isInferring: Bool = false
    @Published public var menuBarSelectedTab: Int = 0
    @Published public var menuBarExportMessage: String?
    @Published public var menuBarConnectionMessage: String?
    @Published public var isTestingEndpoint: Bool = false

    public let engineRouter: CoachEngineRouter
    public let ledgerStore: LearningLedgerStore
    public let overlayController: CoachOverlayPanelController
    public let shadowController: ShadowTypingController
    public let eventTapMonitor: GlobalEventTapMonitor

    public weak var practiceSurface: CoachTextSurface?
    private var lastExternalChineseInput: Bool?
    private var externalSurface: ExternalAccessibilityTextSurface?

    /// Tracks which surface currently owns the visible floating HUD, pending pause timers,
    /// in-flight inference, or Shadow Typing session so switching windows/apps dismisses only
    /// that surface's stale state without interfering with other surfaces.
    public private(set) var hudOwnerSurfaceID: String?
    private var pendingTimerOwnerSurfaceID: String?
    private var activeInferenceOwnerSurfaceID: String?
    private var shadowOwnerSurfaceID: String?

    private var isApplyingProgrammaticEdit = false
    private var mixedPauseWorkItem: DispatchWorkItem?
    private var sentencePauseWorkItem: DispatchWorkItem?
    private var externalPollWorkItem: DispatchWorkItem?
    private var externalSettlePollWorkItem: DispatchWorkItem?
    private var permissionPollTimer: Timer?
    private var permissionObservers: [NSObjectProtocol] = []
    private var activeInferenceTask: Task<Void, Never>?
    private var generationSequence: UInt64 = 0
    private var cancellables = Set<AnyCancellable>()

    /// Keeps Scene 1 (`卡词搭桥`) card pinned while the user manually backspaces the Chinese word
    /// and types the English phrase themselves, celebrating with a green toast + `manualSelfFixCount + 1`.
    private struct PendingVocabChallenge {
        let scaffold: VocabularyScaffold
        let anchorPrefixUTF16Length: Int
        let anchorPrefixText: String
        let originalRawSpan: String // e.g. "权衡" or "?对齐一下"
        let candidatePhrases: [String]
    }

    /// Keeps Scene 2 (`搭配纠偏`) card pinned while the user manually backspaces a Chinglish phrase
    /// and types the idiomatic replacement themselves.
    private struct PendingCollocationChallenge {
        let scaffold: InlineCollocationScaffold
        let anchorPrefixUTF16Length: Int
        let anchorPrefixText: String
        let originalMatchedText: String
        let expectedReplacement: String
        let errorTag: String
    }

    private var pendingVocabChallenge: PendingVocabChallenge?
    private var pendingCollocationChallenge: PendingCollocationChallenge?
    private var lastReviewedSentenceSignature: String?

    private static let modeDefaultsKey = "SentenceCoach.coachMode"
    private static let globalEnabledKey = "SentenceCoach.globalMonitoringEnabled"
    private static let fieldMarkerKey = "SentenceCoach.showsFieldMarker"
    public static let mixedLanguagePauseSeconds: TimeInterval = 0.36
    public static let pureChineseDraftPauseSeconds: TimeInterval = 0.95
    public static let externalChinesePreviewPauseSeconds: TimeInterval = 1.6
    public static let sentencePauseSeconds: TimeInterval = 1.0

    public init(
        engineRouter: CoachEngineRouter? = nil,
        ledgerStore: LearningLedgerStore? = nil,
        overlayController: CoachOverlayPanelController? = nil,
        shadowController: ShadowTypingController? = nil,
        eventTapMonitor: GlobalEventTapMonitor? = nil
    ) {
        if let raw = UserDefaults.standard.string(forKey: Self.modeDefaultsKey),
           let savedMode = CoachMode(rawValue: raw) {
            self.mode = savedMode
        } else {
            self.mode = .practice
        }

        if UserDefaults.standard.object(forKey: Self.globalEnabledKey) != nil {
            self.isGlobalMonitoringEnabled = UserDefaults.standard.bool(forKey: Self.globalEnabledKey)
        } else {
            self.isGlobalMonitoringEnabled = true
        }

        self.showsFieldMarker = UserDefaults.standard.object(forKey: Self.fieldMarkerKey) as? Bool ?? true
        let resolvedRouter = engineRouter ?? CoachEngineRouter()
        let resolvedLedger = ledgerStore ?? LearningLedgerStore()
        let resolvedOverlay = overlayController ?? CoachOverlayPanelController()
        let resolvedShadow = shadowController ?? ShadowTypingController()
        let resolvedTap = eventTapMonitor ?? GlobalEventTapMonitor()

        self.engineRouter = resolvedRouter
        self.ledgerStore = resolvedLedger
        self.overlayController = resolvedOverlay
        self.shadowController = resolvedShadow
        self.eventTapMonitor = resolvedTap
        self.isAccessibilityTrusted = GlobalAccessibilityBridge.isAccessibilityTrusted

        wireOverlayCallbacks()
        wireExternalEventTap()

        resolvedRouter.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        resolvedLedger.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        resolvedOverlay.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    public func start() {
        refreshAccessibilityTrust()
        engineRouter.prewarmBackground()

        // Schedule permission polling on `.common` run-loop mode so it continues firing
        // even while the Menu Bar NSPopover or a modal menu is open.
        permissionPollTimer?.invalidate()
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAccessibilityTrust()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        permissionPollTimer = timer

        removePermissionObservers()
        let becomeActive = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAccessibilityTrust()
            }
        }
        let resignActive = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let practiceID = self.practiceSurface?.surfaceIdentifier else { return }
                self.handleSurfaceDeactivated(surfaceID: practiceID)
            }
        }
        let appActivated = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let activatedApp = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.handleWorkspaceAppActivated(activatedApp)
                self.refreshAccessibilityTrust()
            }
        }
        permissionObservers = [becomeActive, resignActive, appActivated]
    }

    public func stop() {
        dismissReading()
        fieldMarker.show(in: nil)
        shadowController.reset()
        permissionPollTimer?.invalidate()
        permissionPollTimer = nil
        removePermissionObservers()
        mixedPauseWorkItem?.cancel()
        mixedPauseWorkItem = nil
        sentencePauseWorkItem?.cancel()
        sentencePauseWorkItem = nil
        pendingTimerOwnerSurfaceID = nil
        externalPollWorkItem?.cancel()
        externalPollWorkItem = nil
        externalSettlePollWorkItem?.cancel()
        externalSettlePollWorkItem = nil
        activeInferenceTask?.cancel()
        activeInferenceTask = nil
        activeInferenceOwnerSurfaceID = nil
        shadowOwnerSurfaceID = nil
        engineRouter.shutdown()
        eventTapMonitor.stop()
        isEventTapActive = false
        hideHUD()
    }

    private func removePermissionObservers() {
        for observer in permissionObservers {
            NotificationCenter.default.removeObserver(observer)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        permissionObservers.removeAll()
    }

    private var grantPanel: AccessibilityGrantPanel?

    public func refreshAccessibilityTrust() {
        let trusted = GlobalAccessibilityBridge.isAccessibilityTrusted
        if trusted, let grantPanel {
            grantPanel.orderOut(nil)
            self.grantPanel = nil
        } else if let grantPanel, grantPanel.isVisible {
            grantPanel.reposition()
        }
        if trusted != isAccessibilityTrusted {
            isAccessibilityTrusted = trusted
        }
        configureExternalMonitoring()
    }

    public func requestAccessibilityPermission() {
        let applicationURL = Bundle.main.bundleURL
        if applicationURL.pathExtension.lowercased() == "app", !GlobalAccessibilityBridge.isAccessibilityTrusted {
            if grantPanel == nil { grantPanel = AccessibilityGrantPanel(applicationURL: applicationURL) }
            grantPanel?.present()
        }
        GlobalAccessibilityBridge.openAccessibilitySettings()
        refreshAccessibilityTrust()
    }

    private func configureExternalMonitoring() {
        if isGlobalMonitoringEnabled && isAccessibilityTrusted {
            eventTapMonitor.ensureTapEnabledIfPermitted()
        } else {
            eventTapMonitor.stop()
            GlobalAccessibilityBridge.resetFocusSearch()
            discardExternalSurface()
        }
        let running = eventTapMonitor.isRunning
        if isEventTapActive != running {
            isEventTapActive = running
        }
        refreshFieldMarker()
    }

    func refreshFieldMarker() {
        guard showsFieldMarker else { fieldMarker.show(in: nil); return }
        if NSApp?.isActive == true {
            fieldMarker.show(in: practiceSurface?.focusedEditorFrame)
        } else if isGlobalMonitoringEnabled && isAccessibilityTrusted && isEventTapActive {
            fieldMarker.show(in: GlobalAccessibilityBridge.focusedEditorFrame(ignoringBundleID: Bundle.main.bundleIdentifier))
        } else {
            fieldMarker.show(in: nil)
        }
    }

    private weak var quickComposerSurface: CoachTextSurface?

    private var currentActiveSurface: CoachTextSurface? {
        if NSApp?.isActive == true {
            if let quickComposerSurface { return quickComposerSurface }
            if let practiceSurface { return practiceSurface }
        }
        return externalSurface
    }

    public func activateSurface(_ surface: CoachTextSurface) {
        self.quickComposerSurface = surface
        self.activeSurfaceLabel = surface.surfaceDisplayName
    }

    public func attachPracticeSurface(_ surface: CoachTextSurface) {
        self.practiceSurface = surface
        self.activeSurfaceLabel = surface.surfaceDisplayName
    }

    public func handlePracticeTextChanged() {
        guard !isApplyingProgrammaticEdit, let surface = practiceSurface else { return }
        activeSurfaceLabel = surface.surfaceDisplayName
        evaluateLiveEditing(on: surface)
    }

    private func presentHUD(
        _ state: CoachHUDSceneState,
        for surface: CoachTextSurface,
        autoDismissAfter: TimeInterval? = nil
    ) {
        if surface.isIMEComposing() {
            hideHUD()
            return
        }
        hudOwnerSurfaceID = surface.surfaceIdentifier
        overlayController.present(
            state,
            atCaretRect: surface.caretScreenRect(),
            clampingBounds: surface.clampingScreenBounds(),
            autoDismissAfter: autoDismissAfter
        )
    }

    private func hideHUD() {
        hudOwnerSurfaceID = nil
        overlayController.hide()
    }

    /// Immediately dismisses any HUD, pending pause timers, in-flight inference, or Shadow Typing
    /// session owned by `surfaceID` when its window loses key/main focus, closes, miniaturizes,
    /// or the user switches to another application.
    public func handleSurfaceDeactivated(surfaceID: String) {
        if quickComposerSurface?.surfaceIdentifier == surfaceID {
            quickComposerSurface = nil
        }
        let ownsTimers = pendingTimerOwnerSurfaceID == surfaceID || hudOwnerSurfaceID == surfaceID
        if ownsTimers {
            mixedPauseWorkItem?.cancel()
            mixedPauseWorkItem = nil
            sentencePauseWorkItem?.cancel()
            sentencePauseWorkItem = nil
            if pendingTimerOwnerSurfaceID == surfaceID {
                pendingTimerOwnerSurfaceID = nil
            }
        }

        let ownsInference = activeInferenceOwnerSurfaceID == surfaceID || hudOwnerSurfaceID == surfaceID
        if ownsInference {
            if activeInferenceTask != nil || isInferring {
                activeInferenceTask?.cancel()
                activeInferenceTask = nil
                engineRouter.cancelInFlight()
                isInferring = false
                generationSequence &+= 1
            }
            if activeInferenceOwnerSurfaceID == surfaceID {
                activeInferenceOwnerSurfaceID = nil
            }
        }

        if shadowController.isActive && (shadowOwnerSurfaceID == surfaceID || hudOwnerSurfaceID == surfaceID) {
            // An app switch must not change the input source of the new frontmost editor.
            shadowController.forgetInputSource()
            if let practice = practiceSurface, practice.surfaceIdentifier == surfaceID,
               let cancelled = shadowController.cancel() {
                isApplyingProgrammaticEdit = true
                let currentFullLen = (practice.fullText() as NSString).length
                let safeLoc = min(cancelled.anchorLocationUTF16, currentFullLen)
                let safeLen = min(cancelled.currentTypedUTF16Length, max(0, currentFullLen - safeLoc))
                practice.replaceCharacters(in: NSRange(location: safeLoc, length: safeLen), with: cancelled.restoredSentence)
                practice.setInlineGhostHint(nil)
                isApplyingProgrammaticEdit = false
            } else {
                // Never synthesize keystrokes into an external app after focus has already left it.
                shadowController.reset()
            }
            shadowOwnerSurfaceID = nil
        }

        if hudOwnerSurfaceID == surfaceID {
            pendingVocabChallenge = nil
            pendingCollocationChallenge = nil
            hideHUD()
        }
    }

    /// Immediately hides any active HUD and cancels pending pause timers & in-flight inference the
    /// instant macOS Pinyin/CJK IME composition starts (`hasMarkedText() == true`) so our floating
    /// card never overlaps the system IME candidate box.
    public func handleIMECompositionStarted(on surface: CoachTextSurface? = nil) {
        mixedPauseWorkItem?.cancel()
        mixedPauseWorkItem = nil
        sentencePauseWorkItem?.cancel()
        sentencePauseWorkItem = nil
        pendingTimerOwnerSurfaceID = nil

        if activeInferenceTask != nil || isInferring {
            activeInferenceTask?.cancel()
            activeInferenceTask = nil
            engineRouter.cancelInFlight()
            isInferring = false
            generationSequence &+= 1
        }
        activeInferenceOwnerSurfaceID = nil

        surface?.setInlineGhostHint(nil)
        hideHUD()
    }

    private func handleWorkspaceAppActivated(_ activatedApp: NSRunningApplication?) {
        dismissReading()
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let activatedPID = activatedApp?.processIdentifier
        let activatedBundle = activatedApp?.bundleIdentifier ?? ""

        if activatedPID != ownPID, let practiceID = practiceSurface?.surfaceIdentifier {
            handleSurfaceDeactivated(surfaceID: practiceID)
        }

        GlobalAccessibilityBridge.resetFocusSearch()
        lastReviewedSentenceSignature = nil
        let activatedExternalID = activatedPID.map { "external:\(activatedBundle):\($0)" }
        let candidateExternalOwners = Set(
            [hudOwnerSurfaceID, activeInferenceOwnerSurfaceID, pendingTimerOwnerSurfaceID, shadowOwnerSurfaceID, externalSurface?.surfaceIdentifier]
                .compactMap { $0 }
                .filter { $0.hasPrefix("external:") }
        )
        for ownerID in candidateExternalOwners where ownerID != activatedExternalID {
            externalPollWorkItem?.cancel()
            externalPollWorkItem = nil
            externalSettlePollWorkItem?.cancel()
            externalSettlePollWorkItem = nil
            handleSurfaceDeactivated(surfaceID: ownerID)
            if externalSurface?.surfaceIdentifier == ownerID { externalSurface = nil }
        }
    }

    public func clearEditorAndDismiss() {
        mixedPauseWorkItem?.cancel()
        mixedPauseWorkItem = nil
        sentencePauseWorkItem?.cancel()
        sentencePauseWorkItem = nil
        pendingTimerOwnerSurfaceID = nil
        activeInferenceTask?.cancel()
        activeInferenceTask = nil
        activeInferenceOwnerSurfaceID = nil
        engineRouter.cancelInFlight()
        isInferring = false
        shadowController.reset()
        shadowOwnerSurfaceID = nil
        pendingVocabChallenge = nil
        pendingCollocationChallenge = nil
        lastReviewedSentenceSignature = nil

        if let surface = practiceSurface {
            isApplyingProgrammaticEdit = true
            let fullLen = (surface.fullText() as NSString).length
            surface.replaceCharacters(in: NSRange(location: 0, length: fullLen), with: "")
            surface.setInlineGhostHint(nil)
            isApplyingProgrammaticEdit = false
        }
        hideHUD()
    }

    // MARK: - Core Intent Evaluation Pipeline (Scenes 1, 2, 3)

    public func evaluateLiveEditing(on surface: CoachTextSurface) {
        if surface.isIMEComposing() {
            handleIMECompositionStarted(on: surface)
            return
        }

        if shadowController.isActive {
            updateShadowProgress(on: surface)
            return
        }

        mixedPauseWorkItem?.cancel()
        mixedPauseWorkItem = nil
        sentencePauseWorkItem?.cancel()
        sentencePauseWorkItem = nil
        pendingTimerOwnerSurfaceID = nil
        if activeInferenceTask != nil {
            activeInferenceTask?.cancel()
            engineRouter.cancelInFlight()
            activeInferenceTask = nil
        }
        activeInferenceOwnerSurfaceID = nil
        isInferring = false
        generationSequence &+= 1

        let full = surface.fullText()
        let nsFull = full as NSString
        let sel = surface.selectedRangeUTF16()
        guard sel.length == 0, sel.location >= 0, sel.location <= nsFull.length else {
            surface.setInlineGhostHint(nil)
            hideHUD()
            return
        }

        let preceding = nsFull.substring(to: sel.location)

        if let draft = detectDraft(in: full, caret: sel.location, on: surface) {
            scheduleDraft(draft, on: surface)
            return
        }
        if surface.usesChineseInput {
            // Under a Chinese IME, a single space-free ASCII word (e.g. "woxiang") may still be
            // uncommitted pinyin. Once the line contains spaces or English sentence punctuation,
            // treat it as committed English typed in Chinese IME's English mode so coaching works.
            let activeLine = preceding.split(whereSeparator: \.isNewline).last.map(String.init) ?? preceding
            let trimmedLine = activeLine.trimmingCharacters(in: .whitespaces)
            let looksLikeUncommittedPinyin = !trimmedLine.contains(" ")
                && !trimmedLine.contains("\t")
                && trimmedLine.rangeOfCharacter(from: CharacterSet(charactersIn: ".!?")) == nil
            if looksLikeUncommittedPinyin {
                hideHUD()
                surface.setInlineGhostHint(nil)
                return
            }
        }

        // 1. Check active Manual Self-Fix flows FIRST (keeps card pinned during Chinese/Chinglish backspace & retype!)
        if handleActiveManualVocabSelfFix(precedingText: preceding, caretUTF16: sel.location, on: surface) {
            return
        }
        if handleActiveManualCollocationSelfFix(precedingText: preceding, caretUTF16: sel.location, on: surface) {
            return
        }

        if preceding.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            surface.setInlineGhostHint(nil)
            lastReviewedSentenceSignature = nil
            hideHUD()
            return
        }

        // 2. Immediate pass (Scene 3 sentence-end punctuation `. ? ! 。 ？ ！` OR Scene 2 real-time collocation scaffold)
        if let immediateIntent = WritingIntentDetector.detect(
            precedingText: preceding,
            isPausedForMixedLanguage: false,
            forceSentenceReview: false,
            allowPureChineseDraft: false
        ) {
            switch immediateIntent {
            case .sentenceEnd(let sentence, let sentenceRange):
                surface.setInlineGhostHint(nil)
                let sig = "\(sentenceRange.location):\(sentence)"
                if lastReviewedSentenceSignature != sig {
                    lastReviewedSentenceSignature = sig
                    triggerSentenceReview(sentence: sentence, rangeUTF16: sentenceRange, on: surface)
                }
                return

            case .inlineCollocation(let scaffold):
                lastReviewedSentenceSignature = nil
                presentInlineCollocation(scaffold, on: surface)
                scheduleMixedLanguagePauseCheck(on: surface, precedingSnapshot: preceding)
                return

            case .mixedLanguage:
                break
            }
        } else {
            surface.setInlineGhostHint(nil)
            if case .toast = overlayController.hudState {
                // Allow brief encouragement pill to finish its auto-fade
            } else {
                hideHUD()
            }
        }

        // 3. Schedule pause-triggered Scene 1 (Mixed Chinese-English @ 0.36s, or Pure-Chinese Practice draft @ 0.95s)
        //    OR pause-triggered Scene 3 (Unpunctuated English sentence >= 3 words @ 1.0s).
        if !scheduleMixedLanguagePauseCheck(on: surface, precedingSnapshot: preceding) {
            scheduleSentencePauseCheck(on: surface, precedingSnapshot: preceding)
        }
    }

    private func scheduleDraft(_ draft: BilingualDraft, on surface: CoachTextSurface) {
        pendingVocabChallenge = nil
        pendingCollocationChallenge = nil
        surface.setInlineGhostHint(nil)
        hideHUD()
        let sequence = generationSequence
        activeInferenceOwnerSurfaceID = surface.surfaceIdentifier
        isInferring = true
        activeInferenceTask = Task { @MainActor [weak self, weak surface] in
            guard let self, let surface else { return }
            defer {
                if generationSequence == sequence {
                    isInferring = false
                    activeInferenceOwnerSurfaceID = nil
                    activeInferenceTask = nil
                }
            }
            do {
                let delaySeconds: TimeInterval
                if draft.kind == .pinyin {
                    delaySeconds = 0.42
                } else if surface is ExternalAccessibilityTextSurface {
                    delaySeconds = Self.externalChinesePreviewPauseSeconds
                } else {
                    delaySeconds = Self.pureChineseDraftPauseSeconds
                }
                try await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
                let state: CoachHUDSceneState
                if draft.kind == .pinyin, let word = ContextualBilingualLexicon.knownPinyin(draft.source),
                   var scaffold = ContextualBilingualLexicon.matchHighConfidenceScaffold(contextBefore: draft.before,
                       chineseWord: word, contextAfter: draft.after, replaceRangeUTF16: draft.range) {
                    scaffold.chineseTarget = draft.source
                    scaffold.microTipZh = "「\(word)」· " + scaffold.microTipZh
                    state = .mixedLanguage(scaffold: scaffold, mode: mode)
                } else {
                    let result = try await engineRouter.renderDraft(draft)
                    let english = result.english
                    if draft.kind == .sentence {
                        state = .translation(source: draft.source, english: english, range: draft.range)
                    } else {
                        let option = VocabularyPhraseOption(phrase: english, registerTag: "语境译法", collocationSlot: "", exampleSentence: "")
                        let scaffold = VocabularyScaffold(chineseTarget: draft.source, contextBefore: draft.before,
                            replaceRangeUTF16: draft.range, options: [option], microTipZh: result.chinese.map { "拼音释义：\($0)" } ?? "Tab 填入译法")
                        state = .mixedLanguage(scaffold: scaffold, mode: mode)
                    }
                }
                try Task.checkCancellation()
                guard sequence == generationSequence, !surface.isIMEComposing(),
                      currentDraft(on: surface) == draft else { return }
                presentHUD(state, for: surface)
            } catch {
                guard !Task.isCancelled, sequence == generationSequence, currentDraft(on: surface) == draft else { return }
                presentHUD(.toast(icon: "💬", message: "暂未获得译文，请检查模型设置", isSuccess: false),
                           for: surface, autoDismissAfter: 2)
            }
        }
    }

    private func detectDraft(in full: String, caret: Int, on surface: CoachTextSurface) -> BilingualDraft? {
        let isExternal = surface is ExternalAccessibilityTextSurface
        guard let draft = BilingualDraft.detect(
            in: full,
            caret: caret,
            chineseInput: surface.usesChineseInput,
            suppressLongChineseDocument: isExternal
        ) else {
            return nil
        }
        if draft.kind == .sentence && isExternal {
            guard externalChinesePreviewEnabled, draft.source.count <= 100 else {
                return nil
            }
        }
        return draft
    }

    private func currentDraft(on surface: CoachTextSurface) -> BilingualDraft? {
        let selection = surface.selectedRangeUTF16()
        guard selection.length == 0 else { return nil }
        return detectDraft(in: surface.fullText(), caret: selection.location, on: surface)
    }

    // MARK: - Manual Backspace Self-Fix State Machines (Bug #1 Fix)

    private func handleActiveManualVocabSelfFix(
        precedingText: String,
        caretUTF16: Int,
        on surface: CoachTextSurface
    ) -> Bool {
        guard let challenge = pendingVocabChallenge else { return false }
        let nsPreceding = precedingText as NSString

        // If user deleted further left than the prefix before the Chinese word, cancel challenge cleanly
        guard caretUTF16 >= challenge.anchorPrefixUTF16Length,
              nsPreceding.substring(to: challenge.anchorPrefixUTF16Length) == challenge.anchorPrefixText
        else {
            pendingVocabChallenge = nil
            return false
        }

        let tailAfterAnchor = nsPreceding.substring(from: challenge.anchorPrefixUTF16Length)
        if tailAfterAnchor.contains("\n") || tailAfterAnchor.contains("\r") {
            pendingVocabChallenge = nil
            return false
        }

        // Case A: User is backspacing the Chinese span (e.g. "权衡" -> "权" -> "")
        // Keep the original card pinned and DO NOT re-run LLM on partial Chinese character "权"!
        if tailAfterAnchor.isEmpty
            || (challenge.originalRawSpan.hasPrefix(tailAfterAnchor) && tailAfterAnchor != challenge.originalRawSpan) {
            presentHUD(
                .mixedLanguage(scaffold: challenge.scaffold, mode: mode),
                for: surface
            )
            return true
        }

        // If exact original Chinese word is still untouched, let normal editing proceed
        if tailAfterAnchor == challenge.originalRawSpan {
            return false
        }

        // Case B: User deleted the Chinese word and is now typing English characters
        if !WritingIntentDetector.containsChineseCharacters(tailAfterAnchor) {
            let trimmedTyped = tailAfterAnchor.trimmingCharacters(in: .whitespaces)
            let lowerTyped = trimmedTyped.lowercased()

            // Check if typed English matches one of the suggested phrases!
            if !lowerTyped.isEmpty,
               let matched = challenge.candidatePhrases.first(where: { $0.lowercased() == lowerTyped }) {
                pendingVocabChallenge = nil
                surface.setInlineGhostHint(nil)
                ledgerStore.recordManualSelfFix()
                presentHUD(
                    .toast(icon: "🎉", message: "好样的！亲手写出了地道搭配「\(matched)」(自主纠偏 +1)", isSuccess: true),
                    for: surface,
                    autoDismissAfter: 2.0
                )
                return true
            }

            // While user is mid-way typing a prefix of any candidate phrase (e.g. "w", "wei", "weigh", "weigh "),
            // keep the vocabulary scaffold card pinned on screen so they can keep reading it!
            if challenge.candidatePhrases.contains(where: { $0.lowercased().hasPrefix(lowerTyped) }) {
                presentHUD(
                    .mixedLanguage(scaffold: challenge.scaffold, mode: mode),
                    for: surface
                )
                return true
            }
        }

        // User typed something else beyond the candidate phrases — release challenge and proceed normally
        pendingVocabChallenge = nil
        return false
    }

    private func handleActiveManualCollocationSelfFix(
        precedingText: String,
        caretUTF16: Int,
        on surface: CoachTextSurface
    ) -> Bool {
        guard let challenge = pendingCollocationChallenge else { return false }
        let nsPreceding = precedingText as NSString

        guard caretUTF16 >= challenge.anchorPrefixUTF16Length,
              nsPreceding.substring(to: challenge.anchorPrefixUTF16Length) == challenge.anchorPrefixText
        else {
            pendingCollocationChallenge = nil
            return false
        }

        let tail = nsPreceding.substring(from: challenge.anchorPrefixUTF16Length)
        if tail.contains("\n") || tail.contains("\r") {
            pendingCollocationChallenge = nil
            return false
        }

        // User is backspacing the Chinglish span (e.g. "see" -> "se" -> "s" -> "")
        if tail.isEmpty || (challenge.originalMatchedText.hasPrefix(tail) && tail != challenge.originalMatchedText) {
            presentHUD(
                .inlineCollocation(scaffold: challenge.scaffold, mode: mode),
                for: surface
            )
            return true
        }

        if tail == challenge.originalMatchedText {
            return false
        }

        let lowerTail = tail.trimmingCharacters(in: .whitespaces).lowercased()
        let lowerExpected = challenge.expectedReplacement.trimmingCharacters(in: .whitespaces).lowercased()

        if !lowerExpected.isEmpty && lowerTail == lowerExpected {
            pendingCollocationChallenge = nil
            surface.setInlineGhostHint(nil)
            ledgerStore.recordManualSelfFix()
            presentHUD(
                .toast(icon: "🌱", message: "自主纠偏成功！已掌握「\(challenge.expectedReplacement)」(自主纠偏 +1)", isSuccess: true),
                for: surface,
                autoDismissAfter: 2.0
            )
            return true
        }

        if !lowerExpected.isEmpty && lowerExpected.hasPrefix(lowerTail) {
            presentHUD(
                .inlineCollocation(scaffold: challenge.scaffold, mode: mode),
                for: surface
            )
            return true
        }

        pendingCollocationChallenge = nil
        return false
    }

    @discardableResult
    private func scheduleMixedLanguagePauseCheck(on surface: CoachTextSurface, precedingSnapshot: String) -> Bool {
        mixedPauseWorkItem?.cancel()
        mixedPauseWorkItem = nil

        guard !surface.isIMEComposing() else {
            return false
        }

        let hasStandardMixed = WritingIntentDetector.detectMixedLanguage(
            in: precedingSnapshot,
            allowPureChineseDraft: false
        ) != nil
        let allowPureDraft = surface.allowsPureChineseDrafting
        let hasPureChineseDraft = !hasStandardMixed
            && allowPureDraft
            && WritingIntentDetector.detectMixedLanguage(in: precedingSnapshot, allowPureChineseDraft: true) != nil

        guard hasStandardMixed || hasPureChineseDraft else {
            return false
        }

        let delay = hasStandardMixed ? Self.mixedLanguagePauseSeconds : Self.pureChineseDraftPauseSeconds
        let usePureDraft = hasPureChineseDraft
        pendingTimerOwnerSurfaceID = surface.surfaceIdentifier

        let item = DispatchWorkItem { [weak self, weak surface] in
            guard let self else { return }
            self.mixedPauseWorkItem = nil
            if self.sentencePauseWorkItem == nil {
                self.pendingTimerOwnerSurfaceID = nil
            }
            guard let surface, !self.shadowController.isActive, !surface.isIMEComposing() else { return }
            let full = surface.fullText() as NSString
            let sel = surface.selectedRangeUTF16()
            guard sel.length == 0, sel.location <= full.length else { return }
            let preceding = full.substring(to: sel.location)
            if case .mixedLanguage(let contextBefore, let chineseWord, let contextAfter, let replaceRange, _) =
                WritingIntentDetector.detectMixedLanguage(in: preceding, allowPureChineseDraft: usePureDraft) {
                self.triggerMixedLanguageScaffold(
                    contextBefore: contextBefore,
                    chineseWord: chineseWord,
                    contextAfter: contextAfter,
                    replaceRangeUTF16: replaceRange,
                    on: surface
                )
            }
        }
        mixedPauseWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return true
    }

    private func scheduleSentencePauseCheck(on surface: CoachTextSurface, precedingSnapshot: String) {
        sentencePauseWorkItem?.cancel()
        sentencePauseWorkItem = nil

        guard !surface.isIMEComposing() else {
            return
        }

        guard case .sentenceEnd(let candidateSentence, let candidateRange) =
            WritingIntentDetector.detectPausedSentence(in: precedingSnapshot)
        else {
            return
        }
        let candidateSig = "\(candidateRange.location):\(candidateSentence)"
        guard lastReviewedSentenceSignature != candidateSig else {
            return
        }

        pendingTimerOwnerSurfaceID = surface.surfaceIdentifier
        let item = DispatchWorkItem { [weak self, weak surface] in
            guard let self else { return }
            self.sentencePauseWorkItem = nil
            if self.mixedPauseWorkItem == nil {
                self.pendingTimerOwnerSurfaceID = nil
            }
            guard let surface,
                  !self.shadowController.isActive,
                  !self.isInferring,
                  !surface.isIMEComposing()
            else {
                return
            }
            // Don't clobber an active non-toast HUD (e.g. inline collocation or vocab scaffold)
            if self.overlayController.isVisible {
                if case .toast = self.overlayController.hudState {
                    // toast can be replaced cleanly by sentence review
                } else {
                    return
                }
            }
            let full = surface.fullText() as NSString
            let sel = surface.selectedRangeUTF16()
            guard sel.length == 0, sel.location <= full.length else { return }
            let preceding = full.substring(to: sel.location)
            if case .sentenceEnd(let sentence, let range) = WritingIntentDetector.detectPausedSentence(in: preceding) {
                let sig = "\(range.location):\(sentence)"
                if self.lastReviewedSentenceSignature != sig {
                    self.lastReviewedSentenceSignature = sig
                    self.triggerSentenceReview(sentence: sentence, rangeUTF16: range, on: surface)
                }
            }
        }
        sentencePauseWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.sentencePauseSeconds, execute: item)
    }

    // MARK: - Scene 1 Execution (Mixed Chinese-English Rescue)

    private func triggerMixedLanguageScaffold(
        contextBefore: String,
        chineseWord: String,
        contextAfter: String,
        replaceRangeUTF16: NSRange,
        on surface: CoachTextSurface
    ) {
        guard !surface.isIMEComposing() else {
            hideHUD()
            return
        }
        mixedPauseWorkItem?.cancel()
        mixedPauseWorkItem = nil
        sentencePauseWorkItem?.cancel()
        sentencePauseWorkItem = nil
        pendingTimerOwnerSurfaceID = nil
        activeInferenceTask?.cancel()
        engineRouter.cancelInFlight()
        generationSequence &+= 1
        let seq = generationSequence
        isInferring = true
        activeInferenceOwnerSurfaceID = surface.surfaceIdentifier

        surface.setInlineGhostHint(nil)
        presentHUD(
            .loading(message: "💡 正在构思「\(chineseWord)」的地道英文搭配…"),
            for: surface
        )

        activeInferenceTask = Task { @MainActor [weak self, weak surface] in
            guard let self else { return }
            let scaffold = await self.engineRouter.generateVocabularyScaffold(
                contextBefore: contextBefore,
                chineseWord: chineseWord,
                contextAfter: contextAfter,
                replaceRangeUTF16: replaceRangeUTF16
            )
            guard !Task.isCancelled, self.generationSequence == seq, let surface, !surface.isIMEComposing() else {
                self.isInferring = false
                if self.generationSequence == seq {
                    self.activeInferenceOwnerSurfaceID = nil
                }
                return
            }
            self.isInferring = false
            self.activeInferenceOwnerSurfaceID = nil

            let currentFullNS = surface.fullText() as NSString
            if replaceRangeUTF16.location + replaceRangeUTF16.length <= currentFullNS.length {
                let anchorPrefix = currentFullNS.substring(to: replaceRangeUTF16.location)
                let rawSpan = currentFullNS.substring(with: replaceRangeUTF16)
                var candidates = scaffold.options.map { $0.phrase.trimmingCharacters(in: .whitespacesAndNewlines) }
                // Also accept base verb stem when option is phrasal (e.g. "weigh up" or "weigh")
                for opt in scaffold.options {
                    let words = opt.phrase.split(separator: " ")
                    if words.count == 2, ["up", "on", "out", "in", "for", "with"].contains(words[1].lowercased()) {
                        let stem = String(words[0])
                        if !candidates.contains(where: { $0.caseInsensitiveCompare(stem) == .orderedSame }) {
                            candidates.append(stem)
                        }
                    }
                }
                self.pendingVocabChallenge = PendingVocabChallenge(
                    scaffold: scaffold,
                    anchorPrefixUTF16Length: replaceRangeUTF16.location,
                    anchorPrefixText: anchorPrefix,
                    originalRawSpan: rawSpan,
                    candidatePhrases: candidates
                )
            }

            self.presentHUD(
                .mixedLanguage(scaffold: scaffold, mode: self.mode),
                for: surface
            )
        }
    }

    // MARK: - Scene 2 Presentation (Inline Collocation Scaffold)

    private func presentInlineCollocation(_ scaffold: InlineCollocationScaffold, on surface: CoachTextSurface) {
        let fullNS = surface.fullText() as NSString
        if !scaffold.isPureSlotHint,
           !scaffold.replacementText.isEmpty,
           scaffold.replaceRangeUTF16.location + scaffold.replaceRangeUTF16.length <= fullNS.length {
            pendingCollocationChallenge = PendingCollocationChallenge(
                scaffold: scaffold,
                anchorPrefixUTF16Length: scaffold.replaceRangeUTF16.location,
                anchorPrefixText: fullNS.substring(to: scaffold.replaceRangeUTF16.location),
                originalMatchedText: fullNS.substring(with: scaffold.replaceRangeUTF16),
                expectedReplacement: scaffold.replacementText,
                errorTag: scaffold.errorTag
            )
            surface.setInlineGhostHint("→ \(scaffold.ghostSlotHint.replacingOccurrences(of: "→ ", with: ""))")
        } else {
            surface.setInlineGhostHint(scaffold.ghostSlotHint)
        }

        presentHUD(
            .inlineCollocation(scaffold: scaffold, mode: mode),
            for: surface
        )
    }

    // MARK: - Scene 3 Execution (Sentence-End Review)

    private func triggerSentenceReview(
        sentence: String,
        rangeUTF16: NSRange,
        on surface: CoachTextSurface
    ) {
        guard !surface.isIMEComposing() else {
            hideHUD()
            return
        }
        mixedPauseWorkItem?.cancel()
        mixedPauseWorkItem = nil
        sentencePauseWorkItem?.cancel()
        sentencePauseWorkItem = nil
        pendingTimerOwnerSurfaceID = nil
        activeInferenceTask?.cancel()
        engineRouter.cancelInFlight()
        generationSequence &+= 1
        let seq = generationSequence
        isInferring = true
        activeInferenceOwnerSurfaceID = surface.surfaceIdentifier

        presentHUD(
            .loading(message: "🧠 正在本地复盘句式与地道度…"),
            for: surface
        )

        activeInferenceTask = Task { @MainActor [weak self, weak surface] in
            guard let self else { return }
            let review = await self.engineRouter.reviewSentence(
                sentence: sentence,
                sentenceRangeUTF16: rangeUTF16
            )
            guard !Task.isCancelled, self.generationSequence == seq, let surface, !surface.isIMEComposing() else {
                self.isInferring = false
                if self.generationSequence == seq {
                    self.activeInferenceOwnerSurfaceID = nil
                }
                return
            }
            self.isInferring = false
            self.activeInferenceOwnerSurfaceID = nil

            // Guard against stale async completion if user already edited or started typing a next sentence!
            let currentFullNS = surface.fullText() as NSString
            let sel = surface.selectedRangeUTF16()
            guard rangeUTF16.location + rangeUTF16.length <= currentFullNS.length,
                  currentFullNS.substring(with: rangeUTF16) == sentence
            else {
                return
            }
            // If caret moved into a new non-whitespace sentence after `rangeUTF16`, discard stale S1 HUD
            if sel.location > rangeUTF16.location + rangeUTF16.length {
                let trailingTyped = currentFullNS.substring(
                    with: NSRange(
                        location: rangeUTF16.location + rangeUTF16.length,
                        length: sel.location - (rangeUTF16.location + rangeUTF16.length)
                    )
                )
                if !trailingTyped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return
                }
            }

            self.ledgerStore.recordSentenceReview(review)

            if review.health == .natural {
                self.presentHUD(
                    .sentenceReview(review: review, diffSegments: [.unchanged(review.originalSentence)], mode: self.mode, isBookmarked: false),
                    for: surface,
                    autoDismissAfter: 1.7
                )
            } else {
                let diff = WordDiffEngine.diff(original: review.originalSentence, revised: review.minimalFix)
                let starred = self.ledgerStore.isBookmarked(originalSentence: review.originalSentence)
                self.presentHUD(
                    .sentenceReview(
                        review: review,
                        diffSegments: diff,
                        mode: self.mode,
                        isBookmarked: starred
                    ),
                    for: surface
                )
            }
        }
    }

    // MARK: - Keyboard Shortcut & Action Handling

    @discardableResult
    public func handleShortcut(_ shortcut: GlobalCoachShortcut, on explicitSurface: CoachTextSurface? = nil) -> Bool {
        if shortcut == .insertTranslation {
            switch overlayController.hudState {
            case .translation, .mixedLanguage:
                break
            default:
                return false
            }
        }
        if shortcut == .manualReview {
            return triggerManualReviewNow(on: explicitSurface)
        }

        // Refresh external AX snapshot right before applying a shortcut so Tab / Shift+Tab / 1 / 2 / Cmd+E
        // never abort on stale caret offsets or accidentally hide the HUD due to a transient AX element UUID churn.
        var activeSurface = explicitSurface
        if !shadowController.isActive,
           NSApp?.isActive != true,
           (explicitSurface == nil || explicitSurface === externalSurface),
           shouldRefreshExternalSnapshot(for: shortcut) {
            guard let fresh = refreshExternalSurfacePreservingHUD(),
                  hudOwnerSurfaceID == fresh.surfaceIdentifier else { return false }
            activeSurface = fresh
        }

        guard let surface = activeSurface ?? currentActiveSurface else { return false }

        guard !surface.isIMEComposing() else { return false }
        if shadowController.isActive {
            return handleShadowTypingInput(shortcut, on: surface)
        }

        switch overlayController.hudState {
        case .readingLookup:
            if shortcut == .escape {
                dismissReading()
                return true
            }
            return false

        case .translation(let source, let english, let range):
            guard shortcut == .insertTranslation || shortcut == .shadowType,
                  let draft = currentDraft(on: surface), draft.kind == .sentence,
                  draft.range == range, draft.source == source, !surface.isIMEComposing() else { return false }
            if shortcut == .shadowType {
                return beginShadow(original: source, target: english, range: range, tag: "整句英译", on: surface)
            }
            isApplyingProgrammaticEdit = true
            let applied = replaceVerifiedSpan(range, with: english, on: surface)
            isApplyingProgrammaticEdit = false
            guard applied else { return false }
            hideHUD()
            return true

        case .mixedLanguage(let scaffold, _):
            let isQuestionPinyin = (scaffold.chineseTarget.hasPrefix("?") || scaffold.chineseTarget.hasPrefix("？"))
                && !WritingIntentDetector.containsChineseCharacters(scaffold.chineseTarget)
            if isQuestionPinyin, shortcut != .escape {
                guard resolveVerifiedRange(
                    preferredRange: scaffold.replaceRangeUTF16,
                    expectedSubstring: scaffold.chineseTarget,
                    in: surface.fullText()
                ) != nil else { return false }
            }
            switch shortcut {
            case .tab, .insertTranslation:
                acceptVocabularyOption(index: 0, scaffold: scaffold, on: surface)
                return true
            case .selectOption(let idx) where idx >= 0 && idx < scaffold.options.count:
                acceptVocabularyOption(index: idx, scaffold: scaffold, on: surface)
                return true
            case .escape:
                pendingVocabChallenge = nil
                hideHUD()
                return true
            default:
                return false
            }

        case .inlineCollocation(let scaffold, _):
            switch shortcut {
            case .tab:
                guard !scaffold.isPureSlotHint, !scaffold.replacementText.isEmpty else { return false }
                acceptInlineCollocation(scaffold, on: surface)
                return true
            case .escape:
                pendingCollocationChallenge = nil
                surface.setInlineGhostHint(nil)
                hideHUD()
                return true
            default:
                return false
            }

        case .sentenceReview(let review, _, _, _):
            switch shortcut {
            case .tab:
                guard review.health != .natural else {
                    hideHUD()
                    return false
                }
                acceptMinimalFix(review, on: surface)
                return true
            case .shiftTab:
                guard review.health != .natural else { return false }
                acceptNativeUpgrade(review, on: surface)
                return true
            case .shadowType:
                guard review.health != .natural else { return false }
                return startShadowTyping(for: review, on: surface)
            case .bookmark:
                toggleBookmark(for: review, on: surface)
                return true
            case .escape:
                hideHUD()
                return true
            default:
                return false
            }

        case .loading, .toast:
            if shortcut == .escape {
                activeInferenceTask?.cancel()
                activeInferenceTask = nil
                activeInferenceOwnerSurfaceID = nil
                engineRouter.cancelInFlight()
                isInferring = false
                hideHUD()
                return true
            }
            return false

        case .hidden, .shadowTyping:
            return false
        }
    }

    public func triggerManualReviewNow(on explicitSurface: CoachTextSurface? = nil) -> Bool {
        let surface: CoachTextSurface
        if NSApp?.isActive != true, explicitSurface == nil || explicitSurface === externalSurface {
            guard let fresh = refreshExternalSurfaceFromFocusedField() else { return false }
            surface = fresh
            activeSurfaceLabel = fresh.surfaceDisplayName
        } else {
            guard let active = explicitSurface ?? currentActiveSurface else { return false }
            surface = active
        }
        guard !surface.isIMEComposing() else {
            handleIMECompositionStarted(on: surface)
            return false
        }
        mixedPauseWorkItem?.cancel()
        mixedPauseWorkItem = nil
        sentencePauseWorkItem?.cancel()
        sentencePauseWorkItem = nil
        pendingTimerOwnerSurfaceID = nil

        let full = surface.fullText() as NSString
        let sel = surface.selectedRangeUTF16()
        guard sel.location <= full.length else { return false }
        let preceding = full.substring(to: sel.location)

        guard let intent = WritingIntentDetector.detect(
            precedingText: preceding,
            isPausedForMixedLanguage: true,
            forceSentenceReview: true,
            allowPureChineseDraft: surface.allowsPureChineseDrafting
        ) else {
            return false
        }

        switch intent {
        case .sentenceEnd(let sentence, let range):
            lastReviewedSentenceSignature = "\(range.location):\(sentence)"
            triggerSentenceReview(sentence: sentence, rangeUTF16: range, on: surface)
            return true
        case .mixedLanguage(let contextBefore, let chineseWord, let contextAfter, let replaceRange, _):
            triggerMixedLanguageScaffold(
                contextBefore: contextBefore,
                chineseWord: chineseWord,
                contextAfter: contextAfter,
                replaceRangeUTF16: replaceRange,
                on: surface
            )
            return true
        case .inlineCollocation(let scaffold):
            presentInlineCollocation(scaffold, on: surface)
            return true
        }
    }

    // MARK: - Acceptance & Shadow Typing Transitions

    public func acceptVocabularyOption(index: Int, scaffold: VocabularyScaffold, on surface: CoachTextSurface) {
        guard index >= 0, index < scaffold.options.count else { return }
        let chosen = scaffold.options[index]
        let fullStr = surface.fullText()
        let fullNS = fullStr as NSString

        let targetRange: NSRange
        if let verified = resolveVerifiedRange(
            preferredRange: scaffold.replaceRangeUTF16,
            expectedSubstring: scaffold.chineseTarget,
            in: fullStr
        ) {
            targetRange = verified
        } else if scaffold.replaceRangeUTF16.location <= fullNS.length {
            // User already backspaced the Chinese word and pressed Tab/1/2 at the anchor!
            let caretLoc = surface.selectedRangeUTF16().location
            let startLoc = min(scaffold.replaceRangeUTF16.location, caretLoc)
            targetRange = NSRange(location: startLoc, length: max(0, caretLoc - startLoc))
        } else {
            return
        }

        pendingVocabChallenge = nil
        isApplyingProgrammaticEdit = true
        var replacement = chosen.phrase
        if targetRange.location > 0 {
            let prevChar = fullNS.substring(with: NSRange(location: targetRange.location - 1, length: 1))
            if prevChar.range(of: #"[A-Za-z0-9]"#, options: .regularExpression) != nil && !replacement.hasPrefix(" ") {
                replacement = " " + replacement
            }
        }
        let afterLoc = targetRange.location + targetRange.length
        if afterLoc < fullNS.length {
            let nextChar = fullNS.substring(with: NSRange(location: afterLoc, length: 1))
            if nextChar.range(of: #"[A-Za-z0-9]"#, options: .regularExpression) != nil && !replacement.hasSuffix(" ") {
                replacement += " "
            }
        }
        surface.replaceCharacters(in: targetRange, with: replacement)
        surface.setInlineGhostHint(nil)
        isApplyingProgrammaticEdit = false

        presentHUD(
            .toast(icon: "💡", message: "已填入「\(chosen.phrase)」· 结构：\(chosen.collocationSlot)", isSuccess: true),
            for: surface,
            autoDismissAfter: 1.6
        )
    }

    public func acceptInlineCollocation(_ scaffold: InlineCollocationScaffold, on surface: CoachTextSurface) {
        let fullNS = surface.fullText() as NSString
        let targetRange: NSRange
        if scaffold.replaceRangeUTF16.location >= 0,
           scaffold.replaceRangeUTF16.location + scaffold.replaceRangeUTF16.length <= fullNS.length {
            targetRange = scaffold.replaceRangeUTF16
        } else if let verified = resolveVerifiedRange(
            preferredRange: scaffold.replaceRangeUTF16,
            expectedSubstring: scaffold.matchedText,
            in: surface.fullText()
        ) {
            targetRange = verified
        } else {
            return
        }

        pendingCollocationChallenge = nil
        isApplyingProgrammaticEdit = true
        surface.replaceCharacters(in: targetRange, with: scaffold.replacementText)
        surface.setInlineGhostHint(nil)
        isApplyingProgrammaticEdit = false

        presentHUD(
            .toast(icon: "⚡", message: "已纠偏为「\(scaffold.replacementText)」· \(scaffold.reasonZh)", isSuccess: true),
            for: surface,
            autoDismissAfter: 1.5
        )
    }

    public func acceptMinimalFix(_ review: SentenceReview, on surface: CoachTextSurface) {
        guard let targetRange = resolveVerifiedRange(
            preferredRange: review.sentenceRangeUTF16,
            expectedSubstring: review.originalSentence,
            in: surface.fullText()
        ), targetRange.length > 0 else {
            return
        }
        isApplyingProgrammaticEdit = true
        surface.replaceCharacters(in: targetRange, with: review.minimalFix)
        surface.setInlineGhostHint(nil)
        isApplyingProgrammaticEdit = false
        lastReviewedSentenceSignature = "\(targetRange.location):\(review.minimalFix)"

        presentHUD(
            .toast(icon: "✅", message: "已替换为修正版 · \(review.reasonZh)", isSuccess: true),
            for: surface,
            autoDismissAfter: 1.5
        )
    }

    public func acceptNativeUpgrade(_ review: SentenceReview, on surface: CoachTextSurface) {
        guard let targetRange = resolveVerifiedRange(
            preferredRange: review.sentenceRangeUTF16,
            expectedSubstring: review.originalSentence,
            in: surface.fullText()
        ), targetRange.length > 0 else {
            return
        }
        let upgraded = review.nativeUpgrade.isEmpty ? review.minimalFix : review.nativeUpgrade
        isApplyingProgrammaticEdit = true
        surface.replaceCharacters(in: targetRange, with: upgraded)
        surface.setInlineGhostHint(nil)
        isApplyingProgrammaticEdit = false
        lastReviewedSentenceSignature = "\(targetRange.location):\(upgraded)"

        presentHUD(
            .toast(icon: "✨", message: "已替换为母语地道表达 · \(review.reasonZh)", isSuccess: true),
            for: surface,
            autoDismissAfter: 1.5
        )
    }

    @discardableResult
    public func startShadowTyping(for review: SentenceReview, on surface: CoachTextSurface) -> Bool {
        let targetSentence = review.nativeUpgrade.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? review.minimalFix
            : review.nativeUpgrade
        guard let targetRange = resolveVerifiedRange(
            preferredRange: review.sentenceRangeUTF16,
            expectedSubstring: review.originalSentence,
            in: surface.fullText()
        ), targetRange.length > 0 else {
            return false
        }

        return beginShadow(original: review.originalSentence, target: targetSentence, range: targetRange,
                           tag: review.errorTag, on: surface)
    }

    private func replaceVerifiedSpan(_ range: NSRange, with text: String, on surface: CoachTextSurface) -> Bool {
        if let external = surface as? ExternalAccessibilityTextSurface {
            return external.replaceVerifiedSpan(range, with: text)
        }
        surface.replaceCharacters(in: range, with: text)
        return true
    }

    private func beginShadow(original: String, target: String, range targetRange: NSRange, tag: String?, on surface: CoachTextSurface) -> Bool {
        let doc = surface.fullText() as NSString
        guard NSMaxRange(targetRange) <= doc.length, doc.substring(with: targetRange) == original,
              !target.isEmpty else { return false }
        // Where AX supports selection, the first native keystroke replaces the original.
        let selected = (surface as? ExternalAccessibilityTextSurface)?.selectForNativeTyping(targetRange) ?? false
        if !selected {
            isApplyingProgrammaticEdit = true
            let applied = replaceVerifiedSpan(targetRange, with: "", on: surface)
            isApplyingProgrammaticEdit = false
            guard applied else { return false }
        }

        shadowOwnerSurfaceID = surface.surfaceIdentifier
        shadowController.start(
            originalSentence: original,
            targetSentence: target,
            sentenceRangeUTF16: NSRange(location: targetRange.location, length: 0),
            errorTag: tag, prefix: doc.substring(to: targetRange.location), suffix: doc.substring(from: NSMaxRange(targetRange))
        )
        if surface.usesChineseInput { shadowController.switchToEnglishForPractice() }
        surface.setInlineGhostHint(shadowController.remainingGhostText)
        presentHUD(
            .shadowTyping(
                originalSentence: original,
                typedText: "",
                remainingGhostText: shadowController.remainingGhostText,
                progress: 0,
                mismatchExpected: nil
            ),
            for: surface
        )
        return true
    }

    public func toggleBookmark(for review: SentenceReview, on surface: CoachTextSurface) {
        let starred = ledgerStore.toggleBookmark(from: review)
        let diff = WordDiffEngine.diff(original: review.originalSentence, revised: review.minimalFix)
        presentHUD(
            .sentenceReview(
                review: review,
                diffSegments: diff,
                mode: mode,
                isBookmarked: starred
            ),
            for: surface
        )
    }

    private func handleShadowTypingInput(_ shortcut: GlobalCoachShortcut, on surface: CoachTextSurface) -> Bool {
        switch shortcut {
        case .escape:
            if surface is ExternalAccessibilityTextSurface {
                guard let fresh = refreshExternalSurfaceFromFocusedField(), fresh === surface,
                      !fresh.isIMEComposing(), shadowController.isActive else { return false }
            }
            updateShadowProgress(on: surface)
            guard let range = shadowController.editedRange(in: surface.fullText()) else { return false }
            let original = shadowController.originalSentence
            let doc = surface.fullText() as NSString
            if doc.substring(with: range) != original {
                isApplyingProgrammaticEdit = true
                let applied = replaceVerifiedSpan(range, with: original, on: surface)
                isApplyingProgrammaticEdit = false
                guard applied else { return false }
            }
            shadowController.reset()
            surface.setInlineGhostHint(nil)
            shadowOwnerSurfaceID = nil
            hideHUD()
            return true
        default:
            return false
        }
    }

    private func updateShadowProgress(on surface: CoachTextSurface) {
        guard shadowOwnerSurfaceID == surface.surfaceIdentifier else { return }
        let tag = shadowController.errorTag
        switch shadowController.observe(document: surface.fullText()) {
        case .advanced(let typed, let remaining, let progress):
            surface.setInlineGhostHint(remaining)
            presentHUD(.shadowTyping(originalSentence: shadowController.originalSentence, typedText: typed,
                remainingGhostText: remaining, progress: progress, mismatchExpected: shadowController.lastMismatchExpected), for: surface)
        case .completed(let final, let original):
            shadowOwnerSurfaceID = nil
            surface.setInlineGhostHint(nil)
            ledgerStore.recordShadowTypedCompleted(originalSentence: original, practicedSentence: final, errorTag: tag)
            presentHUD(.toast(icon: "✓", message: "跟打完成，已记入学习记录", isSuccess: true), for: surface, autoDismissAfter: 2)
        default:
            shadowOwnerSurfaceID = nil
            surface.setInlineGhostHint(nil)
            hideHUD()
        }
    }

    // MARK: - Helpers & Async Idle Synchronization

    public func waitUntilSettled(timeoutSeconds: TimeInterval = 15.0) async {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while (mixedPauseWorkItem != nil || sentencePauseWorkItem != nil || isInferring) && Date() < deadline {
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
    }

    private func refreshHUDForModeChange() {
        guard let surface = currentActiveSurface else { return }
        switch overlayController.hudState {
        case .mixedLanguage(let scaffold, _):
            presentHUD(
                .mixedLanguage(scaffold: scaffold, mode: mode),
                for: surface
            )
        case .inlineCollocation(let scaffold, _):
            presentHUD(
                .inlineCollocation(scaffold: scaffold, mode: mode),
                for: surface
            )
        case .sentenceReview(let rev, let diff, _, let bookmarked):
            presentHUD(
                .sentenceReview(review: rev, diffSegments: diff, mode: mode, isBookmarked: bookmarked),
                for: surface
            )
        default:
            break
        }
    }

    private func resolveVerifiedRange(
        preferredRange: NSRange,
        expectedSubstring: String,
        in fullText: String
    ) -> NSRange? {
        let ns = fullText as NSString
        if preferredRange.location >= 0,
           preferredRange.length > 0,
           preferredRange.location + preferredRange.length <= ns.length {
            let slice = ns.substring(with: preferredRange)
            if slice == expectedSubstring || slice.hasSuffix(expectedSubstring) {
                return preferredRange
            }
        }
        let found = ns.range(of: expectedSubstring, options: .backwards)
        if found.location != NSNotFound && found.length > 0 {
            return found
        }
        return nil
    }

    private func wireOverlayCallbacks() {
        overlayController.onSelectVocabOption = { [weak self] idx in
            guard let self else { return }
            _ = self.handleShortcut(.selectOption(idx))
        }
        overlayController.onAcceptMinimalFix = { [weak self] in
            guard let self else { return }
            _ = self.handleShortcut(.tab)
        }
        overlayController.onAcceptNativeUpgrade = { [weak self] in
            guard let self else { return }
            if case .translation = self.overlayController.hudState {
                _ = self.handleShortcut(.insertTranslation)
            } else {
                _ = self.handleShortcut(.shiftTab)
            }
        }
        overlayController.onStartShadowTyping = { [weak self] in
            guard let self else { return }
            _ = self.handleShortcut(.shadowType)
        }
        overlayController.onToggleBookmark = { [weak self] in
            guard let self else { return }
            _ = self.handleShortcut(.bookmark)
        }
        overlayController.onDismiss = { [weak self] in
            self?.hideHUD()
        }
        overlayController.onDidHide = { [weak self] in
            self?.hudOwnerSurfaceID = nil
        }
    }

    private func shouldRefreshExternalSnapshot(for shortcut: GlobalCoachShortcut) -> Bool {
        switch shortcut {
        case .tab, .shiftTab, .insertTranslation, .selectOption, .shadowType, .manualReview:
            return true
        default:
            return false
        }
    }

    private func discardExternalSurface() {
        guard let existing = externalSurface else { return }
        handleSurfaceDeactivated(surfaceID: existing.surfaceIdentifier)
        lastReviewedSentenceSignature = nil
        externalSurface = nil
    }

    /// Refreshes the focused external AX snapshot in place before executing an overlay shortcut
    /// without tearing down the active HUD if the host app regenerates an AX element handle.
    private func refreshExternalSurfacePreservingHUD() -> ExternalAccessibilityTextSurface? {
        guard isGlobalMonitoringEnabled, isAccessibilityTrusted,
              let fresh = GlobalAccessibilityBridge.captureFocusedField(
                ignoringBundleID: Bundle.main.bundleIdentifier,
                includeEditorFrame: showsFieldMarker && isEventTapActive
              ) else {
            return nil
        }
        fieldMarker.show(in: fresh.editorScreenFrame)
        if lastExternalAppName != fresh.applicationName { lastExternalAppName = fresh.applicationName }
        if let existing = externalSurface,
           existing.currentSnapshot().processIdentifier == fresh.processIdentifier,
           existing.currentSnapshot().bundleIdentifier == fresh.bundleIdentifier {
            existing.updateSnapshot(fresh)
            return existing
        }
        let created = ExternalAccessibilityTextSurface(snapshot: fresh, eventTap: eventTapMonitor)
        externalSurface = created
        return created
    }

    private func refreshExternalSurfaceFromFocusedField() -> ExternalAccessibilityTextSurface? {
        guard isGlobalMonitoringEnabled, isAccessibilityTrusted,
              let fresh = GlobalAccessibilityBridge.captureFocusedField(ignoringBundleID: Bundle.main.bundleIdentifier,
                                                                        includeEditorFrame: showsFieldMarker && isEventTapActive)
        else {
            discardExternalSurface()
            refreshFieldMarker()
            return nil
        }
        fieldMarker.show(in: fresh.editorScreenFrame)
        if lastExternalAppName != fresh.applicationName { lastExternalAppName = fresh.applicationName }
        if let existing = externalSurface, existing.currentSnapshot().fieldIdentifier == fresh.fieldIdentifier,
           existing.currentSnapshot().processIdentifier == fresh.processIdentifier {
            existing.updateSnapshot(fresh)
            return existing
        }
        discardExternalSurface()
        let created = ExternalAccessibilityTextSurface(snapshot: fresh, eventTap: eventTapMonitor)
        externalSurface = created
        return created
    }

    func dismissReading() {
        guard readingTask != nil else { return }
        readingTask?.cancel()
        readingTask = nil
        engineRouter.cancelInFlight()
        if case .readingLookup = overlayController.hudState {
            overlayController.hide()
        }
    }

    func readSelection(at point: CGPoint, text: @escaping () async -> String?) {
        dismissReading()
        guard readingEnabled else { return }
        let anchorRect = CGRect(x: point.x, y: point.y, width: 1, height: 14)
        let currentMode = readingTranslationMode
        readingTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 140_000_000)
            guard !Task.isCancelled, let self, let raw = await text(), let selection = ReadingSelection(raw) else { return }
            let loadingHint = currentMode == .translationOnly ? "正在极速翻译…" : "正在流式解读…"
            self.overlayController.present(
                .readingLookup(selection: selection, detail: loadingHint, isLoading: true),
                atCaretRect: anchorRect
            )
            let detail: String
            do {
                let streamHandler: (@MainActor (String) -> Void)?
                if currentMode == .translationWithGrammar {
                    streamHandler = { [weak self] partial in
                        guard let self, self.readingTask != nil, !Task.isCancelled else { return }
                        self.overlayController.present(
                            .readingLookup(selection: selection, detail: partial, isLoading: true),
                            atCaretRect: anchorRect
                        )
                    }
                } else {
                    streamHandler = nil
                }
                detail = try await self.engineRouter.explainSelection(
                    selection,
                    mode: currentMode,
                    onPartial: streamHandler
                )
            } catch {
                guard !Task.isCancelled else { return }
                detail = "暂时无法解读。请在菜单栏「⚙️ 设置 → 引擎与模型」检查当前模型是否可用。"
            }
            guard !Task.isCancelled else { return }
            self.overlayController.present(
                .readingLookup(selection: selection, detail: detail, isLoading: false),
                atCaretRect: anchorRect
            )
        }
    }

    private func wireExternalEventTap() {
        eventTapMonitor.onToggleQuickComposer = { [weak self] in
            self?.onToggleQuickComposer?()
        }
        eventTapMonitor.onReadingDismiss = { [weak self] in self?.dismissReading() }
        eventTapMonitor.onReadingGesture = { [weak self] location in
            guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
                  let primary = NSScreen.screens.first else { return }
            let anchor = CGPoint(x: location.x, y: primary.frame.maxY - location.y)
            self?.readSelection(at: anchor) { [weak self] in
                if let axText = GlobalAccessibilityBridge.selectedReadingText(at: location, pid: pid) {
                    return axText
                }
                guard let self, self.pdfClipboardReadingEnabled else { return nil }
                return await self.eventTapMonitor.captureSelectedTextViaClipboard(for: pid)
            }
        }
        eventTapMonitor.isExternalAppFocused = {
            NSApp?.isActive != true
        }
        eventTapMonitor.shouldInterceptOverlayShortcuts = { [weak self] in
            guard let self else { return false }
            if self.shadowController.isActive { return true }
            if case .readingLookup = self.overlayController.hudState { return false }
            return self.overlayController.isVisible
        }
        eventTapMonitor.shouldInterceptCoachingTabUnderChineseIME = { [weak self] in
            guard let self else { return false }
            guard self.externalSurface?.isIMEComposing() != true else { return false }
            switch self.overlayController.hudState {
            case .mixedLanguage, .inlineCollocation, .sentenceReview:
                return true
            case .hidden, .loading, .translation, .readingLookup, .shadowTyping, .toast:
                return false
            }
        }
        eventTapMonitor.onShortcut = { [weak self] shortcut in
            guard let self else { return false }
            if shortcut == .manualReview {
                // Capture focused external field on demand even if externalSurface is still nil.
                return self.handleShortcut(.manualReview, on: nil)
            }
            return self.handleShortcut(shortcut, on: self.externalSurface)
        }
        eventTapMonitor.onChineseTypingStarted = { [weak self] in
            guard let self, let surface = self.externalSurface, !self.shadowController.isActive else { return }
            self.handleIMECompositionStarted(on: surface)
        }
        eventTapMonitor.onExternalTypingObserved = { [weak self] in
            self?.scheduleExternalFieldCapture()
        }
        eventTapMonitor.onExternalPointerOrNavigation = { [weak self] in
            self?.handleExternalPointerOrNavigation()
        }
    }

    /// Invoked on mouse clicks or non-editing keys (arrows, shortcuts) in external apps.
    /// Cancels pending draft inference, dismisses stale non-reading HUD, and records the focused
    /// field's current text as baseline so clicking inside an existing Chinese document never
    /// auto-triggers translation.
    private func handleExternalPointerOrNavigation() {
        externalPollWorkItem?.cancel()
        externalPollWorkItem = nil
        externalSettlePollWorkItem?.cancel()
        externalSettlePollWorkItem = nil

        if !shadowController.isActive {
            mixedPauseWorkItem?.cancel()
            mixedPauseWorkItem = nil
            sentencePauseWorkItem?.cancel()
            sentencePauseWorkItem = nil
            if activeInferenceOwnerSurfaceID == externalSurface?.surfaceIdentifier {
                activeInferenceTask?.cancel()
                engineRouter.cancelInFlight()
                activeInferenceTask = nil
                activeInferenceOwnerSurfaceID = nil
                isInferring = false
            }
            if case .readingLookup = overlayController.hudState {
                // Leave active mouse-selection reading card untouched
            } else if hudOwnerSurfaceID == externalSurface?.surfaceIdentifier {
                hideHUD()
            }
        }

        // Capture a fresh baseline snapshot shortly after the click/navigation settles
        // without running `evaluateLiveEditing`.
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isGlobalMonitoringEnabled, self.isAccessibilityTrusted else { return }
            if let surface = self.refreshExternalSurfaceFromFocusedField() {
                self.activeSurfaceLabel = surface.surfaceDisplayName
                self.lastExternalChineseInput = surface.usesChineseInput
            }
        }
        externalPollWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: item)
    }

    private func scheduleExternalFieldCapture() {
        externalPollWorkItem?.cancel()
        externalPollWorkItem = nil
        externalSettlePollWorkItem?.cancel()
        externalSettlePollWorkItem = nil

        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.externalPollWorkItem = nil
            self.captureAfterTyping(isFirstRead: true)
        }
        externalPollWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: item)
    }

    private func captureAfterTyping(isFirstRead: Bool) {
        guard isGlobalMonitoringEnabled, isAccessibilityTrusted else { return }
        let previous = externalSurface?.currentSnapshot()
        let surface = refreshExternalSurfaceFromFocusedField()
        var needsSettleRead = surface == nil
        if let surface {
            let snap = surface.currentSnapshot()
            activeSurfaceLabel = surface.surfaceDisplayName
            let sameText = previous?.fieldIdentifier == snap.fieldIdentifier && previous?.fullText == snap.fullText
            let chineseInput = surface.usesChineseInput
            lastExternalChineseInput = chineseInput
            let isFreshShortDraft = previous == nil && snap.fullText.count <= 24
            if shadowController.isActive || !sameText || isFreshShortDraft {
                evaluateLiveEditing(on: surface)
            }
            needsSettleRead = sameText || snap.selectionRangeUTF16.length > 0
        }

        // A just-committed edit may still be missing from the AX tree. A large nested web
        // window can also take several short search slices after the user stops typing.
        guard (isFirstRead && needsSettleRead) || GlobalAccessibilityBridge.isSearchingNestedEditorWindow else { return }
        let item = DispatchWorkItem { [weak self] in
            self?.externalSettlePollWorkItem = nil
            self?.captureAfterTyping(isFirstRead: false)
        }
        externalSettlePollWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + (isFirstRead ? 0.14 : 0.03), execute: item)
    }
}
