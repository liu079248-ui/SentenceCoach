import AppKit
import SwiftUI

/// File overview:
/// Owns the persistent macOS Settings window (`⌘,`) for SentenceCoach.
///
/// Hosts inference engine & GGUF model downloads, global Accessibility monitoring controls,
/// shortcuts cheatsheet, and GitHub Releases update checks inside one dedicated window.
public enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
    case engineAndModels
    case monitoring
    case shortcuts
    case about

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .engineAndModels: return "🧠 引擎与模型"
        case .monitoring: return "🌍 全局辅助"
        case .shortcuts: return "⌨️ 快捷键"
        case .about: return "ℹ️ 关于与更新"
        }
    }
}

@MainActor
public final class SettingsCoordinator: ObservableObject {
    public static let defaultWindowSize = NSSize(width: 650, height: 590)

    @Published public var selectedTab: SettingsTab = .engineAndModels
    @Published public var copiedBrewCommand: Bool = false

    public unowned let coordinator: SentenceCoachCoordinator
    public let downloadService: ModelDownloadService
    public let updateService: GitHubReleaseUpdateService

    public var onOpenWelcomeWizard: (() -> Void)?
    public var onOpenPracticeWindow: (() -> Void)?
    public private(set) var window: NSWindow?

    public init(
        coordinator: SentenceCoachCoordinator,
        downloadService: ModelDownloadService,
        updateService: GitHubReleaseUpdateService
    ) {
        self.coordinator = coordinator
        self.downloadService = downloadService
        self.updateService = updateService
    }

    @discardableResult
    public func show(tab: SettingsTab? = nil) -> NSWindow {
        if let tab {
            selectedTab = tab
        }
        coordinator.refreshAccessibilityTrust()
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.coordinator.engineRouter.refreshStatusAsync()
            await self.downloadService.refreshStatesAsync()
        }

        if let existing = window {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return existing
        }

        let rootView = SettingsWindowView(
            settingsCoordinator: self,
            coachCoordinator: coordinator,
            downloadService: downloadService,
            updateService: updateService,
            onOpenWelcomeWizard: { [weak self] in
                self?.onOpenWelcomeWizard?()
            },
            onOpenPracticeWindow: { [weak self] in
                self?.onOpenPracticeWindow?()
            }
        )
        let host = NSHostingView(rootView: rootView)
        host.frame = NSRect(origin: .zero, size: Self.defaultWindowSize)

        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultWindowSize),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "写句子 · 偏好设置"
        win.isReleasedWhenClosed = false
        win.contentView = host
        win.setContentSize(Self.defaultWindowSize)
        win.center()
        self.window = win

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        return win
    }
}
