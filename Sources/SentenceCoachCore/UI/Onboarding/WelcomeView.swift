import SwiftUI

/// File overview:
/// Four-step guided onboarding wizard for new SentenceCoach users:
///   1. Intro (4 core in-flow English coaching scenarios)
///   2. Accessibility permission setup (with live trust check + optional skip)
///   3. Engine & Local Model selection (auto-detects Apple Intelligence or 1-click GGUF download)
///   4. Ready & quick shortcuts tour
///
/// Layout invariant: the Back / Continue footer is pinned outside the scrolling body so tall
/// content (such as model download rows) can never push navigation buttons off-screen.
public struct WelcomeView: View {
    @ObservedObject public var welcomeCoordinator: WelcomeCoordinator
    @ObservedObject public var coachCoordinator: SentenceCoachCoordinator
    @ObservedObject public var downloadService: ModelDownloadService
    @ObservedObject private var engineRouter: CoachEngineRouter

    public let onComplete: () -> Void

    private var step: WelcomeStep {
        welcomeCoordinator.currentStep
    }

    public init(
        welcomeCoordinator: WelcomeCoordinator,
        coachCoordinator: SentenceCoachCoordinator,
        downloadService: ModelDownloadService,
        onComplete: @escaping () -> Void
    ) {
        self.welcomeCoordinator = welcomeCoordinator
        self.coachCoordinator = coachCoordinator
        self.downloadService = downloadService
        self.engineRouter = coachCoordinator.engineRouter
        self.onComplete = onComplete
    }

    public var body: some View {
        VStack(spacing: 0) {
            progressHeader
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch step {
                    case .intro:
                        introStep
                    case .permissions:
                        permissionsStep
                    case .engineAndModel:
                        engineAndModelStep
                    case .ready:
                        readyStep
                    }
                }
                .padding(22)
            }
            Divider()
            footerBar
        }
        .frame(width: WelcomeCoordinator.windowSize.width, height: WelcomeCoordinator.windowSize.height)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Top Progress Header

    private var progressHeader: some View {
        HStack(spacing: 10) {
            Text("✍️ 写句子 · 新手配置")
                .font(.system(size: 14.5, weight: .bold))
            Spacer()
            HStack(spacing: 6) {
                ForEach(WelcomeStep.allCases, id: \.self) { item in
                    HStack(spacing: 4) {
                        Circle()
                            .fill(item.rawValue <= step.rawValue ? Color.accentColor : Color.primary.opacity(0.18))
                            .frame(width: 7, height: 7)
                        if item == step {
                            Text(item.title)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
    }

    // MARK: - Step 1: Intro

    private var introStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("在每一次日常英文打字中，练出地道肌肉记忆")
                    .font(.system(size: 18, weight: .bold))
                Text("写句子是一款 100% 本地优先的 macOS 英语写作教练：不替你无脑代写，只在卡词、搭配出错和句末复盘时轻轻拉你一把。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 10) {
                featureRow(
                    icon: "💡",
                    title: "卡词搭桥（?拼音 / 混输中文）",
                    desc: "写英文遇到想不起来的词，直接输入 ?tuichi 或中文词，给出日常 / 正式短语和介词搭配槽位。"
                )
                featureRow(
                    icon: "⚡",
                    title: "实时搭配纠偏 & 整句中译英预览",
                    desc: "识别高频中式英语陷阱（如 look forward to see / advices）；中文输入法下也能实时预览自然英译。"
                )
                featureRow(
                    icon: "✨",
                    title: "句末地道重写对比 + 影子跟打内化",
                    desc: "敲完句号或按 ⌥Space 弹出词级 Diff 与母语地道版，按 ⌘E 开启影子跟打逐字敲进肌肉记忆。"
                )
                featureRow(
                    icon: "📖",
                    title: "鼠标划选英文即看中文解读",
                    desc: "在任意文档或练习板中双击单词或拖选句子，光标旁轻巧展示释义、搭配与核心语法。"
                )
            }
        }
    }

    private func featureRow(icon: String, title: String, desc: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(icon)
                .font(.system(size: 18))
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.accentColor.opacity(0.12))
                )
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(desc)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.035))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
        )
    }

    // MARK: - Step 2: Accessibility Permissions

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("跨软件辅助功能权限（可选）")
                    .font(.system(size: 17, weight: .bold))
                Text("如果你希望在 Slack、Notes、邮件、浏览器、IDE 等外部软件里也能随时获得光标旁提示，需要向 macOS 授予「辅助功能」权限。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            CoachSectionCard(title: "当前授权状态", icon: "🔐") {
                HStack(spacing: 10) {
                    Circle()
                        .fill(coachCoordinator.isAccessibilityTrusted ? Color.green : Color.orange)
                        .frame(width: 9, height: 9)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(coachCoordinator.isAccessibilityTrusted
                             ? "辅助功能已授权 · 跨软件监听已就绪"
                             : "尚未授权（也可先跳过，内置练习板无需权限即可使用）")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(coachCoordinator.isAccessibilityTrusted ? .green : .primary)
                        Text("点击下方按钮后会打开系统设置，并弹出拖拽小卡片方便你直接拖入列表。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                HStack(spacing: 8) {
                    if !coachCoordinator.isAccessibilityTrusted {
                        CoachActionButton(label: "🔓 打开系统设置授权", emphasized: true) {
                            coachCoordinator.requestAccessibilityPermission()
                        }
                    }
                    CoachActionButton(label: "🔄 重新检测权限", emphasized: false) {
                        coachCoordinator.refreshAccessibilityTrust()
                    }
                }
            }

            CoachSectionCard(title: "隐私边界承诺", icon: "🛡️") {
                VStack(alignment: .leading, spacing: 5) {
                    Text("• 密码框与安全输入字段（AXSecureTextField）会被严格跳过，绝不读取。")
                    Text("• 默认本地模型 100% 在你的 Mac 上离线推理，不收集任何遥测与输入历史。")
                    Text("• 随时可在「偏好设置 → 全局辅助」中一键开关跨软件监听。")
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Step 3: Engine & Model Setup

    private var engineAndModelStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("选择你的本地推理引擎")
                    .font(.system(size: 17, weight: .bold))
                Text("推荐直接在本机运行开源 GGUF 模型（支持 macOS 14+，无需账号与 API 费用）。开始下载后可直接点击「下一步」，下载将在后台继续完成。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                engineChoiceCard(
                    kind: .appleFoundationModels,
                    icon: "🧠",
                    title: "Apple 原生模型",
                    subtitle: engineRouter.isAppleModelAvailable
                        ? "系统内置，免下载立即可用"
                        : "当前系统暂不可用（需 macOS 26+）",
                    disabled: !engineRouter.isAppleModelAvailable
                )
                engineChoiceCard(
                    kind: .localGGUF,
                    icon: "🦙",
                    title: "本地 GGUF 模型",
                    subtitle: "macOS 14+ 全兼容 · Metal 加速",
                    disabled: false
                )
                engineChoiceCard(
                    kind: .openAICompatible,
                    icon: "🌐",
                    title: "Ollama / 兼容接口",
                    subtitle: "连接你自己的本地或远程模型",
                    disabled: false
                )
            }

            if engineRouter.preferredEngine == .localGGUF || !engineRouter.isAppleModelAvailable {
                CoachSectionCard(title: "一键下载推荐本地模型（或导入已有 .gguf）", icon: "⬇️") {
                    ModelDownloadCatalogView(
                        downloadService: downloadService,
                        engineRouter: engineRouter,
                        compactMode: true
                    )
                }
            } else if engineRouter.preferredEngine == .openAICompatible {
                CoachSectionCard(title: "稍后在设置中填写接口地址", icon: "🌐") {
                    Text("你可以在完成引导后按 ⌘, 打开「偏好设置 → 引擎与模型」，配置本地 Ollama（默认 http://127.0.0.1:11434/v1/chat/completions）或其他 OpenAI 兼容接口。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                CoachSectionCard(title: "Apple Intelligence 已就绪", icon: "✅") {
                    Text("你的 Mac 已支持系统原生 FoundationModels，无需下载任何模型即可立即体验卡词搭桥、句末复盘与划词解读。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func engineChoiceCard(
        kind: CoachEngineKind,
        icon: String,
        title: String,
        subtitle: String,
        disabled: Bool
    ) -> some View {
        let selected = engineRouter.preferredEngine == kind
        return Button {
            guard !disabled else { return }
            engineRouter.preferredEngine = kind
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(icon)
                        .font(.system(size: 16))
                    Spacer()
                    if selected {
                        CoachTagBadge("已选", tint: .accentColor)
                    }
                }
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(disabled ? .secondary : .primary)
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 82, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.1) : Color.primary.opacity(0.035))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(
                                selected ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.09),
                                lineWidth: selected ? 1.4 : 1
                            )
                    )
            )
            .opacity(disabled ? 0.55 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    // MARK: - Step 4: Ready

    private var readyStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("一切就绪，开始写第一句地道英文！")
                    .font(.system(size: 18, weight: .bold))
                Text("写句子会常驻在屏幕右上角菜单栏（✍️）。你可以随时点击菜单栏图标查看今日统计、高频弱点榜，或按 ⌘, 打开设置。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            CoachSectionCard(title: "最常用的 5 个快捷键", icon: "⌨️") {
                VStack(alignment: .leading, spacing: 7) {
                    readyShortcut("?tuichi / 混输中文", "卡词时停顿弹出地道短语，按 Tab 采纳首选")
                    readyShortcut("Tab / ⇧ + Tab", "采纳搭配纠偏、句末基础修正或母语地道重写")
                    readyShortcut("⌘ + E", "进入影子跟打内化，逐字亲手敲出地道表达")
                    readyShortcut("⌘ + ⌥ + Return", "中文整句预览时一键填入英文译文")
                    readyShortcut("⌥ + Space", "无需句号，主动对当前英文句子发起复盘")
                }
            }

            if downloadService.isAnyDownloadActive {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("本地模型正在后台下载中，完成后会自动加载。你现在就可以先进入练习板试用规则纠偏与基础词库！")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.accentColor.opacity(0.08))
                )
            }
        }
    }

    private func readyShortcut(_ key: String, _ desc: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(key)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.accentColor)
                .frame(width: 132, alignment: .leading)
            Text(desc)
                .font(.system(size: 12))
                .foregroundStyle(.primary.opacity(0.88))
            Spacer(minLength: 0)
        }
    }

    // MARK: - Pinned Footer Bar

    private var footerBar: some View {
        HStack {
            if let prev = step.previous {
                CoachActionButton(label: "← 上一步", emphasized: false) {
                    welcomeCoordinator.currentStep = prev
                }
            } else {
                Button("跳过引导") {
                    onComplete()
                }
                .font(.system(size: 11.5))
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }

            Spacer()

            if let next = step.next {
                Button {
                    if step == .permissions && !engineRouter.isAppleModelAvailable && engineRouter.discoveredGGUFModels.isEmpty {
                        engineRouter.preferredEngine = .localGGUF
                    }
                    welcomeCoordinator.currentStep = next
                } label: {
                    Text(step == .permissions && !coachCoordinator.isAccessibilityTrusted ? "先跳过，下一步 →" : "下一步 →")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
            } else {
                Button {
                    onComplete()
                } label: {
                    Text("打开实战练习板并开始使用")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
    }
}
