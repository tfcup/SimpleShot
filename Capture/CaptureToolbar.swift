import AppKit

@MainActor
final class CaptureToolbar: NSVisualEffectView {
    enum Action: Int {
        case selection, rectangle, arrow, text, undo, redo, ocr, fullText, pin, save, cancel, finish, commitText
    }

    var onAction: ((Action) -> Void)?
    var onStyleChange: ((Annotation.Style) -> Void)?

    private let stack = NSStackView()
    private let color = NSPopUpButton()
    private let lineWidth = NSPopUpButton()
    private let fontSize = NSPopUpButton()
    private var buttons: [Action: NSButton] = [:]
    private let widths = Annotation.Style.lineWidths
    private let sizes = Annotation.Style.fontSizes

    init(editsPinnedImage: Bool = false) {
        super.init(frame: .zero)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true

        let actions = NSStackView()
        actions.spacing = 3
        actions.detachesHiddenViews = true
        var items: [(Action, String, LocalizedStringResource, String?)] = [
            (.rectangle, "rectangle", "矩形", "R"),
            (.arrow, "arrow.up.right", "箭头", "A"),
            (.text, "textformat", "文字", "T"),
            (.undo, "arrow.uturn.backward", "撤销", "⌘Z"),
            (.redo, "arrow.uturn.forward", "重做", "⇧⌘Z")
        ]
        if editsPinnedImage {
            items += [(.cancel, "xmark", "取消编辑", "Esc"), (.finish, "checkmark", "应用修改", "Enter")]
        } else {
            items.insert((.selection, "cursorarrow", "选区", "V"), at: 0)
            items += [
                (.ocr, "text.viewfinder", "文字识别", "O"),
                (.pin, "pin", "钉在桌面", nil),
                (.save, "square.and.arrow.down", "保存 PNG", "⌘S"),
                (.cancel, "xmark", "取消截图", "Esc"),
                (.finish, "checkmark", "复制截图", "Enter")
            ]
        }
        for (action, symbol, title, hint) in items {
            let button = makeButton(action, symbol: symbol, title: title, hint: hint)
            button.widthAnchor.constraint(equalToConstant: 28).isActive = true
            actions.addArrangedSubview(button)
        }

        let options = NSStackView()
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
        if !editsPinnedImage {
            options.addArrangedSubview(makeButton(.fullText, symbol: nil, title: "复制全文", hint: "⇧C"))
        }
        let commitText = makeButton(.commitText, symbol: nil, title: "完成文字", hint: "⌘Enter")
        options.addArrangedSubview(commitText)

        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 5, left: 6, bottom: 5, right: 6)
        stack.detachesHiddenViews = true
        stack.addArrangedSubview(actions)
        stack.addArrangedSubview(options)
        addSubview(stack)
    }

    required init?(coder: NSCoder) { nil }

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

        if let options = stack.arrangedSubviews.last as? NSStackView {
            options.isHidden = color.isHidden && !isOCR && !editing
        }
        let size = stack.fittingSize
        setFrameSize(size)
        stack.frame = CGRect(origin: .zero, size: size)
    }

    private func makeButton(_ action: Action, symbol: String?, title resource: LocalizedStringResource, hint: String?) -> NSButton {
        let title = String(localized: resource)
        let button: NSButton
        if let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            button = NSButton(image: image, target: self, action: #selector(performAction(_:)))
        } else {
            button = NSButton(title: title, target: self, action: #selector(performAction(_:)))
        }
        button.tag = action.rawValue
        button.bezelStyle = .texturedRounded
        button.refusesFirstResponder = true
        button.toolTip = hint.map { "\(title) (\($0))" } ?? title
        button.setAccessibilityLabel(title)
        if [.selection, .rectangle, .arrow, .text, .ocr].contains(action) {
            button.setButtonType(.toggle)
        }
        buttons[action] = button
        return button
    }

    private func configure(_ popup: NSPopUpButton, name resource: LocalizedStringResource) {
        let name = String(localized: resource)
        popup.target = self
        popup.action = #selector(changeStyle)
        popup.refusesFirstResponder = true
        popup.toolTip = name
        popup.setAccessibilityLabel(name)
        popup.bezelStyle = .texturedRounded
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
