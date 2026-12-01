import Foundation

/// File overview:
/// Pure value types for SentenceCoach's curated downloadable GGUF model catalog,
/// download mirror selection (official Hugging Face vs China mirror), download progress
/// states, and GGUF binary header validation.
public enum ModelDownloadMirror: String, Codable, CaseIterable, Identifiable, Sendable {
    case huggingFaceOfficial = "https://huggingface.co"
    case hfMirrorChina = "https://hf-mirror.com"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .huggingFaceOfficial:
            return "Hugging Face 官方源"
        case .hfMirrorChina:
            return "国内加速镜像 (hf-mirror.com)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .huggingFaceOfficial:
            return "HF 官方"
        case .hfMirrorChina:
            return "国内镜像"
        }
    }
}

public struct RecommendedGGUFModel: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let badge: String
    public let subtitle: String
    public let repoID: String
    public let filename: String
    public let approximateSizeMB: Int
    public let minimumRecommendedRAMGB: Int
    public let minimumValidBytes: Int64

    public init(
        id: String,
        title: String,
        badge: String,
        subtitle: String,
        repoID: String,
        filename: String,
        approximateSizeMB: Int,
        minimumRecommendedRAMGB: Int,
        minimumValidBytes: Int64
    ) {
        self.id = id
        self.title = title
        self.badge = badge
        self.subtitle = subtitle
        self.repoID = repoID
        self.filename = filename
        self.approximateSizeMB = approximateSizeMB
        self.minimumRecommendedRAMGB = minimumRecommendedRAMGB
        self.minimumValidBytes = minimumValidBytes
    }

    public var sizeDescription: String {
        if approximateSizeMB >= 1000 {
            return String(format: "约 %.1f GB", Double(approximateSizeMB) / 1024.0)
        }
        return "约 \(approximateSizeMB) MB"
    }

    public func downloadURL(using mirror: ModelDownloadMirror) -> URL {
        let base = mirror.rawValue.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return URL(string: "\(base)/\(repoID)/resolve/main/\(filename)?download=true")!
    }

    /// Two carefully tuned local models covering 8GB and 16GB+ Apple Silicon/Intel Macs.
    public static let curatedCatalog: [RecommendedGGUFModel] = [
        RecommendedGGUFModel(
            id: "qwen3-4b-instruct-2507",
            title: "Qwen3-4B-Instruct (推荐主力)",
            badge: "推荐主力",
            subtitle: "地道改写、中文整句翻译与划词讲解质量最佳，建议 16GB 及以上内存",
            repoID: "unsloth/Qwen3-4B-Instruct-2507-GGUF",
            filename: "Qwen3-4B-Instruct-2507-Q4_K_M.gguf",
            approximateSizeMB: 2560,
            minimumRecommendedRAMGB: 16,
            minimumValidBytes: 1_500_000_000
        ),
        RecommendedGGUFModel(
            id: "qwen2.5-1.5b-instruct",
            title: "Qwen2.5-1.5B-Instruct (轻量极速)",
            badge: "轻量极速",
            subtitle: "体积小巧、下载快、响应迅速，适合 8GB 内存 Mac 或快速上手体验",
            repoID: "Qwen/Qwen2.5-1.5B-Instruct-GGUF",
            filename: "qwen2.5-1.5b-instruct-q4_k_m.gguf",
            approximateSizeMB: 1050,
            minimumRecommendedRAMGB: 8,
            minimumValidBytes: 600_000_000
        )
    ]

    public static func recommendedModelForHardware(physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory) -> RecommendedGGUFModel {
        let ramGB = Double(physicalMemoryBytes) / 1_073_741_824.0
        if ramGB >= 14.0 {
            return curatedCatalog[0]
        }
        return curatedCatalog[1]
    }
}

public enum ModelDownloadState: Equatable, Sendable {
    case notDownloaded
    case downloading(progress: Double, downloadedBytes: Int64, totalBytes: Int64, bytesPerSecond: Double)
    case paused(progress: Double, downloadedBytes: Int64, totalBytes: Int64)
    case validating
    case downloaded
    case failed(String)

    public var isDownloading: Bool {
        if case .downloading = self { return true }
        return false
    }

    public var isPaused: Bool {
        if case .paused = self { return true }
        return false
    }

    public var isDownloaded: Bool {
        if case .downloaded = self { return true }
        return false
    }
}

/// Validates downloaded or user-imported `.gguf` files so truncated transfers or HTML error pages
/// are rejected before reaching `llama.cpp`.
public enum GGUFFileValidator {
    public enum ValidationError: LocalizedError, Equatable, Sendable {
        case fileMissing
        case fileTooSmall(actualBytes: Int64, minimumBytes: Int64)
        case invalidMagicHeader

        public var errorDescription: String? {
            switch self {
            case .fileMissing:
                return "文件不存在或已被移除"
            case .fileTooSmall(let actual, let minimum):
                let actualMB = max(1, actual / 1_048_576)
                let minMB = max(1, minimum / 1_048_576)
                return "文件体积异常（当前 \(actualMB) MB，预期至少 \(minMB) MB），可能下载不完整"
            case .invalidMagicHeader:
                return "文件头不是有效的 GGUF 格式（可能触发了镜像跳转或网络拦截），请切换下载源重试"
            }
        }
    }

    /// Expected 4-byte ASCII magic header `"GGUF"` (`0x47 0x47 0x55 0x46`).
    public static let ggufMagicBytes: [UInt8] = [0x47, 0x47, 0x55, 0x46]

    public static func validate(url: URL, minimumBytes: Int64 = 1024) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            throw ValidationError.fileMissing
        }
        let attrs = try fm.attributesOfItem(atPath: url.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        guard size >= minimumBytes else {
            throw ValidationError.fileTooSmall(actualBytes: size, minimumBytes: minimumBytes)
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let header = try handle.read(upToCount: 4) ?? Data()
        guard Array(header) == ggufMagicBytes else {
            throw ValidationError.invalidMagicHeader
        }
    }
}
