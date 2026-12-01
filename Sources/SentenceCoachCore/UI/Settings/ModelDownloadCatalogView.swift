import SwiftUI

/// File overview:
/// Shared downloadable GGUF model catalog embedded in both the first-run `WelcomeView`
/// and the persistent `SettingsWindowView`.
///
/// Keeping one view bound to `ModelDownloadService` guarantees that a download started
/// during onboarding shows live, identical progress if the user opens Settings later.
public struct ModelDownloadCatalogView: View {
    @ObservedObject public var downloadService: ModelDownloadService
    @ObservedObject public var engineRouter: CoachEngineRouter
    public var compactMode: Bool

    public init(
        downloadService: ModelDownloadService,
        engineRouter: CoachEngineRouter,
        compactMode: Bool = false
    ) {
        self.downloadService = downloadService
        self.engineRouter = engineRouter
        self.compactMode = compactMode
    }

    private var hardwarePreferredID: String {
        RecommendedGGUFModel.recommendedModelForHardware().id
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("下载源")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Picker("下载源", selection: $downloadService.mirror) {
                    ForEach(ModelDownloadMirror.allCases) { mirror in
                        Text(compactMode ? mirror.shortLabel : mirror.displayName).tag(mirror)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: compactMode ? 210 : 320)
                Spacer(minLength: 0)
            }

            VStack(spacing: 8) {
                ForEach(downloadService.catalog) { model in
                    modelRow(model)
                }
            }

            HStack(spacing: 8) {
                CoachActionButton(label: "➕ 导入本地 .gguf", emphasized: false) {
                    downloadService.importLocalGGUF()
                }
                CoachActionButton(label: "📂 打开模型目录", emphasized: false) {
                    downloadService.openModelsDirectory()
                }
                CoachActionButton(label: "🔄 刷新", emphasized: false) {
                    downloadService.refreshStates()
                    engineRouter.refreshStatus()
                }
                Spacer(minLength: 0)
            }

            if let importMsg = downloadService.lastImportMessage {
                Text(importMsg)
                    .font(.system(size: 11))
                    .foregroundStyle(importMsg.hasPrefix("✅") ? .green : .orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func modelRow(_ model: RecommendedGGUFModel) -> some View {
        let state = downloadService.state(for: model)
        let isHardwareMatch = model.id == hardwarePreferredID
        let isActiveSelection = engineRouter.selectedGGUFFilename?.lowercased() == model.filename.lowercased()
            && engineRouter.preferredEngine == .localGGUF

        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(model.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        CoachTagBadge(
                            isHardwareMatch ? "✨ 适配本机" : model.badge,
                            tint: isHardwareMatch ? .accentColor : .blue
                        )
                        Text(model.sizeDescription)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    Text(model.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(model.filename)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 6)

                actionControls(for: model, state: state, isActiveSelection: isActiveSelection)
            }

            switch state {
            case .downloading(let progress, let downloaded, let total, let bps):
                VStack(alignment: .leading, spacing: 3) {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                    HStack {
                        Text("\(Int((progress * 100).rounded()))% · \(ModelDownloadService.formatByteCount(downloaded)) / \(ModelDownloadService.formatByteCount(total))")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(ModelDownloadService.formatSpeed(bps))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Color.accentColor)
                    }
                }
            case .paused(let progress, let downloaded, let total):
                VStack(alignment: .leading, spacing: 3) {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                    Text("已暂停 · \(Int((progress * 100).rounded()))% (\(ModelDownloadService.formatByteCount(downloaded)) / \(ModelDownloadService.formatByteCount(total)))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                }
            case .validating:
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在校验 GGUF 文件完整性…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            case .failed(let message):
                Text("⚠️ \(message)")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            case .downloaded, .notDownloaded:
                EmptyView()
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.035))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            isActiveSelection ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.09),
                            lineWidth: isActiveSelection ? 1.2 : 1
                        )
                )
        )
    }

    @ViewBuilder
    private func actionControls(
        for model: RecommendedGGUFModel,
        state: ModelDownloadState,
        isActiveSelection: Bool
    ) -> some View {
        switch state {
        case .notDownloaded:
            CoachActionButton(label: "⬇️ 一键下载", emphasized: true) {
                downloadService.download(model)
            }
        case .downloading:
            HStack(spacing: 5) {
                CoachActionButton(label: "暂停", emphasized: false) {
                    downloadService.pause(model)
                }
                CoachActionButton(label: "取消", emphasized: false) {
                    downloadService.cancel(model)
                }
            }
        case .paused:
            HStack(spacing: 5) {
                CoachActionButton(label: "继续", emphasized: true) {
                    downloadService.download(model)
                }
                CoachActionButton(label: "取消", emphasized: false) {
                    downloadService.cancel(model)
                }
            }
        case .validating:
            CoachTagBadge("校验中", tint: .orange)
        case .downloaded:
            HStack(spacing: 6) {
                if isActiveSelection {
                    CoachTagBadge("✓ 使用中", tint: .green)
                } else {
                    CoachActionButton(label: "设为当前", emphasized: true) {
                        engineRouter.preferredEngine = .localGGUF
                        engineRouter.selectedGGUFFilename = model.filename
                        engineRouter.refreshStatus()
                    }
                }
            }
        case .failed:
            CoachActionButton(label: "重试下载", emphasized: true) {
                downloadService.download(model)
            }
        }
    }
}
