import SwiftUI

/// File overview:
/// Unified floating HUD renderer for all SentenceCoach real-time coaching states:
/// Chinese-to-English sentence preview, English selection reading card, mixed-language
/// vocabulary scaffold, inline collocation fix, sentence-end review, shadow typing, and toasts.
///
/// Every card builds on `CoachDesignSystem` (`CoachCardSurface`, `CoachActionButton`, `CoachTagBadge`)
/// so newly added capabilities share the exact same visual language as the original coaching HUD.
public struct CoachPopoverView: View {
    public let state: CoachHUDSceneState
    public let copiedFeedbackID: String?
    public var onSelectVocabOption: ((Int) -> Void)?
    public var onAcceptMinimalFix: (() -> Void)?
    public var onAcceptNativeUpgrade: (() -> Void)?
    public var onStartShadowTyping: (() -> Void)?
    public var onToggleBookmark: (() -> Void)?
    public var onCopyText: ((String, String) -> Void)?
    public var onDismiss: (() -> Void)?

    public init(
        state: CoachHUDSceneState,
        copiedFeedbackID: String? = nil,
        onSelectVocabOption: ((Int) -> Void)? = nil,
        onAcceptMinimalFix: (() -> Void)? = nil,
        onAcceptNativeUpgrade: (() -> Void)? = nil,
        onStartShadowTyping: (() -> Void)? = nil,
        onToggleBookmark: (() -> Void)? = nil,
        onCopyText: ((String, String) -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self.state = state
        self.copiedFeedbackID = copiedFeedbackID
        self.onSelectVocabOption = onSelectVocabOption
        self.onAcceptMinimalFix = onAcceptMinimalFix
        self.onAcceptNativeUpgrade = onAcceptNativeUpgrade
        self.onStartShadowTyping = onStartShadowTyping
        self.onToggleBookmark = onToggleBookmark
        self.onCopyText = onCopyText
        self.onDismiss = onDismiss
    }

    public var body: some View {
        Group {
            switch state {
            case .hidden:
                EmptyView()
            case .loading(let message):
                loadingCard(message: message)
            case .translation(let source, let english, _):
                translationPreviewCard(source: source, english: english)
            case .readingLookup(let selection, let detail, let isLoading):
                readingLookupCard(selection: selection, detail: detail, isLoading: isLoading)
            case .mixedLanguage(let scaffold, let mode):
                mixedLanguageCard(scaffold: scaffold, mode: mode)
            case .inlineCollocation(let scaffold, let mode):
                inlineCollocationCard(scaffold: scaffold, mode: mode)
            case .sentenceReview(let review, let diffSegments, let mode, let isBookmarked):
                sentenceReviewCard(review: review, diffSegments: diffSegments, mode: mode, isBookmarked: isBookmarked)
            case .shadowTyping(_, let typedText, let remainingGhostText, let progress, let mismatchExpected):
                shadowTypingCard(
                    typedText: typedText,
                    remainingGhostText: remainingGhostText,
                    progress: progress,
                    mismatchExpected: mismatchExpected
                )
            case .toast(let icon, let message, let isSuccess):
                toastPill(icon: icon, message: message, isSuccess: isSuccess)
            }
        }
        .padding(4)
    }

    // MARK: - Loading Pill

    private func loadingCard(message: String) -> some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text(message)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(CoachCardSurface(borderColor: Color.accentColor.opacity(0.35)))
        .fixedSize()
    }

    // MARK: - Toast / Encouragement Pill

    private func toastPill(icon: String, message: String, isSuccess: Bool) -> some View {
        let tint = isSuccess ? Color.green : Color.accentColor
        return HStack(spacing: 6) {
            Text(icon)
                .font(.system(size: 13))
            Text(message)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(isSuccess ? Color(nsColor: .systemGreen) : .primary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(CoachCardSurface(borderColor: tint.opacity(0.55), cornerRadius: 10))
        .fixedSize()
    }

    // MARK: - Chinese-to-English Sentence Preview

    private func translationPreviewCard(source: String, english: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("🌐 整句英译预览")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                CoachTagBadge("中 → EN", tint: .blue)
                Spacer(minLength: 6)
                Text("仅预览不抢键")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            Text("原句：\(source)")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)

            Text(english)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineSpacing(2.5)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1)
                        )
                )

            Divider()

            HStack(spacing: 6) {
                CoachActionButton(label: "✨ ⌘⌥↩ 填入译文", emphasized: true) {
                    onAcceptNativeUpgrade?()
                }
                CoachActionButton(
                    label: copiedFeedbackID == "translation" ? "✓ 已复制" : "📋 复制",
                    emphasized: false
                ) {
                    onCopyText?(english, "translation")
                }
                CoachActionButton(label: "✍️ ⌘E 跟打", emphasized: false) {
                    onStartShadowTyping?()
                }
                Spacer(minLength: 4)
                Text("Esc 关闭")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(11)
        .frame(width: 420, alignment: .leading)
        .background(CoachCardSurface(borderColor: Color.accentColor.opacity(0.55)))
    }

    // MARK: - Mouse Selection English Reading Card

    private func readingLookupCard(selection: ReadingSelection, detail: String, isLoading: Bool) -> some View {
        let isPlaceholder = detail.isEmpty
            || detail == "正在解读…"
            || detail == "正在极速翻译…"
            || detail == "正在流式解读…"
        let parsed = selection.parseDetail(detail)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(selection.isWord ? "📖 划词释义" : "📖 划句翻译")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                CoachTagBadge("EN → 中", tint: .purple)
                if isLoading && !isPlaceholder {
                    ProgressView()
                        .controlSize(.mini)
                    Text("生成中…")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                Text("单击别处收起")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            Text(selection.text)
                .font(.system(size: 12, weight: .medium, design: selection.isWord ? .monospaced : .default))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)

            if isLoading && isPlaceholder {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            } else {
                let bodyContent = VStack(alignment: .leading, spacing: 8) {
                    Text(parsed.meaning)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineSpacing(2.5)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)

                    if let note = parsed.note {
                        Divider()
                        VStack(alignment: .leading, spacing: 4) {
                            Text("📌 \(selection.detailSectionLabel)")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                            Text(note)
                                .font(.system(size: 12))
                                .foregroundStyle(.primary.opacity(0.9))
                                .lineSpacing(2)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if detail.count > 180 {
                    ScrollView {
                        bodyContent
                    }
                    .frame(maxHeight: 340)
                } else {
                    bodyContent
                }

                Divider()

                HStack(spacing: 6) {
                    CoachActionButton(
                        label: copiedFeedbackID == "reading-meaning" ? "✓ 已复制译文" : "📋 复制译文",
                        emphasized: true
                    ) {
                        onCopyText?(parsed.meaning, "reading-meaning")
                    }
                    if let note = parsed.note, !note.isEmpty {
                        CoachActionButton(
                            label: copiedFeedbackID == "reading-all" ? "✓ 已复制全部" : "📄 复制全部",
                            emphasized: false
                        ) {
                            onCopyText?("\(parsed.meaning)\n\(selection.detailSectionLabel)：\(note)", "reading-all")
                        }
                    }
                    Spacer(minLength: 4)
                }
            }
        }
        .padding(11)
        .frame(width: 440, alignment: .leading)
        .background(CoachCardSurface(borderColor: Color.purple.opacity(0.45)))
    }

    // MARK: - Scene 1: Mixed Chinese-English Rescue

    private func mixedLanguageCard(scaffold: VocabularyScaffold, mode: CoachMode) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("💡 词组脚手架 · 「\(scaffold.chineseTarget)」")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Spacer(minLength: 8)
                Text((scaffold.chineseTarget.hasPrefix("?") || scaffold.chineseTarget.hasPrefix("？"))
                     ? "Tab / ⌘⌥↩ 填入首选 · 点选其他译法"
                     : (mode == .practice ? "回退自己敲 / Tab 填入" : "Tab 快速替换"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(scaffold.options.enumerated()), id: \.offset) { idx, opt in
                    Button(action: { onSelectVocabOption?(idx) }) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("[\(idx + 1)] \(opt.phrase)")
                                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 6)
                                registerBadge(opt.registerTag)
                            }
                            if !opt.collocationSlot.isEmpty {
                                Text("结构：\(opt.collocationSlot)")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if !opt.exampleSentence.isEmpty {
                                Text("例：\(opt.exampleSentence)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary.opacity(0.9))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(0.04))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(idx == 0 ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.1), lineWidth: 1)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 6) {
                Text("📌 \(scaffold.microTipZh)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                Text("⇥ Tab 选[1] · Esc 关闭")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(11)
        .frame(width: 440, alignment: .leading)
        .background(CoachCardSurface(borderColor: Color.accentColor.opacity(0.55)))
    }

    private func registerBadge(_ tag: String) -> some View {
        let isCasual = tag.contains("日常") || tag.contains("口语") || tag.contains("Slack")
        return CoachTagBadge(tag, tint: isCasual ? .blue : .purple)
    }

    // MARK: - Scene 2: Inline Collocation & Grammar Scaffold

    private func inlineCollocationCard(scaffold: InlineCollocationScaffold, mode: CoachMode) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                CoachTagBadge(scaffold.isPureSlotHint ? "🧩 搭配槽位" : "⚡ 搭配纠偏", tint: .orange)

                Text(scaffold.ghostSlotHint)
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.primary)

                Spacer(minLength: 6)

                if !scaffold.isPureSlotHint {
                    Button(action: { onAcceptMinimalFix?() }) {
                        Text(mode == .work ? "⇥ Tab 一键纠偏" : "回退自改 / Tab")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(mode == .work ? Color.accentColor : .secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            Text(scaffold.reasonZh)
                .font(.system(size: 11.5))
                .foregroundStyle(.primary.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)

            if !scaffold.examples.isEmpty {
                Text("示例：" + scaffold.examples.joined(separator: " · "))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(width: 410, alignment: .leading)
        .background(CoachCardSurface(borderColor: Color.orange.opacity(0.45)))
    }

    // MARK: - Scene 3: Sentence-End Review & Shadow Typing

    @ViewBuilder
    private func sentenceReviewCard(
        review: SentenceReview,
        diffSegments: [WordDiffSegment],
        mode: CoachMode,
        isBookmarked: Bool
    ) -> some View {
        if review.health == .natural {
            if review.isVerifiedNatural {
                toastPill(
                    icon: "🟢",
                    message: "Natural! \(review.reasonZh)（已计入一次地道句）",
                    isSuccess: true
                )
            } else {
                toastPill(
                    icon: "✓",
                    message: review.reasonZh,
                    isSuccess: false
                )
            }
        } else {
            let accentBorder: Color = review.health == .error ? .orange : .yellow
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    healthPill(review.health)
                    Text(review.errorTag)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.primary.opacity(0.07))
                        )
                    Spacer(minLength: 4)
                    Text("\(review.latencyMs)ms")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }

                HStack(alignment: .top, spacing: 4) {
                    Text("📌 点拨：")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(review.reasonZh)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider()

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("基础修正：")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 82, alignment: .leading)
                    Text(diffAttributedString(segments: diffSegments))
                        .font(.system(size: 13))
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("✨ 母语地道：")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 82, alignment: .leading)
                    Text("“\(review.nativeUpgrade)”")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider()

                HStack(spacing: 6) {
                    if mode == .practice {
                        CoachActionButton(label: "✍️ ⌘E 影子跟打内化", emphasized: true) {
                            onStartShadowTyping?()
                        }
                        CoachActionButton(label: "⇥ Tab 修正版", emphasized: false) {
                            onAcceptMinimalFix?()
                        }
                        CoachActionButton(label: "⇧Tab 地道版", emphasized: false) {
                            onAcceptNativeUpgrade?()
                        }
                    } else {
                        CoachActionButton(label: "⇥ Tab 替换修正版", emphasized: true) {
                            onAcceptMinimalFix?()
                        }
                        CoachActionButton(label: "⇧Tab 母语地道版", emphasized: true) {
                            onAcceptNativeUpgrade?()
                        }
                        CoachActionButton(label: "✍️ ⌘E 跟打", emphasized: false) {
                            onStartShadowTyping?()
                        }
                    }

                    Spacer(minLength: 4)

                    Button(action: { onToggleBookmark?() }) {
                        Text(isBookmarked ? "★ 已收藏" : "☆ ⌘S 收藏")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(isBookmarked ? Color.orange : .secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(11)
            .frame(width: 468, alignment: .leading)
            .background(CoachCardSurface(borderColor: accentBorder.opacity(0.55)))
        }
    }

    private func healthPill(_ health: SentenceHealth) -> some View {
        let color: Color = switch health {
        case .natural: .green
        case .awkward: .orange
        case .error: .red
        }
        return CoachTagBadge(health.badgeText, tint: color)
    }

    private func diffAttributedString(segments: [WordDiffSegment]) -> AttributedString {
        var result = AttributedString()
        for (idx, seg) in segments.enumerated() {
            if idx > 0 {
                let prev = segments[idx - 1]
                if WordDiffEngine.needsSpaceBetween(previous: prev, next: seg) {
                    result.append(AttributedString(" "))
                }
            }

            switch seg {
            case .unchanged(let s):
                var part = AttributedString(s)
                part.foregroundColor = .primary
                result.append(part)
            case .deleted(let s):
                var part = AttributedString(s)
                part.strikethroughStyle = .single
                part.strikethroughColor = .red
                part.foregroundColor = .red
                result.append(part)
            case .inserted(let s):
                var part = AttributedString(s)
                part.font = .system(size: 13, weight: .semibold)
                part.foregroundColor = Color(nsColor: .systemGreen)
                result.append(part)
            }
        }
        return result
    }

    // MARK: - Shadow Typing Progress HUD

    private func shadowTypingCard(
        typedText: String,
        remainingGhostText: String,
        progress: Double,
        mismatchExpected: Character?
    ) -> some View {
        var combined = AttributedString(typedText)
        combined.font = .system(size: 13.5, weight: .semibold, design: .rounded)
        combined.foregroundColor = Color(nsColor: .systemGreen)

        var remaining = AttributedString(remainingGhostText)
        remaining.font = .system(size: 13.5, weight: .regular, design: .rounded)
        remaining.foregroundColor = .secondary.opacity(0.65)
        combined.append(remaining)

        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("✍️ 影子跟打内化中")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Spacer()
                Text("\(Int((progress * 100).rounded()))% · Esc 取消恢复原句")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Text(combined)
                .fixedSize(horizontal: false, vertical: true)

            ProgressView(value: min(max(progress, 0), 1))
                .progressViewStyle(.linear)

            if let expected = mismatchExpected {
                Text("💡 下一个字符请敲：\"\(String(expected))\"")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.orange)
            }
        }
        .padding(11)
        .frame(width: 430, alignment: .leading)
        .background(CoachCardSurface(borderColor: Color.accentColor.opacity(0.55)))
    }
}
