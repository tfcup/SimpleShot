import SwiftUI

struct SettingsView: View {
    private enum Pane: String, CaseIterable {
        case general, capture, annotation, ocr, about

        var title: LocalizedStringResource {
            switch self {
            case .general: "通用"
            case .capture: "截图"
            case .annotation: "标注"
            case .ocr: "文字识别"
            case .about: "关于"
            }
        }

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .capture: "viewfinder"
            case .annotation: "pencil.tip"
            case .ocr: "text.viewfinder"
            case .about: "info.circle"
            }
        }
    }

    @Bindable var settings: AppSettings
    let onShortcut: (CaptureShortcut) -> Bool
    let onRecordingChange: (Bool) -> Void
    private var page = SwiftUI.State<Pane?>(wrappedValue: .general)
    private var screenRecordingAllowed = SwiftUI.State(wrappedValue: CGPreflightScreenCaptureAccess())

    var body: some View {
        NavigationSplitView {
            List(Pane.allCases, id: \.self, selection: page.projectedValue) { pane in
                Label {
                    Text(String(localized: pane.title))
                        .foregroundStyle(Color(nsColor: InterfaceStyle.text))
                } icon: {
                    Image(systemName: pane.symbol)
                        .symbolRenderingMode(.monochrome)
                        .foregroundStyle(Color(nsColor: InterfaceStyle.secondaryText))
                }
                .font(.system(size: 14, weight: .medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .listRowSeparator(.hidden)
                .tag(pane)
            }
            .listStyle(.inset)
            .alternatingRowBackgrounds(.disabled)
            .scrollContentBackground(.hidden)
            .background(Color(nsColor: InterfaceStyle.sidebar))
            .navigationSplitViewColumnWidth(200)
        } detail: {
            let pane = page.wrappedValue ?? .general
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(String(localized: pane.title))
                        .font(.system(size: 20, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Rectangle()
                        .fill(Color(nsColor: InterfaceStyle.border))
                        .frame(height: 1)
                        .accessibilityHidden(true)
                    switch pane {
                    case .general: general
                    case .capture: capture
                    case .annotation: annotation
                    case .ocr: ocr
                    case .about: about
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(nsColor: InterfaceStyle.surface))
        }
        .tint(Color(nsColor: InterfaceStyle.primary))
        .frame(minWidth: 660, idealWidth: 768, minHeight: 420, idealHeight: 520)
        .onAppear(perform: refreshPermission)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermission()
        }
    }

    private var general: some View {
        Group {
            settingsCard("快捷键") {
                LabeledContent("截图快捷键") {
                    ShortcutRecorder(shortcut: settings.shortcut, onRecord: onShortcut, onInvalid: {
                        settings.shortcutMessage = String(localized: "请使用功能键，或带 Control、Option、Shift+Command 的组合。")
                    }, onRecordingChange: { isRecording in
                        if isRecording { settings.shortcutMessage = nil }
                        onRecordingChange(isRecording)
                    })
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: 135)
                }
                if let message = settings.shortcutMessage {
                    Label(message, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red)
                }
                Button("恢复默认快捷键") { _ = onShortcut(.defaultShortcut) }
                    .disabled(settings.shortcut == .defaultShortcut && settings.shortcutMessage == nil)
            }
            settingsCard("权限") {
                LabeledContent("屏幕录制") {
                    Text(screenRecordingAllowed.wrappedValue ? String(localized: "已授权") : String(localized: "未授权"))
                }
                Link("打开屏幕录制设置", destination: AppSettings.screenRecordingSettings)
            }
        }
    }

    private var capture: some View {
        settingsCard("选区") {
            LabeledContent("遮罩透明度") {
                HStack {
                    Slider(value: $settings.capture.shadeOpacity, in: CapturePreferences.opacityRange, step: 0.05) {
                        Text("遮罩透明度")
                    }
                    .labelsHidden()
                    .frame(minWidth: 150)
                    Text(settings.capture.shadeOpacity, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                }
            }
            Toggle("显示像素尺寸", isOn: $settings.capture.showsPixelSize)
        }
    }

    private var annotation: some View {
        settingsCard("默认样式") {
            Picker("颜色", selection: $settings.capture.annotationStyle.color) {
                ForEach(Annotation.Color.allCases, id: \.self) { color in
                    Text(String(localized: color.title)).tag(color)
                }
            }
            Picker("线宽", selection: $settings.capture.annotationStyle.lineWidth) {
                ForEach(Annotation.Style.lineWidths, id: \.self) { width in
                    Text("\(Int(width)) pt").tag(width)
                }
            }
            Picker("字号", selection: $settings.capture.annotationStyle.fontSize) {
                ForEach(Annotation.Style.fontSizes, id: \.self) { size in
                    Text("\(Int(size)) pt").tag(size)
                }
            }
        }
    }

    private var ocr: some View {
        settingsCard("文字识别") {
            Picker("识别语言", selection: $settings.capture.ocrLanguage) {
                ForEach(OCRLanguagePreference.allCases, id: \.self) { language in
                    Text(String(localized: language.title)).tag(language)
                }
            }
            Toggle("全文识别启用语言纠正", isOn: $settings.capture.correctsOCRLanguage)
            Toggle("复制文字后保留选区", isOn: $settings.capture.keepsSelectionAfterOCR)
        }
    }

    private var about: some View {
        settingsCard("SimpleShot") {
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                LabeledContent("版本", value: version)
            }
            if let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                LabeledContent("构建号", value: build)
            }
            Text("截图和文字识别在本机完成。只有主动保存时才会创建图片文件。")
                .foregroundStyle(.secondary)
            Link("在 GitHub 查看发布版本", destination: URL(string: "https://github.com/tfcup/SimpleShot/releases/latest")!)
        }
    }

    private func settingsCard<Content: View>(_ title: LocalizedStringResource,
                                             @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: title))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(nsColor: InterfaceStyle.text))
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: InterfaceStyle.sidebar),
                    in: RoundedRectangle(cornerRadius: InterfaceStyle.panelRadius))
        .labeledContentStyle(SettingsRowStyle())
        .toggleStyle(.switch)
    }

    private func refreshPermission() {
        screenRecordingAllowed.wrappedValue = CGPreflightScreenCaptureAccess()
    }
}

private struct SettingsRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label
            Spacer(minLength: 8)
            configuration.content
        }
    }
}
