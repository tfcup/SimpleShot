import AppKit

@MainActor
final class AnnotationCanvas: NSView {
    private(set) var annotations: [Annotation] = []
    private var undone: [Annotation] = []
    private var anchor: CGPoint?
    private var draft: Annotation?
    private var editor: AnnotationTextView?
    private var textFrame = CGRect.zero

    var tool: AnnotationTool? {
        didSet {
            if oldValue != tool {
                anchor = nil
                draft = nil
                needsDisplay = true
            }
        }
    }
    var style = Annotation.Style()
    var onChange: (() -> Void)?
    var isEditing: Bool { editor != nil }
    var isDrawing: Bool { anchor != nil }
    var canUndo: Bool { !annotations.isEmpty }
    var canRedo: Bool { !undone.isEmpty }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        tool == nil ? nil : super.hitTest(point)
    }

    override func draw(_ dirtyRect: NSRect) {
        dirtyRect.fill(using: .clear)
        AnnotationRenderer.draw(annotations, in: bounds)
        if let draft { AnnotationRenderer.draw([draft], in: bounds) }
    }

    override func mouseDown(with event: NSEvent) {
        guard let tool else { return }
        let point = localPoint(for: event)
        if tool == .text {
            if isEditing {
                _ = commitText()
            } else {
                beginText(at: point)
            }
        } else {
            anchor = point
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor, let tool else { return }
        draft = makeAnnotation(tool, from: anchor, to: localPoint(for: event))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let anchor, let tool else { return }
        let item = makeAnnotation(tool, from: anchor, to: localPoint(for: event))
        self.anchor = nil
        draft = nil
        if let item { append(item) }
        needsDisplay = true
    }

    func undo() {
        guard !isDrawing, let item = annotations.popLast() else { return }
        undone.append(item)
        changed()
    }

    func redo() {
        guard !isDrawing, let item = undone.popLast() else { return }
        annotations.append(item)
        changed()
    }

    func discardRedo() {
        undone.removeAll()
    }

    /// Keeps the system input method in control until marked text has been finalized.
    @discardableResult
    func commitText() -> Bool {
        guard let editor else { return true }
        guard !editor.hasMarkedText() else { return false }
        let text = editor.string
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            annotations.append(Annotation(shape: .text(frame: textFrame, string: text), style: style))
            undone.removeAll()
        }
        endTextEditing()
        return true
    }

    private func beginText(at point: CGPoint) {
        guard bounds.width >= 30, bounds.height >= style.fontSize + 4 else { return }
        let font = style.font
        let textInset = NSSize(width: 3, height: 2)
        let lineHeight = ceil(font.ascender - font.descender + font.leading) + textInset.height * 2
        let x = min(point.x, max(0, bounds.width - 110))
        let y = min(point.y, max(0, bounds.height - max(lineHeight, (style.fontSize + 4) * 2)))
        let available = CGRect(x: x, y: y, width: min(330, bounds.width - x), height: bounds.height - y)
        // Export uses the text container's origin and width, independently of the scroll viewport.
        textFrame = available.insetBy(dx: textInset.width, dy: textInset.height)

        var initialFrame = available
        initialFrame.size.height = min(lineHeight, available.height)
        let scroll = AnnotationTextScrollView(frame: initialFrame, maximumHeight: available.height)

        let editor = AnnotationTextView(frame: CGRect(origin: .zero, size: scroll.contentSize))
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.font = font
        editor.textColor = style.color.displayColor
        editor.drawsBackground = false
        editor.textContainerInset = textInset
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.heightTracksTextView = false
        editor.textContainer?.size = CGSize(width: textFrame.width, height: .greatestFiniteMagnitude)
        editor.setAccessibilityLabel(String(localized: "标注文字"))
        editor.onCommit = { [weak self] in _ = self?.commitText() }
        editor.onCancel = { [weak self] in self?.endTextEditing() }
        scroll.documentView = editor
        addSubview(scroll)
        self.editor = editor
        window?.makeFirstResponder(editor)
        onChange?()
    }

    private func endTextEditing() {
        editor?.enclosingScrollView?.removeFromSuperview()
        editor = nil
        window?.makeFirstResponder(window)
        changed()
    }

    private func localPoint(for event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: min(max(point.x, 0), bounds.maxX),
                       y: min(max(point.y, 0), bounds.maxY))
    }

    private func makeAnnotation(_ tool: AnnotationTool, from start: CGPoint, to end: CGPoint) -> Annotation? {
        switch tool {
        case .rectangle:
            let width = abs(end.x - start.x)
            let height = abs(end.y - start.y)
            guard width >= 2, height >= 2 else { return nil }
            let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: width, height: height)
            return Annotation(shape: .rectangle(rect), style: style)
        case .arrow:
            guard hypot(end.x - start.x, end.y - start.y) >= 3 else { return nil }
            return Annotation(shape: .arrow(start: start, end: end), style: style)
        case .text:
            return nil
        }
    }

    private func append(_ item: Annotation) {
        annotations.append(item)
        undone.removeAll()
        changed()
    }

    private func changed() {
        needsDisplay = true
        onChange?()
    }
}

@MainActor
private final class AnnotationTextScrollView: NSScrollView {
    let minimumHeight: CGFloat
    let maximumHeight: CGFloat
    private let outline = CAShapeLayer()

    init(frame: CGRect, maximumHeight: CGFloat) {
        minimumHeight = frame.height
        self.maximumHeight = maximumHeight
        super.init(frame: frame)
        scrollerStyle = .overlay
        hasVerticalScroller = true
        autohidesScrollers = true
        drawsBackground = false

        wantsLayer = true
        outline.fillColor = nil
        outline.lineWidth = 1
        outline.lineDashPattern = [4, 3]
        outline.zPosition = 1
        layer?.addSublayer(outline)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outline.frame = bounds
        outline.path = CGPath(rect: outline.bounds.insetBy(dx: 0.5, dy: 0.5), transform: nil)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            outline.strokeColor = InterfaceStyle.selectionOutline.cgColor
        }
        CATransaction.commit()
    }
}

@MainActor
private final class AnnotationTextView: NSTextView {
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?

    override func didChangeText() {
        super.didChangeText()
        guard let scroll = enclosingScrollView as? AnnotationTextScrollView,
              let layout = textLayoutManager, let content = layout.textContentManager else { return }

        // TextKit measures wrapped lines and marked text with the same width used during editing.
        layout.ensureLayout(for: content.documentRange)
        let textHeight = ceil(layout.usageBoundsForTextContainer.maxY + textContainerInset.height * 2)
        let height = max(scroll.minimumHeight, textHeight)
        // AppKit derives the document view's minimum size from the viewport.
        scroll.setFrameSize(NSSize(width: scroll.frame.width, height: min(height, scroll.maximumHeight)))
        setFrameSize(NSSize(width: frame.width, height: height))
        scrollRangeToVisible(selectedRange())
    }

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText() {
            let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
            if event.keyCode == 53 {
                onCancel?()
                return
            }
            if modifiers == .command && (event.keyCode == 36 || event.keyCode == 76) {
                onCommit?()
                return
            }
        }
        super.keyDown(with: event)
    }
}
