import AppKit

@MainActor
final class PinnedCapturePanel: NSPanel {
    private var image: CGImage
    private let imageView = DraggableImageView()
    private let preferences: CapturePreferences
    private var editing: (canvas: AnnotationCanvas, textSelection: ImageTextSelection, toolbar: CaptureToolbar, panel: NSPanel)?
    private var savePanel: NSSavePanel?

    override var canBecomeKey: Bool { true }

    init(image: CGImage, frame: CGRect, preferences: CapturePreferences) {
        self.image = image
        self.preferences = preferences
        // Grow the card around the image so the screenshot keeps its original screen coordinates.
        let inset: CGFloat = 5
        super.init(contentRect: frame.insetBy(dx: -inset, dy: -inset), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true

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
        let content = InterfaceSurface(frame: CGRect(origin: .zero, size: self.frame.size),
                                       cornerRadius: InterfaceStyle.windowRadius)
        imageView.frame = content.bounds.insetBy(dx: inset, dy: inset)
        imageView.autoresizingMask = [.width, .height]
        content.addSubview(imageView)
        contentView = content
    }

    override func close() {
        let panel = savePanel
        savePanel = nil
        panel?.cancel(nil)
        endEditing()
        super.close()
    }

    @objc private func editPinnedImage() {
        guard savePanel == nil else { return }
        if editing != nil {
            makeKeyAndOrderFront(nil)
            return
        }
        guard let content = contentView else { return }
        let canvas = AnnotationCanvas(frame: imageView.frame)
        canvas.autoresizingMask = imageView.autoresizingMask
        canvas.wantsLayer = true
        canvas.style = preferences.annotationStyle
        canvas.menu = imageView.menu
        canvas.onChange = { [weak self] in self?.updateToolbar() }
        content.addSubview(canvas)

        let textSelection = ImageTextSelection(preferences: preferences)
        textSelection.frame = imageView.frame
        textSelection.autoresizingMask = imageView.autoresizingMask
        textSelection.menu = imageView.menu
        textSelection.onStatus = { [weak self] in self?.showStatus($0) }
        textSelection.onCopy = { [weak self] message in
            guard let self else { return }
            if preferences.keepsSelectionAfterOCR {
                showStatus(message)
            } else {
                stopTextSelection()
            }
        }
        content.addSubview(textSelection)

        let toolbar = CaptureToolbar(editsPinnedImage: true)
        toolbar.applyInitialStyle(preferences.annotationStyle)
        toolbar.onStyleChange = { [weak canvas] in canvas?.style = $0 }
        toolbar.onAction = { [weak self] in self?.perform($0) }

        // The child hosts only the toolbar, so even a tiny pin keeps its original frame.
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = level
        panel.contentView = toolbar
        editing = (canvas, textSelection, toolbar, panel)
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
        guard savePanel == nil else { return }
        if event.type == .leftMouseDown, !isKeyWindow {
            makeKey()
        }
        guard event.type == .keyDown, isKeyWindow, editing?.canvas.isEditing != true else {
            super.sendEvent(event)
            return
        }
        let textSelection = editing?.textSelection
        let selectingText = textSelection?.isHidden == false
        let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
        switch (event.keyCode, modifiers, event.charactersIgnoringModifiers?.lowercased()) {
        case (53, [], _) where selectingText || textSelection?.isCopyingFullText == true: stopTextSelection()
        case (53, [], _) where editing != nil: endEditing()
        case (53, [], _): close()
        case (_, .command, "c") where selectingText: textSelection?.copySelectedText()
        case (_, .command, "c"): copyImage()
        case (_, .command, "s"): beginSaving()
        case (36, [], _), (76, [], _): perform(.finish)
        case (_, .command, "z"): perform(.undo)
        case (_, [.command, .shift], "z"): perform(.redo)
        case (_, .shift, "c"): perform(.fullText)
        case (_, [], "r"): perform(.rectangle)
        case (_, [], "a"): perform(.arrow)
        case (_, [], "t"): perform(.text)
        case (_, [], "o"): perform(.ocr)
        default: super.sendEvent(event)
        }
    }

    private func perform(_ action: CaptureToolbar.Action) {
        guard savePanel == nil, let editing else { return }
        let canvas = editing.canvas
        switch action {
        case .rectangle: setTool(.rectangle, on: canvas)
        case .arrow: setTool(.arrow, on: canvas)
        case .text: setTool(.text, on: canvas)
        case .undo:
            if !canvas.isEditing, editing.textSelection.isHidden { canvas.undo() }
        case .redo:
            if !canvas.isEditing, editing.textSelection.isHidden { canvas.redo() }
        case .commitText: _ = canvas.commitText()
        case .ocr:
            if editing.textSelection.isHidden {
                guard !canvas.isDrawing, canvas.commitText() else { return }
                canvas.tool = nil
                canvas.isHidden = true
                isMovableByWindowBackground = false
                editing.textSelection.start(in: image)
            } else {
                stopTextSelection()
            }
        case .fullText:
            guard !canvas.isDrawing else { return }
            editing.textSelection.copyFullText(in: image)
        case .save: beginSaving()
        case .cancel: endEditing()
        case .finish:
            guard let updated = imageForOutput() else { return }
            image = updated
            imageView.image = NSImage(cgImage: updated, size: imageView.bounds.size)
            endEditing()
        default: break
        }
    }

    private func copyImage() {
        guard let image = imageForOutput() else { return }
        if !ImageExporter.copy(image, to: .general) {
            reportError(String(localized: "无法复制截图 · 请重试"))
        }
    }

    private func beginSaving() {
        guard let image = imageForOutput() else { return }
        let panel = ImageExporter.makeSavePanel()
        savePanel = panel
        // Keep the floating tools below the save dialog until the user returns to the pin.
        editing?.panel.orderOut(nil)
        panel.level = level
        NSApp.activate()
        panel.begin { [weak self] response in
            guard let self, savePanel === panel else { return }
            savePanel = nil
            makeKeyAndOrderFront(nil)
            editing?.panel.orderFrontRegardless()
            guard response == .OK, let url = panel.url else { return }
            do {
                try ImageExporter.save(image, to: url)
            } catch {
                reportError(String(localized: "保存失败 · \(error.localizedDescription)"))
            }
        }
    }

    private func imageForOutput() -> CGImage? {
        guard let canvas = editing?.canvas else { return image }
        guard !canvas.isDrawing, canvas.commitText() else { return nil }
        guard canvas.canUndo else { return image }
        let selection = CaptureSelection(bounds: canvas.bounds, selectsEntireImage: true)
        guard let updated = AnnotationRenderer.composite(image, selection: selection, annotations: canvas.annotations) else {
            reportError(String(localized: "无法生成截图 · 请重试"))
            return nil
        }
        return updated
    }

    private func reportError(_ message: String) {
        if editing != nil {
            showStatus(message)
            return
        }
        let alert = NSAlert()
        alert.messageText = message
        alert.beginSheetModal(for: self)
    }

    private func setTool(_ tool: AnnotationTool, on canvas: AnnotationCanvas) {
        guard canvas.commitText() else { return }
        canvas.tool = tool
        stopTextSelection()
    }

    private func stopTextSelection() {
        guard let editing else { return }
        editing.textSelection.stop()
        editing.canvas.isHidden = false
        isMovableByWindowBackground = true
        showStatus(nil)
    }

    private func showStatus(_ message: String?) {
        editing?.toolbar.setStatus(message)
        updateToolbar()
    }

    private func updateToolbar() {
        guard let editing else { return }
        editing.toolbar.update(canvas: editing.canvas, isOCR: !editing.textSelection.isHidden,
                               copyingFullText: editing.textSelection.isCopyingFullText)
        positionEditingToolbar()
    }

    private func endEditing() {
        guard let editing else { return }
        self.editing = nil
        editing.textSelection.reset()
        editing.textSelection.removeFromSuperview()
        isMovableByWindowBackground = true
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
