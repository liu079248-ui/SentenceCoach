import SwiftUI

/// File overview:
/// Canonical visual primitives for SentenceCoach floating HUD cards, onboarding guides,
/// menu bar popovers, and Settings views.
///
/// Why this file exists:
/// All coaching cards (vocabulary scaffold, inline collocation, sentence review, Chinese-to-English
/// translation preview, English selection reading card, shadow typing, and accessibility guidance)
/// share one cohesive visual vocabulary — solid native window background, accent-tinted border,
/// soft shadow, semantic badges, and compact shortcut buttons — preventing newly added features
/// from drifting into mismatched materials or button styles.
public struct CoachCardSurface: View {
    public let borderColor: Color
    public let cornerRadius: CGFloat

    public init(borderColor: Color = Color.accentColor.opacity(0.55), cornerRadius: CGFloat = 11) {
        self.borderColor = borderColor
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color(nsColor: .windowBackgroundColor))
            .shadow(color: .black.opacity(0.18), radius: 10, x: 0, y: 4)
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1.2)
            )
    }
}

public struct CoachActionButton: View {
    public let label: String
    public let emphasized: Bool
    public let action: () -> Void

    public init(label: String, emphasized: Bool = false, action: @escaping () -> Void) {
        self.label = label
        self.emphasized = emphasized
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: emphasized ? .semibold : .regular))
                .foregroundStyle(emphasized ? Color.accentColor : .primary.opacity(0.85))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(emphasized ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(emphasized ? Color.accentColor.opacity(0.4) : Color.clear, lineWidth: 1)
                        )
                )
        }
        .buttonStyle(.plain)
    }
}

public struct CoachTagBadge: View {
    public let text: String
    public let tint: Color

    public init(_ text: String, tint: Color = .accentColor) {
        self.text = text
        self.tint = tint
    }

    public var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(tint.opacity(0.14))
            )
    }
}

/// Unified settings row with a left-aligned title/subtitle and right-aligned native switch.
public struct CoachToggleRow: View {
    public let title: String
    public let subtitle: String?
    @Binding public var isOn: Bool

    public init(title: String, subtitle: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.subtitle = subtitle
        self._isOn = isOn
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}

/// Subtle grouped container used inside Settings and Onboarding panes.
public struct CoachSectionCard<Content: View>: View {
    public let title: String?
    public let icon: String?
    @ViewBuilder public let content: () -> Content

    public init(title: String? = nil, icon: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                HStack(spacing: 6) {
                    if let icon {
                        Text(icon)
                            .font(.system(size: 13))
                    }
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                }
            }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.035))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
        )
    }
}
