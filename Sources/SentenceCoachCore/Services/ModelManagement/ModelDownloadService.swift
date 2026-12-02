import AppKit
import Foundation
import UniformTypeIdentifiers

/// File overview:
/// Manages curated local GGUF model downloads, pause/resume/cancel lifecycle, mirror switching
/// (`huggingface.co` / `hf-mirror.com`), GGUF magic-header validation, and user `.gguf` import.
///
/// Downloads are stored in `~/Library/Application Support/SentenceCoach/LlamaRuntime/`, which
/// `LlamaGGUFCoachEngine.discoverModels()` automatically scans. Both Onboarding (`WelcomeView`)
/// and Settings (`SettingsWindowView`) observe this single service instance so progress stays
/// synchronized across windows.
@MainActor
public final class ModelDownloadService: NSObject, ObservableObject {
    public let catalog: [RecommendedGGUFModel]
    @Published public var mirror: ModelDownloadMirror {
        didSet {
            UserDefaults.standard.set(mirror.rawValue, forKey: Self.mirrorDefaultsKey)
        }
    }
    @Published public private(set) var states: [String: ModelDownloadState] = [:]
    @Published public var lastImportMessage: String?

    /// Invoked on the main actor after a model finishes validation or manual import.
    public var onModelInstalled: ((String) -> Void)?

    public let managedDirectoryURL: URL

    private static let mirrorDefaultsKey = "SentenceCoach.modelDownloadMirror"
    private var activeTasks: [String: URLSessionDownloadTask] = [:]
    private var taskIDToModelID: [Int: String] = [:]
    private var resumeDataByModelID: [String: Data] = [:]
    private var speedSamples: [String: (timestamp: Date, bytes: Int64, smoothedBps: Double)] = [:]
    private lazy var downloadSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 60 * 60 * 4
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    public init(
        catalog: [RecommendedGGUFModel] = RecommendedGGUFModel.curatedCatalog,
        managedDirectoryURL: URL? = nil,
        probeOnInit: Bool = true
    ) {
        self.catalog = catalog
        if let saved = UserDefaults.standard.string(forKey: Self.mirrorDefaultsKey),
           let parsed = ModelDownloadMirror(rawValue: saved) {
            self.mirror = parsed
        } else {
            // Default to China mirror when system locale is zh_CN so Chinese native users get fast first-run downloads.
            let isMainlandLocale = Locale.current.identifier.lowercased().contains("zh_cn")
                || Locale.preferredLanguages.first?.lowercased().hasPrefix("zh-hans") == true
            self.mirror = isMainlandLocale ? .hfMirrorChina : .huggingFaceOfficial
        }
        if let managedDirectoryURL {
            self.managedDirectoryURL = managedDirectoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            self.managedDirectoryURL = appSupport.appendingPathComponent("SentenceCoach/LlamaRuntime", isDirectory: true)
        }
        super.init()
        if probeOnInit {
            refreshStates()
        }
    }

    public func state(for model: RecommendedGGUFModel) -> ModelDownloadState {
        states[model.id] ?? .notDownloaded
    }

    public var isAnyDownloadActive: Bool {
        states.values.contains { $0.isDownloading || $0 == .validating }
    }

    public func refreshStates() {
        let discovered = Set(LlamaGGUFCoachEngine.discoverModels().map { $0.filename.lowercased() })
        applyDiscoveredFilenames(discovered)
    }

    public func refreshStatesAsync() async {
        let safeDiscovered = await Task.detached(priority: .userInitiated) {
            Set(LlamaGGUFCoachEngine.discoverNonTCCModels().map { $0.filename.lowercased() })
        }.value
        applyDiscoveredFilenames(safeDiscovered)

        let projectDiscovered = await Task.detached(priority: .utility) {
            Set(LlamaGGUFCoachEngine.discoverProjectRelativeModels().map { $0.filename.lowercased() })
        }.value
        if !projectDiscovered.isEmpty {
            applyDiscoveredFilenames(safeDiscovered.union(projectDiscovered))
        }
    }

    private func applyDiscoveredFilenames(_ discovered: Set<String>) {
        for model in catalog {
            if activeTasks[model.id] != nil { continue }
            if case .paused = states[model.id] { continue }
            let managedPath = managedDirectoryURL.appendingPathComponent(model.filename)
            let isOnDisk = FileManager.default.fileExists(atPath: managedPath.path)
                || discovered.contains(model.filename.lowercased())
            states[model.id] = isOnDisk ? .downloaded : .notDownloaded
        }
    }

    public func download(_ model: RecommendedGGUFModel) {
        guard activeTasks[model.id] == nil else { return }
        try? FileManager.default.createDirectory(at: managedDirectoryURL, withIntermediateDirectories: true)

        let task: URLSessionDownloadTask
        if let resumeData = resumeDataByModelID.removeValue(forKey: model.id) {
            task = downloadSession.downloadTask(withResumeData: resumeData)
        } else {
            var request = URLRequest(url: model.downloadURL(using: mirror))
            request.setValue("SentenceCoach/1.0", forHTTPHeaderField: "User-Agent")
            task = downloadSession.downloadTask(with: request)
        }

        activeTasks[model.id] = task
        taskIDToModelID[task.taskIdentifier] = model.id
        speedSamples[model.id] = (Date(), 0, 0)

        let existingProgress: Double
        let existingDownloaded: Int64
        let existingTotal: Int64
        if case .paused(let p, let d, let t) = states[model.id] {
            existingProgress = p
            existingDownloaded = d
            existingTotal = t
        } else {
            existingProgress = 0
            existingDownloaded = 0
            existingTotal = Int64(model.approximateSizeMB) * 1_048_576
        }
        states[model.id] = .downloading(
            progress: existingProgress,
            downloadedBytes: existingDownloaded,
            totalBytes: existingTotal,
            bytesPerSecond: 0
        )
        task.resume()
    }

    public func pause(_ model: RecommendedGGUFModel) {
        guard let task = activeTasks.removeValue(forKey: model.id) else { return }
        taskIDToModelID.removeValue(forKey: task.taskIdentifier)
        let current = states[model.id]
        task.cancel { [weak self] resumeData in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let resumeData, !resumeData.isEmpty {
                    self.resumeDataByModelID[model.id] = resumeData
                }
                if case .downloading(let p, let d, let t, _) = current {
                    self.states[model.id] = .paused(progress: p, downloadedBytes: d, totalBytes: t)
                } else {
                    self.states[model.id] = .notDownloaded
                }
            }
        }
    }

    public func cancel(_ model: RecommendedGGUFModel) {
        if let task = activeTasks.removeValue(forKey: model.id) {
            taskIDToModelID.removeValue(forKey: task.taskIdentifier)
            task.cancel()
        }
        resumeDataByModelID.removeValue(forKey: model.id)
        speedSamples.removeValue(forKey: model.id)
        states[model.id] = .notDownloaded
    }

    public func deleteManagedModel(_ model: RecommendedGGUFModel) {
        cancel(model)
        let destination = managedDirectoryURL.appendingPathComponent(model.filename)
        try? FileManager.default.removeItem(at: destination)
        refreshStates()
        onModelInstalled?("")
    }

    public func openModelsDirectory() {
        try? FileManager.default.createDirectory(at: managedDirectoryURL, withIntermediateDirectories: true)
        NSWorkspace.shared.open(managedDirectoryURL)
    }

    /// Presents an `NSOpenPanel` for users to import any local `.gguf` file into the managed folder.
    public func importLocalGGUF() {
        let panel = NSOpenPanel()
        panel.title = "选择本地 GGUF 模型文件"
        panel.prompt = "导入模型"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if let ggufType = UTType(filenameExtension: "gguf") {
            panel.allowedContentTypes = [ggufType]
        }

        guard panel.runModal() == .OK, let sourceURL = panel.url else { return }
        do {
            try GGUFFileValidator.validate(url: sourceURL, minimumBytes: 1_048_576)
            try FileManager.default.createDirectory(at: managedDirectoryURL, withIntermediateDirectories: true)
            let destination = managedDirectoryURL.appendingPathComponent(sourceURL.lastPathComponent)
            if destination.standardizedFileURL != sourceURL.standardizedFileURL {
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.copyItem(at: sourceURL, to: destination)
            }
            lastImportMessage = "✅ 已导入 \(sourceURL.lastPathComponent)"
            refreshStates()
            onModelInstalled?(sourceURL.lastPathComponent)
        } catch {
            lastImportMessage = "⚠️ 导入失败：\(error.localizedDescription)"
        }
    }

    public static func formatByteCount(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    public static func formatSpeed(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond >= 1024 else { return "计算中…" }
        return "\(ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .file))/s"
    }
}

extension ModelDownloadService: URLSessionDownloadDelegate {
    nonisolated public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let taskID = downloadTask.taskIdentifier
        Task { @MainActor [weak self] in
            guard let self,
                  let modelID = self.taskIDToModelID[taskID],
                  let model = self.catalog.first(where: { $0.id == modelID }) else { return }

            let expected = totalBytesExpectedToWrite > 0
                ? totalBytesExpectedToWrite
                : Int64(model.approximateSizeMB) * 1_048_576
            let progress = expected > 0 ? min(max(Double(totalBytesWritten) / Double(expected), 0), 1) : 0

            let now = Date()
            var smoothedBps: Double = 0
            if let sample = self.speedSamples[modelID] {
                let dt = now.timeIntervalSince(sample.timestamp)
                if dt >= 0.4 {
                    let deltaBytes = max(0, totalBytesWritten - sample.bytes)
                    let instant = Double(deltaBytes) / dt
                    smoothedBps = sample.smoothedBps > 0 ? (sample.smoothedBps * 0.6 + instant * 0.4) : instant
                    self.speedSamples[modelID] = (now, totalBytesWritten, smoothedBps)
                } else {
                    smoothedBps = sample.smoothedBps
                }
            } else {
                self.speedSamples[modelID] = (now, totalBytesWritten, 0)
            }

            self.states[modelID] = .downloading(
                progress: progress,
                downloadedBytes: totalBytesWritten,
                totalBytes: expected,
                bytesPerSecond: smoothedBps
            )
        }
    }

    nonisolated public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let taskID = downloadTask.taskIdentifier
        let httpStatus = (downloadTask.response as? HTTPURLResponse)?.statusCode
        // Move out of URLSession's ephemeral temp location immediately before returning from delegate.
        let stagingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("sentencecoach-dl-\(UUID().uuidString).gguf")
        let moveError: Error?
        do {
            try FileManager.default.moveItem(at: location, to: stagingURL)
            moveError = nil
        } catch {
            moveError = error
        }

        Task { @MainActor [weak self] in
            guard let self,
                  let modelID = self.taskIDToModelID.removeValue(forKey: taskID),
                  let model = self.catalog.first(where: { $0.id == modelID }) else {
                try? FileManager.default.removeItem(at: stagingURL)
                return
            }
            self.activeTasks.removeValue(forKey: modelID)
            self.speedSamples.removeValue(forKey: modelID)

            if let httpStatus, !(200...299).contains(httpStatus) {
                try? FileManager.default.removeItem(at: stagingURL)
                self.states[modelID] = .failed("服务器返回 HTTP \(httpStatus)，请稍后重试或切换下载镜像源")
                return
            }
            if let moveError {
                self.states[modelID] = .failed("保存临时文件失败：\(moveError.localizedDescription)")
                return
            }

            self.states[modelID] = .validating
            do {
                try GGUFFileValidator.validate(url: stagingURL, minimumBytes: model.minimumValidBytes)
                try FileManager.default.createDirectory(at: self.managedDirectoryURL, withIntermediateDirectories: true)
                let destination = self.managedDirectoryURL.appendingPathComponent(model.filename)
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.moveItem(at: stagingURL, to: destination)
                self.states[modelID] = .downloaded
                self.onModelInstalled?(model.filename)
            } catch {
                try? FileManager.default.removeItem(at: stagingURL)
                self.states[modelID] = .failed(error.localizedDescription)
            }
        }
    }

    nonisolated public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let error else { return }
        let nsErr = error as NSError
        // Ignore explicit user cancellation / pause.
        if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
            return
        }
        let taskID = task.taskIdentifier
        let resumeData = nsErr.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        let message = error.localizedDescription

        Task { @MainActor [weak self] in
            guard let self,
                  let modelID = self.taskIDToModelID.removeValue(forKey: taskID) else { return }
            self.activeTasks.removeValue(forKey: modelID)
            self.speedSamples.removeValue(forKey: modelID)
            if let resumeData, !resumeData.isEmpty {
                self.resumeDataByModelID[modelID] = resumeData
            }
            self.states[modelID] = .failed("下载中断：\(message)（可点击重试继续下载，或切换国内镜像源）")
        }
    }
}
