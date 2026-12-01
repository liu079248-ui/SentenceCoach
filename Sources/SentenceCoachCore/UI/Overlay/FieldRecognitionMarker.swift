import AppKit

@MainActor
final class FieldRecognitionMarker {
    private var panel: NSPanel?

    static func frame(for field: CGRect, screens: [CGRect]) -> CGRect? {
        guard !field.isNull, !field.isInfinite, field.width > 0, field.height > 0 else { return nil }
        let intersections = screens.map { $0.intersection(field) }
        let candidates = intersections.filter { !$0.isNull && $0.width >= 22 && $0.height >= 16 }
        guard let visible = candidates.max(by: { a, b in a.size.width * a.size.height < b.size.width * b.size.height })
        else { return nil }
        let side = min(20, visible.height - 2)
        return CGRect(x: floor(visible.maxX - side - 2), y: floor(visible.maxY - side - 1),
                      width: side, height: side)
    }

    func show(in field: CGRect?) {
        guard let field, let frame = Self.frame(for: field, screens: NSScreen.screens.map(\.visibleFrame))
        else {
            if panel?.isVisible == true { panel?.orderOut(nil) }
            return
        }
        if panel == nil {
            let iconURL = Bundle.main.url(forResource: "SentenceCoach", withExtension: "icns")
                ?? Bundle.module.url(forResource: "SentenceCoach", withExtension: "icns")
            guard let iconURL, let image = NSImage(contentsOf: iconURL) else { return }
            let marker = CoachNonActivatingPanel.makeFloatingHUD()
            marker.ignoresMouseEvents = true
            marker.hasShadow = false
            marker.setAccessibilityElement(false)
            let imageView = NSImageView(image: image)
            imageView.imageScaling = .scaleProportionallyUpOrDown
            imageView.setAccessibilityElement(false)
            marker.contentView = imageView
            panel = marker
        }
        guard let panel else { return }
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
}
