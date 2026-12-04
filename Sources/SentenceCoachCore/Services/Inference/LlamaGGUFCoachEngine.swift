import CLlamaBridge
import Foundation

public struct DiscoveredGGUFModel: Equatable, Hashable, Sendable, Identifiable {
    public var id: String { url.path }
    public let filename: String
    public let url: URL
    public let sizeMB: Int

    public init(filename: String, url: URL, sizeMB: Int) {
        self.filename = filename
        self.url = url
        self.sizeMB = sizeMB
    }

    public var displayName: String {
        "\(filename) (\(sizeMB) MB)"
    }

    public var isBaseModel: Bool {
        filename.lowercased().contains("base")
    }

    public var isLowConfidenceSmallBaseModel: Bool {
        isBaseModel && sizeMB < 2000
    }

    public var isRecommendedCoachInstructModel: Bool {
        let lower = filename.lowercased()
        return !isBaseModel && lower.contains("qwen3-4b-instruct-2507")
    }

    /// True for hybrid reasoning Qwen3/3.5 checkpoints that emit `<think>...</think>` unless prefilled.
    /// `Qwen3-4B-Instruct-2507` is a pure non-thinking Instruct checkpoint (`false`).
    public var isQwenThinkingModel: Bool {
        let lower = filename.lowercased()
        if isBaseModel || lower.contains("instruct-2507") || lower.contains("qwen2.5") {
            return false
        }
        return lower.contains("qwen3.5") || lower.contains("qwen3-")
    }

    public var isRightSizedForDailyMac: Bool {
        sizeMB >= 1200 && sizeMB <= 4500
    }

    public var isManagedBySentenceCoach: Bool {
        url.path.contains("/models/") || url.path.contains("/SentenceCoach/LlamaRuntime/")
    }
}

public final class LlamaGGUFCoachEngine: @unchecked Sendable {
    public static let defaultContextSize: UInt32 = 1024
    public static let defaultMaxOutputTokens: Int32 = 150
    public static let defaultIdleUnloadSeconds: TimeInterval = 300.0

    /// Coordinates model load, generation, idle/memory-pressure eviction, cancellation, and shutdown.
    /// Invariants protected under `condition`:
    /// - `handle` is never destroyed while `activeGenerations > 0`.
    /// - `cllama_cancel` / `cllama_begin_shutdown` are only invoked while holding `condition`
    ///   (so `handle` cannot be freed concurrently).
    /// - Idle eviction (`unloadIdleModel`) and macOS memory-pressure eviction (`evictForMemoryPressure`)
    ///   release `handle` back to ~0 MB GPU/model memory while keeping `isShuttingDown == false`,
    ///   so the next typing trigger transparently reloads from SSD.
    /// - Once `isShuttingDown` is set by `unload()`, no new `CLlamaHandle` is created, and any
    ///   in-flight `cllama_create` destroys its newly created handle before clearing `isLoading`
    ///   so no Metal residency sets survive into `exit()`.
    private let condition = NSCondition()
    private var handle: OpaquePointer?
    private var loadedModelURL: URL?
    private var isLoading: Bool = false
    private var activeGenerations: Int = 0
    private var isShuttingDown: Bool = false
    private var pendingMemoryPressureEviction: Bool = false
    private var lastActivityTime: Date = .distantPast
    private var idleTimer: DispatchSourceTimer?
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var _idleUnloadCount: Int = 0
    private var _memoryPressureUnloadCount: Int = 0

    public let idleUnloadSeconds: TimeInterval
    private let createHandleFn: @Sendable (String, Int32, UInt32, inout String) -> OpaquePointer?
    private let destroyHandleFn: @Sendable (OpaquePointer) -> Void

    public convenience init(
        idleUnloadSeconds: TimeInterval = LlamaGGUFCoachEngine.defaultIdleUnloadSeconds,
        installSystemMemoryPressureMonitor: Bool = true
    ) {
        self.init(
            idleUnloadSeconds: idleUnloadSeconds,
            installSystemMemoryPressureMonitor: installSystemMemoryPressureMonitor,
            createHandle: { path, gpuLayers, ctxSize, errMsg in
                var errBuf = [CChar](repeating: 0, count: 512)
                let ptr = cllama_create(path, gpuLayers, ctxSize, &errBuf, Int32(errBuf.count))
                if ptr == nil {
                    errMsg = String(cString: errBuf)
                }
                return ptr
            },
            destroyHandle: { ptr in
                cllama_destroy(ptr)
            }
        )
    }

    init(
        idleUnloadSeconds: TimeInterval = LlamaGGUFCoachEngine.defaultIdleUnloadSeconds,
        installSystemMemoryPressureMonitor: Bool = true,
        createHandle: @escaping @Sendable (String, Int32, UInt32, inout String) -> OpaquePointer?,
        destroyHandle: @escaping @Sendable (OpaquePointer) -> Void
    ) {
        self.idleUnloadSeconds = idleUnloadSeconds
        self.createHandleFn = createHandle
        self.destroyHandleFn = destroyHandle
        if installSystemMemoryPressureMonitor {
            let source = DispatchSource.makeMemoryPressureSource(
                eventMask: [.warning, .critical],
                queue: DispatchQueue.global(qos: .utility)
            )
            source.setEventHandler { [weak self] in
                _ = self?.evictForMemoryPressure()
            }
            source.resume()
            self.memoryPressureSource = source
        }
    }

    deinit {
        unload()
    }

    public var isModelLoaded: Bool {
        condition.lock()
        defer { condition.unlock() }
        return handle != nil
    }

    public var idleUnloadCount: Int {
        condition.lock()
        defer { condition.unlock() }
        return _idleUnloadCount
    }

    public var memoryPressureUnloadCount: Int {
        condition.lock()
        defer { condition.unlock() }
        return _memoryPressureUnloadCount
    }

    public static var isFrameworkAvailable: Bool {
        cllama_is_framework_available()
    }

    /// Scans project-local `models/`, SentenceCoach runtime, and LM Studio folders for local `.gguf` files.
    public static func discoverModels() -> [DiscoveredGGUFModel] {
        mergeModels(discoverNonTCCModels(), discoverProjectRelativeModels())
    }

    /// Scans directories that never trigger macOS Desktop/Documents/Downloads TCC prompts
    /// (`SENTENCE_COACH_GGUF_PATH`, app bundle resources, `Application Support/SentenceCoach/LlamaRuntime`, `~/.lmstudio/models`).
    public static func discoverNonTCCModels() -> [DiscoveredGGUFModel] {
        var candidateDirs: [URL] = []

        if let envPath = ProcessInfo.processInfo.environment["SENTENCE_COACH_GGUF_PATH"], !envPath.isEmpty {
            let envURL = URL(fileURLWithPath: envPath)
            var isDir = ObjCBool(false)
            if FileManager.default.fileExists(atPath: envURL.path, isDirectory: &isDir) {
                if isDir.boolValue {
                    candidateDirs.append(envURL)
                } else if envURL.pathExtension.lowercased() == "gguf" {
                    let sz = ((try? FileManager.default.attributesOfItem(atPath: envURL.path)[.size] as? Int64) ?? 0) / 1_048_576
                    return [DiscoveredGGUFModel(filename: envURL.lastPathComponent, url: envURL, sizeMB: Int(sz))]
                }
            }
        }

        let bundleModels = Bundle.main.bundleURL.standardizedFileURL
            .appendingPathComponent("Contents/Resources/models", isDirectory: true)
        var isBundleDir = ObjCBool(false)
        if FileManager.default.fileExists(atPath: bundleModels.path, isDirectory: &isBundleDir), isBundleDir.boolValue {
            candidateDirs.append(bundleModels)
        }

        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? home.appendingPathComponent("Library/Application Support", isDirectory: true)

        candidateDirs.append(appSupport.appendingPathComponent("SentenceCoach/LlamaRuntime", isDirectory: true))
        candidateDirs.append(home.appendingPathComponent(".lmstudio/models", isDirectory: true))

        return sortModels(scanModelDirectories(candidateDirs))
    }

    /// Scans project-relative `models/` folders adjacent to the `.app` bundle or working directory.
    /// Kept separate from `discoverNonTCCModels()` so apps launched from `~/Desktop` or `~/Downloads`
    /// can finish initial status/runtime setup without waiting on a macOS TCC folder prompt.
    public static func discoverProjectRelativeModels() -> [DiscoveredGGUFModel] {
        sortModels(scanModelDirectories(projectRelativeModelDirectories()))
    }

    public static func mergeModels(_ first: [DiscoveredGGUFModel], _ second: [DiscoveredGGUFModel]) -> [DiscoveredGGUFModel] {
        var seenPaths = Set<String>()
        var combined: [DiscoveredGGUFModel] = []
        for model in first + second {
            if seenPaths.insert(model.url.standardizedFileURL.path).inserted {
                combined.append(model)
            }
        }
        return sortModels(combined)
    }

    private static func scanModelDirectories(_ candidateDirs: [URL]) -> [DiscoveredGGUFModel] {
        var found: [DiscoveredGGUFModel] = []
        var seenPaths = Set<String>()

        for dir in candidateDirs {
            guard let enumerator = FileManager.default.enumerator(
                at: dir.resolvingSymlinksInPath(),
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else {
                continue
            }

            for case let fileURL as URL in enumerator {
                if enumerator.level > 4 {
                    enumerator.skipDescendants()
                    continue
                }
                guard fileURL.pathExtension.lowercased() == "gguf",
                      !fileURL.lastPathComponent.lowercased().hasPrefix("mmproj-"),
                      seenPaths.insert(fileURL.standardizedFileURL.path).inserted
                else {
                    continue
                }
                let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard values?.isRegularFile == true else { continue }
                let sizeMB = (values?.fileSize ?? 0) / 1_048_576
                found.append(DiscoveredGGUFModel(
                    filename: fileURL.lastPathComponent,
                    url: fileURL,
                    sizeMB: max(1, sizeMB)
                ))
            }
        }

        return found
    }

    /// Resolves project-local `models/` directories relative to the `.app` bundle or working directory.
    public static func projectRelativeModelDirectories() -> [URL] {
        var dirs: [URL] = []
        let fm = FileManager.default
        let bundleURL = Bundle.main.bundleURL.standardizedFileURL
        let parent1 = bundleURL.deletingLastPathComponent()
        let parent2 = parent1.deletingLastPathComponent()

        let candidates = [
            parent2.appendingPathComponent("models", isDirectory: true),
            parent1.appendingPathComponent("models", isDirectory: true),
            bundleURL.appendingPathComponent("Contents/Resources/models", isDirectory: true),
            URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true).appendingPathComponent("models", isDirectory: true)
        ]

        var seen = Set<String>()
        for dir in candidates {
            let path = dir.standardizedFileURL.path
            var isDir = ObjCBool(false)
            if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue, seen.insert(path).inserted {
                dirs.append(dir.standardizedFileURL)
            }
        }
        return dirs
    }

    /// Ranks discovered GGUF models for responsive, low-footprint daily coaching on Apple Silicon:
    /// 1. Instruct models (`!isBaseModel`) over raw Base models.
    /// 2. Recommended `Qwen3-4B-Instruct-2507` checkpoint first.
    /// 3. Right-sized models (1.2–4.5 GB) ahead of multi-10GB models or tiny <1B models.
    /// 4. Models inside `SentenceCoach/LlamaRuntime` ahead of external directories.
    /// 5. Larger `sizeMB`, then alphabetical `filename`.
    public static func sortModels(_ models: [DiscoveredGGUFModel]) -> [DiscoveredGGUFModel] {
        models.sorted { lhs, rhs in
            if lhs.isBaseModel != rhs.isBaseModel {
                return !lhs.isBaseModel
            }
            if lhs.isRecommendedCoachInstructModel != rhs.isRecommendedCoachInstructModel {
                return lhs.isRecommendedCoachInstructModel
            }
            if lhs.isRightSizedForDailyMac != rhs.isRightSizedForDailyMac {
                return lhs.isRightSizedForDailyMac
            }
            if lhs.isManagedBySentenceCoach != rhs.isManagedBySentenceCoach {
                return lhs.isManagedBySentenceCoach
            }
            if lhs.sizeMB != rhs.sizeMB {
                return lhs.sizeMB > rhs.sizeMB
            }
            return lhs.filename < rhs.filename
        }
    }

    public func ensureLoaded(modelURL: URL) throws {
        condition.lock()
        while true {
            if isShuttingDown {
                condition.unlock()
                throw NSError(
                    domain: "LlamaGGUFCoachEngine",
                    code: 10,
                    userInfo: [NSLocalizedDescriptionKey: "GGUF 引擎正在关闭"]
                )
            }
            if !isLoading {
                if handle != nil, loadedModelURL == modelURL {
                    lastActivityTime = Date()
                    scheduleIdleTimerLocked()
                    condition.unlock()
                    return
                }
                if activeGenerations == 0 {
                    isLoading = true
                    let existing = handle
                    handle = nil
                    loadedModelURL = nil
                    cancelIdleTimerLocked()
                    condition.unlock()

                    if let existing {
                        destroyHandleFn(existing)
                    }

                    var errMsg = ""
                    let created = createHandleFn(
                        modelURL.path,
                        -1,
                        Self.defaultContextSize,
                        &errMsg
                    )

                    condition.lock()
                    if isShuttingDown {
                        // App began terminating while `cllama_create` was executing on a background thread.
                        // Keep `isLoading = true` while destroying `created` so `unload()` blocks until
                        // its Metal residency sets are fully released before `exit()`.
                        condition.unlock()
                        if let created {
                            destroyHandleFn(created)
                        }
                        condition.lock()
                        isLoading = false
                        condition.broadcast()
                        condition.unlock()
                        throw NSError(
                            domain: "LlamaGGUFCoachEngine",
                            code: 10,
                            userInfo: [NSLocalizedDescriptionKey: "GGUF 引擎正在关闭"]
                        )
                    }

                    if let created {
                        handle = created
                        loadedModelURL = modelURL
                        isLoading = false
                        pendingMemoryPressureEviction = false
                        lastActivityTime = Date()
                        scheduleIdleTimerLocked()
                        condition.broadcast()
                        condition.unlock()
                        return
                    } else {
                        isLoading = false
                        condition.broadcast()
                        condition.unlock()
                        throw NSError(
                            domain: "LlamaGGUFCoachEngine",
                            code: 2,
                            userInfo: [NSLocalizedDescriptionKey: errMsg.isEmpty ? "无法加载本地 GGUF 模型" : errMsg]
                        )
                    }
                }
            }
            condition.wait()
        }
    }

    /// Releases the loaded GGUF model & Metal KV cache when idle so `SentenceCoach` drops back
    /// to ~0 MB GPU/model memory during normal computer usage. Unlike `unload()`, the engine remains
    /// active and transparently reloads on the next typing request.
    @discardableResult
    public func unloadIdleModel() -> Bool {
        condition.lock()
        guard !isShuttingDown, !isLoading, activeGenerations == 0, let existing = handle else {
            condition.unlock()
            return false
        }
        handle = nil
        loadedModelURL = nil
        pendingMemoryPressureEviction = false
        _idleUnloadCount += 1
        cancelIdleTimerLocked()
        condition.broadcast()
        condition.unlock()

        destroyHandleFn(existing)
        return true
    }

    /// Immediately evicts the GGUF model on macOS `.warning` or `.critical` memory pressure
    /// (or marks it for immediate eviction the moment an active generation finishes) so daily apps never swap.
    @discardableResult
    public func evictForMemoryPressure() -> Bool {
        condition.lock()
        guard !isShuttingDown else {
            condition.unlock()
            return false
        }
        if !isLoading, activeGenerations == 0, let existing = handle {
            handle = nil
            loadedModelURL = nil
            pendingMemoryPressureEviction = false
            _memoryPressureUnloadCount += 1
            cancelIdleTimerLocked()
            condition.broadcast()
            condition.unlock()

            destroyHandleFn(existing)
            return true
        }
        if isLoading || activeGenerations > 0 {
            pendingMemoryPressureEviction = true
        }
        condition.unlock()
        return false
    }

    private func cancelIdleTimerLocked() {
        idleTimer?.cancel()
        idleTimer = nil
    }

    private func scheduleIdleTimerLocked() {
        cancelIdleTimerLocked()
        guard !isShuttingDown, handle != nil, idleUnloadSeconds > 0 else { return }

        let timeout = idleUnloadSeconds
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + timeout, leeway: .milliseconds(25))
        timer.setEventHandler { [weak self] in
            self?.handleIdleTimerFired()
        }
        idleTimer = timer
        timer.resume()
    }

    private func handleIdleTimerFired() {
        condition.lock()
        guard !isShuttingDown, !isLoading, activeGenerations == 0, let existing = handle else {
            condition.unlock()
            return
        }
        let elapsed = Date().timeIntervalSince(lastActivityTime)
        if elapsed + 0.02 < idleUnloadSeconds {
            scheduleIdleTimerLocked()
            condition.unlock()
            return
        }
        handle = nil
        loadedModelURL = nil
        pendingMemoryPressureEviction = false
        _idleUnloadCount += 1
        cancelIdleTimerLocked()
        condition.broadcast()
        condition.unlock()

        destroyHandleFn(existing)
    }

    public func cancelInFlight() {
        condition.lock()
        if let h = handle {
            cllama_cancel(h)
        }
        condition.unlock()
    }

    /// Permanently stops the GGUF engine and synchronously releases `llama_context` and `llama_model`.
    /// Must run before `exit()` executes `ggml_metal`'s global C++ static destructor, otherwise
    /// live Metal residency sets trip `GGML_ASSERT(rsets->empty())` -> `ggml_abort()` (`SIGABRT`).
    public func unload(timeoutSeconds: TimeInterval = 3.0) {
        condition.lock()
        isShuttingDown = true
        cancelIdleTimerLocked()
        let memSource = memoryPressureSource
        memoryPressureSource = nil
        if let h = handle {
            cllama_begin_shutdown(h)
        }
        condition.broadcast()

        let deadline = Date(timeIntervalSinceNow: timeoutSeconds)
        while isLoading || activeGenerations > 0 {
            if let h = handle {
                cllama_begin_shutdown(h)
            }
            if !condition.wait(until: deadline) {
                break
            }
        }

        let handleToDestroy: OpaquePointer?
        if !isLoading && activeGenerations == 0 {
            handleToDestroy = handle
            handle = nil
            loadedModelURL = nil
        } else {
            handleToDestroy = nil
        }
        condition.unlock()

        memSource?.cancel()
        if let handleToDestroy {
            destroyHandleFn(handleToDestroy)
        }
    }

    func generateText(
        instructions: String,
        input: String,
        model: DiscoveredGGUFModel,
        maxTokens: Int = 280
    ) async throws -> String {
        let answer = model.isQwenThinkingModel ? "<think>\n\n</think>\n\n" : ""
        let prompt = model.isBaseModel
            ? "\(instructions)\nInput: \(input)\nOutput: "
            : "<|im_start|>system\n\(instructions)<|im_end|>\n<|im_start|>user\n\(input)<|im_end|>\n<|im_start|>assistant\n\(answer)"
        let clampedTokens = Int32(max(24, min(maxTokens, 768)))
        return try await Task.detached(priority: .userInitiated) {
            try self.ensureLoaded(modelURL: model.url)
            return try self.runConstrainedGeneration(prompt: prompt, grammar: nil, maxTokens: clampedTokens, temperature: 0)
        }.value
    }

    /// Streams decoded text token-by-token via `cllama_generate_stream` so long reading outputs
    /// (translation + grammar explanation) display the first line within ~0.3-0.5s.
    func generateTextStream(
        instructions: String,
        input: String,
        model: DiscoveredGGUFModel,
        maxTokens: Int = 280,
        onPartial: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        let answer = model.isQwenThinkingModel ? "<think>\n\n</think>\n\n" : ""
        let prompt = model.isBaseModel
            ? "\(instructions)\nInput: \(input)\nOutput: "
            : "<|im_start|>system\n\(instructions)<|im_end|>\n<|im_start|>user\n\(input)<|im_end|>\n<|im_start|>assistant\n\(answer)"
        let clampedTokens = Int32(max(24, min(maxTokens, 768)))
        return try await Task.detached(priority: .userInitiated) {
            try self.ensureLoaded(modelURL: model.url)
            return try self.runConstrainedGeneration(
                prompt: prompt,
                grammar: nil,
                maxTokens: clampedTokens,
                temperature: 0,
                onPartial: onPartial
            )
        }.value
    }

    public func generateVocabularyScaffold(
        model: DiscoveredGGUFModel,
        contextBefore: String,
        chineseWord: String,
        contextAfter: String = "",
        replaceRangeUTF16: NSRange
    ) async throws -> VocabularyScaffold {
        let start = Date()
        let slot = ContextualBilingualLexicon.inferSlot(
            contextBefore: contextBefore,
            chineseWord: chineseWord,
            contextAfter: contextAfter
        )
        let prompt = Self.makeVocabularyPrompt(
            contextBefore: contextBefore,
            chineseWord: chineseWord,
            contextAfter: contextAfter,
            slot: slot,
            isBaseModel: model.isBaseModel,
            isThinkingModel: model.isQwenThinkingModel
        )

        if !model.isBaseModel {
            let fastRaw = try await Task.detached(priority: .userInitiated) {
                try self.ensureLoaded(modelURL: model.url)
                return try self.runConstrainedGeneration(
                    prompt: prompt,
                    grammar: nil,
                    maxTokens: Self.defaultMaxOutputTokens,
                    temperature: 0.0
                )
            }.value

            let fastLatencyMs = Int(Date().timeIntervalSince(start) * 1000)
            if let parsed = try? Self.parseVocabularyJSON(
                fastRaw,
                chineseWord: chineseWord,
                contextBefore: contextBefore,
                contextAfter: contextAfter,
                slot: slot,
                replaceRangeUTF16: replaceRangeUTF16,
                engineLabel: "GGUF · \(model.filename)",
                latencyMs: fastLatencyMs
            ) {
                return parsed
            }
        }

        let rawJSON = try await Task.detached(priority: .userInitiated) {
            try self.ensureLoaded(modelURL: model.url)
            return try self.runConstrainedGeneration(
                prompt: prompt,
                grammar: Self.vocabularyGBNFGrammar,
                maxTokens: Self.defaultMaxOutputTokens,
                temperature: model.isBaseModel ? 0.1 : 0.0
            )
        }.value

        let latencyMs = Int(Date().timeIntervalSince(start) * 1000)
        return try Self.parseVocabularyJSON(
            rawJSON,
            chineseWord: chineseWord,
            contextBefore: contextBefore,
            contextAfter: contextAfter,
            slot: slot,
            replaceRangeUTF16: replaceRangeUTF16,
            engineLabel: "GGUF · \(model.filename)",
            latencyMs: latencyMs
        )
    }

    public func reviewSentence(
        model: DiscoveredGGUFModel,
        sentence: String,
        sentenceRangeUTF16: NSRange,
        diagnosticHints: [ChinglishDiagnosticMatch]
    ) async throws -> SentenceReview {
        let start = Date()
        let prompt = Self.makeSentenceReviewPrompt(
            sentence: sentence,
            diagnosticHints: diagnosticHints,
            isBaseModel: model.isBaseModel,
            isThinkingModel: model.isQwenThinkingModel
        )

        if !model.isBaseModel {
            let fastRaw = try await Task.detached(priority: .userInitiated) {
                try self.ensureLoaded(modelURL: model.url)
                return try self.runConstrainedGeneration(
                    prompt: prompt,
                    grammar: nil,
                    maxTokens: Self.defaultMaxOutputTokens,
                    temperature: 0.0
                )
            }.value

            let fastLatencyMs = Int(Date().timeIntervalSince(start) * 1000)
            if let parsed = try? Self.parseSentenceReviewJSON(
                fastRaw,
                originalSentence: sentence,
                sentenceRangeUTF16: sentenceRangeUTF16,
                diagnosticHints: diagnosticHints,
                isBaseModel: false,
                isLowConfidenceBaseModel: false,
                engineLabel: "GGUF · \(model.filename)",
                latencyMs: fastLatencyMs
            ), !WritingIntentDetector.containsChineseCharacters(parsed.minimalFix) {
                return parsed
            }
        }

        let rawJSON = try await Task.detached(priority: .userInitiated) {
            try self.ensureLoaded(modelURL: model.url)
            return try self.runConstrainedGeneration(
                prompt: prompt,
                grammar: Self.sentenceReviewGBNFGrammar,
                maxTokens: Self.defaultMaxOutputTokens,
                temperature: model.isBaseModel ? 0.1 : 0.0
            )
        }.value

        let latencyMs = Int(Date().timeIntervalSince(start) * 1000)
        return try Self.parseSentenceReviewJSON(
            rawJSON,
            originalSentence: sentence,
            sentenceRangeUTF16: sentenceRangeUTF16,
            diagnosticHints: diagnosticHints,
            isBaseModel: model.isBaseModel,
            isLowConfidenceBaseModel: model.isLowConfidenceSmallBaseModel,
            engineLabel: "GGUF · \(model.filename)",
            latencyMs: latencyMs
        )
    }

    private final class StreamCallbackBox {
        let onPartial: @Sendable (String) -> Void
        var lastEmitTime: CFAbsoluteTime = 0
        var lastEmittedText: String = ""

        init(onPartial: @escaping @Sendable (String) -> Void) {
            self.onPartial = onPartial
        }

        func emitIfReady(buffer: UnsafePointer<CChar>, length: Int) {
            guard length > 0 else { return }
            let now = CFAbsoluteTimeGetCurrent()
            let lastByte = UInt8(bitPattern: buffer[length - 1])
            let isNewline = (lastByte == 0x0A)
            guard isNewline || (now - lastEmitTime) >= 0.035 else { return }

            guard let decoded = Self.decodeCompleteUTF8Prefix(buffer: buffer, length: length) else { return }
            let cleaned = Self.stripThinkPrefix(decoded).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, cleaned != lastEmittedText else { return }
            lastEmitTime = now
            lastEmittedText = cleaned
            onPartial(cleaned)
        }

        /// Trims any incomplete trailing multi-byte UTF-8 sequence (common mid-character with Chinese tokens)
        /// so streamed text never flashes replacement characters (``).
        private static func decodeCompleteUTF8Prefix(buffer: UnsafePointer<CChar>, length: Int) -> String? {
            var validLength = length
            // Inspect up to 3 trailing bytes for an incomplete UTF-8 sequence.
            let scanStart = max(0, length - 4)
            var i = length - 1
            while i >= scanStart {
                let b = UInt8(bitPattern: buffer[i])
                if (b & 0x80) == 0 {
                    // Pure ASCII terminator
                    break
                } else if (b & 0xC0) == 0xC0 {
                    // Lead byte of a multi-byte UTF-8 sequence
                    let expectedLen: Int
                    if (b & 0xE0) == 0xC0 { expectedLen = 2 }
                    else if (b & 0xF0) == 0xE0 { expectedLen = 3 }
                    else if (b & 0xF8) == 0xF0 { expectedLen = 4 }
                    else { expectedLen = 1 }
                    if length - i < expectedLen {
                        validLength = i
                    }
                    break
                }
                i -= 1
            }
            guard validLength > 0 else { return nil }
            let rawBytes = UnsafeRawBufferPointer(start: buffer, count: validLength)
            return String(decoding: rawBytes, as: UTF8.self)
        }

        private static func stripThinkPrefix(_ text: String) -> String {
            if let endRange = text.range(of: "</think>") {
                return String(text[endRange.upperBound...])
            }
            if text.hasPrefix("<think>") {
                return ""
            }
            return text
        }
    }

    private func runConstrainedGeneration(
        prompt: String,
        grammar: String?,
        maxTokens: Int32,
        temperature: Float,
        onPartial: (@Sendable (String) -> Void)? = nil
    ) throws -> String {
        condition.lock()
        guard !isShuttingDown, let h = handle else {
            let shuttingDown = isShuttingDown
            condition.unlock()
            throw NSError(
                domain: "LlamaGGUFCoachEngine",
                code: shuttingDown ? 10 : 3,
                userInfo: [NSLocalizedDescriptionKey: shuttingDown ? "GGUF 引擎正在关闭" : "GGUF 引擎尚未初始化"]
            )
        }
        activeGenerations += 1
        lastActivityTime = Date()
        cancelIdleTimerLocked()
        condition.unlock()

        defer {
            var deferredDestroy: OpaquePointer?
            condition.lock()
            activeGenerations -= 1
            lastActivityTime = Date()
            if activeGenerations == 0 {
                if pendingMemoryPressureEviction && !isShuttingDown && !isLoading, let existing = handle {
                    deferredDestroy = existing
                    handle = nil
                    loadedModelURL = nil
                    pendingMemoryPressureEviction = false
                    _memoryPressureUnloadCount += 1
                    cancelIdleTimerLocked()
                } else {
                    scheduleIdleTimerLocked()
                }
            }
            condition.broadcast()
            condition.unlock()

            if let deferredDestroy {
                destroyHandleFn(deferredDestroy)
            }
        }

        var outBuf = [CChar](repeating: 0, count: 16384)
        var errBuf = [CChar](repeating: 0, count: 512)

        let nBytes: Int32
        if let onPartial {
            let box = StreamCallbackBox(onPartial: onPartial)
            let callback: cllama_stream_callback_t = { textPtr, textLen, userData in
                guard let textPtr, let userData, textLen > 0 else { return }
                let streamBox = Unmanaged<StreamCallbackBox>.fromOpaque(userData).takeUnretainedValue()
                streamBox.emitIfReady(buffer: textPtr, length: Int(textLen))
            }
            nBytes = withExtendedLifetime(box) {
                cllama_generate_stream(
                    h,
                    prompt,
                    grammar,
                    maxTokens,
                    temperature,
                    20,
                    0.9,
                    &outBuf,
                    Int32(outBuf.count),
                    &errBuf,
                    Int32(errBuf.count),
                    callback,
                    Unmanaged.passUnretained(box).toOpaque()
                )
            }
        } else {
            nBytes = cllama_generate(
                h,
                prompt,
                grammar,
                maxTokens,
                temperature,
                20,
                0.9,
                &outBuf,
                Int32(outBuf.count),
                &errBuf,
                Int32(errBuf.count)
            )
        }
        if nBytes < 0 {
            let err = String(cString: errBuf)
            throw NSError(domain: "LlamaGGUFCoachEngine", code: 4, userInfo: [NSLocalizedDescriptionKey: err])
        }
        return String(cString: outBuf)
    }

    // MARK: - Prompts & GBNF Schemas

    static let vocabularyGBNFGrammar = #"""
    root ::= "{" "\"options\":" "[" option "," option "]" "," "\"microTipZh\":" string "}"
    option ::= "{" "\"phrase\":" string "," "\"registerTag\":" register "," "\"collocationSlot\":" string "," "\"exampleSentence\":" string "}"
    register ::= "\"日常/Slack\"" | "\"正式邮件\"" | "\"通用高频\""
    string ::= "\"" char+ "\""
    char ::= [^"\\\x7F\x00-\x1F] | "\\" (["\\/bfnrt] | "u" [0-9a-fA-F]{4})
    """#

    static let sentenceReviewGBNFGrammar = #"""
    root ::= "{" "\"health\":" health "," "\"minimalFix\":" string "," "\"nativeUpgrade\":" string "," "\"reasonZh\":" string "," "\"errorTag\":" tag "}"
    health ::= "\"natural\"" | "\"awkward\"" | "\"error\""
    tag ::= "\"主谓一致\"" | "\"词性误用\"" | "\"不可数名词\"" | "\"介词搭配\"" | "\"及物动词多加介词\"" | "\"动宾搭配\"" | "\"比较级\"" | "\"非谓语搭配\"" | "\"副词修饰\"" | "\"时态语态\"" | "\"连词赘余\"" | "\"冠词用法\"" | "\"代词用法\"" | "\"语序句式\"" | "\"中英混写搭桥\"" | "\"中式直译\"" | "\"地道自然\""
    string ::= "\"" char+ "\""
    char ::= [^"\\\x7F\x00-\x1F] | "\\" (["\\/bfnrt] | "u" [0-9a-fA-F]{4})
    """#

    static func makeVocabularyPrompt(
        contextBefore: String,
        chineseWord: String,
        contextAfter: String = "",
        slot: ContextualBilingualLexicon.SyntacticSlot = .baseVerb,
        isBaseModel: Bool,
        isThinkingModel: Bool = false
    ) -> String {
        let isPureChineseThought = contextBefore.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && contextAfter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && chineseWord.count >= 4

        if !isBaseModel {
            let assistantSuffix = isThinkingModel ? "<|im_start|>assistant\n<think>\n\n</think>\n\n" : "<|im_start|>assistant\n"
            if isPureChineseThought {
                let sys = """
                You are a bilingual English writing coach. Reply ONLY with compact JSON starting with `{` (no markdown):
                {"o":[{"p":"English expression","g":"日常/Slack"|"正式邮件"|"通用高频","c":"collocation pattern","e":"<=8-word example"},{"p":"...","g":"...","c":"...","e":"..."}],"t":"<=14字中文点拨"}
                Give 2 idiomatic English expressions (1 casual, 1 formal) for `Chinese`. Never output Chinese in `p`.
                """
                let usr = "Chinese: \"\(chineseWord)\""
                return "<|im_start|>system\n\(sys)<|im_end|>\n<|im_start|>user\n\(usr)<|im_end|>\n\(assistantSuffix)"
            } else {
                let slotNote = ContextualBilingualLexicon.slotPromptInstruction(for: slot)
                let sys = """
                You are a bilingual English writing coach. Reply ONLY with compact JSON starting with `{` (no markdown):
                {"o":[{"p":"replaceable English phrase","g":"日常/Slack"|"正式邮件"|"通用高频","c":"slot template","e":"<=8-word example"},{"p":"...","g":"...","c":"...","e":"..."}],"t":"<=14字中文点拨"}
                Suggest 2 idiomatic English phrases replacing ONLY `Chinese` so `ContextBefore + p + ContextAfter` is grammatical. Never output Chinese in `p`.
                \(slotNote)
                """
                let usr = "ContextBefore=\"\(contextBefore)\" | Chinese=\"\(chineseWord)\" | ContextAfter=\"\(contextAfter)\""
                return "<|im_start|>system\n\(sys)<|im_end|>\n<|im_start|>user\n\(usr)<|im_end|>\n\(assistantSuffix)"
            }
        }

        let fewShot: String
        if isPureChineseThought {
            fewShot = """
            Task: Express the Chinese thought in 2 natural, idiomatic English sentences/expressions (one casual/daily, one formal/polite). Never keep Chinese characters inside the English phrase (transliterate or translate proper nouns like 北斗 -> BeiDou).

            Input: Chinese="我想把会议推迟到明天"
            Output: {"options":[{"phrase":"I'd like to push the meeting back to tomorrow.","registerTag":"日常/Slack","collocationSlot":"push [meeting] back to [time]","exampleSentence":"Sorry, could we push the meeting back to tomorrow afternoon?"},{"phrase":"Could we reschedule the meeting for tomorrow?","registerTag":"正式邮件","collocationSlot":"reschedule [event] for [date]","exampleSentence":"Could we reschedule tomorrow's sync to 3 PM?"}],"microTipZh":"口语推迟会议用 push back to，正式邮件用 reschedule for"}

            Input: Chinese="今天很开心"
            Output: {"options":[{"phrase":"I'm having a great day today!","registerTag":"日常/Slack","collocationSlot":"have a great day / be in a great mood","exampleSentence":"I'm having a great day today after wrapping up the release!"},{"phrase":"I'm really happy today.","registerTag":"通用高频","collocationSlot":"be really happy / feel great","exampleSentence":"I'm really happy with how things turned out today."}],"microTipZh":"表达开心除了 happy，口语更常说 having a great day"}

            Input: Chinese="\(chineseWord)"
            Output: 
            """
        } else {
            let slotNote = ContextualBilingualLexicon.slotPromptInstruction(for: slot)
            fewShot = """
            Task: Suggest 2 idiomatic English phrases replacing ONLY the Chinese word so the English sentence is 100% grammatical. Never keep Chinese characters inside the English phrase (transliterate or translate proper nouns like 北斗 -> BeiDou).
            \(slotNote)

            Input: ContextBefore="Sorry I need to " | Chinese="推迟" | ContextAfter=" our sync"
            Output: {"options":[{"phrase":"push back","registerTag":"日常/Slack","collocationSlot":"push back [event] to [time]","exampleSentence":"Sorry I need to push back our sync to Friday."},{"phrase":"reschedule","registerTag":"正式邮件","collocationSlot":"reschedule [meeting] for [date]","exampleSentence":"Sorry I need to reschedule our sync for tomorrow."}],"microTipZh":"口语推迟会议常用 push back，邮件用 reschedule"}

            Input: ContextBefore="This issue is " | Chinese="偶发的" | ContextAfter=""
            Output: {"options":[{"phrase":"intermittent","registerTag":"通用高频","collocationSlot":"be intermittent / an intermittent [bug]","exampleSentence":"This issue is intermittent and hard to reproduce."},{"phrase":"sporadic","registerTag":"正式邮件","collocationSlot":"be sporadic","exampleSentence":"The network drops are sporadic."}],"microTipZh":"接在 is 后用形容词 intermittent 或 sporadic"}

            Input: ContextBefore="\(contextBefore)" | Chinese="\(chineseWord)" | ContextAfter="\(contextAfter)"
            Output: 
            """
        }
        return fewShot
    }

    static func makeSentenceReviewPrompt(
        sentence: String,
        diagnosticHints: [ChinglishDiagnosticMatch],
        isBaseModel: Bool,
        isThinkingModel: Bool = false
    ) -> String {
        let hintLine: String
        if diagnosticHints.isEmpty {
            hintLine = "None"
        } else {
            hintLine = diagnosticHints
                .map { "\($0.matchedText) -> \($0.replacementText) (\($0.errorTag): \($0.reasonZh))" }
                .joined(separator: "; ")
        }

        if !isBaseModel {
            let assistantSuffix = isThinkingModel ? "<|im_start|>assistant\n<think>\n\n</think>\n\n" : "<|im_start|>assistant\n"
            let sys = """
            You are an English writing coach for Chinese speakers. Reply ONLY with compact JSON starting with `{` (no markdown):
            {"h":"natural"|"awkward"|"error","m":"minimalFix","u":"nativeUpgrade","r":"<=14字极简中文原因","t":"主谓一致|词性误用|时态语态|介词搭配|及物动词多加介词|动宾搭配|不可数名词|冠词用法|比较级|非谓语搭配|副词修饰|中英混写搭桥|中式直译|地道自然"}
            Rules:
            1. `m`: minimal grammar/agreement/tense/POS/preposition/article fix (with "yesterday/last week", use simple past like "went", never "have went"/"had gone"); translate any Chinese into English.
            2. `u`: idiomatic native English. If already natural, set `h`="natural" and keep `m` identical.
            """
            let usr = hintLine == "None"
                ? "Sentence: \"\(sentence)\""
                : "Sentence: \"\(sentence)\"\nNotes: \(hintLine)"
            return "<|im_start|>system\n\(sys)<|im_end|>\n<|im_start|>user\n\(usr)<|im_end|>\n\(assistantSuffix)"
        }

        let fewShot = """
        Task: Review English sentences written by Chinese speakers. Output compact JSON with `health` ("natural", "awkward", or "error"), `minimalFix`, `nativeUpgrade`, `reasonZh` (<=22 Chinese chars), and `errorTag`.

        Sentence: "Sounds great, thanks for letting me know!"
        Notes: None
        Output: {"health":"natural","minimalFix":"Sounds great, thanks for letting me know!","nativeUpgrade":"Sounds great, thanks for the heads-up!","reasonZh":"表达非常地道自然！","errorTag":"地道自然"}

        Sentence: "Let's discuss about the schedule tomorrow."
        Notes: discuss about -> discuss (及物动词多加介词: discuss 是及物动词，直接接宾语，无需加 about)
        Output: {"health":"error","minimalFix":"Let's discuss the schedule tomorrow.","nativeUpgrade":"Let's go over the schedule tomorrow.","reasonZh":"discuss 是及物动词，不加 about","errorTag":"及物动词多加介词"}

        Sentence: "Please open the camera during the call."
        Notes: open the camera -> turn on the camera (动宾搭配: 电器/设备开关用 turn on / turn off)
        Output: {"health":"awkward","minimalFix":"Please turn on the camera during the call.","nativeUpgrade":"Could you turn your camera on for the call?","reasonZh":"设备开关用 turn on，不用 open","errorTag":"动宾搭配"}

        Sentence: "\(sentence)"
        Notes: \(hintLine)
        Output: 
        """
        return fewShot
    }

    // MARK: - JSON Parsing & Post-Validation

    struct RawVocabOptionDTO: Decodable {
        let phrase: String
        let registerTag: String
        let collocationSlot: String
        let exampleSentence: String

        enum CodingKeys: String, CodingKey {
            case phrase, p
            case registerTag, g
            case collocationSlot, c
            case exampleSentence, e
        }

        init(from decoder: Decoder) throws {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            self.phrase = try box.decodeIfPresent(String.self, forKey: .phrase)
                ?? box.decode(String.self, forKey: .p)
            self.registerTag = (try? box.decodeIfPresent(String.self, forKey: .registerTag))
                ?? (try? box.decodeIfPresent(String.self, forKey: .g))
                ?? "通用高频"
            self.collocationSlot = (try? box.decodeIfPresent(String.self, forKey: .collocationSlot))
                ?? (try? box.decodeIfPresent(String.self, forKey: .c))
                ?? ""
            self.exampleSentence = (try? box.decodeIfPresent(String.self, forKey: .exampleSentence))
                ?? (try? box.decodeIfPresent(String.self, forKey: .e))
                ?? ""
        }

        var domainModel: VocabularyPhraseOption {
            VocabularyPhraseOption(
                phrase: phrase,
                registerTag: registerTag,
                collocationSlot: collocationSlot,
                exampleSentence: exampleSentence
            )
        }
    }

    struct RawVocabDTO: Decodable {
        let options: [VocabularyPhraseOption]
        let microTipZh: String

        enum CodingKeys: String, CodingKey {
            case options, o
            case microTipZh, t
        }

        init(from decoder: Decoder) throws {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            let rawOpts = try box.decodeIfPresent([RawVocabOptionDTO].self, forKey: .options)
                ?? box.decode([RawVocabOptionDTO].self, forKey: .o)
            self.options = rawOpts.map(\.domainModel)
            self.microTipZh = (try? box.decodeIfPresent(String.self, forKey: .microTipZh))
                ?? (try? box.decodeIfPresent(String.self, forKey: .t))
                ?? ""
        }
    }

    struct RawReviewDTO: Decodable {
        let health: String
        let minimalFix: String
        let nativeUpgrade: String
        let reasonZh: String
        let errorTag: String

        enum CodingKeys: String, CodingKey {
            case health, h
            case minimalFix, m
            case nativeUpgrade, u
            case reasonZh, r
            case errorTag, t
        }

        init(from decoder: Decoder) throws {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            self.health = try box.decodeIfPresent(String.self, forKey: .health)
                ?? box.decode(String.self, forKey: .h)
            self.minimalFix = try box.decodeIfPresent(String.self, forKey: .minimalFix)
                ?? box.decode(String.self, forKey: .m)
            self.nativeUpgrade = (try? box.decodeIfPresent(String.self, forKey: .nativeUpgrade))
                ?? (try? box.decodeIfPresent(String.self, forKey: .u))
                ?? ""
            self.reasonZh = (try? box.decodeIfPresent(String.self, forKey: .reasonZh))
                ?? (try? box.decodeIfPresent(String.self, forKey: .r))
                ?? ""
            self.errorTag = (try? box.decodeIfPresent(String.self, forKey: .errorTag))
                ?? (try? box.decodeIfPresent(String.self, forKey: .t))
                ?? ""
        }
    }

    public static func parseVocabularyJSON(
        _ raw: String,
        chineseWord: String,
        contextBefore: String,
        contextAfter: String = "",
        slot: ContextualBilingualLexicon.SyntacticSlot = .baseVerb,
        replaceRangeUTF16: NSRange,
        engineLabel: String,
        latencyMs: Int
    ) throws -> VocabularyScaffold {
        let cleaned = extractJSONObject(from: raw)
        guard let data = cleaned.data(using: .utf8) else {
            throw NSError(domain: "LlamaGGUFCoachEngine", code: 5, userInfo: [NSLocalizedDescriptionKey: "Invalid UTF-8 JSON"])
        }
        let dto = try JSONDecoder().decode(RawVocabDTO.self, from: data)
        let bannedIntransitivePastAfterBe: Set<String> = ["occurred", "happened", "appeared", "existed", "belonged", "consisted", "seemed"]
        let validOptions = dto.options.filter { opt in
            let p = opt.phrase.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !p.isEmpty else { return false }
            if WritingIntentDetector.containsChineseCharacters(opt.phrase) {
                return false
            }
            if slot == .predicativeOrModifierAdjective && bannedIntransitivePastAfterBe.contains(p) {
                return false
            }
            return true
        }
        guard !validOptions.isEmpty else {
            throw NSError(domain: "LlamaGGUFCoachEngine", code: 6, userInfo: [NSLocalizedDescriptionKey: "Empty or ungrammatical vocabulary options"])
        }
        let adapted = ContextualBilingualLexicon.adaptOptionsForTrailingContext(
            Array(validOptions.prefix(3)),
            contextAfter: contextAfter
        )
        return VocabularyScaffold(
            chineseTarget: chineseWord,
            contextBefore: contextBefore,
            replaceRangeUTF16: replaceRangeUTF16,
            options: adapted,
            microTipZh: SentenceReview.clampReason(dto.microTipZh),
            engineUsed: engineLabel,
            latencyMs: latencyMs
        )
    }

    public static func parseSentenceReviewJSON(
        _ raw: String,
        originalSentence: String,
        pretranslatedBaseSentence: String? = nil,
        embeddedChineseNotes: [String] = [],
        sentenceRangeUTF16: NSRange,
        diagnosticHints: [ChinglishDiagnosticMatch],
        isBaseModel: Bool = false,
        isLowConfidenceBaseModel: Bool = false,
        engineLabel: String,
        latencyMs: Int
    ) throws -> SentenceReview {
        let cleaned = extractJSONObject(from: raw)
        guard let data = cleaned.data(using: .utf8) else {
            throw NSError(domain: "LlamaGGUFCoachEngine", code: 7, userInfo: [NSLocalizedDescriptionKey: "Invalid UTF-8 JSON"])
        }
        let dto = try JSONDecoder().decode(RawReviewDTO.self, from: data)
        let workingBase = pretranslatedBaseSentence ?? originalSentence
        let originalHadChinese = WritingIntentDetector.containsChineseCharacters(originalSentence)

        var health = SentenceHealth.from(rawModelString: dto.health)
        var minimalFix = dto.minimalFix.trimmingCharacters(in: .whitespacesAndNewlines)
        var nativeUpgrade = dto.nativeUpgrade.trimmingCharacters(in: .whitespacesAndNewlines)
        var reasonZh = dto.reasonZh.trimmingCharacters(in: .whitespacesAndNewlines)
        var errorTag = dto.errorTag.trimmingCharacters(in: .whitespacesAndNewlines)
        var isVerifiedNatural = true

        if isBaseModel {
            // Conservative path for raw non-instruct Base GGUF models: anchor on deterministic rules when matched.
            if !diagnosticHints.isEmpty || !embeddedChineseNotes.isEmpty {
                let deterministicMinimal = ChinglishDiagnosticCatalog.applyRuleFixes(to: workingBase)
                minimalFix = deterministicMinimal
                nativeUpgrade = ChinglishDiagnosticCatalog.applyRuleFixes(to: nativeUpgrade.isEmpty ? deterministicMinimal : nativeUpgrade)

                if WritingIntentDetector.containsChineseCharacters(nativeUpgrade)
                    || nativeUpgrade.count < max(8, deterministicMinimal.count / 2) {
                    nativeUpgrade = deterministicMinimal
                }
                if nativeUpgrade == deterministicMinimal {
                    nativeUpgrade = polishIdiomaticNativeUpgrade(from: deterministicMinimal)
                }

                if !diagnosticHints.isEmpty {
                    health = .error
                    errorTag = diagnosticHints[0].errorTag
                    let ruleReason = ChinglishDiagnosticCatalog.combinedReasonZh(for: diagnosticHints)
                    reasonZh = embeddedChineseNotes.isEmpty ? ruleReason : ([embeddedChineseNotes[0], ruleReason]).joined(separator: "；")
                } else {
                    health = .awkward
                    errorTag = "中英混写搭桥"
                    reasonZh = embeddedChineseNotes.joined(separator: "；")
                }
            } else if minimalFix == originalSentence && health != .natural {
                if nativeUpgrade.isEmpty || nativeUpgrade == originalSentence {
                    health = .natural
                    errorTag = "地道自然"
                }
            }
        } else {
            // Full Instruct model path (e.g., Qwen3-4B-Instruct-2507):
            // Trust the model's grammar corrections, idiomatic `nativeUpgrade`, and Chinese `reasonZh`
            // on arbitrary real-world sentences while keeping `ChinglishDiagnosticCatalog` as safety guardrails!
            let deterministicBase = ChinglishDiagnosticCatalog.applyRuleFixes(to: workingBase)
            if minimalFix.isEmpty
                || WritingIntentDetector.containsChineseCharacters(minimalFix)
                || minimalFix.count < max(4, deterministicBase.count / 2) {
                minimalFix = deterministicBase
            } else {
                minimalFix = ChinglishDiagnosticCatalog.applyRuleFixes(to: minimalFix)
            }

            if nativeUpgrade.isEmpty
                || WritingIntentDetector.containsChineseCharacters(nativeUpgrade)
                || nativeUpgrade.count < max(4, minimalFix.count / 2) {
                nativeUpgrade = polishIdiomaticNativeUpgrade(from: minimalFix)
            } else {
                nativeUpgrade = ChinglishDiagnosticCatalog.applyRuleFixes(to: nativeUpgrade)
                if nativeUpgrade == minimalFix {
                    nativeUpgrade = polishIdiomaticNativeUpgrade(from: minimalFix)
                }
            }

            if !diagnosticHints.isEmpty {
                health = .error
                if errorTag.isEmpty || errorTag == "地道自然" {
                    errorTag = diagnosticHints[0].errorTag
                }
                let ruleReason = ChinglishDiagnosticCatalog.combinedReasonZh(for: diagnosticHints)
                if reasonZh.isEmpty || !WritingIntentDetector.containsChineseCharacters(reasonZh) {
                    reasonZh = ruleReason
                }
                if !embeddedChineseNotes.isEmpty && !reasonZh.contains(embeddedChineseNotes[0]) {
                    reasonZh = ([embeddedChineseNotes[0], reasonZh]).joined(separator: "；")
                }
            } else if originalHadChinese || !embeddedChineseNotes.isEmpty {
                if health == .natural {
                    health = .awkward
                }
                if errorTag.isEmpty || errorTag == "地道自然" {
                    errorTag = "中英混写搭桥"
                }
                if !embeddedChineseNotes.isEmpty && (reasonZh.isEmpty || !WritingIntentDetector.containsChineseCharacters(reasonZh)) {
                    reasonZh = embeddedChineseNotes.joined(separator: "；")
                }
            } else {
                if health == .error && minimalFix == originalSentence && !nativeUpgrade.isEmpty && nativeUpgrade != originalSentence {
                    minimalFix = nativeUpgrade
                }
                if minimalFix == originalSentence && (nativeUpgrade.isEmpty || nativeUpgrade == originalSentence) {
                    health = .natural
                    errorTag = "地道自然"
                } else if minimalFix != originalSentence && health == .natural {
                    // Model corrected grammar/punctuation in `minimalFix` — only flip away from `.natural`
                    // if words actually changed (ignoring trailing period addition on paused unpunctuated input).
                    let normOrig = originalSentence.trimmingCharacters(in: CharacterSet(charactersIn: ".?!。？！ \t\n")).lowercased()
                    let normFix = minimalFix.trimmingCharacters(in: CharacterSet(charactersIn: ".?!。？！ \t\n")).lowercased()
                    if normOrig != normFix {
                        health = .error
                        if errorTag.isEmpty || errorTag == "地道自然" {
                            errorTag = "中式直译"
                        }
                    }
                }
            }
        }

        // Conservative confidence gate for tiny (<2B) Base GGUF models:
        if health == .natural && isLowConfidenceBaseModel {
            if !Self.isHighConfidenceIdiomaticEnglish(originalSentence) {
                isVerifiedNatural = false
                reasonZh = "未命中高频语法陷阱（轻量 Base 模型不计入一次地道率）"
            }
        }

        if minimalFix.isEmpty { minimalFix = workingBase }
        if let origLast = originalSentence.trimmingCharacters(in: .whitespacesAndNewlines).last,
           (origLast == "?" || origLast == "!"),
           minimalFix.hasSuffix(".") {
            minimalFix = String(minimalFix.dropLast()) + String(origLast)
        }
        if nativeUpgrade.isEmpty { nativeUpgrade = minimalFix }
        if reasonZh.isEmpty {
            reasonZh = health == .natural ? "表达地道自然！" : "已优化语法与地道搭配"
        }

        return SentenceReview(
            originalSentence: originalSentence,
            sentenceRangeUTF16: sentenceRangeUTF16,
            health: health,
            minimalFix: minimalFix,
            nativeUpgrade: nativeUpgrade,
            reasonZh: reasonZh,
            errorTag: errorTag,
            engineUsed: engineLabel,
            latencyMs: latencyMs,
            isVerifiedNatural: isVerifiedNatural
        )
    }

    /// Verifies whether an error-free sentence has clear idiomatic structure safe for a <2B base model to certify as `🟢 Natural!`.
    public static func isHighConfidenceIdiomaticEnglish(_ sentence: String) -> Bool {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first, first.isUppercase else { return false }
        let words = trimmed.split(whereSeparator: { $0.isWhitespace })
        guard words.count >= 3 && words.count <= 16 else { return false }

        let lower = trimmed.lowercased()
        // Reject suspicious non-native markers even if not yet a deterministic rewrite rule
        let suspiciousPatterns = [
            #"\bmore\s+\w+est\b"#,
            #"\bvery\s+much\s+\w+ing\b"#,
            #"\bplease\s+help\s+to\s+"#,
            #"\bwelcome\s+to\s+\w+\s+us\b"#,
            #"\blook\s+forward\s+for\b"#,
            #"\baccording\s+with\b"#,
            #"\bin\s+my\s+opinion\s+i\s+think\b"#,
            #"\brevert\s+back\b"#,
            #"\bdo\s+the\s+needful\b"#
        ]
        for pat in suspiciousPatterns {
            if lower.range(of: pat, options: .regularExpression) != nil {
                return false
            }
        }

        // High-confidence idiomatic openings/frames common in natural engineering & workplace English
        let idiomaticAnchors = [
            #"^(sounds|looks)\s+(good|great|solid|reasonable|fine)\b"#,
            #"^thanks\s+for\s+(the\s+|your\s+|[a-z]+ing\b)"#,
            #"^thank\s+you\s+for\s+(the\s+|your\s+|[a-z]+ing\b)"#,
            #"^let['’]s\s+(ship|merge|sync|review|schedule|hold|keep|check|move|go)\b"#,
            #"^(first|second|this|that|the)\s+[a-z]+\s+(looks|is|seems|works)\s+(solid|clean|good|great|ready|fine)\b"#,
            #"^(i['’]ll|we['’]ll|i\s+will|we\s+will)\s+(follow\s+up|take\s+a\s+look|send|update|check|merge|deploy)\b"#,
            #"^could\s+you\s+(please\s+)?(take\s+a\s+look|review|share|send|check)\b"#
        ]
        return idiomaticAnchors.contains { lower.range(of: $0, options: .regularExpression) != nil }
    }

    public static func polishIdiomaticNativeUpgrade(from minimalFix: String) -> String {
        var polished = minimalFix
        let swaps: [(pattern: String, template: String)] = [
            (#"\breally appreciate\b"#, "greatly appreciate"),
            (#"\badvise me how I should reply to\b"#, "advise me on the best way to reply to"),
            (#"\bHow can we make (.+?) startup faster\?"#, "How can we speed up $1 startup?"),
            (#"\bCan you give me some advice on\b"#, "Could I get your thoughts on"),
            (#"\bWe need to balance speed and quality\."#, "We need to strike the right balance between speed and quality."),
            (#"\bfind the attachment\b"#, "see the attached file")
        ]
        for s in swaps {
            if let regex = try? NSRegularExpression(pattern: s.pattern, options: [.caseInsensitive]) {
                let ns = polished as NSString
                polished = regex.stringByReplacingMatches(
                    in: polished,
                    range: NSRange(location: 0, length: ns.length),
                    withTemplate: s.template
                )
            }
        }
        return polished
    }

    public static func extractJSONObject(from text: String) -> String {
        // Strip <think>...</think> if present
        var stripped = text
        if let thinkRange = stripped.range(of: #"<think>[\s\S]*?</think>"#, options: .regularExpression) {
            stripped.removeSubrange(thinkRange)
        }
        guard let firstBrace = stripped.firstIndex(of: "{"),
              let lastBrace = stripped.lastIndex(of: "}"),
              firstBrace <= lastBrace
        else {
            return stripped.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return String(stripped[firstBrace...lastBrace])
    }
}
