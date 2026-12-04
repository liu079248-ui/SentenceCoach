import Foundation
import Testing
@testable import SentenceCoachCore

@Suite("Model Catalog, GGUF Validation, SemVer & Onboarding Tests")
struct OnboardingAndModelManagementTests {

    @Test("Curated model catalog builds valid official HuggingFace and China mirror download URLs")
    func buildsMirrorDownloadURLs() {
        #expect(RecommendedGGUFModel.curatedCatalog.count == 2)
        let primary = RecommendedGGUFModel.curatedCatalog[0]
        let light = RecommendedGGUFModel.curatedCatalog[1]

        #expect(primary.downloadURL(using: .huggingFaceOfficial).absoluteString
            == "https://huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF/resolve/main/Qwen3-4B-Instruct-2507-Q4_K_M.gguf?download=true")
        #expect(primary.downloadURL(using: .hfMirrorChina).absoluteString
            == "https://hf-mirror.com/unsloth/Qwen3-4B-Instruct-2507-GGUF/resolve/main/Qwen3-4B-Instruct-2507-Q4_K_M.gguf?download=true")
        #expect(light.downloadURL(using: .hfMirrorChina).absoluteString
            == "https://hf-mirror.com/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf?download=true")

        // Hardware recommender selects 1.5B for 8GB Macs and 4B for 16GB+ Macs
        let eightGB: UInt64 = 8 * 1_073_741_824
        let sixteenGB: UInt64 = 16 * 1_073_741_824
        #expect(RecommendedGGUFModel.recommendedModelForHardware(physicalMemoryBytes: eightGB).id == "qwen2.5-1.5b-instruct")
        #expect(RecommendedGGUFModel.recommendedModelForHardware(physicalMemoryBytes: sixteenGB).id == "qwen3-4b-instruct-2507")
    }

    @Test("GGUFFileValidator accepts valid GGUF magic header and rejects HTML/tiny/missing files")
    func validatesGGUFHeadersAndSizes() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sc-gguf-validator-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let validFile = dir.appendingPathComponent("ok.gguf")
        var validData = Data(GGUFFileValidator.ggufMagicBytes)
        validData.append(Data(repeating: 0x01, count: 2048))
        try validData.write(to: validFile)
        try GGUFFileValidator.validate(url: validFile, minimumBytes: 1024)

        let htmlFile = dir.appendingPathComponent("error.gguf")
        try Data("<!DOCTYPE html><html>404 Not Found</html>".utf8)
            .appendingPadding(to: 2048)
            .write(to: htmlFile)
        #expect(throws: GGUFFileValidator.ValidationError.invalidMagicHeader) {
            try GGUFFileValidator.validate(url: htmlFile, minimumBytes: 1024)
        }

        let tinyFile = dir.appendingPathComponent("tiny.gguf")
        try Data(GGUFFileValidator.ggufMagicBytes).write(to: tinyFile)
        #expect(throws: GGUFFileValidator.ValidationError.fileTooSmall(actualBytes: 4, minimumBytes: 1024)) {
            try GGUFFileValidator.validate(url: tinyFile, minimumBytes: 1024)
        }

        let missingFile = dir.appendingPathComponent("does-not-exist.gguf")
        #expect(throws: GGUFFileValidator.ValidationError.fileMissing) {
            try GGUFFileValidator.validate(url: missingFile, minimumBytes: 1024)
        }
    }

    @Test("SemVerComparer compares release versions including v-prefix and prerelease suffixes")
    func comparesSemanticVersions() {
        #expect(SemVerComparer.isNewer(remote: "1.0.1", than: "1.0.0") == true)
        #expect(SemVerComparer.isNewer(remote: "v1.2.0", than: "1.1.9") == true)
        #expect(SemVerComparer.isNewer(remote: "2.0.0", than: "1.9.9") == true)
        #expect(SemVerComparer.isNewer(remote: "1.0.0", than: "1.0.0-beta.1") == true)
        #expect(SemVerComparer.isNewer(remote: "1.0.0", than: "1.0.0") == false)
        #expect(SemVerComparer.isNewer(remote: "0.9.9", than: "1.0.0") == false)
        #expect(SemVerComparer.isNewer(remote: "1.0.0-beta.2", than: "1.0.0") == false)
    }

    @Test("OnboardingProgressStore persists resume step and completion state in isolated UserDefaults")
    func persistsOnboardingProgress() {
        let suiteName = "SentenceCoachTests.Onboarding.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = OnboardingProgressStore(userDefaults: defaults)
        let initial = store.load()
        #expect(initial.isCompleted == false)
        #expect(initial.resumeStep == .intro)

        store.saveResumeStep(.engineAndModel)
        let mid = store.load()
        #expect(mid.isCompleted == false)
        #expect(mid.resumeStep == .engineAndModel)

        store.markCompleted()
        let finished = store.load()
        #expect(finished.isCompleted == true)
        #expect(finished.resumeStep == .intro)

        store.reset()
        #expect(store.load().isCompleted == false)
    }

    @Test("ReadingSelection parses meaning and usage/grammar notes and unified HUD keeps readingLookup clickable for copying")
    func readingSelectionParsesStructuredNotes() throws {
        let word = try #require(ReadingSelection("reschedule"))
        #expect(word.isWord == true)
        let parsedWord = word.parseDetail("v. 重新安排；改期\n用法：reschedule the meeting to Friday（把会议改到周五）")
        #expect(parsedWord.meaning == "v. 重新安排；改期")
        #expect(parsedWord.note == "reschedule the meeting to Friday（把会议改到周五）")

        let hudReading = CoachHUDSceneState.readingLookup(selection: word, detail: "v. 改期", isLoading: false)
        #expect(hudReading.ignoresMouseEvents == false)
        #expect(hudReading.isVisible == true)

        let hudTranslation = CoachHUDSceneState.translation(source: "明天开会", english: "We have a meeting tomorrow.", range: NSRange(location: 0, length: 4))
        #expect(hudTranslation.ignoresMouseEvents == false)
    }

    @Test("Bundled llama.framework passes CLlamaBridge dlopen/dlsym ABI check when present")
    func verifiesBundledLlamaFrameworkABI() {
        let localFramework = FileManager.default.currentDirectoryPath + "/Frameworks/llama.framework/llama"
        if FileManager.default.fileExists(atPath: localFramework) {
            #expect(LlamaGGUFCoachEngine.isFrameworkAvailable == true)
        }
    }

    @Test("PDF line-wrap normalization rejoins hyphenated words and unwraps lines while preserving paragraphs")
    func normalizesPDFReadingText() throws {
        let raw = "Large lan-\nguage models can opti-\r\n mize daily\nEnglish   writing.\n\nSecond\nparagraph."
        let cleaned = ReadingSelection.normalizePDFText(raw)
        #expect(cleaned == "Large language models can optimize daily English writing.\n\nSecond paragraph.")

        let selection = try #require(ReadingSelection("imple-\nmentation"))
        #expect(selection.text == "implementation")
        #expect(selection.isWord == true)
    }

    @Test("GlobalAccessibilityBridge identifies Copy menu items and generalized Electron/Web focus shells")
    @MainActor
    func validatesCopyMenuAndNestedFocusShellPolicy() {
        #expect(GlobalAccessibilityBridge.isCommandCCopyMenuItem(cmdChar: "C", modifiers: 0) == true)
        #expect(GlobalAccessibilityBridge.isCommandCCopyMenuItem(cmdChar: "c", modifiers: 0) == true)
        #expect(GlobalAccessibilityBridge.isCommandCCopyMenuItem(cmdChar: "C", modifiers: 1) == false)
        #expect(GlobalAccessibilityBridge.isLocalizedCopyTitle("Copy") == true)
        #expect(GlobalAccessibilityBridge.isLocalizedCopyTitle("拷贝") == true)
        #expect(GlobalAccessibilityBridge.isLocalizedCopyTitle("复制") == true)
        #expect(GlobalAccessibilityBridge.isLocalizedCopyTitle("Copy Link") == false)

        // Known Electron/Qt/Web shells always allow nested focus search
        #expect(GlobalAccessibilityBridge.shouldUseNestedFocusSearch(bundleIdentifier: "com.tinyspeck.slackmacgap", candidateRole: "AXTextArea") == true)
        #expect(GlobalAccessibilityBridge.shouldUseNestedFocusSearch(bundleIdentifier: "com.bytedance.feishu", candidateRole: "AXGroup") == true)
        #expect(GlobalAccessibilityBridge.shouldUseNestedFocusSearch(bundleIdentifier: "com.tencent.xinWeChat", candidateRole: "AXWindow") == true)
        #expect(GlobalAccessibilityBridge.shouldUseNestedFocusSearch(bundleIdentifier: "com.apple.Notes", candidateRole: "AXWebArea") == true)

        // Native Cocoa text editors with a direct AXTextArea stay on the zero-cost fast path
        #expect(GlobalAccessibilityBridge.shouldUseNestedFocusSearch(bundleIdentifier: "com.apple.TextEdit", candidateRole: "AXTextArea") == false)
    }

    @Test("QuickComposer panel initializes without mutually exclusive collectionBehavior crash")
    @MainActor
    func quickComposerPanelInitializesSafely() {
        let router = CoachEngineRouter(probeSystemBackends: false)
        let store = LearningLedgerStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("sc-test-\(UUID().uuidString).json"))
        let coordinator = SentenceCoachCoordinator(engineRouter: router, ledgerStore: store)
        let controller = QuickComposerPanelController(coordinator: coordinator)
        let behavior = controller.panel.collectionBehavior
        #expect(!(behavior.contains(.canJoinAllSpaces) && behavior.contains(.moveToActiveSpace)))
    }

    @Test("CoachEngineRouter populates status banner via async non-TCC-first refresh")
    @MainActor
    func engineRouterAsyncRefreshPopulatesBanner() async {
        let router = CoachEngineRouter(probeSystemBackends: false)
        #expect(router.activeBackendBanner.isEmpty)
        await router.refreshStatusAsync()
        #expect(!router.activeBackendBanner.isEmpty)
        #expect(!router.toolbarEngineLabel.isEmpty)
    }

    @Test("Long Chinese documents suppress auto-translation preview while keeping short drafts and ?pinyin active")
    @MainActor
    func antiFalseTriggerGuardsForChineseDocumentsAndNavigation() {
        let paper = """
        由自然放置态至干燥态，110°C真空干燥处理引发了孔隙流体的显著脱除，但各分区及不同岩性的响应差异明显（图 11-1）。
        以代表样品 LQ1H-2 为例，干燥后 A 区与 C 区谱峰显著收缩。从全部样品的分区散点分布来看，所有样品的 A 区信号均大幅落于等值线下方。
        """
        #expect(BilingualDraft.isLongChineseDocument(paper) == true)
        #expect(BilingualDraft.detect(in: paper, caret: paper.utf16.count, chineseInput: true, suppressLongChineseDocument: true) == nil)

        // Short Chinese draft in a chat/email composer still triggers translation preview.
        let shortDraft = "我想确认一下明天会议的时间"
        #expect(BilingualDraft.isLongChineseDocument(shortDraft) == false)
        #expect(BilingualDraft.detect(in: shortDraft, caret: shortDraft.utf16.count, chineseInput: true, suppressLongChineseDocument: true)?.kind == .sentence)

        // Explicit ?pinyin lookup still works even inside a long document.
        let paperWithPinyin = paper + " ?yanzheng"
        #expect(BilingualDraft.detect(in: paperWithPinyin, caret: paperWithPinyin.utf16.count, chineseInput: true, suppressLongChineseDocument: true)?.kind == .pinyin)

        // Navigation keys and Command/Control shortcuts must not count as editing keystrokes.
        #expect(GlobalEventTapMonitor.isEditingKeyEvent(keyCode: 123, flags: []) == false) // Left arrow
        #expect(GlobalEventTapMonitor.isEditingKeyEvent(keyCode: 126, flags: []) == false) // Up arrow
        #expect(GlobalEventTapMonitor.isEditingKeyEvent(keyCode: 53, flags: []) == false)  // Escape
        #expect(GlobalEventTapMonitor.isEditingKeyEvent(keyCode: 1, flags: .maskCommand) == false) // Cmd+S
        #expect(GlobalEventTapMonitor.isEditingKeyEvent(keyCode: 8, flags: .maskCommand) == false) // Cmd+C
        #expect(GlobalEventTapMonitor.isEditingKeyEvent(keyCode: 0, flags: []) == true)    // 'a'
        #expect(GlobalEventTapMonitor.isEditingKeyEvent(keyCode: 49, flags: []) == true)   // Space
        #expect(GlobalEventTapMonitor.isEditingKeyEvent(keyCode: 51, flags: []) == true)   // Backspace

        // Drag reading threshold and external Chinese preview pause stay calm.
        #expect(GlobalEventTapMonitor.readingDragMinimumDistance >= 10)
        #expect(SentenceCoachCoordinator.externalChinesePreviewPauseSeconds >= 1.5)
    }

    @Test("Reading translation mode separates fast pure-translation prompts from grammar-with-streaming prompts")
    func readingTranslationModesAndTokenBudgets() throws {
        let word = try #require(ReadingSelection("volatilization"))
        let sentence = try #require(ReadingSelection("Heating and drying led to volatilization losses of capillary-bound oil."))

        let wordFast = word.instructions(for: .translationOnly)
        let wordGrammar = word.instructions(for: .translationWithGrammar)
        #expect(!wordFast.contains("用法："))
        #expect(wordGrammar.contains("用法："))
        #expect(word.recommendedMaxTokens(for: .translationOnly) < word.recommendedMaxTokens(for: .translationWithGrammar))

        let sentenceFast = sentence.instructions(for: .translationOnly)
        let sentenceGrammar = sentence.instructions(for: .translationWithGrammar)
        #expect(!sentenceFast.contains("语法："))
        #expect(sentenceGrammar.contains("语法："))
        #expect(sentence.recommendedMaxTokens(for: .translationOnly) < sentence.recommendedMaxTokens(for: .translationWithGrammar))

        // Full multi-sentence academic paragraph splits cleanly along sentence boundaries
        // without breaking abbreviations and scales token budgets up to avoid truncation.
        let paragraph = """
        Vacuum drying at 110 degrees Celsius induced significant removal of pore fluids across all lithologies (Fig. 11-1). \
        Taking representative sample LQ1H-2 as an example, the Zone A and Zone C spectral peaks contracted sharply after drying. \
        As shown in the scatter distribution across all samples, Zone A capillary-bound water signals dropped well below the 1:1 line. \
        All samples from Zone C also exhibited a consistent decline, indicating volatilization losses of capillary-bound oil, which agrees with Zhang et al. (2024b).
        """
        let paraSelection = try #require(ReadingSelection(paragraph))
        let chunks = paraSelection.translationChunks(maxChunkCharacters: 300)
        #expect(chunks.count >= 2)
        #expect(chunks.joined(separator: " ").contains("Zhang et al. (2024b)."))
        #expect(chunks.joined(separator: " ").contains("Fig. 11-1"))
        #expect(paraSelection.recommendedMaxTokens(for: .translationOnly) >= 400)
        #expect(!paraSelection.instructions(for: .translationWithGrammar).contains("控制在五行内"))
    }
}

private extension Data {
    func appendingPadding(to minimumLength: Int) -> Data {
        guard count < minimumLength else { return self }
        var copy = self
        copy.append(Data(repeating: 0x20, count: minimumLength - count))
        return copy
    }
}
