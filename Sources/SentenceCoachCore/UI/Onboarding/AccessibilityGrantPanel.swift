import AppKit
import SwiftUI

/// File overview:
/// Floating non-activating Accessibility permission guide positioned cleanly below macOS System
/// Settings when the user clicks "打开系统设置授权".
///
/// Reuses `CoachCardSurface` and `CoachTagBadge` so the guidance card matches SentenceCoach's
/// unified SwiftUI aesthetic while retaining drag-and-drop of the running `.app` bundle icon into
/// System Settings' Accessibility list.
private final class DraggableApplicationIconView: NSImageView, NSDraggingSource {
    let applicationURL: URL

    init(applicationURL: URL) {
        self.applicationURL = applicationURL
        super.init(frame: NSRect(x: 0, y: 0, width: 48, height: 48))
        image = NSWorkspace.shared.icon(forFile: applicationURL.path)
        imageScaling = .scaleProportionallyUpOrDown
        toolTip = applicationURL.path
        setAccessibilityLabel("可拖入辅助功能列表的写句子应用")
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: applicationURL as NSURL)
        item.setDraggingFrame(bounds, contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
}

public struct DraggableAppIconRepresentable: NSViewRepresentable {
    public let applicationURL: URL

    public init(applicationURL: URL) {
        self.applicationURL = applicationURL
    }

    public func makeNSView(context: Context) -> NSView {
        DraggableApplicationIconView(applicationURL: applicationURL)
    }

    public func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct AccessibilityGuidanceCardView: View {
    let applicationURL: URL
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("🔐 辅助功能授权指引")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.orange)
                CoachTagBadge("拖拽授权", tint: .orange)
                Spacer(minLength: 4)
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("关闭引导窗")
            }

            HStack(alignment: .center, spacing: 12) {
                DraggableAppIconRepresentable(applicationURL: applicationURL)
                    .frame(width: 48, height: 48)
                    .padding(4)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.orange.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            )
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text("将左侧「写句子」图标直接拖入上方「辅助功能」列表，并打开开关。")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("若列表里已有旧条目但未生效，先点「-」移除旧条目再重新拖入。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .frame(width: 390, alignment: .leading)
        .background(CoachCardSurface(borderColor: Color.orange.opacity(0.55)))
        .padding(6)
    }
}

@MainActor
final class AccessibilityGrantPanel: NSPanel {
    init(applicationURL: URL) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 402, height: 124),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isReleasedWhenClosed = false
        isFloatingPanel = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let rootView = AccessibilityGuidanceCardView(applicationURL: applicationURL) { [weak self] in
            self?.orderOut(nil)
        }
        let host = NSHostingView(rootView: rootView)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        contentView = host
        setContentSize(size)
    }

    func present() {
        reposition()
        orderFrontRegardless()
    }

    // Window bounds are available before Accessibility permission is granted.
    func reposition() {
        guard let primary = NSScreen.screens.first else { return }
        let settingsPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first?.processIdentifier
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let settings = windows.compactMap { entry -> CGRect? in
            guard let settingsPID,
                  entry[kCGWindowOwnerPID as String] as? Int32 == settingsPID,
                  entry[kCGWindowLayer as String] as? Int == 0,
                  let raw = entry[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: raw),
                  rect.width > 350, rect.height > 250 else { return nil }
            return CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        }.first
        let screen = settings.flatMap { rect in
            NSScreen.screens.max { a, b in
                let x = a.frame.intersection(rect)
                let y = b.frame.intersection(rect)
                return x.width * x.height < y.width * y.height
            }
        } ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? primary
        let bounds = screen.visibleFrame
        let x = (settings.map { $0.midX + min(110, $0.width / 6) } ?? bounds.midX) - frame.width / 2
        let y = settings.map { $0.minY - frame.height - 6 } ?? bounds.minY + 14
        let origin = NSPoint(
            x: min(max(bounds.minX, x), bounds.maxX - frame.width),
            y: min(max(bounds.minY, y), bounds.maxY - frame.height)
        )
        if origin != frame.origin {
            setFrameOrigin(origin)
        }
    }
}
