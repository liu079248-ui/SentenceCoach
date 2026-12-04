import AppKit
import Foundation
import SentenceCoachCore

/// File overview:
/// Process entrypoint and composition root for SentenceCoach (`SentenceCoachAppDelegate`)
/// plus the `--ctl` CLI client for live scripted verification and screenshot capture.
@MainActor
final class SentenceCoachAppDelegate: NSObject, NSApplicationDelegate {
    // Defer filesystem model discovery until after NSApp.run() begins so scanning a
    // TCC-protected folder (e.g. ~/Desktop/.../models) can never deadlock before UI launch.
    let coordinator = SentenceCoachCoordinator(
        engineRouter: CoachEngineRouter(probeSystemBackends: false)
    )
    let modelDownloadService = ModelDownloadService(probeOnInit: false)
    let updateService = GitHubReleaseUpdateService()

    private var practiceWindowController: PracticeEditorWindowController?
    private var quickComposerController: QuickComposerPanelController?
    private var statusBarController: StatusBarController?
    private var settingsCoordinator: SettingsCoordinator?
    private var welcomeCoordinator: WelcomeCoordinator?
    private var controlServer: CoachLiveControlServer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        coordinator.start()

        modelDownloadService.onModelInstalled = { [weak self] installedFilename in
            guard let self else { return }
            self.coordinator.engineRouter.refreshStatus()
            if !installedFilename.isEmpty {
                self.coordinator.engineRouter.selectedGGUFFilename = installedFilename
                if !self.coordinator.engineRouter.isAppleModelAvailable {
                    self.coordinator.engineRouter.preferredEngine = .localGGUF
                }
            }
        }

        let practice = PracticeEditorWindowController(coordinator: coordinator)
        let quickComposer = QuickComposerPanelController(coordinator: coordinator)
        let status = StatusBarController(
            coordinator: coordinator,
            downloadService: modelDownloadService,
            updateService: updateService
        )
        let settings = SettingsCoordinator(
            coordinator: coordinator,
            downloadService: modelDownloadService,
            updateService: updateService
        )
        let welcome = WelcomeCoordinator(
            coachCoordinator: coordinator,
            downloadService: modelDownloadService
        )

        coordinator.onToggleQuickComposer = { [weak quickComposer] in
            quickComposer?.toggle()
        }
        practice.onOpenWeaknessLedger = { [weak status] in
            _ = status?.openStandaloneLedgerWindow()
        }
        status.onOpenPracticeWindow = { [weak practice] in
            practice?.showAndFocus()
        }
        status.onOpenQuickComposer = { [weak quickComposer] in
            _ = quickComposer?.show()
        }
        status.onOpenSettings = { [weak settings] in
            _ = settings?.show()
        }
        status.onOpenWelcome = { [weak welcome] in
            _ = welcome?.show(initialStep: .intro)
        }
        status.onQuitApp = {
            NSApp.terminate(nil)
        }

        settings.onOpenPracticeWindow = { [weak practice] in
            practice?.showAndFocus()
        }
        settings.onOpenWelcomeWizard = { [weak welcome] in
            _ = welcome?.show(initialStep: .intro)
        }
        welcome.onFinishAndOpenPractice = { [weak practice] in
            practice?.showAndFocus()
        }

        status.installStatusItem()

        let server = CoachLiveControlServer(
            coordinator: coordinator,
            practiceController: practice,
            statusBarController: status,
            settingsCoordinator: settings,
            welcomeCoordinator: welcome
        )
        try? server.start()

        self.practiceWindowController = practice
        self.quickComposerController = quickComposer
        self.statusBarController = status
        self.settingsCoordinator = settings
        self.welcomeCoordinator = welcome
        self.controlServer = server

        let skipOnboarding = CommandLine.arguments.contains("--skip-onboarding")
            || ProcessInfo.processInfo.environment["SENTENCE_COACH_SKIP_ONBOARDING"] == "1"
        if !skipOnboarding {
            if !welcome.progressStore.load().isCompleted {
                welcome.presentIfNeeded()
            } else {
                practice.showAndFocus()
            }
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.coordinator.engineRouter.refreshStatusAsync()
            await self.modelDownloadService.refreshStatesAsync()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            practiceWindowController?.showAndFocus()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        controlServer?.stop()
        coordinator.stop()
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "打开实战写作练习板", action: #selector(openPracticeAction), keyEquivalent: "1")
        appMenu.addItem(withTitle: "打开悬浮速写框 (⌥⇧Space)", action: #selector(openQuickComposerAction), keyEquivalent: "k")
        appMenu.addItem(withTitle: "打开个人弱点本", action: #selector(openLedgerAction), keyEquivalent: "2")
        appMenu.addItem(withTitle: "偏好设置…", action: #selector(openSettingsAction), keyEquivalent: ",")
        appMenu.addItem(withTitle: "新手配置向导…", action: #selector(openWelcomeAction), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出写句子", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        // Edit menu (so standard Copy / Paste / Undo / Select All work naturally inside PracticeTextView)
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func openPracticeAction() {
        practiceWindowController?.showAndFocus()
    }

    @objc private func openQuickComposerAction() {
        _ = quickComposerController?.show()
    }

    @objc private func openLedgerAction() {
        _ = statusBarController?.openStandaloneLedgerWindow()
    }

    @objc private func openSettingsAction() {
        _ = settingsCoordinator?.show()
    }

    @objc private func openWelcomeAction() {
        _ = welcomeCoordinator?.show(initialStep: .intro)
    }
}

// MARK: - `--ctl` Command Line Interface Parser

enum CoachCLI {
    static func runControlMode(args: [String]) -> Int32 {
        var jsonOutput = false
        var filtered: [String] = []
        for a in args {
            if a == "--json" {
                jsonOutput = true
            } else {
                filtered.append(a)
            }
        }

        guard let subcommand = filtered.first?.lowercased() else {
            printUsage()
            return 1
        }

        let rest = Array(filtered.dropFirst())
        let request: CoachControlRequest

        switch subcommand {
        case "help", "--help", "-h":
            printUsage()
            return 0

        case "status", "state":
            let waitFlag = rest.contains("--wait")
            request = CoachControlRequest(action: "status", waitForSettle: waitFlag)

        case "clear":
            request = CoachControlRequest(action: "clear")

        case "reset-ledger":
            request = CoachControlRequest(action: "reset-ledger")

        case "open-practice":
            request = CoachControlRequest(action: "open-practice")

        case "open-menubar", "open-ledger":
            request = CoachControlRequest(action: "open-menubar")

        case "open-settings":
            request = CoachControlRequest(action: "open-settings")

        case "open-welcome":
            request = CoachControlRequest(action: "open-welcome")

        case "type":
            let parsed = parseFlags(rest)
            guard let text = parsed.positional.first else {
                fputs("错误：type 需要提供输入文本，例如 --ctl type \"Hi Alex, sorry I need to 推迟\"\n", stderr)
                return 1
            }
            let delay = parsed.flags["--delay-ms"].flatMap(Int.init) ?? 25
            let noWait = parsed.boolFlags.contains("--no-wait")
            request = CoachControlRequest(
                action: "type",
                text: text,
                delayMs: delay,
                waitForSettle: !noWait
            )

        case "set-text":
            let parsed = parseFlags(rest)
            let text = parsed.positional.first ?? ""
            let noWait = parsed.boolFlags.contains("--no-wait")
            request = CoachControlRequest(action: "set-text", text: text, waitForSettle: !noWait)

        case "key":
            let parsed = parseFlags(rest)
            guard let keyName = parsed.positional.first else {
                fputs("错误：key 需要指定按键名（tab, shift-tab, cmd-opt-enter, cmd-e, cmd-s, esc, opt-space, backspace, 1, 2, 3）\n", stderr)
                return 1
            }
            let count = parsed.flags["--count"].flatMap(Int.init) ?? 1
            let noWait = parsed.boolFlags.contains("--no-wait")
            request = CoachControlRequest(action: "key", key: keyName, count: count, waitForSettle: !noWait)

        case "mode":
            guard let m = rest.first else {
                fputs("错误：mode 需要指定 practice 或 work\n", stderr)
                return 1
            }
            request = CoachControlRequest(action: "mode", mode: m)

        case "engine":
            let parsed = parseFlags(rest)
            guard let eng = parsed.positional.first else {
                fputs("错误：engine 需要指定 apple, gguf 或 openai\n", stderr)
                return 1
            }
            request = CoachControlRequest(
                action: "engine",
                engine: eng,
                endpointURL: parsed.flags["--url"],
                modelName: parsed.flags["--model"]
            )

        case "screenshot":
            let parsed = parseFlags(rest)
            let target = parsed.positional.first ?? "combined"
            let outPath = parsed.flags["--out"] ?? "/tmp/sentence-coach-\(target).png"
            request = CoachControlRequest(action: "screenshot", target: target, outputPath: outPath)

        case "export-markdown":
            let parsed = parseFlags(rest)
            request = CoachControlRequest(action: "export-markdown", outputPath: parsed.flags["--out"])

        case "unload-idle":
            request = CoachControlRequest(action: "unload-idle")

        case "simulate-memory-pressure":
            request = CoachControlRequest(action: "simulate-memory-pressure")

        case "quit":
            request = CoachControlRequest(action: "quit")

        default:
            fputs("未知指令：\(subcommand)\n", stderr)
            printUsage()
            return 1
        }

        do {
            let response = try CoachLiveControlClient.send(request)
            if jsonOutput {
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                if let d = try? enc.encode(response), let s = String(data: d, encoding: .utf8) {
                    print(s)
                }
            } else {
                printFormattedResponse(response)
            }
            return response.ok ? 0 : 1
        } catch {
            fputs("❌ \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    private static func parseFlags(_ tokens: [String]) -> (positional: [String], flags: [String: String], boolFlags: Set<String>) {
        var positional: [String] = []
        var flags: [String: String] = [:]
        var boolFlags: Set<String> = []
        var i = 0
        let valuedFlags: Set<String> = ["--delay-ms", "--count", "--out", "--url", "--model"]
        while i < tokens.count {
            let tok = tokens[i]
            if valuedFlags.contains(tok), i + 1 < tokens.count {
                flags[tok] = tokens[i + 1]
                i += 2
            } else if tok.hasPrefix("--") {
                boolFlags.insert(tok)
                i += 1
            } else {
                positional.append(tok)
                i += 1
            }
        }
        return (positional, flags, boolFlags)
    }

    private static func printFormattedResponse(_ resp: CoachControlResponse) {
        let icon = resp.ok ? "✅" : "⚠️"
        print("\(icon) \(resp.message)")
        if let path = resp.exportedPath {
            print("📁 文件路径：\(path)")
        }
        if let md = resp.markdownContent {
            print("\n--- 导出的 Markdown 内容 ---\n\(md)")
        }
        guard let st = resp.state else { return }
        print("────────────────────────────────────────────────────")
        print("• 当前模式：\(st.modeDisplayName)  |  本地模型：\(st.activeBackendBanner)")
        if let ms = st.lastLatencyMs, !st.lastEngineUsed.isEmpty {
            print("• 最近推理：\(st.lastEngineUsed) (\(ms)ms)")
        }
        print("• 练习板正文：\"\(st.editorText)\" (光标位置: \(st.caretLocationUTF16))")
        if !st.inlineGhostText.isEmpty {
            print("• 光标幽灵底纹：\"\(st.inlineGhostText)\"")
        }
        if st.hudVisible {
            print("• 悬浮卡片 [\(st.hudKind)]：\(st.hudVisibleText)")
        } else {
            print("• 悬浮卡片：(当前隐藏)")
        }
        print("• 今日统计：手写 \(st.todaySentenceCount) 句 | 一次地道率 \(st.todayFirstTryNaturalPercent)% | 影子跟打 \(st.todayShadowTypedCount) 次 | 自主纠偏 \(st.manualSelfFixCount) 次 | 收藏 \(st.bookmarksCount) 句")
        if !st.topWeaknesses.isEmpty {
            let summary = st.topWeaknesses.map { "\($0.errorTag)(\($0.count)次)" }.joined(separator: ", ")
            print("• 高频弱点 Top：\(summary)")
        }
        print("────────────────────────────────────────────────────")
    }

    static func printUsage() {
        print("""
        写句子（SentenceCoach）实时交互控制指令 (--ctl)：
          --ctl status [--json]                        查看当前编辑器内容、悬浮卡片文字与今日统计
          --ctl clear                                  清空练习板文字并收起悬浮卡片
          --ctl type "<文字>" [--delay-ms 25]          模拟真实逐字输入并等待本地模型响应
          --ctl key <按键名> [--count N]               模拟按下快捷键：tab | shift-tab | cmd-opt-enter | cmd-e | cmd-s | esc | opt-space | backspace | 1 | 2 | 3
          --ctl mode <practice|work>                   切换「🌱 练习模式」或「⚡ 工作模式」
          --ctl engine <apple|gguf|openai>             切换本地大模型引擎（支持 --url 与 --model）
          --ctl open-practice                          唤起实战写作练习板窗口
          --ctl open-menubar                           打开个人弱点本面板
          --ctl open-settings                          打开独立偏好设置窗口
          --ctl open-welcome                           打开新手配置向导窗口
          --ctl export-markdown [--out <path.md>]      导出个人英语写作弱点复盘 Markdown
          --ctl screenshot <combined|practice|hud|menubar|settings|welcome> --out <path.png>
                                                       渲染保存当前真实窗口/悬浮卡片高清 PNG 截图
          --ctl quit                                   退出运行中的写句子应用
        """)
    }
}

// MARK: - Executable Entrypoint

let rawArgs = Array(CommandLine.arguments.dropFirst())
if let ctlIdx = rawArgs.firstIndex(of: "--ctl") {
    let subArgs = Array(rawArgs.suffix(from: ctlIdx + 1))
    exit(CoachCLI.runControlMode(args: subArgs))
} else {
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = SentenceCoachAppDelegate()
        app.delegate = delegate
        app.run()
    }
}
