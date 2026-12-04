import AppKit

@MainActor
final class CaptureWindow: NSPanel {
    private let surface: CaptureSurface
    private var savePanel: NSSavePanel?
    var onFinish: (() -> Void)?
    var onSelectionStarted: (() -> Void)?
    var onPin: ((CGImage, CGRect) -> Void)?

    override var canBecomeKey: Bool { true }

    init(screenFrame: CGRect, snapshot: CGImage, visibleScreenFrame: CGRect? = nil,
         preferences: CapturePreferences = .init()) {
        let frame = CGRect(origin: .zero, size: screenFrame.size)
        let visible = visibleScreenFrame ?? screenFrame
        let toolbarBounds = CGRect(x: visible.minX - screenFrame.minX, y: screenFrame.maxY - visible.maxY,
                                   width: visible.width, height: visible.height)
        surface = CaptureSurface(frame: frame, snapshot: snapshot, toolbarBounds: toolbarBounds, preferences: preferences)
        super.init(contentRect: screenFrame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isFloatingPanel = true
        level = .popUpMenu
        hidesOnDeactivate = false
        // The panel must accept Esc and selection shortcuts as soon as it opens.
        becomesKeyOnlyIfNeeded = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        // Keep the frozen image in a separate layer so dragging only redraws the overlay.
        let root = NSView(frame: frame)
        root.wantsLayer = true
        let background = NSImageView(frame: frame)
        background.wantsLayer = true
        background.image = NSImage(cgImage: snapshot, size: frame.size)
        background.imageScaling = .scaleAxesIndependently
        root.addSubview(background)
        root.addSubview(surface)
        contentView = root
        surface.onAction = { [weak self] action in self?.perform(action) }
        surface.onSelectionStarted = { [weak self] in self?.onSelectionStarted?() }
        surface.onTextCopied = { [weak self] in self?.finish() }
    }

    override func becomeKey() {
        super.becomeKey()
        surface.refreshCursor()
    }

    func beginInteraction() {
        // A nonactivating panel can be key while the WindowServer still uses the previous app's cursor.
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        makeKeyAndOrderFront(nil)
        // Apply the cursor after the panel is ordered in, even if the pointer is stationary.
        surface.refreshCursor()
    }

    override func sendEvent(_ event: NSEvent) {
        guard savePanel == nil else { return }
        // NSTextView and its input method receive all keystrokes while editing an annotation.
        guard event.type == .keyDown, !surface.isEditingText else {
            super.sendEvent(event)
            return
        }

        let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
        switch (event.keyCode, modifiers, event.charactersIgnoringModifiers?.lowercased()) {
        case (53, _, _) where surface.isSelectingText: surface.stopTextSelection()
        case (53, _, _): perform(.cancel)
        case (36, [], _), (76, [], _): perform(.finish)
        case (_, .command, "c") where surface.isSelectingText: surface.copySelectedText()
        case (_, .command, "c"): perform(.finish)
        case (_, .command, "s"): perform(.save)
        case (_, .command, "z"): perform(.undo)
        case (_, [.command, .shift], "z"): perform(.redo)
        case (_, .shift, "c"): perform(.fullText)
        case (_, [], "v"): perform(.selection)
        case (_, [], "r"): perform(.rectangle)
        case (_, [], "a"): perform(.arrow)
        case (_, [], "t"): perform(.text)
        case (_, [], "o"): perform(.ocr)
        default: super.sendEvent(event)
        }
    }

    private func perform(_ action: CaptureToolbar.Action) {
        guard savePanel == nil else { return }
        switch action {
        case .selection: surface.setAnnotationTool(nil)
        case .rectangle: surface.setAnnotationTool(.rectangle)
        case .arrow: surface.setAnnotationTool(.arrow)
        case .text: surface.setAnnotationTool(.text)
        case .undo: surface.undoAnnotation()
        case .redo: surface.redoAnnotation()
        case .ocr: surface.startTextSelection()
        case .fullText: surface.copyFullText()
        case .pin:
            guard let image = surface.imageForOutput(detachesFromSnapshot: true) else { return }
            onPin?(image, convertToScreen(surface.selectionRectInWindow))
        case .save: beginSaving()
        case .cancel: finish()
        case .finish:
            guard let image = surface.imageForOutput() else { return }
            if ImageExporter.copy(image, to: .general) {
                finish()
            } else {
                surface.showStatus(String(localized: "复制截图失败 · 可再次按 Enter"))
            }
        case .commitText: _ = surface.commitAnnotationText()
        }
    }

    private func finish() {
        surface.cancelOCR()
        onFinish?()
    }

    /// Dismissal can also come from a display disconnect while the save panel is open.
    func dismissCapture() {
        surface.cancelOCR()
        let panel = savePanel
        savePanel = nil
        panel?.cancel(nil)
        orderOut(nil)
    }

    private func beginSaving() {
        guard let image = surface.imageForOutput() else { return }
        let panel = ImageExporter.makeSavePanel()

        let restoreOCR = surface.isSelectingText
        if restoreOCR { surface.stopTextSelection() } else { surface.cancelOCR() }
        savePanel = panel
        // Temporarily activate the application to present the regular save dialog.
        orderOut(nil)
        NSApp.activate()
        panel.begin { [weak self] response in
            guard let self, self.savePanel === panel else { return }
            self.savePanel = nil
            var errorMessage: String?
            if response == .OK, let url = panel.url {
                do {
                    try ImageExporter.save(image, to: url)
                    self.finish()
                    return
                } catch {
                    errorMessage = String(localized: "保存失败 · \(error.localizedDescription)")
                }
            }
            self.beginInteraction()
            if restoreOCR { self.surface.startTextSelection() }
            if let errorMessage { self.surface.showStatus(errorMessage) }
        }
    }
}

@MainActor
private final class CaptureSurface: NSView {
    private let snapshot: CGImage
    private let textSelection: ImageTextSelection
    private let statusSurface = InterfaceSurface(cornerRadius: InterfaceStyle.controlRadius, castsShadow: true)
    private let status = NSTextField(labelWithString: "")
    private let canvas = AnnotationCanvas()
    private let toolbar = CaptureToolbar()
    private let toolbarBounds: CGRect
    private let preferences: CapturePreferences
    private var selection: CaptureSelection
    private var selectionBeforeDrag = CGRect.zero
    var onAction: ((CaptureToolbar.Action) -> Void)?
    var onSelectionStarted: (() -> Void)?
    var onTextCopied: (() -> Void)?
    private var ocrCrop: (pixels: CGRect, image: CGImage)?
    private var cursorTracking: NSTrackingArea?

    var isSelectingText: Bool { !textSelection.isHidden }
    var isEditingText: Bool { canvas.isEditing }
    var selectionRectInWindow: CGRect { convert(selection.rect, to: nil) }
    private var canAdjustSelection: Bool { !isSelectingText && canvas.tool == nil && !canvas.canUndo }
    override var isFlipped: Bool { true }

    init(frame: CGRect, snapshot: CGImage, toolbarBounds: CGRect, preferences: CapturePreferences) {
        self.snapshot = snapshot
        self.toolbarBounds = toolbarBounds
        self.preferences = preferences
        textSelection = ImageTextSelection(preferences: preferences)
        selection = CaptureSelection(bounds: CGRect(origin: .zero, size: frame.size))
        super.init(frame: frame)
        wantsLayer = true

        canvas.wantsLayer = true
        canvas.style = preferences.annotationStyle
        canvas.onChange = { [weak self] in
            guard let self else { return }
            showStatus(canvas.isEditing ? String(localized: "Enter 换行 · ⌘Enter 完成 · Esc 取消文字") : nil)
            needsDisplay = true
        }
        addSubview(canvas)

        textSelection.onStatus = { [weak self] in self?.showStatus($0) }
        textSelection.onCopy = { [weak self] message in
            guard let self else { return }
            if preferences.keepsSelectionAfterOCR {
                showStatus(message)
            } else {
                onTextCopied?()
            }
        }
        addSubview(textSelection)

        status.font = .systemFont(ofSize: 12, weight: .medium)
        status.textColor = InterfaceStyle.secondaryText
        status.alignment = .center
        statusSurface.addSubview(status)
        addSubview(statusSurface)

        toolbar.onAction = { [weak self] action in self?.onAction?(action) }
        toolbar.onStyleChange = { [weak self] style in self?.canvas.style = style }
        toolbar.applyInitialStyle(preferences.annotationStyle)
        addSubview(toolbar)
        showSelectionStatus()
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        dirtyRect.fill(using: .clear)
        let rect = isSelectingText ? textSelection.frame : selection.rect
        let shade = NSBezierPath(rect: bounds)
        if !rect.isEmpty { shade.appendRect(rect) }
        shade.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(preferences.shadeOpacity).setFill()
        shade.fill()

        guard !isSelectingText, let pixels = selection.pixelRect(in: snapshot) else { return }
        InterfaceStyle.selectionOutline.setStroke()
        let outline = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
        outline.lineWidth = 1
        outline.stroke()
        if canAdjustSelection && !selection.isDragging {
            let radius = min(5, selection.handleRadius)
            for handle in CaptureSelection.Handle.allCases {
                let center = handle.center(in: rect)
                let dot = NSBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                     width: radius * 2, height: radius * 2))
                InterfaceStyle.surface.setFill()
                dot.fill()
                dot.lineWidth = 1
                dot.stroke()
            }
        }
        if preferences.showsPixelSize { drawDimensions(width: Int(pixels.width), height: Int(pixels.height)) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let cursorTracking { removeTrackingArea(cursorTracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseMoved, .cursorUpdate],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        cursorTracking = area
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        updateCursor(at: convert(event.locationInWindow, from: nil))
    }

    func refreshCursor() {
        guard let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if bounds.contains(point) {
            updateCursor(at: point)
        }
    }

    private func updateCursor(at point: CGPoint) {
        // The toolbar can sit inside the selection, above the drawing and Live Text views.
        if !toolbar.isHidden && toolbar.frame.contains(point) {
            NSCursor.arrow.set()
            return
        }
        guard !isSelectingText, !canvas.isEditing else { return }
        if let tool = canvas.tool {
            (selection.rect.contains(point) ? (tool == .text ? NSCursor.iBeam : .crosshair) : .arrow).set()
        } else if !canAdjustSelection {
            NSCursor.arrow.set()
        } else if let handle = selection.handle(at: point) {
            NSCursor.frameResize(position: handle.cursorPosition, directions: .all).set()
        } else if selection.isValid && selection.rect.contains(point) {
            NSCursor.openHand.set()
        } else {
            NSCursor.crosshair.set()
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let target = super.hitTest(point)
        return target === status || target === statusSurface ? self : target
    }

    override func mouseDown(with event: NSEvent) {
        guard canAdjustSelection else {
            if canvas.isEditing { _ = commitAnnotationText() }
            return
        }
        onSelectionStarted?()
        cancelOCR()
        selectionBeforeDrag = selection.rect
        selection.begin(at: convert(event.locationInWindow, from: nil))
        showSelectionStatus()
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard selection.isDragging else { return }
        selection.update(to: convert(event.locationInWindow, from: nil))
        layoutAnnotationCanvas()
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard selection.isDragging else { return }
        let point = convert(event.locationInWindow, from: nil)
        selection.end(at: point)
        if let ocrCrop, ocrCrop.pixels != selection.pixelRect(in: snapshot) {
            self.ocrCrop = nil
            textSelection.reset()
        }
        if selection.rect != selectionBeforeDrag { canvas.discardRedo() }
        showSelectionStatus()
        updateCursor(at: point)
        needsDisplay = true
    }

    func setAnnotationTool(_ tool: AnnotationTool?) {
        guard selection.isValid, !selection.isDragging, commitAnnotationText() else { return }
        if isSelectingText { stopTextSelection() } else { cancelOCR() }
        canvas.tool = tool
        showSelectionStatus()
        refreshCursor()
        needsDisplay = true
    }

    func undoAnnotation() {
        guard !isSelectingText, !canvas.isEditing else { return }
        canvas.undo()
    }

    func redoAnnotation() {
        guard !isSelectingText, !canvas.isEditing else { return }
        canvas.redo()
    }

    func commitAnnotationText() -> Bool {
        guard canvas.commitText() else {
            showStatus(String(localized: "请先完成输入法选字"))
            return false
        }
        return true
    }

    func imageForOutput(detachesFromSnapshot: Bool = false) -> CGImage? {
        guard selection.isValid, !selection.isDragging, !canvas.isDrawing, commitAnnotationText() else { return nil }
        guard let image = AnnotationRenderer.composite(snapshot, selection: selection, annotations: canvas.annotations,
                                                       detachesFromSnapshot: detachesFromSnapshot) else {
            showStatus(String(localized: "无法生成截图 · 请重试"))
            return nil
        }
        return image
    }

    func copySelectedText() {
        textSelection.copySelectedText()
    }

    func copyFullText() {
        guard !canvas.isDrawing, let crop = currentOCRCrop() else { return }
        textSelection.copyFullText(in: crop.image)
    }

    func startTextSelection() {
        guard !isSelectingText, !canvas.isDrawing, commitAnnotationText(), let crop = currentOCRCrop() else { return }
        canvas.tool = nil
        NSCursor.arrow.set()

        // Match the displayed overlay to the outward-rounded crop without moving the selection.
        let sx = bounds.width / CGFloat(snapshot.width)
        let sy = bounds.height / CGFloat(snapshot.height)
        let pixels = crop.pixels
        textSelection.frame = CGRect(x: pixels.minX * sx, y: pixels.minY * sy,
                                     width: pixels.width * sx, height: pixels.height * sy)
        textSelection.start(in: crop.image)
        needsDisplay = true
    }

    func stopTextSelection() {
        textSelection.stop()
        showSelectionStatus()
        refreshCursor()
        needsDisplay = true
    }

    func cancelOCR() {
        textSelection.cancelRequests()
    }

    private func currentOCRCrop() -> (pixels: CGRect, image: CGImage)? {
        guard !selection.isDragging, let pixels = selection.pixelRect(in: snapshot) else { return nil }
        if let ocrCrop, ocrCrop.pixels == pixels { return ocrCrop }
        guard let image = snapshot.cropping(to: pixels) else {
            showStatus(String(localized: "无法裁剪该选区 · 请重新框选"))
            return nil
        }
        let crop = (pixels, image)
        ocrCrop = crop
        return crop
    }

    private func drawDimensions(width: Int, height: Int) {
        let label = NSAttributedString(string: "\(width) × \(height) px", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: InterfaceStyle.onPrimary
        ])
        let size = label.size()
        let boxSize = CGSize(width: size.width + 16, height: size.height + 8)
        let rect = selection.rect
        let inset: CGFloat = 7
        let above = rect.minY - boxSize.height - inset
        let below = rect.maxY + inset
        let x = min(rect.minX, bounds.maxX - boxSize.width)
        let aboveBox = CGRect(origin: CGPoint(x: x, y: above), size: boxSize)
        let belowBox = CGRect(x: x, y: below, width: boxSize.width, height: boxSize.height)
        let occupied = [statusSurface, toolbar].filter { !$0.isHidden }.map(\.frame)
        let y: CGFloat
        if bounds.contains(aboveBox) && !occupied.contains(where: { $0.intersects(aboveBox) }) {
            y = above
        } else if bounds.contains(belowBox) && !occupied.contains(where: { $0.intersects(belowBox) }) {
            y = below
        } else {
            y = min(rect.minY + inset, bounds.maxY - boxSize.height)
        }
        let box = CGRect(origin: CGPoint(x: x, y: y), size: boxSize)
        InterfaceStyle.primaryHover.setFill()
        NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
        label.draw(at: CGPoint(x: x + 8, y: y + 4))
    }

    private func showSelectionStatus() {
        showStatus(selection.isValid ? nil : String(localized: "拖动框选区域 · Esc 取消"))
    }

    func showStatus(_ text: String?) {
        status.stringValue = text ?? ""
        statusSurface.isHidden = text == nil
        layoutControls()
    }

    private func layoutAnnotationCanvas() {
        if canvas.frame != selection.rect { canvas.frame = selection.rect }
        canvas.isHidden = isSelectingText || !selection.isValid
    }

    private func layoutControls() {
        layoutAnnotationCanvas()
        if !statusSurface.isHidden {
            status.sizeToFit()
            let width = min(status.frame.width + 24, toolbarBounds.width)
            let height = status.frame.height
            statusSurface.frame = CGRect(x: toolbarBounds.midX - width / 2, y: toolbarBounds.minY + 12,
                                         width: width, height: height + 12)
            status.frame = CGRect(x: 12, y: 6, width: max(0, width - 24), height: height)
        }

        toolbar.isHidden = !selection.isValid || selection.isDragging
        guard !toolbar.isHidden else { return }
        toolbar.update(canvas: canvas, isOCR: isSelectingText, copyingFullText: textSelection.isCopyingFullText)
        let area = toolbarBounds.insetBy(dx: 6, dy: 6)
        let size = toolbar.frame.size
        let rect = selection.rect
        let below = rect.maxY + 7
        let above = rect.minY - size.height - 7
        let y: CGFloat
        if below + size.height <= area.maxY {
            y = max(area.minY, below)
        } else if above >= area.minY {
            y = above
        } else {
            y = max(area.minY, min(rect.maxY - size.height - 7, area.maxY - size.height))
        }
        let x = max(area.minX, min(rect.maxX - size.width, area.maxX - size.width))
        toolbar.setFrameOrigin(CGPoint(x: x, y: y))
    }
}

private extension CaptureSelection.Handle {
    var cursorPosition: NSCursor.FrameResizePosition {
        switch self {
        case .topLeft: .topLeft
        case .top: .top
        case .topRight: .topRight
        case .right: .right
        case .bottomRight: .bottomRight
        case .bottom: .bottom
        case .bottomLeft: .bottomLeft
        case .left: .left
        }
    }
}
