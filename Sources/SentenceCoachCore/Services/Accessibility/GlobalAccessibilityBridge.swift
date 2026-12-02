import AppKit
import ApplicationServices
import Foundation

public struct ExternalFieldSnapshot: Equatable, Sendable {
    public let applicationName: String
    public let bundleIdentifier: String
    public let processIdentifier: pid_t
    public let fullText: String
    public let precedingText: String
    public let selectionRangeUTF16: NSRange
    public let caretScreenRect: CGRect
    var fieldIdentifier: UUID? = nil
    var hasMarkedText = false
    var editorScreenFrame: CGRect? = nil
}

/// System-wide Accessibility focus, caret rect, and secure-field protection layer.
@MainActor
public enum GlobalAccessibilityBridge {
    /// 250ms timeout gives Chrome, Electron, and Apple Notes WebAreas enough headroom to respond
    /// without blocking the main thread noticeably.
    private static let messagingTimeout: Float = 0.25
    private static var enhancedAppLastEnabled: [pid_t: Date] = [:]
    private static let enhancedAppRefreshInterval: TimeInterval = 30.0
    private static let maxRangeFallbackChars = 4000

    private static let sensitiveMarkers: [String] = [
        "secure", "password", "passcode", "passphrase", "cvv", "cvc",
        "security code", "verification code", "one-time code", "one time code",
        "credit card", "api key", "secret key", "private key", "密码", "密碼"
    ]

    private static let chromiumBundleIDTokens: [String] = [
        "com.google.chrome",
        "org.chromium.chromium",
        "com.brave.browser",
        "company.thebrowser.browser", // Arc
        "com.microsoft.edgemac",
        "com.vivaldi.vivaldi",
        "com.operasoftware.opera"
    ]

    public static var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    public static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Resolves the process identifier owning the currently focused Accessibility element,
    /// falling back to the frontmost application when system-wide focus lookup fails.
    public static func focusedApplicationPID(ignoringBundleID: String? = nil) -> pid_t? {
        guard AXIsProcessTrusted() else { return nil }
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, messagingTimeout)

        var rawFocused: CFTypeRef?
        if AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &rawFocused) == .success,
           let rawFocused,
           CFGetTypeID(rawFocused) == AXUIElementGetTypeID() {
            let element = unsafeBitCast(rawFocused, to: AXUIElement.self)
            var pid: pid_t = 0
            AXUIElementGetPid(element, &pid)
            if pid > 0 {
                if let ignoringBundleID,
                   NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == ignoringBundleID {
                    return nil
                }
                return pid
            }
        }

        if let frontApp = NSWorkspace.shared.frontmostApplication, frontApp.processIdentifier > 0 {
            if let ignoringBundleID, frontApp.bundleIdentifier == ignoringBundleID {
                return nil
            }
            return frontApp.processIdentifier
        }
        return nil
    }

    /// Locates the focused application's Edit > Paste menu item via Accessibility, adapted from
    /// Resolves the Edit > Paste menu item on the focused app via Accessibility.
    /// Prefers exact Cmd-V key equivalent (`kAXMenuItemCmdCharAttribute == "V"` with modifiers == 0)
    /// for language independence, with a fallback to exact localized titles `"Paste"` / `"粘贴"`.
    public static func pasteMenuItem(forApplicationPID pid: pid_t) -> AXUIElement? {
        guard pid > 0, AXIsProcessTrusted() else { return nil }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, messagingTimeout)

        guard let menuBar = elementAttr(kAXMenuBarAttribute as CFString, on: appElement) else {
            return nil
        }
        AXUIElementSetMessagingTimeout(menuBar, messagingTimeout)

        var titleFallback: AXUIElement?
        for topLevelItem in childElements(of: menuBar) {
            AXUIElementSetMessagingTimeout(topLevelItem, messagingTimeout)
            for menu in childElements(of: topLevelItem) {
                AXUIElementSetMessagingTimeout(menu, messagingTimeout)
                for item in childElements(of: menu) {
                    AXUIElementSetMessagingTimeout(item, messagingTimeout)
                    let cmdChar = stringAttr(kAXMenuItemCmdCharAttribute as CFString, on: item)
                    let modifiers = intAttr(kAXMenuItemCmdModifiersAttribute as CFString, on: item)
                    if isCommandVPasteMenuItem(cmdChar: cmdChar, modifiers: modifiers) {
                        return item
                    }
                    if titleFallback == nil,
                       let title = stringAttr(kAXTitleAttribute as CFString, on: item),
                       isLocalizedPasteTitle(title) {
                        titleFallback = item
                    }
                }
            }
        }
        return titleFallback
    }

    /// Pure predicate: true when a menu item's key equivalent is plain Cmd-V (Carbon modifiers == 0).
    public static func isCommandVPasteMenuItem(cmdChar: String?, modifiers: Int?) -> Bool {
        guard let cmdChar, cmdChar.uppercased() == "V", let modifiers else {
            return false
        }
        return modifiers == 0
    }

    /// Pure predicate: true when a menu item title is an exact Paste / 粘贴 match (excluding e.g. "Paste and Match Style").
    public static func isLocalizedPasteTitle(_ title: String) -> Bool {
        let normalized = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized == "paste" || normalized == "粘贴"
    }

    /// Result of probing the focused application's Edit > Copy menu item.
    public enum CopyMenuProbeResult {
        case enabled(AXUIElement)
        case disabled
        case notFound
    }

    /// Locates the focused application's Edit > Copy menu item (`⌘C` / "Copy" / "拷贝" / "复制")
    /// and reports whether it is currently enabled. Checking `AXEnabled` before triggering a
    /// silent PDF clipboard read prevents macOS error beeps when nothing is selected.
    public static func probeCopyMenuItem(forApplicationPID pid: pid_t) -> CopyMenuProbeResult {
        guard pid > 0, AXIsProcessTrusted() else { return .notFound }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, messagingTimeout)

        guard let menuBar = elementAttr(kAXMenuBarAttribute as CFString, on: appElement) else {
            return .notFound
        }
        AXUIElementSetMessagingTimeout(menuBar, messagingTimeout)

        var titleFallback: AXUIElement?
        for topLevelItem in childElements(of: menuBar) {
            AXUIElementSetMessagingTimeout(topLevelItem, messagingTimeout)
            for menu in childElements(of: topLevelItem) {
                AXUIElementSetMessagingTimeout(menu, messagingTimeout)
                for item in childElements(of: menu) {
                    AXUIElementSetMessagingTimeout(item, messagingTimeout)
                    let cmdChar = stringAttr(kAXMenuItemCmdCharAttribute as CFString, on: item)
                    let modifiers = intAttr(kAXMenuItemCmdModifiersAttribute as CFString, on: item)
                    if isCommandCCopyMenuItem(cmdChar: cmdChar, modifiers: modifiers) {
                        let enabled = boolAttr(kAXEnabledAttribute as CFString, on: item) ?? true
                        return enabled ? .enabled(item) : .disabled
                    }
                    if titleFallback == nil,
                       let title = stringAttr(kAXTitleAttribute as CFString, on: item),
                       isLocalizedCopyTitle(title) {
                        titleFallback = item
                    }
                }
            }
        }
        if let item = titleFallback {
            let enabled = boolAttr(kAXEnabledAttribute as CFString, on: item) ?? true
            return enabled ? .enabled(item) : .disabled
        }
        return .notFound
    }

    public static func isCommandCCopyMenuItem(cmdChar: String?, modifiers: Int?) -> Bool {
        guard let cmdChar, cmdChar.uppercased() == "C", let modifiers else {
            return false
        }
        return modifiers == 0
    }

    public static func isLocalizedCopyTitle(_ title: String) -> Bool {
        let normalized = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized == "copy" || normalized == "拷贝" || normalized == "复制"
    }

    /// Returns true if the focused UI element in `pid` is a password or secure text field,
    /// ensuring clipboard reading fallback never touches sensitive credentials.
    public static func isFocusedElementProtected(forApplicationPID pid: pid_t) -> Bool {
        guard pid > 0, AXIsProcessTrusted() else { return false }
        let appRoot = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appRoot, messagingTimeout)
        guard let focused = elementAttr(kAXFocusedUIElementAttribute as CFString, on: appRoot) else {
            return false
        }
        let role = stringAttr(kAXRoleAttribute as CFString, on: focused)
        return isProtected(focused, role: role)
    }

    /// Strips Chromium address-bar inline autocomplete selection (where the browser selects its
    /// own provisional tail from the caret to the end of the field) so it is not treated as a user selection.
    public static func strippingChromiumInlineAutocomplete(
        value: String,
        selection: NSRange,
        role: String?,
        bundleIdentifier: String
    ) -> (String, NSRange) {
        let length = (value as NSString).length
        let lowerBundle = bundleIdentifier.lowercased()
        let isChromium = chromiumBundleIDTokens.contains { lowerBundle.hasPrefix($0) }
        guard selection.length > 0,
              selection.location > 0,
              selection.location + selection.length == length,
              role == (kAXTextFieldRole as String),
              isChromium
        else {
            return (value, selection)
        }
        let typed = (value as NSString).substring(to: selection.location)
        return (typed, NSRange(location: selection.location, length: 0))
    }

    /// Enables Chromium/Electron Accessibility trees (`AXManualAccessibility` & `AXEnhancedUserInterface`)
    /// throttled per PID so apps like Chrome, Slack, VS Code, Cursor, and Notion expose their focused inputs.
    private static func enableEnhancedAccessibilityIfNeeded(for pid: pid_t) {
        guard pid > 0 else { return }
        let now = Date()
        if let last = enhancedAppLastEnabled[pid], now.timeIntervalSince(last) < enhancedAppRefreshInterval {
            return
        }
        enhancedAppLastEnabled[pid] = now

        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, messagingTimeout)
        _ = AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        _ = AXUIElementSetAttributeValue(appElement, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }

    private static var webFocusLocator = WebEditorFocusLocator<AXUIElement>()

    private static var lastField: (element: AXUIElement, id: UUID)?

    // Use the same AX text owner that supplied the UTF-16 offsets, including web/Electron editors.
    static func select(_ range: NSRange, in snapshot: ExternalFieldSnapshot) -> Bool {
        guard let field = lastField, field.id == snapshot.fieldIdentifier,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == snapshot.processIdentifier,
              range.location >= 0, NSMaxRange(range) <= snapshot.fullText.utf16.count else { return false }
        var selected = CFRange(location: range.location, length: range.length)
        guard let value = AXValueCreate(.cfRange, &selected),
              AXUIElementSetAttributeValue(field.element, kAXSelectedTextRangeAttribute as CFString, value) == .success
        else { return false }
        return rangeAttr(kAXSelectedTextRangeAttribute as CFString, on: field.element) == range
    }

    static var isSearchingNestedEditorWindow: Bool {
        webFocusLocator.isInProgress
    }

    static func resetFocusSearch() {
        webFocusLocator.reset()
    }

    static func selectedReadingText(at point: CGPoint, pid: pid_t) -> String? {
        guard AXIsProcessTrusted(), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return nil }
        enableEnhancedAccessibilityIfNeeded(for: pid)
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, messagingTimeout)

        // 1. Check hit-tested element chain under the mouse release point.
        var hit: AXUIElement?
        if AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &hit) == .success {
            var node = hit
            for _ in 0..<16 {
                guard let field = node else { break }
                let role = stringAttr(kAXRoleAttribute as CFString, on: field)
                guard !isProtected(field, role: role) else { return nil }
                if let text = extractSelectedText(from: field) { return text }
                if role == kAXWindowRole as String { break }
                node = elementAttr(kAXParentAttribute as CFString, on: field)
            }
        }

        // 2. Fallback to the app's focused UI element (covers Preview.app PDFView and WebAreas
        //    where hit-testing lands on an outer scroll/group container).
        if let focused = elementAttr(kAXFocusedUIElementAttribute as CFString, on: root) {
            let role = stringAttr(kAXRoleAttribute as CFString, on: focused)
            guard !isProtected(focused, role: role) else { return nil }
            if let text = extractSelectedText(from: focused) { return text }
        }
        return nil
    }

    private static func extractSelectedText(from element: AXUIElement) -> String? {
        if let text = stringAttr(kAXSelectedTextAttribute as CFString, on: element), !text.isEmpty {
            return text
        }
        if let selection = copyOpaqueAttribute("AXSelectedTextMarkerRange" as CFString, on: element),
           let text = copyOpaqueParameterized("AXStringForTextMarkerRange" as CFString, parameter: selection, on: element) as? String,
           !text.isEmpty {
            return text
        }
        return nil
    }

    private static func isProtected(_ element: AXUIElement, role: String?) -> Bool {
        isSecureField(
            role: role,
            subrole: stringAttr(kAXSubroleAttribute as CFString, on: element),
            roleDescription: stringAttr(kAXRoleDescriptionAttribute as CFString, on: element),
            title: stringAttr(kAXTitleAttribute as CFString, on: element),
            descriptionLabel: stringAttr(kAXDescriptionAttribute as CFString, on: element)
        )
    }

    private static func isEditor(_ element: AXUIElement, role: String?) -> Bool {
        role == kAXTextFieldRole as String || role == kAXTextAreaRole as String
            || role == "AXComboBox" || boolAttr("AXEditable" as CFString, on: element) == true
    }

    public static func captureFocusedField(ignoringBundleID: String?, includeEditorFrame: Bool = false) -> ExternalFieldSnapshot? {
        resolveFocusedField(ignoringBundleID: ignoringBundleID) { candidate, role, app, isCodex in
            let extracted = isCodex
                ? extractText(from: candidate, role: role, fieldMarkersOnly: true)
                : extractTextWithParentFallback(startingAt: candidate, initialRole: role)
            guard let extracted else { return nil }
            var result = snapshot(for: extracted, focusedElement: candidate, app: app)
            if includeEditorFrame { result.editorScreenFrame = editorFrame(startingAt: candidate, role: role) }
            return result
        }
    }

    // Focus-only refreshes (including empty fields) must never read the draft or start inference.
    static func focusedEditorFrame(ignoringBundleID: String?) -> CGRect? {
        resolveFocusedField(ignoringBundleID: ignoringBundleID) { field, role, _, _ in
            editorFrame(startingAt: field, role: role)
        }
    }

    private static func editorFrame(startingAt field: AXUIElement, role: String?) -> CGRect? {
        var node = field
        var currentRole = role
        for depth in 0...3 {
            if depth > 0, isProtected(node, role: currentRole) { return nil }
            if isEditor(node, role: currentRole) {
                guard boolAttr(kAXEnabledAttribute as CFString, on: node) != false,
                      boolAttr("AXEditable" as CFString, on: node) != false,
                      let frame = elementFrame(node) else { return nil }
                if let window = elementAttr(kAXWindowAttribute as CFString, on: node),
                   let windowFrame = elementFrame(window) {
                    return cocoaRect(fromAXRect: frame.intersection(windowFrame))
                }
                return cocoaRect(fromAXRect: frame)
            }
            guard currentRole != "AXWebArea", currentRole != kAXWindowRole as String, depth < 3,
                  let parent = elementAttr(kAXParentAttribute as CFString, on: node) else { break }
            node = parent
            currentRole = stringAttr(kAXRoleAttribute as CFString, on: parent)
        }
        return nil
    }

    private static func elementFrame(_ element: AXUIElement) -> CGRect? {
        if let frame = rectAttr("AXFrame" as CFString, on: element), !frame.isEmpty { return frame }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard let position = asAXValue(copyOpaqueAttribute(kAXPositionAttribute as CFString, on: element)),
              let dimensions = asAXValue(copyOpaqueAttribute(kAXSizeAttribute as CFString, on: element)),
              AXValueGetValue(position, .cgPoint, &point), AXValueGetValue(dimensions, .cgSize, &size)
        else { return nil }
        return CGRect(origin: point, size: size)
    }

    private static let nestedFocusShellTokens: [String] = [
        "com.openai.codex",
        "com.anthropic.claudefordesktop",
        "com.tinyspeck.slackmacgap",
        "notion.id",
        "com.microsoft.vscode",
        "com.todesktop.",
        "com.bytedance.feishu",
        "com.larksuite.",
        "com.hnc.discord",
        "com.tencent.xinwechat",
        "com.tencent.qq",
        "com.alibaba.dingtalk",
        "md.obsidian",
        "com.linear",
        "com.figma.desktop",
        "com.electron."
    ]

    private static let containerFocusRoles: Set<String> = [
        "AXWebArea",
        kAXWindowRole as String,
        kAXScrollAreaRole as String,
        kAXGroupRole as String,
        kAXUnknownRole as String
    ]

    /// True when a desktop/Electron/Qt shell hides its nested editable composer behind a
    /// non-editor container focus element and should fall back to `WebEditorFocusLocator`.
    public static func shouldUseNestedFocusSearch(bundleIdentifier: String, candidateRole: String?) -> Bool {
        let lower = bundleIdentifier.lowercased()
        if nestedFocusShellTokens.contains(where: { lower == $0 || lower.hasPrefix($0) }) {
            return true
        }
        guard let role = candidateRole else { return true }
        return containerFocusRoles.contains(role)
    }

    private static func resolveFocusedField<Result>(
        ignoringBundleID: String?,
        read: (AXUIElement, String?, NSRunningApplication, Bool) -> Result?
    ) -> Result? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              ignoringBundleID == nil || app.bundleIdentifier != ignoringBundleID
        else {
            resetFocusSearch()
            return nil
        }

        let pid = app.processIdentifier
        let bundleID = app.bundleIdentifier ?? ""
        let isCodex = bundleID.lowercased() == "com.openai.codex"
        enableEnhancedAccessibilityIfNeeded(for: pid)

        let appRoot = AXUIElementCreateApplication(pid)
        let systemRoot = AXUIElementCreateSystemWide()
        var lastCandidate: AXUIElement?
        var lastCandidateRole: String?
        for root in [systemRoot, appRoot] {
            AXUIElementSetMessagingTimeout(root, messagingTimeout)
            guard let candidate = elementAttr(kAXFocusedUIElementAttribute as CFString, on: root),
                  lastCandidate.map({ !CFEqual($0, candidate) }) ?? true else { continue }
            lastCandidate = candidate
            var owner: pid_t = 0
            guard AXUIElementGetPid(candidate, &owner) == .success, owner == pid else { continue }
            AXUIElementSetMessagingTimeout(candidate, messagingTimeout)
            let role = stringAttr(kAXRoleAttribute as CFString, on: candidate)
            lastCandidateRole = role
            guard !isProtected(candidate, role: role) else {
                resetFocusSearch()
                return nil
            }
            // Codex can report its window or the whole conversation as focused.
            // Only the editor owns draft text and offsets into that draft.
            if isCodex && !isEditor(candidate, role: role) { continue }
            if let result = read(candidate, role, app, isCodex) {
                resetFocusSearch()
                return result
            }
        }

        guard shouldUseNestedFocusSearch(bundleIdentifier: bundleID, candidateRole: lastCandidateRole),
              let window = elementAttr(kAXFocusedWindowAttribute as CFString, on: appRoot) else {
            resetFocusSearch()
            return nil
        }
        let adapter = WebEditorFocusLocator<AXUIElement>.Adapter(
            equals: { CFEqual($0, $1) },
            isStillFocused: { boolAttr(kAXFocusedAttribute as CFString, on: $0) == true },
            matchesFocusedEditor: { node in
                guard boolAttr(kAXFocusedAttribute as CFString, on: node) == true else { return false }
                return isEditor(node, role: stringAttr(kAXRoleAttribute as CFString, on: node))
            },
            directChildren: childElements(of:)
        )
        guard let match = webFocusLocator.poll(in: window, adapter: adapter) else { return nil }
        let field = match.element
        var owner: pid_t = 0
        let role = stringAttr(kAXRoleAttribute as CFString, on: field)
        guard AXUIElementGetPid(field, &owner) == .success, owner == pid,
              isEditor(field, role: role), !isProtected(field, role: role) else { return nil }
        return read(field, role, app, isCodex)
    }

    private static func snapshot(
        for extracted: ExtractedAXText, focusedElement element: AXUIElement, app: NSRunningApplication
    ) -> ExternalFieldSnapshot {
        let bundleID = app.bundleIdentifier ?? ""
        let targetElement = extracted.sourceElement
        let effectiveRole = extracted.role
        let rawText = extracted.fullText
        let rawNS = rawText as NSString

        let rawSelection = rangeAttr(kAXSelectedTextRangeAttribute as CFString, on: targetElement)
            ?? extracted.selectionRangeUTF16
            ?? NSRange(location: rawNS.length, length: 0)
        let safeLoc = min(max(0, rawSelection.location), rawNS.length)
        let safeLen = min(max(0, rawSelection.length), rawNS.length - safeLoc)
        let clampedSelection = NSRange(location: safeLoc, length: safeLen)

        let (fullText, selection) = strippingChromiumInlineAutocomplete(
            value: rawText,
            selection: clampedSelection,
            role: effectiveRole,
            bundleIdentifier: bundleID
        )

        let nsText = fullText as NSString
        let preceding = nsText.substring(to: min(selection.location, nsText.length))
        let caretRect = resolveCocoaCaretRect(for: element, selection: selection, text: fullText)
            ?? (CFEqual(targetElement, element) ? nil : resolveCocoaCaretRect(for: targetElement, selection: selection, text: fullText))
            ?? fallbackMouseRect()

        if lastField.map({ !CFEqual($0.element, targetElement) }) ?? true {
            lastField = (targetElement, UUID())
        }
        return ExternalFieldSnapshot(
            applicationName: app.localizedName ?? "App",
            bundleIdentifier: bundleID,
            processIdentifier: app.processIdentifier,
            fullText: fullText,
            precedingText: preceding,
            selectionRangeUTF16: selection,
            caretScreenRect: caretRect,
            fieldIdentifier: lastField?.id,
            hasMarkedText: (rangeAttr("AXMarkedTextRange" as CFString, on: targetElement)?.length ?? 0) > 0
        )
    }

    private struct ExtractedAXText {
        let sourceElement: AXUIElement
        let role: String?
        let fullText: String
        let selectionRangeUTF16: NSRange?
    }

    private static let editableContainerRoles: Set<String> = [
        kAXTextFieldRole as String,
        kAXTextAreaRole as String,
        "AXWebArea",
        "AXComboBox"
    ]

    private static func extractTextWithParentFallback(
        startingAt element: AXUIElement,
        initialRole: String?
    ) -> ExtractedAXText? {
        let direct = extractText(from: element, role: initialRole)
        if let direct, !direct.fullText.isEmpty {
            return direct
        }

        // Walk up at most 3 ancestors to handle WebAreas / contenteditables where focus sits on
        // an inner text/group node while the parent editable container holds the text or markers.
        var current = element
        for _ in 0..<3 {
            guard let parent = elementAttr(kAXParentAttribute as CFString, on: current) else {
                break
            }
            AXUIElementSetMessagingTimeout(parent, messagingTimeout)
            let pRole = stringAttr(kAXRoleAttribute as CFString, on: parent)
            let pSubrole = stringAttr(kAXSubroleAttribute as CFString, on: parent)
            let pRoleDesc = stringAttr(kAXRoleDescriptionAttribute as CFString, on: parent)
            let pTitle = stringAttr(kAXTitleAttribute as CFString, on: parent)
            let pDesc = stringAttr(kAXDescriptionAttribute as CFString, on: parent)
            if isSecureField(role: pRole, subrole: pSubrole, roleDescription: pRoleDesc, title: pTitle, descriptionLabel: pDesc) {
                return nil
            }
            let isEditableContainer = (pRole.map { editableContainerRoles.contains($0) } ?? false)
                || (boolAttr("AXEditable" as CFString, on: parent) == true)
            if isEditableContainer,
               let parentText = extractText(from: parent, role: pRole),
               !parentText.fullText.isEmpty {
                return parentText
            }
            current = parent
        }

        return direct
    }

    private static func extractText(from element: AXUIElement, role: String?, fieldMarkersOnly: Bool = false) -> ExtractedAXText? {
        let rawValue = stringAttr(kAXValueAttribute as CFString, on: element)
        if let value = rawValue, !value.isEmpty {
            return ExtractedAXText(sourceElement: element, role: role, fullText: value, selectionRangeUTF16: nil)
        }

        if let charCount = intAttr(kAXNumberOfCharactersAttribute as CFString, on: element),
           charCount > 0,
           let rangeText = stringForRange(
               NSRange(location: 0, length: min(charCount, maxRangeFallbackChars)),
               on: element
           ),
           !rangeText.isEmpty {
            return ExtractedAXText(sourceElement: element, role: role, fullText: rangeText, selectionRangeUTF16: nil)
        }

        if let markerResult = extractTextViaTextMarkers(on: element, fieldOnly: fieldMarkersOnly) {
            return ExtractedAXText(
                sourceElement: element,
                role: role,
                fullText: markerResult.fullText,
                selectionRangeUTF16: markerResult.selectionRangeUTF16
            )
        }

        if let value = rawValue {
            return ExtractedAXText(sourceElement: element, role: role, fullText: value, selectionRangeUTF16: nil)
        }
        return nil
    }

    /// Reads text and caret selection via opaque Chromium/WebKit `AXTextMarker` APIs when a
    /// WebArea or contenteditable omits `AXValue` and `AXStringForRange`.
    private static func extractTextViaTextMarkers(on element: AXUIElement, fieldOnly: Bool) -> (fullText: String, selectionRangeUTF16: NSRange)? {
        guard let selectionRange = copyOpaqueAttribute("AXSelectedTextMarkerRange" as CFString, on: element),
              CFGetTypeID(selectionRange) == AXTextMarkerRangeGetTypeID() else { return nil }

        let docStart: CFTypeRef
        let docEnd: CFTypeRef
        if fieldOnly {
            guard let fieldRange = copyOpaqueParameterized(
                "AXTextMarkerRangeForUIElement" as CFString, parameter: element, on: element
            ), CFGetTypeID(fieldRange) == AXTextMarkerRangeGetTypeID() else { return nil }
            let range = unsafeBitCast(fieldRange, to: AXTextMarkerRange.self)
            docStart = AXTextMarkerRangeCopyStartMarker(range)
            docEnd = AXTextMarkerRangeCopyEndMarker(range)
        } else {
            guard let start = copyOpaqueAttribute("AXStartTextMarker" as CFString, on: element),
                  let end = copyOpaqueAttribute("AXEndTextMarker" as CFString, on: element) else { return nil }
            docStart = start
            docEnd = end
        }

        let markerRange = unsafeBitCast(selectionRange, to: AXTextMarkerRange.self)
        let selStart = AXTextMarkerRangeCopyStartMarker(markerRange)
        let selEnd = AXTextMarkerRangeCopyEndMarker(markerRange)

        let preMarkers = [docStart, selStart as CFTypeRef] as CFArray
        guard let preRange = copyOpaqueParameterized(
            "AXTextMarkerRangeForUnorderedTextMarkers" as CFString,
            parameter: preMarkers,
            on: element
        ),
              let beforeText = copyOpaqueParameterized(
                  "AXStringForTextMarkerRange" as CFString,
                  parameter: preRange,
                  on: element
              ) as? String
        else {
            return nil
        }

        let selectedText = (copyOpaqueParameterized(
            "AXStringForTextMarkerRange" as CFString,
            parameter: selectionRange,
            on: element
        ) as? String) ?? ""

        var afterText = ""
        let postMarkers = [selEnd as CFTypeRef, docEnd] as CFArray
        if let postRange = copyOpaqueParameterized(
            "AXTextMarkerRangeForUnorderedTextMarkers" as CFString,
            parameter: postMarkers,
            on: element
        ),
           let tail = copyOpaqueParameterized(
               "AXStringForTextMarkerRange" as CFString,
               parameter: postRange,
               on: element
           ) as? String {
            afterText = tail
        }

        let combined = beforeText + selectedText + afterText
        let beforeLen = (beforeText as NSString).length
        let selectedLen = (selectedText as NSString).length
        return (combined, NSRange(location: beforeLen, length: selectedLen))
    }

    public static func isSecureField(
        role: String?,
        subrole: String?,
        roleDescription: String?,
        title: String?,
        descriptionLabel: String?
    ) -> Bool {
        let fields = [role, subrole, roleDescription, title, descriptionLabel]
            .compactMap { $0?.lowercased() }
            .filter { !$0.isEmpty }
        return fields.contains { field in
            sensitiveMarkers.contains { field.contains($0) }
        }
    }

    // MARK: - Caret Geometry Resolution (AX top-left -> Cocoa bottom-left)

    private static func resolveCocoaCaretRect(
        for element: AXUIElement,
        selection: NSRange,
        text: String
    ) -> CGRect? {
        // 1. Previous character bounds trailing edge
        if selection.location > 0,
           let prevRect = boundsForRange(NSRange(location: selection.location - 1, length: 1), on: element),
           prevRect.height > 0, prevRect.width >= 0 {
            let cocoa = cocoaRect(fromAXRect: prevRect)
            return CGRect(x: cocoa.maxX, y: cocoa.minY, width: 2, height: max(16, cocoa.height))
        }

        // 2. Zero-length caret bounds
        if let zeroRect = boundsForRange(NSRange(location: selection.location, length: 0), on: element),
           zeroRect.height > 0 {
            let cocoa = cocoaRect(fromAXRect: zeroRect)
            return CGRect(x: cocoa.minX, y: cocoa.minY, width: 2, height: max(16, cocoa.height))
        }

        // 3. Chromium / WebKit AXSelectedTextMarkerRange fallback
        var markerRange: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, "AXSelectedTextMarkerRange" as CFString, &markerRange) == .success,
           let markerRange {
            var rawBounds: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                element,
                "AXBoundsForTextMarkerRange" as CFString,
                markerRange,
                &rawBounds
            ) == .success,
               let axVal = asAXValue(rawBounds),
               AXValueGetType(axVal) == .cgRect {
                var r = CGRect.zero
                if AXValueGetValue(axVal, .cgRect, &r), r.height > 0 {
                    let cocoa = cocoaRect(fromAXRect: r)
                    return CGRect(x: cocoa.minX, y: cocoa.minY, width: 2, height: max(16, cocoa.height))
                }
            }
        }

        // 4. Element AXFrame fallback
        if let frameAX = rectAttr("AXFrame" as CFString, on: element), !frameAX.isEmpty {
            let cocoa = cocoaRect(fromAXRect: frameAX)
            let linePrefix = ((text as NSString).substring(to: min(selection.location, (text as NSString).length)))
                .components(separatedBy: .newlines).last ?? ""
            let w = (linePrefix as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 14)]).width
            let x = min(cocoa.minX + 8 + w, cocoa.maxX - 8)
            return CGRect(x: x, y: cocoa.minY + 6, width: 2, height: min(22, cocoa.height))
        }

        return nil
    }

    private static func cocoaRect(fromAXRect axRect: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? 900
        let cocoaY = primaryHeight - axRect.origin.y - axRect.height
        return CGRect(x: axRect.origin.x, y: cocoaY, width: axRect.width, height: axRect.height)
    }

    private static func fallbackMouseRect() -> CGRect {
        let loc = NSEvent.mouseLocation
        return CGRect(x: loc.x, y: loc.y - 18, width: 2, height: 18)
    }

    private static func stringAttr(_ attr: CFString, on element: AXUIElement) -> String? {
        var val: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &val) == .success, let val else { return nil }
        if let s = val as? String { return s }
        if let attrStr = val as? NSAttributedString { return attrStr.string }
        return nil
    }

    private static func intAttr(_ attr: CFString, on element: AXUIElement) -> Int? {
        var val: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &val) == .success, let val else { return nil }
        if let num = val as? NSNumber { return num.intValue }
        return nil
    }

    private static func stringForRange(_ range: NSRange, on element: AXUIElement) -> String? {
        var cf = CFRange(location: range.location, length: range.length)
        guard let param = AXValueCreate(.cfRange, &cf) else { return nil }
        var val: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXStringForRangeParameterizedAttribute as CFString,
            param,
            &val
        ) == .success, let val else {
            return nil
        }
        if let s = val as? String { return s }
        if let attrStr = val as? NSAttributedString { return attrStr.string }
        return nil
    }

    private static func rangeAttr(_ attr: CFString, on element: AXUIElement) -> NSRange? {
        var val: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &val) == .success,
              let axVal = asAXValue(val),
              AXValueGetType(axVal) == .cfRange
        else {
            return nil
        }
        var cfRange = CFRange()
        guard AXValueGetValue(axVal, .cfRange, &cfRange), cfRange.location >= 0, cfRange.length >= 0 else {
            return nil
        }
        return NSRange(location: cfRange.location, length: cfRange.length)
    }

    private static func rectAttr(_ attr: CFString, on element: AXUIElement) -> CGRect? {
        var val: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &val) == .success,
              let axVal = asAXValue(val),
              AXValueGetType(axVal) == .cgRect
        else {
            return nil
        }
        var r = CGRect.zero
        return AXValueGetValue(axVal, .cgRect, &r) ? r : nil
    }

    private static func boundsForRange(_ range: NSRange, on element: AXUIElement) -> CGRect? {
        var cf = CFRange(location: range.location, length: range.length)
        guard let param = AXValueCreate(.cfRange, &cf) else { return nil }
        var val: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            param,
            &val
        ) == .success,
              let axVal = asAXValue(val),
              AXValueGetType(axVal) == .cgRect
        else {
            return nil
        }
        var r = CGRect.zero
        return AXValueGetValue(axVal, .cgRect, &r) ? r : nil
    }

    private static func asAXValue(_ ref: CFTypeRef?) -> AXValue? {
        guard let ref, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        return unsafeBitCast(ref, to: AXValue.self)
    }

    private static func boolAttr(_ attr: CFString, on element: AXUIElement) -> Bool? {
        var val: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &val) == .success, let val else { return nil }
        if let b = val as? Bool { return b }
        if let num = val as? NSNumber { return num.boolValue }
        return nil
    }

    private static func elementAttr(_ attr: CFString, on element: AXUIElement) -> AXUIElement? {
        var val: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &val) == .success,
              let val,
              CFGetTypeID(val) == AXUIElementGetTypeID()
        else {
            return nil
        }
        return unsafeBitCast(val, to: AXUIElement.self)
    }

    private static func childElements(of element: AXUIElement) -> [AXUIElement] {
        var val: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &val) == .success,
              let array = val as? [AnyObject]
        else {
            return []
        }
        return array.compactMap { candidate in
            let ref = candidate as CFTypeRef
            guard CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
            return unsafeBitCast(ref, to: AXUIElement.self)
        }
    }

    private static func copyOpaqueAttribute(_ attr: CFString, on element: AXUIElement) -> CFTypeRef? {
        var val: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &val) == .success else { return nil }
        return val
    }

    private static func copyOpaqueParameterized(
        _ attr: CFString,
        parameter: CFTypeRef,
        on element: AXUIElement
    ) -> CFTypeRef? {
        var val: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, attr, parameter, &val) == .success else {
            return nil
        }
        return val
    }
}
