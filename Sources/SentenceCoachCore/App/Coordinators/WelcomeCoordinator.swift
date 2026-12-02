import AppKit
import SwiftUI

/// File overview:
/// Owns the first-run onboarding wizard window (`WelcomeView`) and persists step progress via
/// `OnboardingProgressStore` so new GitHub users are guided smoothly through permissions,
/// engine/model setup (including 1-click GGUF downloads), and quick shortcuts.
@MainActor
public final class WelcomeCoordinator: NSObject, ObservableObject, NSWindowDelegate {
    public static let windowSize = NSSize(width: 620, height: 560)

    @Published public var currentStep: WelcomeStep = .intro {
        didSet {
            progressStore.saveResumeStep(currentStep)
        }
    }

    public unowned let coachCoordinator: SentenceCoachCoordinator
    public let downloadService: ModelDownloadService
    public let progressStore: OnboardingProgressStore

    public var onFinishAndOpenPractice: (() -> Void)?
    public private(set) var window: NSWindow?

    public init(
        coachCoordinator: SentenceCoachCoordinator,
        downloadService: ModelDownloadService,
        progressStore: OnboardingProgressStore = OnboardingProgressStore()
    ) {
        self.coachCoordinator = coachCoordinator
        self.downloadService = downloadService
        self.progressStore = progressStore
        super.init()
    }

    /// Shows the onboarding wizard automatically on first launch unless completed.
    public func presentIfNeeded() {
        let progress = progressStore.load()
        guard !progress.isCompleted else { return }
        show(initialStep: progress.resumeStep)
    }

    /// Manual entry point to reopen the onboarding wizard from Menu Bar, Settings, or `--ctl`.
    @discardableResult
    public func show(initialStep: WelcomeStep = .intro) -> NSWindow {
        coachCoordinator.refreshAccessibilityTrust()
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.coachCoordinator.engineRouter.refreshStatusAsync()
            await self.downloadService.refreshStatesAsync()
        }
        currentStep = initialStep

        if let existing = window {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return existing
        }

        let host = NSHostingView(rootView: makeRootView())
        host.frame = NSRect(origin: .zero, size: Self.windowSize)

        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.windowSize),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "欢迎使用写句子 · 新手配置向导"
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentView = host
        win.setContentSize(Self.windowSize)
        win.center()
        self.window = win

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        return win
    }

    private func makeRootView() -> WelcomeView {
        WelcomeView(
            welcomeCoordinator: self,
            coachCoordinator: coachCoordinator,
            downloadService: downloadService,
            onComplete: { [weak self] in
                guard let self else { return }
                self.progressStore.markCompleted()
                self.window?.orderOut(nil)
                self.onFinishAndOpenPractice?()
            }
        )
    }
}
