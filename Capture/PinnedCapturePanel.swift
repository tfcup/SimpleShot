import AppKit

@MainActor
final class PinnedCapturePanel: NSPanel {
    init(image: CGImage, frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isMovableByWindowBackground = true

        let imageView = DraggableImageView()
        imageView.image = NSImage(cgImage: image, size: frame.size)
        imageView.imageScaling = .scaleAxesIndependently
        imageView.setAccessibilityLabel(String(localized: "钉在桌面"))

        let menu = NSMenu()
        let closeItem = NSMenuItem(title: String(localized: "关闭钉图"), action: #selector(close), keyEquivalent: "")
        closeItem.target = self
        menu.addItem(closeItem)
        imageView.menu = menu
        contentView = imageView
    }

    private final class DraggableImageView: NSImageView {
        // Start dragging on the first click, even when another app is active.
        override var mouseDownCanMoveWindow: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}
