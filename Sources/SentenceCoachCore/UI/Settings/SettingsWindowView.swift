import AppKit
import SwiftUI

/// File overview:
/// Dedicated persistent macOS Settings view hosted by `SettingsCoordinator`.
/// Integrates shared `ModelDownloadCatalogView`, Accessibility & global monitoring switches,
/// keyboard shortcuts reference, and `GitHubReleaseUpdateService` update checking.
public struct SettingsWindowView: View {
    @ObservedObject public var settingsCoordinator: SettingsCoordinator
    @ObservedObject public var coachCoordinator: SentenceCoachCoordinator
    @ObservedObject public var downloadService: ModelDownloadService
    @ObservedObject public var updateService: GitHubReleaseUpdateService
    @ObservedObject private var engineRouter: CoachEngineRouter

    public var onOpenWelcomeWizard: (() -> Void)?
    public var onOpenPracticeWindow: (() -> Void)?

    public init(
        settingsCoordinator: SettingsCoordinator,
        coachCoordinator: SentenceCoachCoordinator,
        downloadService: ModelDownloadService,
        updateService: GitHubReleaseUpdateService,
        onOpenWelcomeWizard: (() -> Void)? = nil,
        onOpenPracticeWindow: (() -> Void)? = nil
    ) {
        self.settingsCoordinator = settingsCoordinator
        self.coachCoordinator = coachCoordinator
        self.downloadService = downloadService
        self.updateService = updateService
        self.engineRouter = coachCoordinator.engineRouter
        self.onOpenWelcomeWizard = onOpenWelcomeWizard
        self.onOpenPracticeWindow = onOpenPracticeWindow
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch settingsCoordinator.selectedTab {
                    case .engineAndModels:
                        engineAndModelsPane
                    case .monitoring:
                        monitoringPane
                    case .shortcuts:
                        shortcutsPane
                    case .about:
                        aboutPane
                    }
                }
                .padding(20)
            }
        }
        .frame(width: SettingsCoordinator.defaultWindowSize.width, height: SettingsCoordinator.defaultWindowSize.height)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("✍️ 写句子 · 偏好设置")
                        .font(.system(size: 15, weight: .bold))
                    Text(engineRouter.activeBackendBanner)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if let onOpenPracticeWindow {
                    CoachActionButton(label: "打开实战练习板", emphasized: true, action: onOpenPracticeWindow)
                }
            }

            Picker("", selection: $settingsCoordinator.selectedTab) {
                ForEach(SettingsTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - Pane 1: Engine & Models

    private var engineAndModelsPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            CoachSectionCard(title: "推理引擎选择", icon: "🧠") {
                Picker("本地引擎", selection: $engineRouter.preferredEngine) {
                    ForEach(CoachEngineKind.allCases, id: \.self) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .labelsHidden()

                HStack(spacing: 6) {
                    Circle()
                        .fill(engineRouter.isAppleModelAvailable ? Color.green : Color.secondary.opacity(0.5))
                        .frame(width: 7, height: 7)
                    Text("Apple 原生状态：\(engineRouter.appleAvailabilitySummary)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(engineRouter.isAppleModelAvailable ? .green : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if engineRouter.preferredEngine == .localGGUF
                || (!engineRouter.isAppleModelAvailable && engineRouter.preferredEngine == .appleFoundationModels) {
                CoachSectionCard(title: "本地 GGUF 模型下载与管理", icon: "🦙") {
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
                        compactMode: false
                    )

                    Text("💡 智能省内存已开启：闲置 5 分钟或系统内存紧张时自动释放显存，不影响日常办公。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if engineRouter.preferredEngine == .openAICompatible {
                CoachSectionCard(title: "OpenAI 兼容接口配置", icon: "🌐") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("仅当你显式选择此引擎时，当前句子才会发送到以下接口（支持本地 Ollama / 局域网 / HTTPS）。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        TextField("接口地址 (如 http://127.0.0.1:11434/v1/chat/completions)", text: $engineRouter.openAIConfig.endpointURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))

                        HStack(spacing: 8) {
                            TextField("模型名称 (如 qwen2.5:7b-instruct)", text: $engineRouter.openAIConfig.modelName)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12))

                            Button(coachCoordinator.isTestingEndpoint ? "测试中…" : "测试连接") {
                                coachCoordinator.isTestingEndpoint = true
                                Task {
                                    let res = await engineRouter.openAIEngine.testConnection(config: engineRouter.openAIConfig)
                                    coachCoordinator.menuBarConnectionMessage = res.message
                                    coachCoordinator.isTestingEndpoint = false
                                }
                            }
                            .controlSize(.small)
                            .disabled(coachCoordinator.isTestingEndpoint)
                        }

                        SecureField("API Key（本地 Ollama 可留空）", text: $engineRouter.openAIConfig.apiKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))

                        if let msg = coachCoordinator.menuBarConnectionMessage {
                            Text(msg)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Pane 2: Global Monitoring & Permissions

    private var monitoringPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            CoachSectionCard(title: "辅助功能与全局体验", icon: "🌍") {
                CoachToggleRow(
                    title: "跨软件全局辅助监听",
                    subtitle: "在 Notes、Slack、浏览器、邮件等支持辅助功能的输入框中实时写作指导",
                    isOn: $coachCoordinator.isGlobalMonitoringEnabled
                )
                Divider()
                CoachToggleRow(
                    title: "输入中文时自动浮现整句英译预览",
                    subtitle: "在外部短输入框打完中文并停顿 1.6 秒后自动预览英译；长篇中文文档自动静默，鼠标点击与方向键不会误触发",
                    isOn: $coachCoordinator.externalChinesePreviewEnabled
                )
                Divider()
                CoachToggleRow(
                    title: "鼠标划选英文时显示中文解读",
                    subtitle: "双击英文单词或拖选句子后自动浮现中文释义/译文",
                    isOn: $coachCoordinator.readingEnabled
                )
                if coachCoordinator.readingEnabled {
                    HStack(spacing: 8) {
                        Text("划词输出模式")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker("划词输出模式", selection: $coachCoordinator.readingTranslationMode) {
                            ForEach(ReadingTranslationMode.allCases) { mode in
                                Text(mode.shortLabel).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 220)
                    }
                    Text(coachCoordinator.readingTranslationMode.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Divider()
                CoachToggleRow(
                    title: "PDF / 网页划词兼容模式（无痕剪贴板兜底）",
                    subtitle: "在预览 Preview、Chrome PDF、Acrobat、Zotero 等未暴露 AX 的阅读器里划选英文时自动读取并还原剪贴板，自动合并 PDF 断行",
                    isOn: $coachCoordinator.pdfClipboardReadingEnabled
                )
                Divider()
                CoachToggleRow(
                    title: "显示输入框识别标记",
                    subtitle: "在当前已接管的外部输入框右上角显示小巧「写句子」图标（鼠标可点穿）",
                    isOn: $coachCoordinator.showsFieldMarker
                )
            }

            CoachSectionCard(title: "辅助功能权限状态", icon: "🔐") {
                HStack(spacing: 8) {
                    Circle()
                        .fill(coachCoordinator.isAccessibilityTrusted && coachCoordinator.isEventTapActive ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(accessibilityStatusLine)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                        if let lastApp = coachCoordinator.lastExternalAppName, coachCoordinator.isAccessibilityTrusted {
                            Text("最近捕获外部应用：\(lastApp)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    if !coachCoordinator.isAccessibilityTrusted {
                        CoachActionButton(label: "打开系统设置授权", emphasized: true) {
                            coachCoordinator.requestAccessibilityPermission()
                        }
                    }
                    CoachActionButton(label: "刷新状态", emphasized: false) {
                        coachCoordinator.refreshAccessibilityTrust()
                    }
                }

                if !coachCoordinator.isAccessibilityTrusted {
                    Text("提示：内置实战练习板无需辅助功能权限即可立即使用。点击「打开系统设置授权」后，将屏幕下方引导窗中的应用图标拖入「辅助功能」列表并开启开关。")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var accessibilityStatusLine: String {
        if coachCoordinator.isAccessibilityTrusted {
            if coachCoordinator.isEventTapActive {
                return "辅助功能已授权 · 全局键盘监听运行中"
            }
            return coachCoordinator.isGlobalMonitoringEnabled
                ? "辅助功能已授权 · 监听待激活（点击刷新重试）"
                : "辅助功能已授权 · 全局监听开关已关闭"
        }
        return "外部应用尚未授权（内置练习板可直接体验）"
    }

    // MARK: - Pane 3: Shortcuts

    private var shortcutsPane: some View {
        CoachSectionCard(title: "写作与复盘快捷键速查", icon: "⌨️") {
            VStack(spacing: 8) {
                shortcutRow(keys: "Tab", desc: "采纳第 1 个英文短语 / 一键搭配纠偏 / 替换为句末基础修正版")
                Divider()
                shortcutRow(keys: "1 / 2 / 3", desc: "英文输入时点选词组脚手架对应候选项（中文输入时交给系统输入法）")
                Divider()
                shortcutRow(keys: "⇧ + Tab", desc: "句末复盘卡片中一键替换为「✨ 母语地道版」整句")
                Divider()
                shortcutRow(keys: "⌘ + ⌥ + Return", desc: "将当前中文句替换为预览卡片中的英文译文")
                Divider()
                shortcutRow(keys: "⌘ + E", desc: "开启影子跟打内化模式，亲手逐字敲击点亮地道表达")
                Divider()
                shortcutRow(keys: "⌘ + S", desc: "收藏或取消收藏当前「原句 → 母语地道版」到个人对照本")
                Divider()
                shortcutRow(keys: "⌥ + Space", desc: "无需句末标点，立即主动发起整句复盘")
                Divider()
                shortcutRow(keys: "⌥ + ⇧ + Space", desc: "在微信或任意软件中唤起全局悬浮速写框（支持全套写作教练功能）")
                Divider()
                shortcutRow(keys: "⌘ + Return", desc: "在悬浮速写框中完成写作并自动粘贴回原应用")
                Divider()
                shortcutRow(keys: "Esc", desc: "关闭当前悬浮提示卡片 / 退出影子跟打并还原原句")
            }
        }
    }

    private func shortcutRow(keys: String, desc: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(keys)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.accentColor)
                .frame(width: 124, alignment: .leading)
            Text(desc)
                .font(.system(size: 12))
                .foregroundStyle(.primary.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    // MARK: - Pane 4: About & Updates

    private var aboutPane: some View {
        let version = updateService.currentVersion
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return VStack(alignment: .leading, spacing: 12) {
            CoachSectionCard(title: "关于写句子（SentenceCoach）", icon: "✍️") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("版本 \(version) (Build \(build)) · MIT License")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("专为中文母语者打造的本地优先 macOS 英语写作教练。所有默认模型推理均在本机完成，零遥测、不上传输入历史。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        if let onOpenWelcomeWizard {
                            CoachActionButton(label: "🧭 重新查看新手引导", emphasized: true, action: onOpenWelcomeWizard)
                        }
                        CoachActionButton(label: "🌐 打开 GitHub 仓库", emphasized: false) {
                            if let url = URL(string: "https://github.com/\(updateService.repoSlug)") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                    .padding(.top, 4)
                }
            }

            CoachSectionCard(title: "版本更新检查", icon: "🚀") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        CoachActionButton(label: "🔍 检查 GitHub 最新版本", emphasized: true) {
                            Task { await updateService.checkForUpdates() }
                        }

                        switch updateService.status {
                        case .idle:
                            Text("仅在点击时查询 GitHub Releases，不后台静默联网。")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        case .checking:
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("正在检查最新版本…")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                        case .upToDate(let current):
                            CoachTagBadge("✓ 已是最新版 v\(current)", tint: .green)
                        case .updateAvailable(let info):
                            CoachTagBadge("✨ 发现新版本 v\(info.version)", tint: .accentColor)
                        case .failed(let msg):
                            Text(msg)
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    if case .updateAvailable(let info) = updateService.status {
                        Divider()
                        HStack(spacing: 8) {
                            CoachActionButton(label: "⬇️ 下载最新 DMG", emphasized: true) {
                                NSWorkspace.shared.open(info.dmgDownloadURL ?? info.htmlURL)
                            }
                            CoachActionButton(label: settingsCoordinator.copiedBrewCommand ? "✓ 已复制 brew 升级命令" : "🍺 复制 Homebrew 升级命令", emphasized: false) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString("brew upgrade --cask sentencecoach", forType: .string)
                                settingsCoordinator.copiedBrewCommand = true
                            }
                            CoachActionButton(label: "查看更新说明", emphasized: false) {
                                NSWorkspace.shared.open(info.htmlURL)
                            }
                        }
                    }
                }
            }
        }
    }
}
