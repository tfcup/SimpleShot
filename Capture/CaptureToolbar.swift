import AppKit

@MainActor
final class CaptureToolbar: InterfaceSurface {
    enum Action: Int {
        case selection, rectangle, arrow, text, undo, redo, ocr, fullText, pin, save, cancel, finish, commitText
    }

    var onAction: ((Action) -> Void)?
    var onStyleChange: ((Annotation.Style) -> Void)?

    private let actions = NSStackView()
    private let options = NSStackView()
    private let color = NSPopUpButton()
    private let lineWidth = NSPopUpButton()
    private let fontSize = NSPopUpButton()
    private let status = NSTextField(labelWithString: "")
    private var buttons: [Action: CaptureToolButton] = [:]
    private let widths = Annotation.Style.lineWidths
    private let sizes = Annotation.Style.fontSizes

    init(editsPinnedImage: Bool = false) {
        super.init(cornerRadius: InterfaceStyle.panelRadius, castsShadow: true)

        actions.spacing = 4
        actions.detachesHiddenViews = true
        var items: [(Action, String?, LocalizedStringResource, String?)] = [
            (.rectangle, "rectangle", "矩形", "R"),
            (.arrow, "arrow.up.right", "箭头", "A"),
            (.text, nil, "添加文字", "T"),
            (.undo, "arrow.uturn.backward", "撤销", "⌘Z"),
            (.redo, "arrow.uturn.forward", "重做", "⇧⌘Z"),
            (.ocr, "text.viewfinder", "文字识别", "O")
        ]
        if !editsPinnedImage {
            items.insert((.selection, "cursorarrow", "选区", "V"), at: 0)
            items.append((.pin, "pin", "钉在桌面", nil))
        }
        items.append((.save, "square.and.arrow.down", "保存 PNG", "⌘S"))
        if editsPinnedImage {
            items += [(.cancel, "xmark", "取消编辑", "Esc"), (.finish, "checkmark", "应用修改", "Enter")]
        } else {
            items += [(.cancel, "xmark", "取消截图", "Esc"), (.finish, "checkmark", "复制截图", "Enter")]
        }
        let primaryAction: Action = editsPinnedImage ? .finish : .save
        for (action, symbol, title, hint) in items {
            if action == .ocr || action == .save {
                let divider = NSBox()
                divider.boxType = .custom
                divider.borderWidth = 0
                divider.titlePosition = .noTitle
                divider.contentViewMargins = .zero
                divider.fillColor = InterfaceStyle.border
                divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
                divider.heightAnchor.constraint(equalToConstant: 20).isActive = true
                actions.addArrangedSubview(divider)
            }
            let button = makeButton(action, symbol: symbol, title: title, hint: hint, prominent: action == primaryAction)
            if button.image != nil {
                let iconButtonSize: CGFloat = 26
                button.imageScaling = .scaleNone
                button.widthAnchor.constraint(equalToConstant: iconButtonSize).isActive = true
                button.heightAnchor.constraint(equalToConstant: iconButtonSize).isActive = true
            } else {
                button.widthAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
                button.heightAnchor.constraint(equalToConstant: 36).isActive = true
            }
            actions.addArrangedSubview(button)
        }

        options.spacing = 4
        options.detachesHiddenViews = true
        for item in Annotation.Color.allCases { color.addItem(withTitle: String(localized: item.title)) }
        configure(color, name: "标注颜色")
        lineWidth.addItems(withTitles: widths.map { "\(Int($0)) pt" })
        lineWidth.selectItem(at: 1)
        configure(lineWidth, name: "线宽")
        fontSize.addItems(withTitles: sizes.map { "\(Int($0)) pt" })
        fontSize.selectItem(at: 1)
        configure(fontSize, name: "字号")

        [color, lineWidth, fontSize].forEach { options.addArrangedSubview($0) }
        options.addArrangedSubview(makeButton(.fullText, symbol: nil, title: "复制全文", hint: "⇧C"))
        let commitText = makeButton(.commitText, symbol: nil, title: "完成文字", hint: "⌘Enter")
        options.addArrangedSubview(commitText)

        addSubview(actions)
        addSubview(options)
        status.isHidden = true
        if editsPinnedImage {
            status.font = .systemFont(ofSize: 12)
            status.textColor = InterfaceStyle.secondaryText
            addSubview(status)
        }
    }

    required init?(coder: NSCoder) { nil }

    func setStatus(_ message: String?) {
        status.stringValue = message ?? ""
        status.isHidden = message == nil
    }

    func applyInitialStyle(_ style: Annotation.Style) {
        color.selectItem(at: Annotation.Color.allCases.firstIndex(of: style.color) ?? 0)
        lineWidth.selectItem(at: widths.firstIndex(of: style.lineWidth) ?? 1)
        fontSize.selectItem(at: sizes.firstIndex(of: style.fontSize) ?? 1)
    }

    func update(canvas: AnnotationCanvas, isOCR: Bool = false, copyingFullText: Bool = false) {
        let editing = canvas.isEditing
        let tool = canvas.tool
        let selectionLocked = canvas.canUndo
        buttons[.selection]?.toolTip = selectionLocked ? String(localized: "选区已锁定，撤销全部标注后可调整") : String(localized: "选区 (V)")
        buttons[.selection]?.state = tool == nil && !isOCR ? .on : .off
        buttons[.rectangle]?.state = tool == .rectangle ? .on : .off
        buttons[.arrow]?.state = tool == .arrow ? .on : .off
        buttons[.text]?.state = tool == .text ? .on : .off
        buttons[.ocr]?.state = isOCR ? .on : .off
        buttons[.undo]?.isEnabled = canvas.canUndo && !editing && !isOCR
        buttons[.redo]?.isEnabled = canvas.canRedo && !editing && !isOCR
        buttons[.fullText]?.isHidden = !isOCR
        buttons[.fullText]?.isEnabled = !copyingFullText
        buttons[.fullText]?.title = copyingFullText ? String(localized: "识别中…") : String(localized: "复制全文")
        buttons[.commitText]?.isHidden = !editing
        color.isHidden = tool == nil || editing
        lineWidth.isHidden = color.isHidden || tool == .text
        fontSize.isHidden = color.isHidden || tool != .text

        options.isHidden = color.isHidden && !isOCR && !editing
        layoutRows()
    }

    private func layoutRows() {
        let rows: [NSView] = [options, actions, status]
        let visibleRows = rows.filter { !$0.isHidden }.map { (view: $0, size: $0.fittingSize) }
        let rowSpacing: CGFloat = 4
        let inset: CGFloat = 4
        let width = visibleRows.map { $0.size.width }.max() ?? 0
        let height = visibleRows.reduce(0) { $0 + $1.size.height }
            + CGFloat(visibleRows.count - 1) * rowSpacing
        setFrameSize(CGSize(width: width + inset * 2, height: height + inset * 2))

        // Lay out from the bottom so every row shares the same right edge after its contents change.
        let rightEdge = bounds.maxX - inset
        var y = inset
        for row in visibleRows {
            row.view.frame = CGRect(origin: CGPoint(x: rightEdge - row.size.width, y: y), size: row.size)
            y += row.size.height + rowSpacing
        }
    }

    private func makeButton(_ action: Action, symbol: String?, title resource: LocalizedStringResource,
                            hint: String?, prominent: Bool = false) -> CaptureToolButton {
        let title = String(localized: resource)
        let button = CaptureToolButton()
        if action == .text {
            button.image = addTextIcon()
            button.imagePosition = .imageOnly
        } else if let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            button.image = image.withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
            button.imagePosition = .imageOnly
        } else {
            button.title = title
            button.font = .systemFont(ofSize: 12, weight: .medium)
        }
        button.target = self
        button.action = #selector(performAction(_:))
        button.tag = action.rawValue
        button.isBordered = false
        button.isProminent = prominent
        button.contentTintColor = prominent ? InterfaceStyle.onPrimary : InterfaceStyle.secondaryText
        button.refusesFirstResponder = true
        button.toolTip = hint.map { "\(title) (\($0))" } ?? title
        button.setAccessibilityLabel(title)
        if [.selection, .rectangle, .arrow, .text, .ocr].contains(action) {
            button.setButtonType(.toggle)
        }
        buttons[action] = button
        return button
    }

    private func addTextIcon() -> NSImage {
        // Draw the design's two T shapes directly so the glyph is identical in every language.
        let icon = NSImage(size: CGSize(width: 16, height: 16), flipped: true) { _ in
            NSColor.black.setFill()
            CGRect(x: 1, y: 3, width: 10, height: 2).fill()
            CGRect(x: 5, y: 5, width: 2, height: 8).fill()
            CGRect(x: 9, y: 6, width: 6, height: 2).fill()
            CGRect(x: 11, y: 8, width: 2, height: 5).fill()
            return true
        }
        icon.isTemplate = true
        return icon
    }

    private func configure(_ popup: NSPopUpButton, name resource: LocalizedStringResource) {
        let name = String(localized: resource)
        popup.target = self
        popup.action = #selector(changeStyle)
        popup.refusesFirstResponder = true
        popup.toolTip = name
        popup.setAccessibilityLabel(name)
        popup.bezelStyle = .rounded
    }

    @objc private func performAction(_ sender: NSButton) {
        guard let action = Action(rawValue: sender.tag) else { return }
        onAction?(action)
    }

    @objc private func changeStyle() {
        let style = Annotation.Style(color: Annotation.Color.allCases[color.indexOfSelectedItem],
                                     lineWidth: widths[lineWidth.indexOfSelectedItem],
                                     fontSize: sizes[fontSize.indexOfSelectedItem])
        onStyleChange?(style)
    }
}

@MainActor
private final class CaptureToolButton: NSButton {
    var isProminent = false
    private var isHovered = false
    private var hoverArea: NSTrackingArea?

    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if isEnabled {
            let fill: NSColor?
            if isProminent {
                fill = isHovered || isHighlighted ? InterfaceStyle.primaryHover : InterfaceStyle.primary
            } else if isHovered || isHighlighted {
                fill = InterfaceStyle.hovered
            } else {
                fill = state == .on ? InterfaceStyle.selected : nil
            }
            if let fill {
                fill.setFill()
                NSBezierPath(roundedRect: bounds, xRadius: InterfaceStyle.controlRadius,
                             yRadius: InterfaceStyle.controlRadius).fill()
            }
        }
        super.draw(dirtyRect)
    }
}
