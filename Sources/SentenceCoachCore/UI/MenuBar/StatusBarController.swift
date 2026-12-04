import AppKit
import Combine
import SwiftUI

/// Owns the macOS top-right `NSStatusItem` (`✍️`) and `NSPopover`, plus a detachable standalone
/// Weakness Ledger window so users (and `--ctl open-menubar` / screenshots) can inspect & capture Scene 4 cleanly.
@MainActor
public final class StatusBarController: NSObject, NSPopoverDelegate {
    /// Fixed dimensions shared by both the menu bar `NSPopover` and standalone ledger window so
    /// switching tabs or toggling permission hints never resizes the popover or clips the top edge.
    public static let popoverSize = NSSize(width: 496, height: 590)

    public unowned let coordinator: SentenceCoachCoordinator
    public let downloadService: ModelDownloadService
    public let updateService: GitHubReleaseUpdateService
    public private(set) var statusItem: NSStatusItem?
    public let popover: NSPopover
    public private(set) var standaloneLedgerWindow: NSWindow?

    public var onOpenPracticeWindow: (() -> Void)?
    public var onOpenQuickComposer: (() -> Void)?
    public var onOpenSettings: (() -> Void)?
    public var onOpenWelcome: (() -> Void)?
    public var onQuitApp: (() -> Void)?

    private var cancellables = Set<AnyCancellable>()
    private var globalMouseDownMonitor: Any?
    private var localKeyDownMonitor: Any?
    private var appResignActiveObserver: NSObjectProtocol?

    public init(
        coordinator: SentenceCoachCoordinator,
        downloadService: ModelDownloadService? = nil,
        updateService: GitHubReleaseUpdateService? = nil
    ) {
        self.coordinator = coordinator
        self.downloadService = downloadService ?? ModelDownloadService(probeOnInit: false)
        self.updateService = updateService ?? GitHubReleaseUpdateService()
        self.popover = NSPopover()
        super.init()

        popover.delegate = self
        popover.behavior = .transient
        popover.animates = true
        popover.contentSize = Self.popoverSize
    }

    deinit {
        if let monitor = globalMouseDownMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let monitor = localKeyDownMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let observer = appResignActiveObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(toggleStatusPopover(_:))
            updateStatusButtonLabel(button)
        }
        self.statusItem = item
        rebuildPopoverContent()

        coordinator.$mode
            .sink { [weak self] _ in
                guard let self, let btn = self.statusItem?.button else { return }
                self.updateStatusButtonLabel(btn)
            }
            .store(in: &cancellables)
    }

    private func updateStatusButtonLabel(_ button: NSStatusBarButton) {
        button.title = coordinator.mode == .practice ? "✍️🌱" : "✍️⚡"
        button.toolTip = "写句子 · 英语写作教练 (\(coordinator.mode.displayName))"
    }

    private func makeMenuBarRootView(isPopover: Bool) -> CoachMenuBarView {
        CoachMenuBarView(
            coordinator: coordinator,
            downloadService: downloadService,
            updateService: updateService,
            onOpenPracticeWindow: { [weak self] in
                self?.closePopover()
                self?.onOpenPracticeWindow?()
            },
            onOpenQuickComposer: { [weak self] in
                self?.closePopover()
                self?.onOpenQuickComposer?()
            },
            onOpenSettings: { [weak self] in
                self?.closePopover()
                self?.onOpenSettings?()
            },
            onOpenWelcome: { [weak self] in
                self?.closePopover()
                self?.onOpenWelcome?()
            },
            onDismissPopover: isPopover ? { [weak self] in
                self?.closePopover()
            } : nil,
            onQuitApp: { [weak self] in
                self?.closePopover()
                self?.onQuitApp?()
            }
        )
    }

    private func rebuildPopoverContent() {
        let hc = NSHostingController(rootView: makeMenuBarRootView(isPopover: true))
        if #available(macOS 13.0, *) {
            // Disable automatic SwiftUI-driven window resizing so the menu bar popover never jumps or clips at the top.
            hc.sizingOptions = []
        }
        hc.preferredContentSize = Self.popoverSize
        popover.contentSize = Self.popoverSize
        popover.contentViewController = hc
    }

    public func closePopover(_ sender: AnyObject? = nil) {
        removeDismissMonitors()
        popover.performClose(sender)
        popover.close()
    }

    private func installDismissMonitors() {
        removeDismissMonitors()

        globalMouseDownMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.closePopover()
            }
        }

        localKeyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                Task { @MainActor [weak self] in
                    self?.closePopover()
                }
                return nil
            }
            return event
        }

        appResignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: NSApp,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.closePopover()
            }
        }
    }

    private func removeDismissMonitors() {
        if let monitor = globalMouseDownMonitor {
            NSEvent.removeMonitor(monitor)
            globalMouseDownMonitor = nil
        }
        if let monitor = localKeyDownMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyDownMonitor = nil
        }
        if let observer = appResignActiveObserver {
            NotificationCenter.default.removeObserver(observer)
            appResignActiveObserver = nil
        }
    }

    public func popoverDidClose(_ notification: Notification) {
        removeDismissMonitors()
    }

    @objc public func toggleStatusPopover(_ sender: AnyObject?) {
        if popover.isShown || (popover.contentViewController?.view.window?.isVisible == true) {
            closePopover(sender)
            return
        }
        coordinator.refreshAccessibilityTrust()
        rebuildPopoverContent()
        if let button = statusItem?.button {
            popover.contentSize = Self.popoverSize
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            installDismissMonitors()
        } else {
            openStandaloneLedgerWindow()
        }
    }

    /// Opens or focuses a crisp standalone window hosting `CoachMenuBarView` ("个人弱点本与模型设置").
    /// Triggered from the Practice Window's "个人弱点本" button or `--ctl open-menubar`.
    @discardableResult
    public func openStandaloneLedgerWindow() -> NSWindow {
        coordinator.refreshAccessibilityTrust()
        let size = Self.popoverSize
        if let existing = standaloneLedgerWindow {
            if let host = existing.contentView as? NSHostingView<CoachMenuBarView> {
                host.rootView = makeMenuBarRootView(isPopover: false)
                host.frame = NSRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
            }
            existing.setContentSize(size)
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return existing
        }

        let host = NSHostingView(rootView: makeMenuBarRootView(isPopover: false))
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()

        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "写句子 · 个人弱点本与模型设置"
        win.isReleasedWhenClosed = false
        win.contentView = host
        win.setContentSize(size)
        win.center()
        self.standaloneLedgerWindow = win

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        return win
    }
}
