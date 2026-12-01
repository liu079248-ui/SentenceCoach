import Foundation

public struct LedgerSentenceRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var timestamp: Date
    public var originalSentence: String
    public var minimalFix: String
    public var nativeUpgrade: String
    public var health: SentenceHealth
    public var reasonZh: String
    public var errorTag: String
    public var isVerifiedNatural: Bool?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        originalSentence: String,
        minimalFix: String,
        nativeUpgrade: String,
        health: SentenceHealth,
        reasonZh: String,
        errorTag: String,
        isVerifiedNatural: Bool = true
    ) {
        self.id = id
        self.timestamp = timestamp
        self.originalSentence = originalSentence
        self.minimalFix = minimalFix
        self.nativeUpgrade = nativeUpgrade
        self.health = health
        self.reasonZh = reasonZh
        self.errorTag = errorTag
        self.isVerifiedNatural = isVerifiedNatural
    }

    public var countsAsVerifiedNatural: Bool {
        health == .natural && (isVerifiedNatural ?? true)
    }

    public var countsInNaturalRateDenominator: Bool {
        if health == .natural {
            return isVerifiedNatural ?? true
        }
        return true
    }
}

public struct BookmarkedSentence: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var createdAt: Date
    public var originalSentence: String
    public var minimalFix: String
    public var nativeUpgrade: String
    public var reasonZh: String
    public var errorTag: String

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        originalSentence: String,
        minimalFix: String,
        nativeUpgrade: String,
        reasonZh: String,
        errorTag: String
    ) {
        self.id = id
        self.createdAt = createdAt
        self.originalSentence = originalSentence
        self.minimalFix = minimalFix
        self.nativeUpgrade = nativeUpgrade
        self.reasonZh = reasonZh
        self.errorTag = errorTag
    }
}

public struct ShadowPracticeRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var timestamp: Date
    public var originalSentence: String
    public var practicedSentence: String
    public var errorTag: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        originalSentence: String,
        practicedSentence: String,
        errorTag: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.originalSentence = originalSentence
        self.practicedSentence = practicedSentence
        self.errorTag = errorTag
    }
}

public struct WeaknessSummary: Equatable, Sendable, Identifiable, Codable {
    public var id: String { errorTag }
    public var errorTag: String
    public var count: Int
    public var latestOriginal: String
    public var latestMinimalFix: String
    public var latestNativeUpgrade: String
    public var latestReasonZh: String
    public var lastSeenAt: Date
}

public struct LedgerPersistedData: Codable, Equatable, Sendable {
    public var reviews: [LedgerSentenceRecord]
    public var shadowRecords: [ShadowPracticeRecord]
    public var bookmarks: [BookmarkedSentence]
    public var manualSelfFixCount: Int

    public init(
        reviews: [LedgerSentenceRecord] = [],
        shadowRecords: [ShadowPracticeRecord] = [],
        bookmarks: [BookmarkedSentence] = [],
        manualSelfFixCount: Int = 0
    ) {
        self.reviews = reviews
        self.shadowRecords = shadowRecords
        self.bookmarks = bookmarks
        self.manualSelfFixCount = manualSelfFixCount
    }
}

@MainActor
public final class LearningLedgerStore: ObservableObject {
    @Published public private(set) var data: LedgerPersistedData = LedgerPersistedData()
    public private(set) var activeFileURL: URL

    private let calendar: Calendar
    private let nowProvider: () -> Date
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public static func defaultLedgerFileURL() -> URL {
        if let overridePath = ProcessInfo.processInfo.environment["SENTENCE_COACH_LEDGER_PATH"],
           !overridePath.isEmpty {
            return URL(fileURLWithPath: overridePath)
        }
        if let projectDataDir = resolveProjectLocalDataDirectory() {
            return projectDataDir.appendingPathComponent("ledger.json")
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("SentenceCoach", isDirectory: true)
            .appendingPathComponent("ledger.json")
    }

    /// Returns `<projectRoot>/data` when running from `<projectRoot>/dist/SentenceCoach.app` or `<projectRoot>/SentenceCoach.app`,
    /// keeping personal ledger & exports self-contained inside the project folder.
    private static func resolveProjectLocalDataDirectory() -> URL? {
        let fm = FileManager.default
        let bundleURL = Bundle.main.bundleURL.standardizedFileURL
        let parent1 = bundleURL.deletingLastPathComponent()
        let parent2 = parent1.deletingLastPathComponent()

        for root in [parent2, parent1] {
            let dataDir = root.appendingPathComponent("data", isDirectory: true)
            var isDir = ObjCBool(false)
            if fm.fileExists(atPath: dataDir.path, isDirectory: &isDir), isDir.boolValue {
                return dataDir
            }
            if fm.fileExists(atPath: root.appendingPathComponent("Package.swift").path) {
                return dataDir
            }
        }
        return nil
    }

    public init(
        fileURL: URL? = nil,
        calendar: Calendar = .current,
        nowProvider: @escaping () -> Date = { Date() }
    ) {
        self.activeFileURL = fileURL ?? Self.defaultLedgerFileURL()
        self.calendar = calendar
        self.nowProvider = nowProvider

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder

        load()
    }

    public func load() {
        let fm = FileManager.default
        if fm.fileExists(atPath: activeFileURL.path),
           let raw = try? Data(contentsOf: activeFileURL),
           let decoded = try? decoder.decode(LedgerPersistedData.self, from: raw) {
            self.data = decoded
            return
        }
        let fallbackURL = URL(fileURLWithPath: "/tmp/SentenceCoach/ledger.json")
        if activeFileURL != fallbackURL,
           fm.fileExists(atPath: fallbackURL.path),
           let raw = try? Data(contentsOf: fallbackURL),
           let decoded = try? decoder.decode(LedgerPersistedData.self, from: raw) {
            self.data = decoded
        }
    }

    @discardableResult
    public func save() -> Bool {
        guard let encoded = try? encoder.encode(data) else { return false }
        do {
            let dir = activeFileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try encoded.write(to: activeFileURL, options: .atomic)
            return true
        } catch {
            // Restricted sandbox fallback so tests/CI without ~/Library write never fail.
            let fallbackURL = URL(fileURLWithPath: "/tmp/SentenceCoach/ledger.json")
            do {
                try FileManager.default.createDirectory(
                    at: fallbackURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try encoded.write(to: fallbackURL, options: .atomic)
                self.activeFileURL = fallbackURL
                return true
            } catch {
                return false
            }
        }
    }

    public func recordSentenceReview(_ review: SentenceReview) {
        let now = nowProvider()
        let normalizedOriginal = review.originalSentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedOriginal.isEmpty else { return }

        // Avoid duplicate counting if the exact same sentence is re-evaluated within 30s.
        if let last = data.reviews.last,
           last.originalSentence == normalizedOriginal,
           abs(now.timeIntervalSince(last.timestamp)) < 30 {
            return
        }

        let record = LedgerSentenceRecord(
            timestamp: now,
            originalSentence: normalizedOriginal,
            minimalFix: review.minimalFix,
            nativeUpgrade: review.nativeUpgrade,
            health: review.health,
            reasonZh: review.reasonZh,
            errorTag: review.errorTag,
            isVerifiedNatural: review.isVerifiedNatural
        )
        data.reviews.append(record)
        save()
    }

    public func recordShadowTypedCompleted(
        originalSentence: String,
        practicedSentence: String,
        errorTag: String?
    ) {
        let record = ShadowPracticeRecord(
            timestamp: nowProvider(),
            originalSentence: originalSentence,
            practicedSentence: practicedSentence,
            errorTag: errorTag
        )
        data.shadowRecords.append(record)
        save()
    }

    public func recordManualSelfFix() {
        data.manualSelfFixCount += 1
        save()
    }

    /// Bookmarks or unbookmarks a sentence pair (`⌘ + S`). Returns `true` when added/present, `false` if removed.
    @discardableResult
    public func toggleBookmark(from review: SentenceReview) -> Bool {
        let normalizedOriginal = review.originalSentence.trimmingCharacters(in: .whitespacesAndNewlines)
        if let idx = data.bookmarks.firstIndex(where: { $0.originalSentence == normalizedOriginal }) {
            data.bookmarks.remove(at: idx)
            save()
            return false
        }
        let item = BookmarkedSentence(
            createdAt: nowProvider(),
            originalSentence: normalizedOriginal,
            minimalFix: review.minimalFix,
            nativeUpgrade: review.nativeUpgrade,
            reasonZh: review.reasonZh,
            errorTag: review.errorTag
        )
        data.bookmarks.insert(item, at: 0)
        save()
        return true
    }

    public func isBookmarked(originalSentence: String) -> Bool {
        let normalized = originalSentence.trimmingCharacters(in: .whitespacesAndNewlines)
        return data.bookmarks.contains { $0.originalSentence == normalized }
    }

    public func removeBookmark(id: UUID) {
        data.bookmarks.removeAll { $0.id == id }
        save()
    }

    public func resetAll() {
        data = LedgerPersistedData()
        save()
    }

    // MARK: - Metrics

    public var todayReviews: [LedgerSentenceRecord] {
        let now = nowProvider()
        return data.reviews.filter { calendar.isDate($0.timestamp, inSameDayAs: now) }
    }

    public var todaySentenceCount: Int {
        todayReviews.count
    }

    public var todayFirstTryNaturalRatePercent: Int {
        let eligible = todayReviews.filter(\.countsInNaturalRateDenominator)
        guard !eligible.isEmpty else { return 0 }
        let naturalCount = eligible.filter(\.countsAsVerifiedNatural).count
        return Int((Double(naturalCount) / Double(eligible.count) * 100.0).rounded())
    }

    public var todayShadowTypedCount: Int {
        let now = nowProvider()
        return data.shadowRecords.filter { calendar.isDate($0.timestamp, inSameDayAs: now) }.count
    }

    public var totalShadowTypedCount: Int {
        data.shadowRecords.count
    }

    public func topWeaknesses(limit: Int = 5) -> [WeaknessSummary] {
        var grouped: [String: [LedgerSentenceRecord]] = [:]
        for record in data.reviews where record.health != .natural {
            let tag = record.errorTag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty, tag != "地道自然" else { continue }
            grouped[tag, default: []].append(record)
        }

        let summaries: [WeaknessSummary] = grouped.compactMap { tag, records in
            guard let latest = records.max(by: { $0.timestamp < $1.timestamp }) else { return nil }
            return WeaknessSummary(
                errorTag: tag,
                count: records.count,
                latestOriginal: latest.originalSentence,
                latestMinimalFix: latest.minimalFix,
                latestNativeUpgrade: latest.nativeUpgrade,
                latestReasonZh: latest.reasonZh,
                lastSeenAt: latest.timestamp
            )
        }

        return summaries.sorted { lhs, rhs in
            if lhs.count != rhs.count {
                return lhs.count > rhs.count
            }
            return lhs.lastSeenAt > rhs.lastSeenAt
        }.prefix(limit).map { $0 }
    }

    public func exportMarkdown() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let dateStr = formatter.string(from: nowProvider())

        var lines: [String] = []
        lines.append("# 写句子 · 个人英语写作弱点复盘卡")
        lines.append("")
        lines.append("> 导出时间：\(dateStr)")
        lines.append("")
        lines.append("## 今日写作统计")
        lines.append("- **今日独立手写句数**：\(todaySentenceCount) 句")
        lines.append("- **一次地道率**：\(todayFirstTryNaturalRatePercent)%")
        lines.append("- **今日影子跟打内化**：\(todayShadowTypedCount) 次（累计 \(totalShadowTypedCount) 次）")
        lines.append("- **自主回退纠偏**：\(data.manualSelfFixCount) 次")
        lines.append("")

        lines.append("## 高频弱点 Top 榜")
        let weaknesses = topWeaknesses(limit: 10)
        if weaknesses.isEmpty {
            lines.append("- 暂无高频弱点记录，继续保持手写练习！")
        } else {
            for (idx, w) in weaknesses.enumerated() {
                lines.append("\(idx + 1). **\(w.errorTag)**（出现 \(w.count) 次）")
                lines.append("   - 原句：`\(w.latestOriginal)`")
                lines.append("   - 基础修正：`\(w.latestMinimalFix)`")
                lines.append("   - 母语地道：`\(w.latestNativeUpgrade)`")
                lines.append("   - 点拨：\(w.latestReasonZh)")
            }
        }
        lines.append("")

        lines.append("## 收藏好句对照本")
        if data.bookmarks.isEmpty {
            lines.append("- 暂无收藏句子（句末浮窗按 `⌘ + S` 可一键收藏）")
        } else {
            for b in data.bookmarks {
                lines.append("- **[\(b.errorTag)]** `\(b.originalSentence)`")
                lines.append("  - ✨ 地道表达：**\(b.nativeUpgrade)**")
                lines.append("  - 📌 点拨：\(b.reasonZh)")
            }
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }

    public func exportMarkdownToFile(customURL: URL? = nil) throws -> URL {
        let markdown = exportMarkdown()
        let targetURL = customURL ?? activeFileURL
            .deletingLastPathComponent()
            .appendingPathComponent("SentenceCoach-Review.md")
        try FileManager.default.createDirectory(
            at: targetURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try markdown.write(to: targetURL, atomically: true, encoding: .utf8)
        return targetURL
    }
}
