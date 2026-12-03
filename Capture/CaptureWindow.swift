import AppKit
import UniformTypeIdentifiers
import VisionKit

@MainActor
final class CaptureWindow: NSWindow {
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
        super.init(contentRect: screenFrame, styleMask: [.borderless], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        level = .popUpMenu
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
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "'Screenshot_'yyyy-MM-dd_HH-mm-ss'.png'"
        panel.nameFieldStringValue = formatter.string(from: .now)

        let restoreOCR = surface.isSelectingText
        if restoreOCR { surface.stopTextSelection() } else { surface.cancelOCR() }
        savePanel = panel
        // Hide the floating overlay so it cannot cover the system save panel.
        orderOut(nil)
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
            self.makeKeyAndOrderFront(nil)
            if restoreOCR { self.surface.startTextSelection() }
            if let errorMessage { self.surface.showStatus(errorMessage) }
        }
    }
}

@MainActor
private final class CaptureSurface: NSView {
    private struct OCRCrop {
        let pixels: CGRect
        let image: CGImage
        var liveText: ImageAnalysis?
        var fullText: OCRService.RecognizedText?
    }

    private let snapshot: CGImage
    private let selectedImage = NSImageView()
    private let liveText = ImageAnalysisOverlayView()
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
    private var ocrCrop: OCRCrop?
    private var ocrRevision = 0
    private var liveTextTask: Task<Void, Never>?
    private var fullTextTask: Task<Void, Never>?
    private var hasFullTextFeedback = false
    private var cursorTracking: NSTrackingArea?

    private(set) var isSelectingText = false
    var isEditingText: Bool { canvas.isEditing }
    var selectionRectInWindow: CGRect { convert(selection.rect, to: nil) }
    private var canAdjustSelection: Bool { !isSelectingText && canvas.tool == nil && !canvas.canUndo }
    override var isFlipped: Bool { true }

    init(frame: CGRect, snapshot: CGImage, toolbarBounds: CGRect, preferences: CapturePreferences) {
        self.snapshot = snapshot
        self.toolbarBounds = toolbarBounds
        self.preferences = preferences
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

        selectedImage.imageScaling = .scaleAxesIndependently
        selectedImage.isHidden = true
        addSubview(selectedImage)

        // Let VisionKit track the image view's exact content rect and handle mouse selection.
        liveText.trackingImageView = selectedImage
        liveText.preferredInteractionTypes = .textSelection
        liveText.isHidden = true
        selectedImage.addSubview(liveText)

        status.font = .systemFont(ofSize: 14, weight: .medium)
        status.textColor = .white
        status.backgroundColor = .black.withAlphaComponent(0.8)
        status.drawsBackground = true
        status.alignment = .center
        addSubview(status)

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
        let rect = isSelectingText ? selectedImage.frame : selection.rect
        let shade = NSBezierPath(rect: bounds)
        if !rect.isEmpty { shade.appendRect(rect) }
        shade.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(preferences.shadeOpacity).setFill()
        shade.fill()

        guard !isSelectingText, let pixels = selection.pixelRect(in: snapshot) else { return }
        NSColor.white.setStroke()
        NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5)).stroke()
        if canAdjustSelection && !selection.isDragging {
            for handle in CaptureSelection.Handle.allCases {
                let center = handle.center(in: rect)
                let dot = NSBezierPath(ovalIn: CGRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6))
                NSColor.white.setFill()
                dot.fill()
                NSColor.black.withAlphaComponent(0.75).setStroke()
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
        return target === status ? self : target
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
        if ocrCrop?.pixels != selection.pixelRect(in: snapshot) { ocrCrop = nil }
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
        if let window { updateCursor(at: convert(window.mouseLocationOutsideOfEventStream, from: nil)) }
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
        let text = liveText.selectedText
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showStatus(String(localized: "请先拖选文字，或点击「复制全文」"))
            return
        }
        cancelFullText()
        writeText(text, success: String(localized: "已复制所选文字 · 可以继续选字"))
    }

    func copyFullText() {
        guard !canvas.isDrawing, fullTextTask == nil, let crop = currentOCRCrop() else { return }
        hasFullTextFeedback = true
        if let result = crop.fullText {
            copyFullTextResult(result)
            return
        }

        let revision = ocrRevision
        let language = preferences.ocrLanguage
        let correctsLanguage = preferences.correctsOCRLanguage
        showStatus(String(localized: "正在识别全文… · Esc 可取消"))
        fullTextTask = Task { [weak self] in
            do {
                let result = try await OCRService.recognizeText(in: crop.image, language: language, usesLanguageCorrection: correctsLanguage)
                guard !Task.isCancelled, let self, ocrRevision == revision else { return }
                fullTextTask = nil
                ocrCrop?.fullText = result
                copyFullTextResult(result)
            } catch {
                guard !Task.isCancelled, let self, ocrRevision == revision else { return }
                fullTextTask = nil
                showStatus(String(localized: "全文识别失败 · 可重试"))
            }
        }
        layoutControls()
    }

    func startTextSelection() {
        guard !isSelectingText, !canvas.isDrawing, commitAnnotationText(), let crop = currentOCRCrop() else { return }
        cancelOCR()
        canvas.tool = nil
        isSelectingText = true
        NSCursor.arrow.set()
        needsDisplay = true

        // Match the displayed overlay to the outward-rounded crop without moving the selection.
        let sx = bounds.width / CGFloat(snapshot.width)
        let sy = bounds.height / CGFloat(snapshot.height)
        let pixels = crop.pixels
        selectedImage.frame = CGRect(x: pixels.minX * sx, y: pixels.minY * sy,
                                     width: pixels.width * sx, height: pixels.height * sy)
        selectedImage.image = NSImage(cgImage: crop.image, size: selectedImage.frame.size)
        selectedImage.isHidden = false
        liveText.frame = selectedImage.bounds

        guard ImageAnalyzer.isSupported else {
            showStatus(String(localized: "此 Mac 不支持原位选字 · 可以复制全文"))
            return
        }
        if let analysis = crop.liveText {
            presentLiveText(analysis)
            return
        }

        let revision = ocrRevision
        let language = preferences.ocrLanguage
        showStatus(String(localized: "正在识别文字… · Esc 返回"))
        liveTextTask = Task { [weak self] in
            do {
                let analysis = try await OCRService.analyzeLiveText(in: crop.image, language: language)
                guard !Task.isCancelled, let self, ocrRevision == revision else { return }
                liveTextTask = nil
                ocrCrop?.liveText = analysis
                presentLiveText(analysis)
            } catch {
                guard !Task.isCancelled, let self, ocrRevision == revision else { return }
                liveTextTask = nil
                if !hasFullTextFeedback { showStatus(String(localized: "原位选字失败 · 可以复制全文")) }
            }
        }
    }

    func stopTextSelection() {
        cancelOCR()
        liveText.analysis = nil
        liveText.isHidden = true
        selectedImage.isHidden = true
        selectedImage.image = nil
        isSelectingText = false
        showSelectionStatus()
        if let window { updateCursor(at: convert(window.mouseLocationOutsideOfEventStream, from: nil)) }
        needsDisplay = true
    }

    // Each surface belongs to one screenshot session. Advance its revision on selection or mode changes.
    func cancelOCR() {
        ocrRevision += 1
        liveTextTask?.cancel()
        liveTextTask = nil
        cancelFullText()
        hasFullTextFeedback = false
    }

    private func cancelFullText() {
        fullTextTask?.cancel()
        fullTextTask = nil
    }

    private func currentOCRCrop() -> OCRCrop? {
        guard !selection.isDragging, let pixels = selection.pixelRect(in: snapshot) else { return nil }
        if let ocrCrop, ocrCrop.pixels == pixels { return ocrCrop }
        guard let image = snapshot.cropping(to: pixels) else {
            showStatus(String(localized: "无法裁剪该选区 · 请重新框选"))
            return nil
        }
        let crop = OCRCrop(pixels: pixels, image: image)
        ocrCrop = crop
        return crop
    }

    private func presentLiveText(_ analysis: ImageAnalysis) {
        liveText.analysis = analysis
        liveText.isHidden = false
        liveText.setContentsRectNeedsUpdate()
        guard !hasFullTextFeedback else { return }
        showStatus(analysis.hasResults(for: .text)
            ? String(localized: "拖动选字 · ⌘C 复制文字 · Esc 返回")
            : String(localized: "未识别到可选文字 · 可以复制全文"))
    }

    private func copyFullTextResult(_ result: OCRService.RecognizedText) {
        guard !result.text.isEmpty else {
            showStatus(String(localized: "未识别到文字"))
            return
        }
        writeText(result.text, success: String(localized: "已复制全文"))
    }

    private func writeText(_ text: String, success: String) {
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .string) else {
            showStatus(String(localized: "无法复制文字 · 请重试"))
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else {
            showStatus(String(localized: "无法复制文字 · 请重试"))
            return
        }
        if preferences.keepsSelectionAfterOCR {
            showStatus(success)
        } else {
            onTextCopied?()
        }
    }

    private func drawDimensions(width: Int, height: Int) {
        let label = NSAttributedString(string: "\(width) × \(height) px", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white
        ])
        let size = label.size()
        let boxSize = CGSize(width: size.width + 12, height: size.height + 6)
        let rect = selection.rect
        let inset: CGFloat = 7
        let above = rect.minY - boxSize.height - inset
        let below = rect.maxY + inset
        let x = min(rect.minX, bounds.maxX - boxSize.width)
        let aboveBox = CGRect(origin: CGPoint(x: x, y: above), size: boxSize)
        let belowBox = CGRect(x: x, y: below, width: boxSize.width, height: boxSize.height)
        let occupied = [status, toolbar].filter { !$0.isHidden }.map(\.frame)
        let y: CGFloat
        if bounds.contains(aboveBox) && !occupied.contains(where: { $0.intersects(aboveBox) }) {
            y = above
        } else if bounds.contains(belowBox) && !occupied.contains(where: { $0.intersects(belowBox) }) {
            y = below
        } else {
            y = min(rect.minY + inset, bounds.maxY - boxSize.height)
        }
        let box = CGRect(origin: CGPoint(x: x, y: y), size: boxSize)
        NSColor.black.withAlphaComponent(0.8).setFill()
        NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        label.draw(at: CGPoint(x: x + 6, y: y + 3))
    }

    private func showSelectionStatus() {
        showStatus(selection.isValid ? nil : String(localized: "拖动框选区域 · Esc 取消"))
    }

    func showStatus(_ text: String?) {
        status.stringValue = text ?? ""
        status.isHidden = text == nil
        layoutControls()
    }

    private func layoutAnnotationCanvas() {
        if canvas.frame != selection.rect { canvas.frame = selection.rect }
        canvas.isHidden = isSelectingText || !selection.isValid
    }

    private func layoutControls() {
        layoutAnnotationCanvas()
        if !status.isHidden {
            status.sizeToFit()
            let width = min(status.frame.width + 24, toolbarBounds.width)
            status.frame = CGRect(x: toolbarBounds.midX - width / 2, y: toolbarBounds.minY + 12,
                                  width: width, height: 24)
        }

        toolbar.isHidden = !selection.isValid || selection.isDragging
        guard !toolbar.isHidden else { return }
        toolbar.update(canvas: canvas, isOCR: isSelectingText, copyingFullText: fullTextTask != nil)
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
