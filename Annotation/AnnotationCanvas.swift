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
        let x = min(point.x, max(0, bounds.width - 110))
        let y = min(point.y, max(0, bounds.height - (style.fontSize + 4) * 2))
        textFrame = CGRect(x: x, y: y, width: min(330, bounds.width - x), height: bounds.height - y)

        let scroll = NSScrollView(frame: textFrame)
        scroll.scrollerStyle = .overlay
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor

        let editor = AnnotationTextView(frame: CGRect(origin: .zero, size: scroll.contentSize))
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.font = style.font
        editor.textColor = style.color.displayColor
        editor.backgroundColor = .textBackgroundColor
        editor.textContainerInset = .zero
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.heightTracksTextView = false
        editor.textContainer?.containerSize = CGSize(width: scroll.contentSize.width, height: .greatestFiniteMagnitude)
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
private final class AnnotationTextView: NSTextView {
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?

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
