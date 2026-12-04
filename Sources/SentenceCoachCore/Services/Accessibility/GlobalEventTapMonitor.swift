import AppKit
import ApplicationServices
import Foundation

public enum GlobalCoachShortcut: Equatable, Sendable {
    case tab
    case shiftTab
    case insertTranslation // Cmd + Option + Return
    case shadowType      // Cmd + E
    case bookmark        // Cmd + S
    case escape          // Esc
    case manualReview    // Option + Space
    case selectOption(Int) // 1, 2, 3
    case backspace
    case typedCharacter(Character)
}

/// One raw representation of an `NSPasteboardItem`, stored in declared type order so clipboard
/// restoration preserves rich formats (HTML, RTF, images, files) as well as plain text.
public struct PasteboardRepresentation: Equatable, Sendable {
    public let type: NSPasteboard.PasteboardType
    public let data: Data

    public init(type: NSPasteboard.PasteboardType, data: Data) {
        self.type = type
        self.data = data
    }
}

/// Pure, testable plan describing how an external-app replacement translates an Accessibility
/// UTF-16 range into grapheme-cluster Backspaces + clipboard paste text + optimistic snapshot state.
public struct ExternalReplacementPlan: Equatable, Sendable {
    public let deleteCharacterCount: Int
    public let textToInsert: String
    public let resultingFullText: String
    public let resultingCaretUTF16: Int

    public static func plan(
        fullText: String,
        selectionRangeUTF16: NSRange,
        targetRangeUTF16: NSRange,
        replacement: String
    ) -> ExternalReplacementPlan {
        let nsText = fullText as NSString
        let safeCaret = min(max(0, selectionRangeUTF16.location), nsText.length)
        let safeTargetLoc = min(max(0, targetRangeUTF16.location), nsText.length)
        let safeTargetEnd = min(nsText.length, safeTargetLoc + max(0, targetRangeUTF16.length))
        let safeTargetLen = safeTargetEnd - safeTargetLoc
        let normalizedReplacement = replacement.replacingOccurrences(of: "\r", with: "")

        if safeCaret >= safeTargetEnd {
            let deleteSpan = NSRange(location: safeTargetLoc, length: safeCaret - safeTargetLoc)
            let deletedText = nsText.substring(with: deleteSpan)
            let trailing = nsText.substring(
                with: NSRange(location: safeTargetEnd, length: safeCaret - safeTargetEnd)
            )
            let textToInsert = normalizedReplacement + trailing
            let resultingFullText = nsText.replacingCharacters(in: deleteSpan, with: textToInsert)
            let resultingCaretUTF16 = safeTargetLoc + (textToInsert as NSString).length
            return ExternalReplacementPlan(
                deleteCharacterCount: deletedText.count,
                textToInsert: textToInsert,
                resultingFullText: resultingFullText,
                resultingCaretUTF16: resultingCaretUTF16
            )
        } else {
            let deleteSpan = NSRange(location: safeTargetLoc, length: safeTargetLen)
            let deletedText = nsText.substring(with: deleteSpan)
            let resultingFullText = nsText.replacingCharacters(in: deleteSpan, with: normalizedReplacement)
            let resultingCaretUTF16 = safeTargetLoc + (normalizedReplacement as NSString).length
            return ExternalReplacementPlan(
                deleteCharacterCount: deletedText.count,
                textToInsert: normalizedReplacement,
                resultingFullText: resultingFullText,
                resultingCaretUTF16: resultingCaretUTF16
            )
        }
    }
}

/// Global CGEventTap keyboard monitor & IME-safe external text replacement injector adapted from
/// Global CGEventTap keyboard monitor & IME-safe replacement injector.
@MainActor
public final class GlobalEventTapMonitor {
    public typealias PasteboardItemSnapshot = [PasteboardRepresentation]

    public var shouldInterceptOverlayShortcuts: (@MainActor () -> Bool) = { false }
    /// True when an active non-preview coaching HUD (such as `?pinyin`, collocation, or sentence
    /// review) should accept `Tab` / `⇧Tab` / `Esc` / `⌘S` even while the OS input source is a
    /// Chinese IME in English mode (as long as the IME is not actively composing marked text).
    public var shouldInterceptCoachingTabUnderChineseIME: (@MainActor () -> Bool) = { false }
    public var isExternalAppFocused: (@MainActor () -> Bool) = { false }
    public var onShortcut: (@MainActor (GlobalCoachShortcut) -> Bool)?
    public var onToggleQuickComposer: (@MainActor () -> Void)?
    public var onChineseTypingStarted: (@MainActor () -> Void)?
    var onReadingDismiss: (() -> Void)?
    var onReadingGesture: ((CGPoint) -> Void)?
    /// Returns `true` when a mouse click lands inside our own floating HUD panel so clicking
    /// action buttons (e.g. "复制译文") does not dismiss the reading card beforehand.
    public var shouldIgnoreReadingMouseAt: (@MainActor (CGPoint) -> Bool) = { _ in false }
    private var mouseDownPoint: CGPoint?
    public var onExternalTypingObserved: (@MainActor () -> Void)?
    /// Fired when the user clicks or uses navigation/shortcut keys in an external app without editing text.
    /// Allows refreshing the baseline snapshot & hiding stale HUD without launching auto-translation.
    public var onExternalPointerOrNavigation: (@MainActor () -> Void)?

    /// Minimum mouse drag distance (in screen points) to count as a deliberate drag-selection gesture,
    /// avoiding false reading triggers from normal click micro-jitter.
    public static let readingDragMinimumDistance: CGFloat = 12

    /// Returns `true` only for keyDown events that can actually modify text (letters, digits,
    /// punctuation, space, return, backspace/forward-delete) rather than pure navigation or shortcuts.
    public static func isEditingKeyEvent(keyCode: CGKeyCode, flags: CGEventFlags) -> Bool {
        if flags.contains(.maskCommand) || flags.contains(.maskControl) {
            return false
        }
        // Reject navigation keys (arrows, Home/End/PageUp/PageDown), Escape, Tab, CapsLock, Help, and F-keys.
        let nonEditingKeyCodes: Set<CGKeyCode> = [
            48,  // Tab
            53,  // Escape
            57,  // Caps Lock
            64,  // F17
            79,  // F18
            80,  // F19
            90,  // F20
            96, 97, 98, 99, 100, 101, 103, 105, 106, 107, 109, 111, 113, 118, 120, 122, // F1-F16
            114, // Help / Insert
            115, // Home
            116, // Page Up
            119, // End
            121, // Page Down
            123, 124, 125, 126 // Left, Right, Down, Up arrows
        ]
        return !nonEditingKeyCodes.contains(keyCode)
    }

    public static let transientPasteboardType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    public static let concealedPasteboardType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    private static let backspaceKeyCode: CGKeyCode = 0x33
    private static let cKeyCode: CGKeyCode = 0x08
    private static let vKeyCode: CGKeyCode = 0x09
    private static let postSwallowDelay: TimeInterval = 0.015
    private static let postBackspaceSettleDelay: TimeInterval = 0.035
    private static let pasteboardRestoreDelay: TimeInterval = 0.35

    private var eventTapPort: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private static let syntheticMarker = Int64.random(in: 1...Int64.max)
    private var suppressedKeyDownCount = 0
    private var suppressionExpiry = Date.distantPast

    /// Coalesced clipboard restore state: snapshotted once before overwriting the general pasteboard,
    /// so rapid overlapping accepts never overwrite the saved user clipboard with our own text.
    private var pendingPasteboardRestore: DispatchWorkItem?
    private var savedClipboardForRestore: [PasteboardItemSnapshot]?

    /// Cached Edit > Paste AX menu item per application PID, validated on each AXPress.
    private var cachedPasteMenuItems: [pid_t: AXUIElement] = [:]

    public var isRunning: Bool {
        guard let port = eventTapPort else { return false }
        return CFMachPortIsValid(port) && CGEvent.tapIsEnabled(tap: port)
    }

    public init() {}

    public func startIfPermitted() {
        guard AXIsProcessTrusted() else {
            stop()
            return
        }

        if let existing = eventTapPort {
            if !CFMachPortIsValid(existing) {
                stop()
            } else {
                if !CGEvent.tapIsEnabled(tap: existing) {
                    CGEvent.tapEnable(tap: existing, enable: true)
                }
                return
            }
        }

        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue) | (1 << CGEventType.leftMouseDown.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else {
                return Unmanaged.passUnretained(event)
            }
            let monitor = Unmanaged<GlobalEventTapMonitor>.fromOpaque(userInfo).takeUnretainedValue()
            return MainActor.assumeIsolated {
                monitor.handleTapEvent(type: type, event: event)
            }
        }

        // Install at `.headInsertEventTap` so Tab / Shift+Tab / 1 / 2 / Esc / Option+Space are
        // intercepted cleanly BEFORE the host app or an active Chinese Pinyin IME consumes them.
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return
        }

        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        if let src {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        }
        CGEvent.tapEnable(tap: port, enable: true)
        self.eventTapPort = port
        self.runLoopSource = src
    }

    /// Re-enables the event tap if macOS disabled it (e.g. after timeout or sleep/wake), or
    /// recreates it if the underlying Mach port was invalidated.
    public func ensureTapEnabledIfPermitted() {
        startIfPermitted()
    }

    public func stop() {
        if let src = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
            runLoopSource = nil
        }
        if let port = eventTapPort {
            CFMachPortInvalidate(port)
            eventTapPort = nil
        }
    }

    /// Replaces `deletingCharacterCount` grapheme clusters before the caret in the focused external
    /// app with `text`.
    ///
    /// Runs asynchronously ~15ms after invocation so a consumed `Tab`/`Shift+Tab` event tap callback
    /// finishes returning `nil` before synthetic deletion and paste run. Uses a `.privateState` event
    /// source with cleared flags for Backspaces (preventing held `Shift` during `⇧Tab` from leaking)
    /// and commits non-empty replacement text via clipboard paste (Edit > Paste menu press via AX,
    /// falling back to synthetic `⌘V`), which works reliably at any length and under active Pinyin IME.
    @discardableResult
    public func replaceInExternalApp(deletingCharacterCount: Int, with text: String) -> Bool {
        let normalized = text.replacingOccurrences(of: "\r", with: "")
        let deletes = max(0, deletingCharacterCount)
        guard deletes > 0 || !normalized.isEmpty else {
            return true
        }

        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier else { return false }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.postSwallowDelay) { [weak self] in
            guard let self, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            self.executeExternalReplacement(deletingCharacterCount: deletes, text: normalized, pid: pid)
        }
        return true
    }

    /// Backwards-compatible wrapper accepting a delete count.
    @discardableResult
    public func replaceInExternalApp(deletingUTF16Count: Int, with text: String) -> Bool {
        replaceInExternalApp(deletingCharacterCount: deletingUTF16Count, with: text)
    }

    private func executeExternalReplacement(deletingCharacterCount deletes: Int, text: String, pid: pid_t) {
        if deletes > 0 {
            guard sendPrivateStateBackspaces(count: deletes) else {
                return
            }
            guard !text.isEmpty else {
                return
            }
            // Wait ~35ms after the final Backspace so slower Chromium/Electron/Notes editors finish
            // processing deletions before Paste commits the replacement text.
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.postBackspaceSettleDelay) { [weak self] in
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
                _ = self?.pasteIntoFocusedExternalApp(text)
            }
        } else if !text.isEmpty {
            _ = pasteIntoFocusedExternalApp(text)
        }
    }

    /// Posts `count` Backspace key events using an isolated `.privateState` source and empty flags
    /// so physically held `Shift` (from `⇧Tab`) never turns Backspace into `Shift+Backspace`.
    private func sendPrivateStateBackspaces(count: Int) -> Bool {
        let source = CGEventSource(stateID: .privateState)
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval
        )

        var events: [CGEvent] = []
        events.reserveCapacity(count * 2)
        for _ in 0..<count {
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: Self.backspaceKeyCode, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: Self.backspaceKeyCode, keyDown: false)
            else {
                return false
            }
            down.flags = []
            up.flags = []
            down.setIntegerValueField(.eventSourceUserData, value: Self.syntheticMarker)
            up.setIntegerValueField(.eventSourceUserData, value: Self.syntheticMarker)
            events.append(down)
            events.append(up)
        }

        for event in events {
            event.post(tap: .cgAnnotatedSessionEventTap)
        }
        return true
    }

    /// Snapshots the user's clipboard (coalescing if a restore is already pending), writes `text`
    /// with transient/concealed markers, triggers Paste (preferring Edit > Paste AX press, falling
    /// back to synthetic `⌘V`), and restores the original clipboard after 0.35s if unchanged.
    @discardableResult
    private func pasteIntoFocusedExternalApp(_ text: String, pasteboard: NSPasteboard = .general) -> Bool {
        if pendingPasteboardRestore == nil {
            savedClipboardForRestore = Self.snapshotPasteboard(pasteboard)
        }
        let saved = savedClipboardForRestore ?? []

        pasteboard.clearContents()
        guard pasteboard.writeObjects([Self.transientPasteboardItem(for: text)]) else {
            pendingPasteboardRestore?.cancel()
            Self.restorePasteboard(saved, to: pasteboard)
            clearPendingPasteboardRestore()
            return false
        }
        let expectedChangeCount = pasteboard.changeCount

        if !pressPasteMenuItem() {
            let source = CGEventSource(stateID: .combinedSessionState)
            source?.setLocalEventsFilterDuringSuppressionState(
                [.permitLocalMouseEvents, .permitSystemDefinedEvents],
                state: .eventSuppressionStateSuppressionInterval
            )
            guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: Self.vKeyCode, keyDown: true),
                  let keyUp = CGEvent(keyboardEventSource: source, virtualKey: Self.vKeyCode, keyDown: false)
            else {
                pendingPasteboardRestore?.cancel()
                Self.restorePasteboard(saved, to: pasteboard)
                clearPendingPasteboardRestore()
                return false
            }
            keyDown.flags = .maskCommand
            keyUp.flags = .maskCommand
            keyDown.setIntegerValueField(.eventSourceUserData, value: Self.syntheticMarker)
            keyUp.setIntegerValueField(.eventSourceUserData, value: Self.syntheticMarker)
            suppressedKeyDownCount += 1
            suppressionExpiry = max(suppressionExpiry, Date().addingTimeInterval(0.35))
            keyDown.post(tap: .cgAnnotatedSessionEventTap)
            keyUp.post(tap: .cgAnnotatedSessionEventTap)
        }

        pendingPasteboardRestore?.cancel()
        let restore = DispatchWorkItem { [weak self] in
            if pasteboard.changeCount == expectedChangeCount {
                Self.restorePasteboard(saved, to: pasteboard)
            }
            self?.clearPendingPasteboardRestore()
        }
        pendingPasteboardRestore = restore
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pasteboardRestoreDelay, execute: restore)
        return true
    }

    /// Silently captures selected text from apps that do not expose `AXSelectedText`
    /// (such as Preview PDF, Chrome/Edge PDF viewer, Adobe Acrobat, Zotero, PDF Expert)
    /// by snapshotting the pasteboard, invoking Copy only if enabled, reading the plain text,
    /// and restoring the user's original multi-representation clipboard immediately afterward.
    public func captureSelectedTextViaClipboard(for pid: pid_t) async -> String? {
        guard AXIsProcessTrusted(),
              pid > 0,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              !GlobalAccessibilityBridge.isFocusedElementProtected(forApplicationPID: pid) else {
            return nil
        }

        // Probe Edit > Copy first: if the app explicitly disables Copy (nothing selected),
        // bail out immediately so macOS never plays an error beep.
        let menuProbe = GlobalAccessibilityBridge.probeCopyMenuItem(forApplicationPID: pid)
        if case .disabled = menuProbe {
            return nil
        }

        let pasteboard = NSPasteboard.general
        let saved = Self.snapshotPasteboard(pasteboard)
        let beforeCount = pasteboard.changeCount

        var triggeredCopy = false
        if case .enabled(let copyItem) = menuProbe {
            triggeredCopy = (AXUIElementPerformAction(copyItem, kAXPressAction as CFString) == .success)
        }
        if !triggeredCopy {
            guard let source = CGEventSource(stateID: .privateState),
                  let keyDown = CGEvent(keyboardEventSource: source, virtualKey: Self.cKeyCode, keyDown: true),
                  let keyUp = CGEvent(keyboardEventSource: source, virtualKey: Self.cKeyCode, keyDown: false) else {
                return nil
            }
            keyDown.flags = .maskCommand
            keyUp.flags = .maskCommand
            keyDown.setIntegerValueField(.eventSourceUserData, value: Self.syntheticMarker)
            keyUp.setIntegerValueField(.eventSourceUserData, value: Self.syntheticMarker)
            suppressedKeyDownCount += 1
            suppressionExpiry = max(suppressionExpiry, Date().addingTimeInterval(0.35))
            keyDown.post(tap: .cgAnnotatedSessionEventTap)
            keyUp.post(tap: .cgAnnotatedSessionEventTap)
        }

        // Poll briefly for the host app to finish writing the selection to NSPasteboard.
        var captured: String?
        for _ in 0..<8 {
            try? await Task.sleep(nanoseconds: 18_000_000)
            if pasteboard.changeCount != beforeCount {
                captured = pasteboard.string(forType: .string)
                break
            }
        }

        // Restore the user's original clipboard right away so our read is invisible.
        if pasteboard.changeCount != beforeCount {
            Self.restorePasteboard(saved, to: pasteboard)
        }
        return captured
    }

    private func pressPasteMenuItem() -> Bool {
        guard let pid = GlobalAccessibilityBridge.focusedApplicationPID(
            ignoringBundleID: Bundle.main.bundleIdentifier
        ) else {
            return false
        }
        if let cached = cachedPasteMenuItems[pid] {
            if AXUIElementPerformAction(cached, kAXPressAction as CFString) == .success {
                return true
            }
            cachedPasteMenuItems[pid] = nil
        }
        guard let item = GlobalAccessibilityBridge.pasteMenuItem(forApplicationPID: pid),
              AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
        else {
            return false
        }
        cachedPasteMenuItems[pid] = item
        return true
    }

    private func clearPendingPasteboardRestore() {
        pendingPasteboardRestore = nil
        savedClipboardForRestore = nil
    }

    // MARK: - Pasteboard Snapshot / Restore Helpers (Testable)

    /// Builds a pasteboard item carrying `text` plus `org.nspasteboard.TransientType` and
    /// `org.nspasteboard.ConcealedType` so clipboard managers ignore our transient replacement write.
    public static func transientPasteboardItem(for text: String) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: transientPasteboardType)
        item.setData(Data(), forType: concealedPasteboardType)
        return item
    }

    /// Snapshots every representation of the supplied pasteboard items in declared type order.
    public static func snapshotItems(_ items: [NSPasteboardItem]) -> [PasteboardItemSnapshot] {
        items.map { item in
            item.types.compactMap { type in
                item.data(forType: type).map { PasteboardRepresentation(type: type, data: $0) }
            }
        }
    }

    /// Reconstructs `NSPasteboardItem` instances from a snapshot in original type order.
    public static func buildPasteboardItems(from snapshot: [PasteboardItemSnapshot]) -> [NSPasteboardItem] {
        snapshot.map { representations -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for rep in representations {
                item.setData(rep.data, forType: rep.type)
            }
            return item
        }
    }

    /// Snapshots every representation of every pasteboard item in declared type order.
    public static func snapshotPasteboard(_ pasteboard: NSPasteboard) -> [PasteboardItemSnapshot] {
        snapshotItems(pasteboard.pasteboardItems ?? [])
    }

    /// Restores a previously captured pasteboard snapshot verbatim.
    public static func restorePasteboard(
        _ snapshot: [PasteboardItemSnapshot],
        to pasteboard: NSPasteboard
    ) {
        pasteboard.clearContents()
        guard !snapshot.isEmpty else { return }
        pasteboard.writeObjects(buildPasteboardItems(from: snapshot))
    }

    // MARK: - CGEventTap Callback

    private func handleTapEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let port = eventTapPort {
                CGEvent.tapEnable(tap: port, enable: true)
            }
            return Unmanaged.passUnretained(event)

        case .leftMouseDown:
            if shouldIgnoreReadingMouseAt(event.location) {
                mouseDownPoint = nil
                return Unmanaged.passUnretained(event)
            }
            mouseDownPoint = event.location
            onReadingDismiss?()
            return Unmanaged.passUnretained(event)
        case .leftMouseUp:
            guard let start = mouseDownPoint else {
                return Unmanaged.passUnretained(event)
            }
            if isExternalAppFocused(),
               event.getIntegerValueField(.mouseEventClickState) >= 2
               || hypot(start.x - event.location.x, start.y - event.location.y) >= Self.readingDragMinimumDistance {
                onReadingGesture?(event.location)
            }
            mouseDownPoint = nil
            if isExternalAppFocused() { onExternalPointerOrNavigation?() }
            return Unmanaged.passUnretained(event)

        case .keyDown:
            if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticMarker {
                if suppressedKeyDownCount > 0 { suppressedKeyDownCount -= 1 }
                return Unmanaged.passUnretained(event)
            }
            if suppressedKeyDownCount > 0 && Date() <= suppressionExpiry {
                suppressedKeyDownCount -= 1
                return Unmanaged.passUnretained(event)
            }

            let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
            let flags = event.flags
            let cmd = flags.contains(.maskCommand)
            let opt = flags.contains(.maskAlternate)
            let shift = flags.contains(.maskShift)
            let ctrl = flags.contains(.maskControl)

            // Global Quick Composer hotkey: Option + Shift + Space (works in WeChat & any app)
            if opt && shift && !cmd && !ctrl && keyCode == 49 {
                onToggleQuickComposer?()
                return nil
            }

            onReadingDismiss?()
            // Only intercept remaining global events when focused on an external app (our own windows handle their keys directly)
            guard isExternalAppFocused() else {
                return Unmanaged.passUnretained(event)
            }

            if cmd && opt && !shift && !ctrl && keyCode == 36, onShortcut?(.insertTranslation) == true {
                return nil
            }
            if cmd && !opt && !shift && !ctrl && keyCode == 14, shouldInterceptOverlayShortcuts(),
               onShortcut?(.shadowType) == true { return nil }
            if BilingualDraft.usesChineseInput {
                // Allow Tab / Shift+Tab / Esc / Cmd+S to accept or dismiss non-preview coaching cards
                // (e.g. `?pinyin` or English review typed under Chinese IME English mode), while
                // never intercepting 1/2/3/Space/Return so Chinese candidate selection stays native.
                if shouldInterceptCoachingTabUnderChineseIME() {
                    if keyCode == 48 && !cmd && !opt && !ctrl {
                        let shortcut: GlobalCoachShortcut = shift ? .shiftTab : .tab
                        if onShortcut?(shortcut) == true {
                            return nil
                        }
                    }
                    if keyCode == 53, onShortcut?(.escape) == true {
                        return nil
                    }
                    if keyCode == 1 && cmd && !opt && !ctrl, onShortcut?(.bookmark) == true {
                        return nil
                    }
                }
                if Self.isEditingKeyEvent(keyCode: keyCode, flags: flags) {
                    onChineseTypingStarted?()
                    onExternalTypingObserved?()
                } else {
                    onExternalPointerOrNavigation?()
                }
                return Unmanaged.passUnretained(event)
            }

            // Global manual review trigger: Option + Space (keyCode 49)
            if opt && !cmd && !ctrl && keyCode == 49 {
                if onShortcut?(.manualReview) == true {
                    return nil
                }
            }

            if shouldInterceptOverlayShortcuts() {
                if keyCode == 48 && !cmd && !opt && !ctrl {
                    let shortcut: GlobalCoachShortcut = shift ? .shiftTab : .tab
                    if onShortcut?(shortcut) == true {
                        return nil
                    }
                }
                if keyCode == 1 && cmd && !opt && !ctrl { // Cmd + S
                    if onShortcut?(.bookmark) == true {
                        return nil
                    }
                }
                if keyCode == 53 { // Esc
                    if onShortcut?(.escape) == true {
                        return nil
                    }
                }
                if !cmd && !opt && !ctrl && !shift {
                    if keyCode == 18, onShortcut?(.selectOption(0)) == true { return nil }
                    if keyCode == 19, onShortcut?(.selectOption(1)) == true { return nil }
                    if keyCode == 20, onShortcut?(.selectOption(2)) == true { return nil }
                }
                if keyCode == 51 && !cmd && !opt { // Backspace
                    if onShortcut?(.backspace) == true {
                        return nil
                    }
                }
            }

            if Self.isEditingKeyEvent(keyCode: keyCode, flags: flags) {
                onExternalTypingObserved?()
            } else {
                onExternalPointerOrNavigation?()
            }
            return Unmanaged.passUnretained(event)

        default:
            return Unmanaged.passUnretained(event)
        }
    }

}
