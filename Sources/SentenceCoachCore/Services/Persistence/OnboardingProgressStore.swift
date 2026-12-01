import Foundation

/// File overview:
/// Persists first-run onboarding completion and furthest visited step in `UserDefaults` so
/// users who quit or restart macOS mid-setup (for example after granting Accessibility
/// permission) resume smoothly at the exact step they reached.
public enum WelcomeStep: Int, CaseIterable, Codable, Sendable {
    case intro = 0
    case permissions = 1
    case engineAndModel = 2
    case ready = 3

    public var title: String {
        switch self {
        case .intro: return "欢迎使用"
        case .permissions: return "辅助功能"
        case .engineAndModel: return "引擎与模型"
        case .ready: return "准备就绪"
        }
    }

    public var next: WelcomeStep? {
        WelcomeStep(rawValue: rawValue + 1)
    }

    public var previous: WelcomeStep? {
        WelcomeStep(rawValue: rawValue - 1)
    }
}

public struct OnboardingProgress: Equatable, Sendable {
    public static let currentVersion = 1

    public let completedVersion: Int
    public let resumeStep: WelcomeStep

    public var isCompleted: Bool {
        completedVersion >= Self.currentVersion
    }

    public init(completedVersion: Int = 0, resumeStep: WelcomeStep = .intro) {
        self.completedVersion = completedVersion
        self.resumeStep = resumeStep
    }
}

public final class OnboardingProgressStore {
    private static let completedVersionKey = "SentenceCoach.onboardingCompletedVersion"
    private static let resumeStepKey = "SentenceCoach.onboardingResumeStep"

    private let userDefaults: UserDefaults

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    public func load() -> OnboardingProgress {
        let completed = userDefaults.integer(forKey: Self.completedVersionKey)
        let rawStep = userDefaults.integer(forKey: Self.resumeStepKey)
        let step = WelcomeStep(rawValue: rawStep) ?? .intro
        return OnboardingProgress(completedVersion: completed, resumeStep: step)
    }

    public func saveResumeStep(_ step: WelcomeStep) {
        userDefaults.set(step.rawValue, forKey: Self.resumeStepKey)
    }

    public func markCompleted() {
        userDefaults.set(OnboardingProgress.currentVersion, forKey: Self.completedVersionKey)
        userDefaults.set(WelcomeStep.intro.rawValue, forKey: Self.resumeStepKey)
    }

    public func reset() {
        userDefaults.removeObject(forKey: Self.completedVersionKey)
        userDefaults.removeObject(forKey: Self.resumeStepKey)
    }
}
