import AppKit

@MainActor
final class PinnedCapturePanel: NSPanel {
    private var image: CGImage
    private let imageView = DraggableImageView()
    private let annotationStyle: Annotation.Style
    private var editor: PinnedCaptureEditor?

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
        contentView = imageView
    }

    override func close() {
        editor?.close()
        super.close()
    }

    @objc private func editPinnedImage() {
        NSApp.activate()
        if let editor {
            editor.makeKeyAndOrderFront(nil)
            return
        }
        guard let screen = screen ?? NSScreen.main else { return }
        let editor = PinnedCaptureEditor(image: image, size: frame.size, visibleFrame: screen.visibleFrame,
                                         annotationStyle: annotationStyle)
        editor.onApply = { [weak self] image in
            guard let self else { return }
            self.image = image
            imageView.image = NSImage(cgImage: image, size: frame.size)
        }
        editor.onClose = { [weak self] in self?.editor = nil }
        self.editor = editor
        editor.makeKeyAndOrderFront(nil)
    }

    private final class DraggableImageView: NSImageView {
        // Start dragging on the first click, even when another app is active.
        override var mouseDownCanMoveWindow: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}

/// Edits a pinned image independently of the screen capture session.
@MainActor
private final class PinnedCaptureEditor: NSPanel {
    private let image: CGImage
    private let selection: CaptureSelection
    private let canvas: AnnotationCanvas
    private let editingToolbar = CaptureToolbar(editsPinnedImage: true)
    var onApply: ((CGImage) -> Void)?
    var onClose: (() -> Void)?

    init(image: CGImage, size: CGSize, visibleFrame: CGRect, annotationStyle: Annotation.Style) {
        self.image = image
        let scale = min(1, (visibleFrame.width - 48) / size.width, (visibleFrame.height - 120) / size.height)
        let previewSize = CGSize(width: size.width * scale, height: size.height * scale)
        let contentSize = CGSize(width: max(previewSize.width, 300) + 24, height: previewSize.height + 80)
        let canvasBounds = CGRect(origin: .zero, size: previewSize)
        selection = CaptureSelection(bounds: canvasBounds, selectsEntireImage: true)
        let imageFrame = CGRect(x: (contentSize.width - previewSize.width) / 2, y: 68,
                                width: previewSize.width, height: previewSize.height)
        canvas = AnnotationCanvas(frame: imageFrame)
        super.init(contentRect: CGRect(origin: .zero, size: contentSize), styleMask: [.titled, .closable],
                   backing: .buffered, defer: false)
        title = String(localized: "编辑钉图")
        isReleasedWhenClosed = false
        level = .floating
        setFrameOrigin(CGPoint(x: visibleFrame.midX - frame.width / 2, y: visibleFrame.midY - frame.height / 2))

        let content = NSView(frame: CGRect(origin: .zero, size: contentSize))
        let preview = NSImageView(frame: imageFrame)
        preview.image = NSImage(cgImage: image, size: previewSize)
        preview.imageScaling = .scaleAxesIndependently
        content.addSubview(preview)
        canvas.wantsLayer = true
        canvas.style = annotationStyle
        canvas.onChange = { [weak self] in self?.updateToolbar() }
        content.addSubview(canvas)
        editingToolbar.applyInitialStyle(annotationStyle)
        editingToolbar.onStyleChange = { [weak self] in self?.canvas.style = $0 }
        editingToolbar.onAction = { [weak self] in self?.perform($0) }
        content.addSubview(editingToolbar)
        contentView = content
        updateToolbar()
    }

    override func close() {
        super.close()
        onClose?()
    }

    override func sendEvent(_ event: NSEvent) {
        guard event.type == .keyDown, !canvas.isEditing else {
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
        switch action {
        case .rectangle: setTool(.rectangle)
        case .arrow: setTool(.arrow)
        case .text: setTool(.text)
        case .undo:
            if !canvas.isEditing { canvas.undo() }
        case .redo:
            if !canvas.isEditing { canvas.redo() }
        case .commitText: _ = canvas.commitText()
        case .cancel: close()
        case .finish:
            guard !canvas.isDrawing, canvas.commitText() else { return }
            if canvas.canUndo {
                guard let updated = AnnotationRenderer.composite(image, selection: selection, annotations: canvas.annotations) else {
                    let alert = NSAlert()
                    alert.messageText = String(localized: "无法生成截图 · 请重试")
                    alert.beginSheetModal(for: self)
                    return
                }
                onApply?(updated)
            }
            close()
        default: break
        }
    }

    private func setTool(_ tool: AnnotationTool) {
        guard canvas.commitText() else { return }
        canvas.tool = tool
        updateToolbar()
    }

    private func updateToolbar() {
        guard let content = contentView else { return }
        editingToolbar.update(canvas: canvas)
        editingToolbar.setFrameOrigin(CGPoint(x: (content.bounds.width - editingToolbar.frame.width) / 2, y: 12))
    }
}
