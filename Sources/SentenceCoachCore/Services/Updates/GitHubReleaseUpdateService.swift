import Foundation

/// File overview:
/// Lightweight manual GitHub Releases update checker for SentenceCoach.
///
/// Queries the public GitHub Releases API only when the user explicitly clicks "检查更新",
/// compares semantic versions, and surfaces direct download + Homebrew upgrade guidance
/// without requiring Sparkle EdDSA signing keys or background telemetry.
public struct GitHubReleaseInfo: Equatable, Sendable {
    public let version: String
    public let tagName: String
    public let htmlURL: URL
    public let dmgDownloadURL: URL?
    public let releaseNotes: String

    public init(
        version: String,
        tagName: String,
        htmlURL: URL,
        dmgDownloadURL: URL?,
        releaseNotes: String
    ) {
        self.version = version
        self.tagName = tagName
        self.htmlURL = htmlURL
        self.dmgDownloadURL = dmgDownloadURL
        self.releaseNotes = releaseNotes
    }
}

public enum ReleaseUpdateStatus: Equatable, Sendable {
    case idle
    case checking
    case upToDate(currentVersion: String)
    case updateAvailable(GitHubReleaseInfo)
    case failed(String)
}

public enum SemVerComparer {
    /// Parses `v1.2.3` or `1.2.3-beta` into numeric components `[major, minor, patch]`.
    public static func parseNumericComponents(_ raw: String) -> [Int] {
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "^v", with: "", options: .regularExpression)
        let core = trimmed.split(separator: "-", maxSplits: 1).first.map(String.init) ?? trimmed
        let parts = core.split(separator: ".").compactMap { Int($0) }
        return parts.isEmpty ? [0] : parts
    }

    public static func isNewer(remote: String, than current: String) -> Bool {
        let r = parseNumericComponents(remote)
        let c = parseNumericComponents(current)
        let count = max(r.count, c.count)
        for i in 0..<count {
            let rv = i < r.count ? r[i] : 0
            let cv = i < c.count ? c[i] : 0
            if rv != cv { return rv > cv }
        }
        // Treat stable release as newer than prerelease of same numeric version (e.g. 1.0.0 > 1.0.0-beta).
        let remoteIsPrerelease = remote.contains("-")
        let currentIsPrerelease = current.contains("-")
        return !remoteIsPrerelease && currentIsPrerelease
    }
}

@MainActor
public final class GitHubReleaseUpdateService: ObservableObject {
    public nonisolated static let defaultRepoSlug = "liu079248-ui/SentenceCoach"

    @Published public private(set) var status: ReleaseUpdateStatus = .idle

    public let repoSlug: String
    public let currentVersion: String

    public init(
        repoSlug: String = GitHubReleaseUpdateService.defaultRepoSlug,
        currentVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    ) {
        self.repoSlug = repoSlug
        self.currentVersion = currentVersion
    }

    public func checkForUpdates() async {
        status = .checking
        guard let url = URL(string: "https://api.github.com/repos/\(repoSlug)/releases/latest") else {
            status = .failed("无效的更新检查地址")
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("SentenceCoach/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                if http.statusCode == 404 {
                    status = .upToDate(currentVersion: currentVersion)
                } else {
                    status = .failed("GitHub API 返回状态码 \(http.statusCode)")
                }
                return
            }
            let payload = try JSONDecoder().decode(GitHubReleaseAPIResponse.self, from: data)
            let remoteVersion = payload.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            if SemVerComparer.isNewer(remote: remoteVersion, than: currentVersion) {
                let dmgURL = payload.assets
                    .first { $0.name.lowercased().hasSuffix(".dmg") }
                    .flatMap { URL(string: $0.browserDownloadURL) }
                let htmlURL = URL(string: payload.htmlURL)
                    ?? URL(string: "https://github.com/\(repoSlug)/releases/latest")!
                status = .updateAvailable(GitHubReleaseInfo(
                    version: remoteVersion,
                    tagName: payload.tagName,
                    htmlURL: htmlURL,
                    dmgDownloadURL: dmgURL,
                    releaseNotes: payload.body ?? ""
                ))
            } else {
                status = .upToDate(currentVersion: currentVersion)
            }
        } catch {
            status = .failed("检查更新失败：\(error.localizedDescription)")
        }
    }

    private struct GitHubReleaseAPIResponse: Decodable {
        struct Asset: Decodable {
            let name: String
            let browserDownloadURL: String
            enum CodingKeys: String, CodingKey {
                case name
                case browserDownloadURL = "browser_download_url"
            }
        }

        let tagName: String
        let htmlURL: String
        let body: String?
        let assets: [Asset]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
            case body
            case assets
        }
    }
}
