import AppKit
import SwiftUI

/// File overview:
/// Unified menu bar popover & standalone Personal Weakness Ledger view.
///
/// Combines daily writing metrics, quick mode & reading-translation switches (`仅翻译` / `翻译 + 语法`),
/// top recurring Chinglish weaknesses, bookmarked pairs, and full inline Settings (global monitoring,
/// engine & local GGUF model catalog, shortcuts, and update checker) without requiring a separate window.
public struct CoachMenuBarView: View {
    @ObservedObject public var coordinator: SentenceCoachCoordinator
    @ObservedObject private var ledger: LearningLedgerStore
    @ObservedObject private var engineRouter: CoachEngineRouter
    @ObservedObject private var downloadService: ModelDownloadService
    @ObservedObject private var updateService: GitHubReleaseUpdateService

    public var onOpenPracticeWindow: (() -> Void)?
    public var onOpenQuickComposer: (() -> Void)?
    public var onOpenSettings: (() -> Void)?
    public var onOpenWelcome: (() -> Void)?
    public var onDismissPopover: (() -> Void)?
    public var onQuitApp: (() -> Void)?

    public init(
        coordinator: SentenceCoachCoordinator,
        downloadService: ModelDownloadService? = nil,
        updateService: GitHubReleaseUpdateService? = nil,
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
        self.downloadService = downloadService ?? ModelDownloadService(probeOnInit: false)
        self.updateService = updateService ?? GitHubReleaseUpdateService()
        self.onOpenPracticeWindow = onOpenPracticeWindow
        self.onOpenQuickComposer = onOpenQuickComposer
        self.onOpenSettings = onOpenSettings
        self.onOpenWelcome = onOpenWelcome
        self.onDismissPopover = onDismissPopover
        self.onQuitApp = onQuitApp
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerSection

            if coordinator.menuBarSelectedTab != 2 {
                statsGridSection
            }

            Picker("", selection: $coordinator.menuBarSelectedTab) {
                Text("📊 弱点榜").tag(0)
                Text("★ 收藏 (\(ledger.data.bookmarks.count))").tag(1)
                Text("⚙️ 设置").tag(2)
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            Group {
                switch coordinator.menuBarSelectedTab {
                case 1:
                    bookmarksTab
                case 2:
                    inlineSettingsTab
                default:
                    weaknessesTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()

            footerActionsSection
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(
            width: StatusBarController.popoverSize.width,
            height: StatusBarController.popoverSize.height,
            alignment: .topLeading
        )
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Header, Coach Mode & Reading Translation Mode

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 7) {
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

            HStack(spacing: 8) {
                Text("划词翻译")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Picker("划词翻译模式", selection: $coordinator.readingTranslationMode) {
                    ForEach(ReadingTranslationMode.allCases) { mode in
                        Text(mode.shortLabel).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .help(coordinator.readingTranslationMode.subtitle)
            }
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
        .padding(.vertical, 7)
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

    // MARK: - Tab 2: Inline Settings (No Separate Window Needed)

    private var inlineSettingsTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("设置分类", selection: $coordinator.menuBarSettingsSubTab) {
                Text("全局辅助").tag(0)
                Text("引擎与模型").tag(1)
                Text("快捷键").tag(2)
                Text("关于与更新").tag(3)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    switch coordinator.menuBarSettingsSubTab {
                    case 1:
                        inlineEngineAndModelsPane
                    case 2:
                        inlineShortcutsPane
                    case 3:
                        inlineAboutPane
                    default:
                        inlineMonitoringPane
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var inlineMonitoringPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            CoachSectionCard(title: "划词与全局体验", icon: "🌍") {
                CoachToggleRow(
                    title: "跨软件全局辅助监听",
                    subtitle: "在 Notes、Slack、浏览器、邮件等输入框中实时写作指导",
                    isOn: $coordinator.isGlobalMonitoringEnabled
                )
                Divider()
                CoachToggleRow(
                    title: "输入中文时自动浮现整句英译预览",
                    subtitle: "在外部短输入框打完中文停顿 1.6 秒后预览英译；长篇中文文档自动静默",
                    isOn: $coordinator.externalChinesePreviewEnabled
                )
                Divider()
                CoachToggleRow(
                    title: "鼠标划选英文时显示中文解读",
                    subtitle: coordinator.readingTranslationMode.subtitle,
                    isOn: $coordinator.readingEnabled
                )
                Divider()
                CoachToggleRow(
                    title: "PDF / 网页划词兼容模式（无痕剪贴板兜底）",
                    subtitle: "在 Preview、Chrome PDF、Acrobat、Zotero 里划选英文自动合并断行并还原剪贴板",
                    isOn: $coordinator.pdfClipboardReadingEnabled
                )
                Divider()
                CoachToggleRow(
                    title: "显示输入框识别标记",
                    subtitle: "在已接管的外部输入框右上角显示小巧「写句子」图标",
                    isOn: $coordinator.showsFieldMarker
                )
            }

            CoachSectionCard(title: "辅助功能权限", icon: "🔐") {
                HStack(spacing: 8) {
                    Circle()
                        .fill(coordinator.isAccessibilityTrusted && coordinator.isEventTapActive ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(accessibilityStatusLine)
                            .font(.system(size: 11.5, weight: .medium))
                        if let lastApp = coordinator.lastExternalAppName, coordinator.isAccessibilityTrusted {
                            Text("最近捕获：\(lastApp)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                    if !coordinator.isAccessibilityTrusted {
                        CoachActionButton(label: "去授权", emphasized: true) {
                            coordinator.requestAccessibilityPermission()
                        }
                    }
                    CoachActionButton(label: "刷新", emphasized: false) {
                        coordinator.refreshAccessibilityTrust()
                    }
                }
            }
        }
    }

    private var accessibilityStatusLine: String {
        if coordinator.isAccessibilityTrusted {
            if coordinator.isEventTapActive {
                return "辅助功能已授权 · 全局监听运行中"
            }
            return coordinator.isGlobalMonitoringEnabled
                ? "辅助功能已授权 · 监听待激活"
                : "辅助功能已授权 · 全局监听已关闭"
        }
        return "外部应用尚未授权（练习板可用）"
    }

    private var inlineEngineAndModelsPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            CoachSectionCard(title: "推理引擎选择", icon: "🧠") {
                Picker("本地引擎", selection: $engineRouter.preferredEngine) {
                    ForEach(CoachEngineKind.allCases, id: \.self) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .labelsHidden()

                Text(engineRouter.activeBackendBanner)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if engineRouter.preferredEngine == .localGGUF
                || (!engineRouter.isAppleModelAvailable && engineRouter.preferredEngine == .appleFoundationModels) {
                CoachSectionCard(title: "本地 GGUF 模型管理", icon: "🦙") {
                    if !engineRouter.discoveredGGUFModels.isEmpty {
                        Picker("当前选用模型", selection: Binding(
                            get: { engineRouter.selectedGGUFFilename ?? "" },
                            set: { engineRouter.selectedGGUFFilename = $0 }
                        )) {
                            ForEach(engineRouter.discoveredGGUFModels) { model in
                                Text(model.displayName).tag(model.filename)
                            }
                        }
                        Divider()
                    }

                    ModelDownloadCatalogView(
                        downloadService: downloadService,
                        engineRouter: engineRouter,
                        compactMode: true
                    )
                }
            }

            if engineRouter.preferredEngine == .openAICompatible {
                CoachSectionCard(title: "OpenAI 兼容接口", icon: "🌐") {
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("接口地址 (如 http://127.0.0.1:11434/v1/chat/completions)", text: $engineRouter.openAIConfig.endpointURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5))

                        HStack(spacing: 6) {
                            TextField("模型名 (如 qwen2.5:7b-instruct)", text: $engineRouter.openAIConfig.modelName)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5))

                            Button(coordinator.isTestingEndpoint ? "测试中…" : "测试") {
                                coordinator.isTestingEndpoint = true
                                Task {
                                    let res = await engineRouter.openAIEngine.testConnection(config: engineRouter.openAIConfig)
                                    coordinator.menuBarConnectionMessage = res.message
                                    coordinator.isTestingEndpoint = false
                                }
                            }
                            .controlSize(.small)
                            .disabled(coordinator.isTestingEndpoint)
                        }

                        SecureField("API Key（本地 Ollama 可留空）", text: $engineRouter.openAIConfig.apiKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5))

                        if let msg = coordinator.menuBarConnectionMessage {
                            Text(msg)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private var inlineShortcutsPane: some View {
        CoachSectionCard(title: "写作与复盘快捷键", icon: "⌨️") {
            VStack(spacing: 6) {
                inlineShortcutRow(keys: "Tab", desc: "采纳首选词组 / 搭配纠偏 / 替换为修正版")
                Divider()
                inlineShortcutRow(keys: "⇧ + Tab", desc: "句末复盘中一键替换为「母语地道版」")
                Divider()
                inlineShortcutRow(keys: "⌘ + ⌥ + ↩", desc: "填入中文整句英译预览或 ?拼音 译法")
                Divider()
                inlineShortcutRow(keys: "⌘ + E", desc: "开启影子跟打内化模式")
                Divider()
                inlineShortcutRow(keys: "⌘ + S", desc: "收藏当前原句与地道对照")
                Divider()
                inlineShortcutRow(keys: "⌥ + Space", desc: "主动发起当前句子复盘")
                Divider()
                inlineShortcutRow(keys: "⌥ + ⇧ + Space", desc: "在微信或任意软件中唤起全局悬浮速写框")
                Divider()
                inlineShortcutRow(keys: "⌘ + Return", desc: "速写框完成写作并自动粘贴回原应用")
                Divider()
                inlineShortcutRow(keys: "Esc", desc: "收起浮窗 / 退出影子跟打")
            }
        }
    }

    private func inlineShortcutRow(keys: String, desc: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(keys)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.accentColor)
                .frame(width: 98, alignment: .leading)
            Text(desc)
                .font(.system(size: 11.5))
                .foregroundStyle(.primary.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private var inlineAboutPane: some View {
        let version = updateService.currentVersion
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return VStack(alignment: .leading, spacing: 10) {
            CoachSectionCard(title: "写句子（SentenceCoach）", icon: "✍️") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("版本 \(version) (Build \(build)) · MIT License")
                        .font(.system(size: 12, weight: .semibold))
                    Text("本地优先 macOS 英语写作教练，默认推理全在本机完成，零遥测。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        CoachActionButton(label: "🔍 检查更新", emphasized: true) {
                            Task { await updateService.checkForUpdates() }
                        }
                        CoachActionButton(label: "🌐 GitHub", emphasized: false) {
                            if let url = URL(string: "https://github.com/\(updateService.repoSlug)") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        if let onOpenSettings {
                            CoachActionButton(label: "独立窗口", emphasized: false, action: onOpenSettings)
                        }
                    }

                    switch updateService.status {
                    case .idle:
                        EmptyView()
                    case .checking:
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("正在检查最新版本…")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    case .upToDate(let current):
                        CoachTagBadge("✓ 已是最新版 v\(current)", tint: .green)
                    case .updateAvailable(let info):
                        HStack(spacing: 8) {
                            CoachTagBadge("✨ 新版本 v\(info.version)", tint: .accentColor)
                            CoachActionButton(label: "⬇️ 下载 DMG", emphasized: true) {
                                NSWorkspace.shared.open(info.dmgDownloadURL ?? info.htmlURL)
                            }
                        }
                    case .failed(let msg):
                        Text(msg)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
    }

    // MARK: - Footer Export, Quick Composer & Quit

    private var footerActionsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                CoachActionButton(label: "📤 导出复习卡", emphasized: false, action: exportMarkdownReview)

                if let onOpenQuickComposer {
                    CoachActionButton(label: "⚡ 速写框", emphasized: false, action: onOpenQuickComposer)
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
