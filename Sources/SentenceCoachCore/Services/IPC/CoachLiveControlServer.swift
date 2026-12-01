import AppKit
import Darwin
import Foundation

public struct CoachControlRequest: Codable, Sendable {
    public var action: String
    public var text: String?
    public var key: String?
    public var count: Int?
    public var delayMs: Int?
    public var waitForSettle: Bool?
    public var mode: String?
    public var engine: String?
    public var endpointURL: String?
    public var modelName: String?
    public var target: String?
    public var outputPath: String?

    public init(
        action: String,
        text: String? = nil,
        key: String? = nil,
        count: Int? = nil,
        delayMs: Int? = nil,
        waitForSettle: Bool? = nil,
        mode: String? = nil,
        engine: String? = nil,
        endpointURL: String? = nil,
        modelName: String? = nil,
        target: String? = nil,
        outputPath: String? = nil
    ) {
        self.action = action
        self.text = text
        self.key = key
        self.count = count
        self.delayMs = delayMs
        self.waitForSettle = waitForSettle
        self.mode = mode
        self.engine = engine
        self.endpointURL = endpointURL
        self.modelName = modelName
        self.target = target
        self.outputPath = outputPath
    }
}

public struct CoachLiveStateSnapshot: Codable, Sendable {
    public var pid: Int32
    public var processRSSMB: Int
    public var physFootprintMB: Int
    public var isGGUFModelLoaded: Bool
    public var idleUnloadCount: Int
    public var memoryPressureUnloadCount: Int
    public var mode: String
    public var modeDisplayName: String
    public var preferredEngine: String
    public var activeBackendBanner: String
    public var isAppleModelAvailable: Bool
    public var lastLatencyMs: Int?
    public var lastEngineUsed: String
    public var editorText: String
    public var caretLocationUTF16: Int
    public var inlineGhostText: String
    public var hudVisible: Bool
    public var hudKind: String
    public var hudVisibleText: String
    public var shadowTypingActive: Bool
    public var todaySentenceCount: Int
    public var todayFirstTryNaturalPercent: Int
    public var todayShadowTypedCount: Int
    public var manualSelfFixCount: Int
    public var topWeaknesses: [WeaknessSummary]
    public var bookmarksCount: Int
}

public struct CoachControlResponse: Codable, Sendable {
    public var ok: Bool
    public var message: String
    public var state: CoachLiveStateSnapshot?
    public var exportedPath: String?
    public var markdownContent: String?

    public init(
        ok: Bool,
        message: String,
        state: CoachLiveStateSnapshot? = nil,
        exportedPath: String? = nil,
        markdownContent: String? = nil
    ) {
        self.ok = ok
        self.message = message
        self.state = state
        self.exportedPath = exportedPath
        self.markdownContent = markdownContent
    }
}

/// Local Unix-domain socket IPC bridge (`/tmp/sentence-coach.sock`) allowing black-box human/scripted
/// `--ctl` commands to interact with the live running `SentenceCoach.app` GUI without needing macOS
/// System Events or Screen Recording TCC permissions.
public final class CoachLiveControlServer: @unchecked Sendable {
    public static var defaultSocketPath: String {
        if let custom = ProcessInfo.processInfo.environment["SENTENCE_COACH_SOCK"], !custom.isEmpty {
            return custom
        }
        return "/tmp/sentence-coach.sock"
    }

    public static var defaultMailboxDir: String {
        if let custom = ProcessInfo.processInfo.environment["SENTENCE_COACH_IPC_DIR"], !custom.isEmpty {
            return custom
        }
        return "/tmp/sentence-coach-ipc"
    }

    private let socketPath: String
    private let mailboxDir: String
    private var listenFD: Int32 = -1
    private var acceptQueue: DispatchQueue?
    private var mailboxTimer: DispatchSourceTimer?
    private var isProcessingMailbox = false
    private var isStopped = false

    private weak var coordinator: SentenceCoachCoordinator?
    private weak var practiceController: PracticeEditorWindowController?
    private weak var statusBarController: StatusBarController?
    private weak var settingsCoordinator: SettingsCoordinator?
    private weak var welcomeCoordinator: WelcomeCoordinator?

    @MainActor
    public init(
        socketPath: String = CoachLiveControlServer.defaultSocketPath,
        mailboxDir: String = CoachLiveControlServer.defaultMailboxDir,
        coordinator: SentenceCoachCoordinator,
        practiceController: PracticeEditorWindowController,
        statusBarController: StatusBarController,
        settingsCoordinator: SettingsCoordinator? = nil,
        welcomeCoordinator: WelcomeCoordinator? = nil
    ) {
        self.socketPath = socketPath
        self.mailboxDir = mailboxDir
        self.coordinator = coordinator
        self.practiceController = practiceController
        self.statusBarController = statusBarController
        self.settingsCoordinator = settingsCoordinator
        self.welcomeCoordinator = welcomeCoordinator
    }

    public func start() throws {
        startFileMailboxWatcher()
        unlink(socketPath)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw NSError(domain: "CoachLiveControlServer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create AF_UNIX socket"])
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8CString)
        let maxSunPath = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxSunPath else {
            close(fd)
            throw NSError(domain: "CoachLiveControlServer", code: 2, userInfo: [NSLocalizedDescriptionKey: "Socket path too long"])
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxSunPath) { dst in
                for (i, b) in pathBytes.enumerated() {
                    dst[i] = b
                }
            }
        }

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            let code = errno
            close(fd)
            throw NSError(domain: "CoachLiveControlServer", code: Int(code), userInfo: [NSLocalizedDescriptionKey: "bind(\(socketPath)) failed: errno=\(code)"])
        }

        guard listen(fd, 16) == 0 else {
            close(fd)
            throw NSError(domain: "CoachLiveControlServer", code: 3, userInfo: [NSLocalizedDescriptionKey: "listen() failed"])
        }

        self.listenFD = fd
        let queue = DispatchQueue(label: "com.sentencecoach.ipc.accept", qos: .userInitiated)
        self.acceptQueue = queue

        queue.async { [weak self] in
            self?.acceptLoop(serverFD: fd)
        }
    }

    public func stop() {
        isStopped = true
        mailboxTimer?.cancel()
        mailboxTimer = nil
        try? FileManager.default.removeItem(atPath: (mailboxDir as NSString).appendingPathComponent("server.pid"))
        if listenFD >= 0 {
            close(listenFD)
            listenFD = -1
        }
        unlink(socketPath)
    }

    private func startFileMailboxWatcher() {
        let dirURL = URL(fileURLWithPath: mailboxDir, isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        // Write heartbeat file so clients can detect live server PID
        let pidFile = dirURL.appendingPathComponent("server.pid")
        try? "\(ProcessInfo.processInfo.processIdentifier)".write(to: pidFile, atomically: true, encoding: .utf8)

        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.main)
        timer.schedule(deadline: .now() + 0.03, repeating: 0.03)
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isStopped, !self.isProcessingMailbox else { return }
                self.pollFileMailboxOnce(dirURL: dirURL)
            }
        }
        self.mailboxTimer = timer
        timer.resume()
    }

    @MainActor
    private func pollFileMailboxOnce(dirURL: URL) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: [.creationDateKey]) else {
            return
        }
        let reqFiles = items
            .filter { $0.lastPathComponent.hasPrefix("req-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        guard let nextReqURL = reqFiles.first else { return }
        isProcessingMailbox = true

        let reqName = nextReqURL.lastPathComponent // req-<id>.json
        let respName = "resp-" + String(reqName.dropFirst("req-".count))
        let finalRespURL = dirURL.appendingPathComponent(respName)

        let rawData = try? Data(contentsOf: nextReqURL)
        try? fm.removeItem(at: nextReqURL)

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isProcessingMailbox = false }

            let response: CoachControlResponse
            if let rawData, let req = try? JSONDecoder().decode(CoachControlRequest.self, from: rawData) {
                response = await self.dispatchRequestOnMain(req)
            } else {
                response = CoachControlResponse(ok: false, message: "Invalid file IPC request payload")
            }

            if let encoded = try? JSONEncoder().encode(response) {
                try? encoded.write(to: finalRespURL, options: .atomic)
            }
        }
    }

    private func acceptLoop(serverFD: Int32) {
        while !isStopped {
            var clientAddr = sockaddr_un()
            var clientLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    accept(serverFD, sa, &clientLen)
                }
            }
            if clientFD < 0 {
                if isStopped { break }
                continue
            }

            Task {
                await self.handleClientConnection(clientFD: clientFD)
            }
        }
    }

    private func handleClientConnection(clientFD: Int32) async {
        defer { close(clientFD) }

        var data = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(clientFD, &buf, buf.count)
            if n > 0 {
                data.append(buf, count: n)
                if data.contains(0x0A) { // newline-delimited JSON frame
                    break
                }
            } else {
                break
            }
        }

        let trimmedData: Data
        if let nl = data.firstIndex(of: 0x0A) {
            trimmedData = data.prefix(upTo: nl)
        } else {
            trimmedData = data
        }

        let response: CoachControlResponse
        do {
            let req = try JSONDecoder().decode(CoachControlRequest.self, from: trimmedData)
            response = await dispatchRequestOnMain(req)
        } catch {
            response = CoachControlResponse(ok: false, message: "Invalid IPC request JSON: \(error.localizedDescription)")
        }

        if let encoded = try? JSONEncoder().encode(response) {
            var payload = encoded
            payload.append(0x0A)
            payload.withUnsafeBytes { rawPtr in
                guard let base = rawPtr.baseAddress else { return }
                var sent = 0
                while sent < payload.count {
                    let w = write(clientFD, base.advanced(by: sent), payload.count - sent)
                    if w <= 0 { break }
                    sent += w
                }
            }
        }
    }

    @MainActor
    private func dispatchRequestOnMain(_ req: CoachControlRequest) async -> CoachControlResponse {
        guard let coordinator, let practiceController, let statusBarController else {
            return CoachControlResponse(ok: false, message: "GUI controllers are shutting down")
        }

        let shouldWait = req.waitForSettle ?? true

        switch req.action.lowercased() {
        case "status", "state":
            if req.waitForSettle == true {
                await coordinator.waitUntilSettled()
            }
            return CoachControlResponse(
                ok: true,
                message: "SentenceCoach 运行中",
                state: captureState(coordinator: coordinator, practiceController: practiceController)
            )

        case "open-practice":
            practiceController.showAndFocus()
            return CoachControlResponse(
                ok: true,
                message: "已打开实战写作练习板",
                state: captureState(coordinator: coordinator, practiceController: practiceController)
            )

        case "open-menubar", "open-ledger":
            _ = statusBarController.openStandaloneLedgerWindow()
            return CoachControlResponse(
                ok: true,
                message: "已打开个人弱点本面板",
                state: captureState(coordinator: coordinator, practiceController: practiceController)
            )

        case "open-settings":
            _ = settingsCoordinator?.show()
            return CoachControlResponse(
                ok: true,
                message: "已打开偏好设置窗口",
                state: captureState(coordinator: coordinator, practiceController: practiceController)
            )

        case "open-welcome":
            _ = welcomeCoordinator?.show(initialStep: .intro)
            return CoachControlResponse(
                ok: true,
                message: "已打开新手配置向导",
                state: captureState(coordinator: coordinator, practiceController: practiceController)
            )

        case "clear":
            practiceController.showAndFocus()
            coordinator.clearEditorAndDismiss()
            return CoachControlResponse(
                ok: true,
                message: "已清空练习板并关闭浮窗",
                state: captureState(coordinator: coordinator, practiceController: practiceController)
            )

        case "reset-ledger":
            coordinator.ledgerStore.resetAll()
            coordinator.clearEditorAndDismiss()
            return CoachControlResponse(
                ok: true,
                message: "已重置统计账本并清空练习板",
                state: captureState(coordinator: coordinator, practiceController: practiceController)
            )

        case "set-text":
            let newText = req.text ?? ""
            practiceController.showAndFocus()
            coordinator.clearEditorAndDismiss()
            practiceController.replaceCharacters(in: NSRange(location: 0, length: 0), with: newText)
            coordinator.handlePracticeTextChanged()
            if shouldWait {
                await coordinator.waitUntilSettled()
            }
            return CoachControlResponse(
                ok: true,
                message: "已写入文本 (\(newText.count) 字符)",
                state: captureState(coordinator: coordinator, practiceController: practiceController)
            )

        case "type":
            let textToType = req.text ?? ""
            let delayMs = max(0, min(req.delayMs ?? 25, 400))
            practiceController.showAndFocus()

            for ch in textToType {
                let sel = practiceController.selectedRangeUTF16()
                practiceController.replaceCharacters(in: sel, with: String(ch))
                coordinator.handlePracticeTextChanged()
                if delayMs > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(delayMs) * 1_000_000)
                }
            }

            if shouldWait {
                await coordinator.waitUntilSettled()
            }
            return CoachControlResponse(
                ok: true,
                message: "已完成模拟键入：\"\(textToType)\"",
                state: captureState(coordinator: coordinator, practiceController: practiceController)
            )

        case "key":
            let keyName = (req.key ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            let repeatCount = max(1, req.count ?? 1)
            practiceController.showAndFocus()

            for _ in 0..<repeatCount {
                switch keyName {
                case "tab":
                    if !coordinator.handleShortcut(.tab, on: practiceController) {
                        let sel = practiceController.selectedRangeUTF16()
                        practiceController.replaceCharacters(in: sel, with: "\t")
                        coordinator.handlePracticeTextChanged()
                    }
                case "shift-tab", "shifttab":
                    _ = coordinator.handleShortcut(.shiftTab, on: practiceController)
                case "cmd-opt-enter":
                    _ = coordinator.handleShortcut(.insertTranslation, on: practiceController)
                case "cmd-e", "cmde", "shadow":
                    _ = coordinator.handleShortcut(.shadowType, on: practiceController)
                case "cmd-s", "cmds", "bookmark":
                    _ = coordinator.handleShortcut(.bookmark, on: practiceController)
                case "esc", "escape":
                    _ = coordinator.handleShortcut(.escape, on: practiceController)
                case "opt-space", "option-space", "review":
                    _ = coordinator.handleShortcut(.manualReview, on: practiceController)
                case "1":
                    if !coordinator.handleShortcut(.selectOption(0), on: practiceController) {
                        let sel = practiceController.selectedRangeUTF16()
                        practiceController.replaceCharacters(in: sel, with: "1")
                        coordinator.handlePracticeTextChanged()
                    }
                case "2":
                    if !coordinator.handleShortcut(.selectOption(1), on: practiceController) {
                        let sel = practiceController.selectedRangeUTF16()
                        practiceController.replaceCharacters(in: sel, with: "2")
                        coordinator.handlePracticeTextChanged()
                    }
                case "3":
                    if !coordinator.handleShortcut(.selectOption(2), on: practiceController) {
                        let sel = practiceController.selectedRangeUTF16()
                        practiceController.replaceCharacters(in: sel, with: "3")
                        coordinator.handlePracticeTextChanged()
                    }
                case "backspace", "delete":
                    if !coordinator.handleShortcut(.backspace, on: practiceController) {
                        let sel = practiceController.selectedRangeUTF16()
                        if sel.length > 0 {
                            practiceController.replaceCharacters(in: sel, with: "")
                            coordinator.handlePracticeTextChanged()
                        } else if sel.location > 0 {
                            let ns = practiceController.fullText() as NSString
                            let charRange = ns.rangeOfComposedCharacterSequence(at: sel.location - 1)
                            practiceController.replaceCharacters(in: charRange, with: "")
                            coordinator.handlePracticeTextChanged()
                        }
                    }
                case "enter", "return":
                    let sel = practiceController.selectedRangeUTF16()
                    practiceController.replaceCharacters(in: sel, with: "\n")
                    coordinator.handlePracticeTextChanged()
                default:
                    return CoachControlResponse(
                        ok: false,
                        message: "未知按键 '\(keyName)'。支持：tab, shift-tab, cmd-e, cmd-s, esc, opt-space, backspace, enter, 1, 2, 3"
                    )
                }
            }

            if shouldWait {
                await coordinator.waitUntilSettled()
            }
            return CoachControlResponse(
                ok: true,
                message: "已执行按键：\(keyName)" + (repeatCount > 1 ? " x\(repeatCount)" : ""),
                state: captureState(coordinator: coordinator, practiceController: practiceController)
            )

        case "mode":
            let raw = (req.mode ?? "").lowercased()
            if raw == "practice" || raw.contains("练习") {
                coordinator.mode = .practice
            } else if raw == "work" || raw.contains("工作") {
                coordinator.mode = .work
            } else {
                return CoachControlResponse(ok: false, message: "模式参数请使用 practice 或 work")
            }
            return CoachControlResponse(
                ok: true,
                message: "已切换至 \(coordinator.mode.displayName)",
                state: captureState(coordinator: coordinator, practiceController: practiceController)
            )

        case "engine":
            let raw = (req.engine ?? "").lowercased()
            if raw == "apple" || raw == "foundation" || raw == "applefoundationmodels" {
                coordinator.engineRouter.preferredEngine = .appleFoundationModels
            } else if raw == "gguf" || raw == "localgguf" || raw == "llama" {
                coordinator.engineRouter.preferredEngine = .localGGUF
            } else if raw == "openai" || raw == "ollama" || raw == "openaicompatible" {
                if let url = req.endpointURL, !url.isEmpty {
                    coordinator.engineRouter.openAIConfig.endpointURL = url
                }
                if let model = req.modelName, !model.isEmpty {
                    coordinator.engineRouter.openAIConfig.modelName = model
                }
                coordinator.engineRouter.preferredEngine = .openAICompatible
            } else {
                return CoachControlResponse(ok: false, message: "引擎参数请使用 apple, gguf, 或 openai")
            }
            coordinator.engineRouter.refreshStatus()
            return CoachControlResponse(
                ok: true,
                message: "已切换推理引擎为 \(coordinator.engineRouter.preferredEngine.displayName)",
                state: captureState(coordinator: coordinator, practiceController: practiceController)
            )

        case "export-markdown":
            let customURL = req.outputPath.map { URL(fileURLWithPath: $0) }
            do {
                let savedURL = try coordinator.ledgerStore.exportMarkdownToFile(customURL: customURL)
                let md = coordinator.ledgerStore.exportMarkdown()
                return CoachControlResponse(
                    ok: true,
                    message: "已导出个人弱点复习卡至 \(savedURL.path)",
                    state: captureState(coordinator: coordinator, practiceController: practiceController),
                    exportedPath: savedURL.path,
                    markdownContent: md
                )
            } catch {
                return CoachControlResponse(ok: false, message: "导出失败：\(error.localizedDescription)")
            }

        case "screenshot":
            let target = (req.target ?? "combined").lowercased()
            let outPath = req.outputPath ?? "/tmp/sentence-coach-\(target).png"
            do {
                try renderScreenshot(
                    target: target,
                    outputPath: outPath,
                    coordinator: coordinator,
                    practiceController: practiceController,
                    statusBarController: statusBarController
                )
                return CoachControlResponse(
                    ok: true,
                    message: "已保存高清界面截图至 \(outPath)",
                    state: captureState(coordinator: coordinator, practiceController: practiceController),
                    exportedPath: outPath
                )
            } catch {
                return CoachControlResponse(ok: false, message: "截图失败：\(error.localizedDescription)")
            }

        case "unload-idle":
            let released = coordinator.engineRouter.ggufEngine.unloadIdleModel()
            return CoachControlResponse(
                ok: true,
                message: released ? "已释放闲置 GGUF 模型显存/内存" : "当前无闲置已加载 GGUF 模型",
                state: captureState(coordinator: coordinator, practiceController: practiceController)
            )

        case "simulate-memory-pressure":
            let evicted = coordinator.engineRouter.ggufEngine.evictForMemoryPressure()
            return CoachControlResponse(
                ok: true,
                message: evicted ? "已响应内存压力立即释放 GGUF 显存" : "当前无已加载 GGUF 模型（或已标记完成后立即释放）",
                state: captureState(coordinator: coordinator, practiceController: practiceController)
            )

        case "quit":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                NSApp.terminate(nil)
            }
            return CoachControlResponse(ok: true, message: "写句子正在退出")

        default:
            return CoachControlResponse(ok: false, message: "未知操作 '\(req.action)'")
        }
    }

    // MARK: - State & High-DPI Offscreen/Onscreen View Snapshot Rendering

    private static func currentMemoryUsageMB() -> (rssMB: Int, footprintMB: Int) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return (0, 0) }
        let rss = Int(info.resident_size / 1_048_576)
        let fp = Int(info.phys_footprint / 1_048_576)
        return (rss, fp)
    }

    @MainActor
    private func captureState(
        coordinator: SentenceCoachCoordinator,
        practiceController: PracticeEditorWindowController
    ) -> CoachLiveStateSnapshot {
        let mem = Self.currentMemoryUsageMB()
        return CoachLiveStateSnapshot(
            pid: ProcessInfo.processInfo.processIdentifier,
            processRSSMB: mem.rssMB,
            physFootprintMB: mem.footprintMB,
            isGGUFModelLoaded: coordinator.engineRouter.ggufEngine.isModelLoaded,
            idleUnloadCount: coordinator.engineRouter.ggufEngine.idleUnloadCount,
            memoryPressureUnloadCount: coordinator.engineRouter.ggufEngine.memoryPressureUnloadCount,
            mode: coordinator.mode.rawValue,
            modeDisplayName: coordinator.mode.displayName,
            preferredEngine: coordinator.engineRouter.preferredEngine.rawValue,
            activeBackendBanner: coordinator.engineRouter.activeBackendBanner,
            isAppleModelAvailable: coordinator.engineRouter.isAppleModelAvailable,
            lastLatencyMs: coordinator.engineRouter.lastInferenceLatencyMs,
            lastEngineUsed: coordinator.engineRouter.lastEngineUsedLabel,
            editorText: practiceController.fullText(),
            caretLocationUTF16: practiceController.selectedRangeUTF16().location,
            inlineGhostText: practiceController.textView.inlineGhostText ?? "",
            hudVisible: coordinator.overlayController.isVisible,
            hudKind: coordinator.overlayController.hudState.kindLabel,
            hudVisibleText: coordinator.overlayController.hudState.visibleSummaryText,
            shadowTypingActive: coordinator.shadowController.isActive,
            todaySentenceCount: coordinator.ledgerStore.todaySentenceCount,
            todayFirstTryNaturalPercent: coordinator.ledgerStore.todayFirstTryNaturalRatePercent,
            todayShadowTypedCount: coordinator.ledgerStore.todayShadowTypedCount,
            manualSelfFixCount: coordinator.ledgerStore.data.manualSelfFixCount,
            topWeaknesses: coordinator.ledgerStore.topWeaknesses(limit: 5),
            bookmarksCount: coordinator.ledgerStore.data.bookmarks.count
        )
    }

    @MainActor
    private func renderScreenshot(
        target: String,
        outputPath: String,
        coordinator: SentenceCoachCoordinator,
        practiceController: PracticeEditorWindowController,
        statusBarController: StatusBarController
    ) throws {
        let outURL = URL(fileURLWithPath: outputPath)
        try FileManager.default.createDirectory(
            at: outURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        switch target {
        case "practice":
            guard let win = practiceController.window, let contentView = win.contentView else {
                throw NSError(domain: "Screenshot", code: 1, userInfo: [NSLocalizedDescriptionKey: "Practice window unavailable"])
            }
            let rep = try snapshotView(contentView)
            try writePNGRep(rep, to: outURL)

        case "hud":
            guard coordinator.overlayController.isVisible,
                  let hudView = coordinator.overlayController.panel.contentView else {
                throw NSError(domain: "Screenshot", code: 2, userInfo: [NSLocalizedDescriptionKey: "当前没有正在显示的悬浮教学卡片 (HUD hidden)"])
            }
            let rep = try snapshotView(hudView)
            try writePNGRep(rep, to: outURL)

        case "menubar", "ledger":
            let ledgerWin = statusBarController.openStandaloneLedgerWindow()
            guard let contentView = ledgerWin.contentView else {
                throw NSError(domain: "Screenshot", code: 3, userInfo: [NSLocalizedDescriptionKey: "Menu bar ledger view unavailable"])
            }
            let rep = try snapshotView(contentView)
            try writePNGRep(rep, to: outURL)

        case "settings":
            guard let win = settingsCoordinator?.show(), let contentView = win.contentView else {
                throw NSError(domain: "Screenshot", code: 6, userInfo: [NSLocalizedDescriptionKey: "Settings window unavailable"])
            }
            let rep = try snapshotView(contentView)
            try writePNGRep(rep, to: outURL)

        case "welcome", "onboarding":
            guard let win = welcomeCoordinator?.show(initialStep: .engineAndModel), let contentView = win.contentView else {
                throw NSError(domain: "Screenshot", code: 7, userInfo: [NSLocalizedDescriptionKey: "Welcome wizard window unavailable"])
            }
            let rep = try snapshotView(contentView)
            try writePNGRep(rep, to: outURL)

        case "combined", "all":
            guard let win = practiceController.window, let practiceView = win.contentView else {
                throw NSError(domain: "Screenshot", code: 4, userInfo: [NSLocalizedDescriptionKey: "Practice window unavailable"])
            }
            let practiceRep = try snapshotView(practiceView)
            let practiceScreenFrame = win.convertToScreen(practiceView.convert(practiceView.bounds, to: nil))

            if coordinator.overlayController.isVisible,
               let hudView = coordinator.overlayController.panel.contentView {
                let hudRep = try snapshotView(hudView)
                let hudScreenFrame = coordinator.overlayController.panel.frame

                let unionRect = practiceScreenFrame.union(hudScreenFrame).insetBy(dx: -16, dy: -16)
                let scale: CGFloat = 2.0
                let pxW = Int(ceil(unionRect.width * scale))
                let pxH = Int(ceil(unionRect.height * scale))

                guard let combinedRep = NSBitmapImageRep(
                    bitmapDataPlanes: nil,
                    pixelsWide: pxW,
                    pixelsHigh: pxH,
                    bitsPerSample: 8,
                    samplesPerPixel: 4,
                    hasAlpha: true,
                    isPlanar: false,
                    colorSpaceName: .deviceRGB,
                    bytesPerRow: 0,
                    bitsPerPixel: 0
                ) else {
                    throw NSError(domain: "Screenshot", code: 5, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap"])
                }
                combinedRep.size = unionRect.size

                NSGraphicsContext.saveGraphicsState()
                if let ctx = NSGraphicsContext(bitmapImageRep: combinedRep) {
                    NSGraphicsContext.current = ctx
                    NSColor(calibratedWhite: 0.94, alpha: 1.0).setFill()
                    NSBezierPath(rect: NSRect(origin: .zero, size: unionRect.size)).fill()

                    let pOrigin = NSPoint(
                        x: practiceScreenFrame.minX - unionRect.minX,
                        y: practiceScreenFrame.minY - unionRect.minY
                    )
                    let pImg = NSImage(size: practiceScreenFrame.size)
                    pImg.addRepresentation(practiceRep)
                    pImg.draw(in: NSRect(origin: pOrigin, size: practiceScreenFrame.size))

                    // Draw crisp visible blue caret bar so human reviewer sees exact cursor anchor!
                    let caretScreen = practiceController.caretScreenRect()
                    let caretInCanvas = NSRect(
                        x: caretScreen.minX - unionRect.minX,
                        y: caretScreen.minY - unionRect.minY,
                        width: 2.5,
                        height: max(18, caretScreen.height)
                    )
                    NSColor.controlAccentColor.setFill()
                    NSBezierPath(rect: caretInCanvas).fill()

                    let hOrigin = NSPoint(
                        x: hudScreenFrame.minX - unionRect.minX,
                        y: hudScreenFrame.minY - unionRect.minY
                    )
                    let hImg = NSImage(size: hudScreenFrame.size)
                    hImg.addRepresentation(hudRep)
                    hImg.draw(in: NSRect(origin: hOrigin, size: hudScreenFrame.size))
                }
                NSGraphicsContext.restoreGraphicsState()
                try writePNGRep(combinedRep, to: outURL)
            } else {
                try writePNGRep(practiceRep, to: outURL)
            }

        default:
            throw NSError(domain: "Screenshot", code: 6, userInfo: [NSLocalizedDescriptionKey: "未知截图目标 '\(target)'。支持：combined, practice, hud, menubar"])
        }
    }

    @MainActor
    private func snapshotView(_ view: NSView) throws -> NSBitmapImageRep {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let bounds = view.bounds
        guard bounds.width > 1, bounds.height > 1,
              let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else {
            throw NSError(domain: "Screenshot", code: 7, userInfo: [NSLocalizedDescriptionKey: "Unable to create bitmap rep for view (\(bounds))"])
        }
        view.cacheDisplay(in: bounds, to: rep)
        return rep
    }

    private func writePNGRep(_ rep: NSBitmapImageRep, to url: URL) throws {
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "Screenshot", code: 8, userInfo: [NSLocalizedDescriptionKey: "PNG encoding failed"])
        }
        try pngData.write(to: url, options: .atomic)
    }
}

// MARK: - Synchronous Unix Socket Client for `--ctl` CLI Mode

public enum CoachLiveControlClient {
    public static func send(
        _ request: CoachControlRequest,
        socketPath: String = CoachLiveControlServer.defaultSocketPath,
        mailboxDir: String = CoachLiveControlServer.defaultMailboxDir
    ) throws -> CoachControlResponse {
        if let socketResponse = try? sendViaUnixSocket(request, socketPath: socketPath) {
            return socketResponse
        }
        return try sendViaFileMailbox(request, mailboxDir: mailboxDir)
    }

    private static func sendViaFileMailbox(
        _ request: CoachControlRequest,
        mailboxDir: String,
        timeoutSeconds: TimeInterval = 25.0
    ) throws -> CoachControlResponse {
        let fm = FileManager.default
        let dirURL = URL(fileURLWithPath: mailboxDir, isDirectory: true)
        let pidFile = dirURL.appendingPathComponent("server.pid")
        guard fm.fileExists(atPath: pidFile.path) || fm.fileExists(atPath: CoachLiveControlServer.defaultSocketPath) else {
            throw NSError(
                domain: "CoachLiveControlClient",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "未连接到运行中的写句子应用（请先打开 SentenceCoach.app）"]
            )
        }

        try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
        let stamp = String(format: "%013.0f-%@", Date().timeIntervalSince1970 * 1000, UUID().uuidString.prefix(8) as CVarArg)
        let tmpReqURL = dirURL.appendingPathComponent(".req-\(stamp).json.tmp")
        let reqURL = dirURL.appendingPathComponent("req-\(stamp).json")
        let respURL = dirURL.appendingPathComponent("resp-\(stamp).json")

        let payload = try JSONEncoder().encode(request)
        try payload.write(to: tmpReqURL, options: .atomic)
        try fm.moveItem(at: tmpReqURL, to: reqURL)

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if fm.fileExists(atPath: respURL.path),
               let respData = try? Data(contentsOf: respURL),
               !respData.isEmpty {
                try? fm.removeItem(at: respURL)
                return try JSONDecoder().decode(CoachControlResponse.self, from: respData)
            }
            Thread.sleep(forTimeInterval: 0.03)
        }

        try? fm.removeItem(at: reqURL)
        throw NSError(
            domain: "CoachLiveControlClient",
            code: 4,
            userInfo: [NSLocalizedDescriptionKey: "等待写句子响应超时（请确认应用正在运行）"]
        )
    }

    private static func sendViaUnixSocket(
        _ request: CoachControlRequest,
        socketPath: String
    ) throws -> CoachControlResponse {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw NSError(domain: "CoachLiveControlClient", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法创建本地 IPC 套接字"])
        }
        defer { close(fd) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8CString)
        let maxSunPath = MemoryLayout.size(ofValue: addr.sun_path)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxSunPath) { dst in
                for (i, b) in pathBytes.prefix(maxSunPath).enumerated() {
                    dst[i] = b
                }
            }
        }

        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                connect(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else {
            throw NSError(
                domain: "CoachLiveControlClient",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "未连接到运行中的写句子应用（请先打开 SentenceCoach.app）"]
            )
        }

        var payload = try JSONEncoder().encode(request)
        payload.append(0x0A)
        try payload.withUnsafeBytes { rawPtr in
            guard let base = rawPtr.baseAddress else { return }
            var sent = 0
            while sent < payload.count {
                let w = write(fd, base.advanced(by: sent), payload.count - sent)
                if w <= 0 {
                    throw NSError(domain: "CoachLiveControlClient", code: 3, userInfo: [NSLocalizedDescriptionKey: "发送控制指令失败"])
                }
                sent += w
            }
        }

        var responseData = Data()
        var buf = [UInt8](repeating: 0, count: 8192)
        while true {
            let n = read(fd, &buf, buf.count)
            if n > 0 {
                responseData.append(buf, count: n)
                if responseData.contains(0x0A) { break }
            } else {
                break
            }
        }

        let cleanData: Data
        if let nl = responseData.firstIndex(of: 0x0A) {
            cleanData = responseData.prefix(upTo: nl)
        } else {
            cleanData = responseData
        }

        return try JSONDecoder().decode(CoachControlResponse.self, from: cleanData)
    }
}
