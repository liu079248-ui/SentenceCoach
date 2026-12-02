import AppKit
import SwiftUI

/// File overview:
/// Lightweight daily menu bar popover & standalone Personal Weakness Ledger view.
///
/// Focuses strictly on daily writing progress (mode toggle, 4 daily metrics, top recurring
/// Chinglish weaknesses, bookmarked pairs, and Markdown export), while delegating model
/// downloads, engine configuration, and permissions to the dedicated persistent Settings window.
public struct CoachMenuBarView: View {
    @ObservedObject public var coordinator: SentenceCoachCoordinator
    @ObservedObject private var ledger: LearningLedgerStore
    @ObservedObject private var engineRouter: CoachEngineRouter

    public var onOpenPracticeWindow: (() -> Void)?
    public var onOpenQuickComposer: (() -> Void)?
    public var onOpenSettings: (() -> Void)?
    public var onOpenWelcome: (() -> Void)?
    public var onDismissPopover: (() -> Void)?
    public var onQuitApp: (() -> Void)?

    public init(
        coordinator: SentenceCoachCoordinator,
        onOpenPracticeWindow: (() -> Void)? = nil,
        onOpenQuickComposer: (() -> Void)? = nil,
        onOpenSettings: (() -> Void)? = nil,
        onOpenWelcome: (() -> Void)? = nil,
        onDismissPopover: (() -> Void)? = nil,
        onQuitApp: (() -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.ledger = coordinator.ledgerStore
        self.engineRouter = coordinator.engineRouter
        self.onOpenPracticeWindow = onOpenPracticeWindow
        self.onOpenQuickComposer = onOpenQuickComposer
        self.onOpenSettings = onOpenSettings
        self.onOpenWelcome = onOpenWelcome
        self.onDismissPopover = onDismissPopover
        self.onQuitApp = onQuitApp
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            statsGridSection

            Picker("", selection: $coordinator.menuBarSelectedTab) {
                Text("📊 高频弱点 Top 榜").tag(0)
                Text("★ 收藏好句 (\(ledger.data.bookmarks.count))").tag(1)
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            Group {
                if coordinator.menuBarSelectedTab == 1 {
                    bookmarksTab
                } else {
                    weaknessesTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()

            footerActionsSection
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(width: 484, height: 548, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Header & Mode Toggle

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("✍️ 写句子 · 英语写作教练")
                        .font(.system(size: 14.5, weight: .bold))
                    HStack(spacing: 6) {
                        Circle()
                            .fill(coordinator.isAccessibilityTrusted && coordinator.isEventTapActive ? Color.green : Color.orange)
                            .frame(width: 6, height: 6)
                        Text(engineRouter.compactFooterBanner)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                Button(action: { onOpenPracticeWindow?() }) {
                    Text("打开实战练习板")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                if let onDismissPopover {
                    Button(action: onDismissPopover) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("关闭菜单栏面板 (Esc)")
                    .accessibilityLabel("关闭面板")
                }
            }

            Picker("模式", selection: $coordinator.mode) {
                ForEach(CoachMode.allCases, id: \.self) { m in
                    Text(m.displayName).tag(m)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            Text(coordinator.mode.subtitle)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Daily Metrics Grid

    private var statsGridSection: some View {
        HStack(spacing: 8) {
            metricTile(
                value: "\(ledger.todaySentenceCount)",
                unit: "句",
                label: "今日独立手写",
                tint: .blue
            )
            metricTile(
                value: "\(ledger.todayFirstTryNaturalRatePercent)%",
                unit: "",
                label: "一次地道率",
                tint: .green
            )
            metricTile(
                value: "\(ledger.todayShadowTypedCount)",
                unit: "次",
                label: "影子跟打内化",
                tint: .purple
            )
            metricTile(
                value: "\(ledger.data.manualSelfFixCount)",
                unit: "次",
                label: "自主回退纠偏",
                tint: .orange
            )
        }
    }

    private func metricTile(value: String, unit: String, label: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(tint)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tint.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(tint.opacity(0.2), lineWidth: 1)
                )
        )
    }

    // MARK: - Tab 0: Frequent Weaknesses Top List

    private var weaknessesTab: some View {
        let items = ledger.topWeaknesses(limit: 6)
        return ScrollView {
            if items.isEmpty {
                VStack(spacing: 8) {
                    Text("🌱 还没有记录到高频中式英语弱点")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("在实战练习板或任意应用中手写完整英语句子（输入 . ? ! 结束），这里会自动为你统计专属弱点 Top 榜与真实错句对照。")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 44)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("TOP \(idx + 1) · \(item.errorTag)")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.primary)
                                Spacer()
                                CoachTagBadge("出现 \(item.count) 次", tint: .orange)
                            }
                            Text("原句：\(item.latestOriginal)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("✨ 地道：\(item.latestNativeUpgrade)")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("📌 \(item.latestReasonZh)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(0.04))
                        )
                    }
                }
            }
        }
    }

    // MARK: - Tab 1: Bookmarked Sentences

    private var bookmarksTab: some View {
        ScrollView {
            if ledger.data.bookmarks.isEmpty {
                VStack(spacing: 8) {
                    Text("☆ 暂无收藏好句")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("句末弹出点评卡片时，按 ⌘ + S 即可把「原句 → 母语地道版」收入对照本。")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 44)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(ledger.data.bookmarks) { bm in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(bm.errorTag)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.orange)
                                Spacer()
                                Button("移除") {
                                    ledger.removeBookmark(id: bm.id)
                                }
                                .font(.system(size: 10.5))
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                            }
                            Text("原句：\(bm.originalSentence)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("✨ \(bm.nativeUpgrade)")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("📌 \(bm.reasonZh)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(0.04))
                        )
                    }
                }
            }
        }
    }

    // MARK: - Footer Export, Settings & Quit

    private var footerActionsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                CoachActionButton(label: "📤 导出复习卡", emphasized: false, action: exportMarkdownReview)

                if let onOpenQuickComposer {
                    CoachActionButton(label: "⚡ 速写框", emphasized: false, action: onOpenQuickComposer)
                }

                if let onOpenSettings {
                    CoachActionButton(label: "⚙️ 设置…", emphasized: true, action: onOpenSettings)
                }

                if let onOpenWelcome {
                    CoachActionButton(label: "🧭 新手引导", emphasized: false, action: onOpenWelcome)
                }

                Spacer()

                if let onQuitApp {
                    Button("退出写句子", action: onQuitApp)
                        .font(.system(size: 11))
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
            }

            if let msg = coordinator.menuBarExportMessage {
                Text(msg)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.green)
                    .lineLimit(1)
            }
        }
    }

    private func exportMarkdownReview() {
        let md = ledger.exportMarkdown()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
        if let fileURL = try? ledger.exportMarkdownToFile() {
            coordinator.menuBarExportMessage = "✅ 已复制并导出至 \(fileURL.lastPathComponent)"
        } else {
            coordinator.menuBarExportMessage = "✅ 已复制 Markdown 复习卡到剪贴板"
        }
    }
}
