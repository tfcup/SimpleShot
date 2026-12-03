import AppKit

@MainActor
final class PinnedCapturePanel: NSPanel {
    private var image: CGImage
    private let imageView = DraggableImageView()
    private let annotationStyle: Annotation.Style
    private var editing: (canvas: AnnotationCanvas, toolbar: CaptureToolbar, panel: NSPanel)?

    override var canBecomeKey: Bool { editing != nil }

    init(image: CGImage, frame: CGRect, annotationStyle: Annotation.Style) {
        self.image = image
        self.annotationStyle = annotationStyle
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isMovableByWindowBackground = true

        imageView.image = NSImage(cgImage: image, size: frame.size)
        imageView.imageScaling = .scaleAxesIndependently
        imageView.setAccessibilityLabel(String(localized: "钉在桌面"))

        let menu = NSMenu()
        let editItem = NSMenuItem(title: String(localized: "编辑钉图"), action: #selector(editPinnedImage), keyEquivalent: "")
        editItem.target = self
        menu.addItem(editItem)
        let closeItem = NSMenuItem(title: String(localized: "关闭钉图"), action: #selector(close), keyEquivalent: "")
        closeItem.target = self
        menu.addItem(closeItem)
        imageView.menu = menu
        let content = NSView(frame: CGRect(origin: .zero, size: self.frame.size))
        imageView.frame = content.bounds
        imageView.autoresizingMask = [.width, .height]
        content.addSubview(imageView)
        contentView = content
    }

    override func close() {
        endEditing()
        super.close()
    }

    @objc private func editPinnedImage() {
        if editing != nil {
            makeKeyAndOrderFront(nil)
            return
        }
        guard let content = contentView else { return }
        let canvas = AnnotationCanvas(frame: imageView.frame)
        canvas.autoresizingMask = imageView.autoresizingMask
        canvas.wantsLayer = true
        canvas.style = annotationStyle
        canvas.menu = imageView.menu
        canvas.onChange = { [weak self] in self?.updateToolbar() }
        content.addSubview(canvas)

        let toolbar = CaptureToolbar(editsPinnedImage: true)
        toolbar.blendingMode = .behindWindow
        toolbar.applyInitialStyle(annotationStyle)
        toolbar.onStyleChange = { [weak canvas] in canvas?.style = $0 }
        toolbar.onAction = { [weak self] in self?.perform($0) }

        // The child hosts only the toolbar, so even a tiny pin keeps its original frame.
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = level
        panel.contentView = toolbar
        editing = (canvas, toolbar, panel)
        updateToolbar()
        addChildWindow(panel, ordered: .above)
        makeKeyAndOrderFront(nil)
    }

    func positionEditingToolbar() {
        guard let editing, let screen = screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let size = editing.toolbar.frame.size
        let gap: CGFloat = 6
        let below = frame.minY - gap - size.height
        let above = frame.maxY + gap
        let preferredY: CGFloat
        if below >= visible.minY {
            preferredY = below
        } else if above + size.height <= visible.maxY {
            preferredY = above
        } else {
            preferredY = frame.minY + gap
        }
        let x = max(visible.minX, min(frame.maxX - size.width, visible.maxX - size.width))
        let y = max(visible.minY, min(preferredY, visible.maxY - size.height))
        editing.panel.setFrame(CGRect(origin: CGPoint(x: x, y: y), size: size), display: true)
    }

    override func sendEvent(_ event: NSEvent) {
        guard event.type == .keyDown, let editing, !editing.canvas.isEditing else {
            super.sendEvent(event)
            return
        }
        let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
        switch (event.keyCode, modifiers, event.charactersIgnoringModifiers?.lowercased()) {
        case (53, _, _): perform(.cancel)
        case (36, [], _), (76, [], _): perform(.finish)
        case (_, .command, "z"): perform(.undo)
        case (_, [.command, .shift], "z"): perform(.redo)
        case (_, [], "r"): perform(.rectangle)
        case (_, [], "a"): perform(.arrow)
        case (_, [], "t"): perform(.text)
        default: super.sendEvent(event)
        }
    }

    private func perform(_ action: CaptureToolbar.Action) {
        guard let canvas = editing?.canvas else { return }
        switch action {
        case .rectangle: setTool(.rectangle, on: canvas)
        case .arrow: setTool(.arrow, on: canvas)
        case .text: setTool(.text, on: canvas)
        case .undo:
            if !canvas.isEditing { canvas.undo() }
        case .redo:
            if !canvas.isEditing { canvas.redo() }
        case .commitText: _ = canvas.commitText()
        case .cancel: dismissEditing()
        case .finish:
            guard !canvas.isDrawing, canvas.commitText() else { return }
            if canvas.canUndo {
                let selection = CaptureSelection(bounds: canvas.bounds, selectsEntireImage: true)
                guard let updated = AnnotationRenderer.composite(image, selection: selection, annotations: canvas.annotations) else {
                    let alert = NSAlert()
                    alert.messageText = String(localized: "无法生成截图 · 请重试")
                    alert.beginSheetModal(for: self)
                    return
                }
                image = updated
                imageView.image = NSImage(cgImage: updated, size: imageView.bounds.size)
            }
            dismissEditing()
        default: break
        }
    }

    private func setTool(_ tool: AnnotationTool, on canvas: AnnotationCanvas) {
        guard canvas.commitText() else { return }
        canvas.tool = tool
        updateToolbar()
    }

    private func updateToolbar() {
        guard let editing else { return }
        editing.toolbar.update(canvas: editing.canvas)
        positionEditingToolbar()
    }

    private func dismissEditing() {
        endEditing()
        if isKeyWindow {
            // Release keyboard focus when the pin returns to display-only mode.
            orderOut(nil)
            orderFrontRegardless()
        }
    }

    private func endEditing() {
        guard let editing else { return }
        self.editing = nil
        removeChildWindow(editing.panel)
        editing.panel.close()
        editing.canvas.removeFromSuperview()
    }

    private final class DraggableImageView: NSImageView {
        // Start dragging on the first click, even when another app is active.
        override var mouseDownCanMoveWindow: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}
