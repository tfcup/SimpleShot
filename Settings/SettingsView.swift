import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    fileprivate enum Pane: String, CaseIterable {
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

    @Observable
    fileprivate final class Navigation {
        var pane: Pane? = .general
    }

    private struct Sidebar: View {
        @Bindable var navigation: Navigation

        var body: some View {
            List(selection: $navigation.pane) {
                ForEach(Pane.allCases, id: \.self) { pane in
                    Label(String(localized: pane.title), systemImage: pane.symbol)
                        .tag(pane)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
        }
    }

    @Bindable var settings: AppSettings
    let onShortcut: (CaptureShortcut) -> Bool
    let onRecordingChange: (Bool) -> Void
    let onMenuBarVisibilityChange: @MainActor (Bool) -> Void
    private let navigation: Navigation
    private var screenRecordingAllowed = SwiftUI.State(wrappedValue: CGPreflightScreenCaptureAccess())

    static func makeSplitView(settings: AppSettings, onShortcut: @escaping (CaptureShortcut) -> Bool,
                              onRecordingChange: @escaping (Bool) -> Void,
                              onMenuBarVisibilityChange: @escaping @MainActor (Bool) -> Void) -> NSSplitViewController {
        let navigation = Navigation()
        let sidebarHost = NSHostingController(rootView: Sidebar(navigation: navigation))
        let contentHost = NSHostingController(rootView: SettingsView(settings: settings, onShortcut: onShortcut,
                                                                     onRecordingChange: onRecordingChange,
                                                                     onMenuBarVisibilityChange: onMenuBarVisibilityChange,
                                                                     navigation: navigation))
        // AppKit sizes the panes and keeps their controls within the window's unobscured areas.
        sidebarHost.sizingOptions = []
        contentHost.sizingOptions = []
        let sidebar = NSSplitViewItem(sidebarWithViewController: sidebarHost)
        sidebar.canCollapse = false

        let content = NSSplitViewItem(viewController: contentHost)
        content.minimumThickness = 400
        content.automaticallyAdjustsSafeAreaInsets = true

        let controller = SettingsSplitViewController()
        controller.splitView.isVertical = true
        controller.splitView.dividerStyle = .thin
        controller.addSplitViewItem(sidebar)
        controller.addSplitViewItem(content)
        return controller
    }

    var body: some View {
        let pane = navigation.pane ?? .general
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(String(localized: pane.title))
                    .font(.system(size: 20, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                switch pane {
                case .general: general
                case .capture: capture
                case .annotation: annotation
                case .ocr: ocr
                case .about: about
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .tint(Color(nsColor: InterfaceStyle.primary))
        .onAppear(perform: refreshPermission)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermission()
            settings.refreshLoginItemStatus()
        }
    }

    private var general: some View {
        Group {
            settingsCard("启动与菜单栏") {
                Toggle("在菜单栏显示图标", isOn: Binding(
                    get: { settings.showsMenuBarIcon }, set: onMenuBarVisibilityChange
                ))
                Text("隐藏图标后，可以从 Finder 的「应用程序」或 Spotlight 打开 SimpleShot 进入设置。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Toggle("登录时启动", isOn: Binding(
                    get: { settings.loginItemStatus == .enabled }, set: settings.setLaunchAtLogin
                ))
                .disabled(settings.loginItemStatus == .requiresApproval)
                if settings.loginItemStatus == .requiresApproval {
                    Text("在系统设置中允许 SimpleShot 登录时启动。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("打开登录项设置", action: SMAppService.openSystemSettingsLoginItems)
                }
                if let message = settings.loginItemMessage {
                    Label(message, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red)
                }
            }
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
        settingsCard {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("SimpleShot")
                        .font(.system(size: 15, weight: .semibold))
                    Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 2) {
                        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                            GridRow {
                                Text("版本")
                                Text(version).monospacedDigit()
                            }
                        }
                        if let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                            GridRow {
                                Text("构建号")
                                Text(build).monospacedDigit()
                            }
                        }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(Color(nsColor: InterfaceStyle.secondaryText))
                }
            }
            Text("截图和文字识别在本机完成。只有主动保存时才会创建图片文件。")
                .foregroundStyle(.secondary)
            Link("在 GitHub 查看发布版本", destination: URL(string: "https://github.com/tfcup/SimpleShot/releases/latest")!)
        }
    }

    private func settingsCard<Content: View>(_ title: LocalizedStringResource? = nil,
                                             @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Text(String(localized: title))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(nsColor: InterfaceStyle.text))
                    .accessibilityAddTraits(.isHeader)
            }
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

@MainActor
private final class SettingsSplitViewController: NSSplitViewController {
    private var previousLayout: (availableWidth: CGFloat, sidebarWidth: CGFloat, preferredFraction: CGFloat)?
    private var isUpdatingDivider = false

    override func splitViewDidResizeSubviews(_ notification: Notification) {
        super.splitViewDidResizeSubviews(notification)
        let available = splitView.bounds.width - splitView.dividerThickness
        guard !isUpdatingDivider, let previousLayout, available == previousLayout.availableWidth,
              let sidebar = splitViewItems.first else { return }

        let width = sidebar.viewController.view.frame.width
        if width != previousLayout.sidebarWidth {
            self.previousLayout = (available, width, width / available)
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard !isUpdatingDivider, splitViewItems.count == 2 else { return }

        let available = splitView.bounds.width - splitView.dividerThickness
        let sidebar = splitViewItems[0]
        let detail = splitViewItems[1]
        let sidebarView = sidebar.viewController.view
        let contentLimit = available - detail.minimumThickness
        let maximum = sidebar.maximumThickness == NSSplitViewItem.unspecifiedDimension
            ? contentLimit : min(sidebar.maximumThickness, contentLimit)
        guard maximum >= sidebar.minimumThickness else { return }

        guard let previousLayout else {
            let width = sidebarView.frame.width
            self.previousLayout = (available, width, width / available)
            return
        }
        guard available != previousLayout.availableWidth else { return }

        // Keep the user's fraction even when a narrow window temporarily constrains the divider.
        let preferred = previousLayout.preferredFraction * available
        isUpdatingDivider = true
        splitView.setPosition(min(max(preferred, sidebar.minimumThickness), maximum), ofDividerAt: 0)
        isUpdatingDivider = false
        self.previousLayout = (available, sidebarView.frame.width, previousLayout.preferredFraction)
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
