import AppKit
import CoreServices
import OSLog

@main
@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private enum MenuAction {
        case capture, settings
    }

    static func main() {
        let application = NSApplication.shared
        let controller = AppController()
        application.delegate = controller
        withExtendedLifetime(controller) { application.run() }
    }

    let settings = AppSettings()
    private lazy var settingsWindowController: NSWindowController = {
        let splitView = SettingsView.makeSplitView(settings: settings, onShortcut: { [weak self] shortcut in
            self?.registerShortcut(shortcut) ?? false
        }, onRecordingChange: { [weak self] recording in
            self?.setShortcutRecording(recording)
        }, onMenuBarVisibilityChange: { [weak self] visible in
            self?.setMenuBarIconVisibility(visible)
        })
        let initialSize = NSSize(width: 720, height: 540)
        let window = SettingsWindow(contentRect: NSRect(origin: .zero, size: initialSize),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                    backing: .buffered, defer: false)
        window.contentViewController = splitView
        window.title = "SimpleShot"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 600, height: 400)
        // Installing the split controller can resize the window to its preferred frame.
        window.setContentSize(initialSize)
        window.center()
        return NSWindowController(window: window)
    }()
    private var statusItem: NSStatusItem?
    private var isStatusMenuOpen = false
    private var pendingMenuAction: MenuAction?
    private weak var settingsAwaitingActivation: NSWindow?
    private let hotkey = HotkeyManager()
    private let signposter = OSSignposter(subsystem: "local.personal.simpleshot", category: "Capture")
    private var captureTask: Task<Void, Never>?
    private var windows: [CaptureWindow] = []
    private var pinnedPanels: [PinnedCapturePanel] = []
    private var sessionScreens: [CaptureScreen] = []
    private var previousApp: NSRunningApplication?
    private var isRecordingShortcut = false
    private var requestedPermission = false
    private var isPresentingPermission = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        installStatusMenu()
        _ = registerShortcut(settings.shortcut)
        guard !settings.showsMenuBarIcon else { return }

        // Read the login marker while AppKit is handling the launch Apple event.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let launchReason = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
        let launchedAtLogin = event?.eventID == AEEventID(kAEOpenApplication)
            && launchReason == OSType(keyAELaunchedAsLogInItem)
        if !launchedAtLogin { showSettings() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !settings.showsMenuBarIcon else { return true }
        showSettings()
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        let window = settingsAwaitingActivation
        settingsAwaitingActivation = nil
        if let window, window.isVisible, !window.isMiniaturized {
            window.makeKeyAndOrderFront(nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkey.unregister()
        captureTask?.cancel()
        finishCapture()
        for panel in pinnedPanels { panel.close() }
    }

    private func installStatusMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let icon = NSApp.applicationIconImage.copy() as? NSImage {
            icon.size = NSSize(width: 20, height: 20)
            icon.isTemplate = false
            icon.accessibilityDescription = "SimpleShot"
            item.button?.image = icon
        }

        let menu = NSMenu()
        menu.delegate = self
        let capture = NSMenuItem(title: String(localized: "截图"), action: #selector(captureFromMenu), keyEquivalent: "")
        capture.target = self
        menu.addItem(capture)
        let settingsItem = NSMenuItem(title: String(localized: "设置…"), action: #selector(settingsFromMenu), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: String(localized: "退出 SimpleShot"), action: #selector(NSApplication.terminate(_:)),
                              keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
        item.menu = menu
        statusItem = item
        item.isVisible = settings.showsMenuBarIcon
    }

    private func setMenuBarIconVisibility(_ visible: Bool) {
        settings.showsMenuBarIcon = visible
        statusItem?.isVisible = visible
    }

    func menuWillOpen(_ menu: NSMenu) {
        isStatusMenuOpen = true
    }

    func menuDidClose(_ menu: NSMenu) {
        isStatusMenuOpen = false
        if let action = pendingMenuAction {
            pendingMenuAction = nil
            runMenuAction(action)
        }
    }

    @objc private func captureFromMenu() { runMenuAction(.capture) }
    @objc private func settingsFromMenu() { runMenuAction(.settings) }

    private func runMenuAction(_ action: MenuAction) {
        if isStatusMenuOpen {
            pendingMenuAction = action
            return
        }
        // Leave the native menu callback before requesting a different window or cursor.
        Task { @MainActor in
            switch action {
            case .capture: startCapture()
            case .settings: showSettings()
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? PinnedCapturePanel else { return }
        pinnedPanels.removeAll { $0 === panel }
    }

    func windowDidMove(_ notification: Notification) {
        (notification.object as? PinnedCapturePanel)?.positionEditingToolbar()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        guard !sessionScreens.isEmpty, !CaptureScreen.sameLayout(sessionScreens, CaptureScreen.current()) else { return }
        captureTask?.cancel()
        finishCapture()
    }

    @discardableResult
    func registerShortcut(_ shortcut: CaptureShortcut) -> Bool {
        let status = hotkey.register(shortcut) { [weak self] in self?.startCapture() }
        guard status == noErr else {
            settings.shortcutMessage = HotkeyManager.failureMessage(status)
            return false
        }
        if settings.shortcut != shortcut { settings.saveRegisteredShortcut(shortcut) }
        settings.shortcutMessage = nil
        return true
    }

    func setShortcutRecording(_ recording: Bool) {
        isRecordingShortcut = recording
    }

    private func showSettings() {
        guard let window = settingsWindowController.window else { return }
        settings.refreshLoginItemStatus()
        if window.isMiniaturized { window.deminiaturize(nil) }
        if !NSApp.isActive {
            settingsAwaitingActivation = window
            window.orderFrontRegardless()
            // Opening Settings from the status menu is an explicit request for keyboard focus.
            NSApp.activate(ignoringOtherApps: true)
        }
        window.makeKeyAndOrderFront(nil)
    }

    func startCapture() {
        guard !isRecordingShortcut, !isPresentingPermission, captureTask == nil, windows.isEmpty else { return }
        guard CGPreflightScreenCaptureAccess() else {
            requestCapturePermission()
            return
        }

        let screens = CaptureScreen.current()
        guard !screens.isEmpty else {
            showAlert(String(localized: "无法截图"), detail: String(localized: "未找到可用的显示器。"))
            return
        }
        let frontmost = NSWorkspace.shared.frontmostApplication
        sessionScreens = screens
        let interval = signposter.beginInterval("Capture to overlay")
        captureTask = Task { [self] in
            defer {
                captureTask = nil
                if windows.isEmpty { sessionScreens = [] }
                signposter.endInterval("Capture to overlay", interval)
            }
            do {
                let snapshots = try await CaptureService.snapshots(for: screens)
                try Task.checkCancellation()
                let current = CaptureScreen.current()
                guard CaptureScreen.sameLayout(screens, current) else { return }
                presentCapture(snapshots, currentScreens: current, previousApp: frontmost)
            } catch {
                if !Task.isCancelled {
                    showAlert(String(localized: "无法截图"), detail: error.localizedDescription)
                }
            }
        }
    }

    private func presentCapture(_ snapshots: [DisplaySnapshot], currentScreens: [CaptureScreen],
                                previousApp: NSRunningApplication?) {
        self.previousApp = previousApp
        windows = snapshots.map { snapshot in
            let screen = currentScreens.first { $0.id == snapshot.screen.id } ?? snapshot.screen
            let overlay = CaptureWindow(screenFrame: screen.frame, snapshot: snapshot.image,
                                        visibleScreenFrame: screen.visibleFrame, preferences: settings.capture)
            overlay.onFinish = { [weak self] in self?.finishCapture() }
            overlay.onSelectionStarted = { [weak self, weak overlay] in
                if let overlay { self?.lockCapture(to: overlay) }
            }
            overlay.onPin = { [weak self] image, frame in self?.pinCapture(image, in: frame) }
            return overlay
        }

        settingsAwaitingActivation = nil
        let pointer = NSEvent.mouseLocation
        let preferred = windows.first { $0.frame.contains(pointer) } ?? windows.first
        for window in windows where window !== preferred { window.orderFrontRegardless() }
        preferred?.beginInteraction()
    }

    private func lockCapture(to active: CaptureWindow) {
        guard windows.count > 1 else { return }
        let others = windows.filter { $0 !== active }
        windows = [active]
        others.forEach { $0.dismissCapture() }
        if !active.isKeyWindow { active.makeKey() }
    }

    private func pinCapture(_ image: CGImage, in frame: CGRect) {
        finishCapture(restoreFocus: false)
        let panel = PinnedCapturePanel(image: image, frame: frame, preferences: settings.capture)
        panel.delegate = self
        pinnedPanels.append(panel)
        panel.makeKeyAndOrderFront(nil)
    }

    private func finishCapture(restoreFocus: Bool = true) {
        guard !windows.isEmpty else { return }
        let dismissed = windows
        windows = []
        sessionScreens = []
        dismissed.forEach { $0.dismissCapture() }
        if restoreFocus, NSApp.isActive, let previousApp,
           previousApp.processIdentifier != NSRunningApplication.current.processIdentifier {
            NSApp.yieldActivation(to: previousApp)
            _ = previousApp.activate()
        }
        previousApp = nil
    }

    private func requestCapturePermission() {
        isPresentingPermission = true
        defer { isPresentingPermission = false }
        NSApp.activate()

        let alert = NSAlert()
        alert.messageText = String(localized: "需要屏幕录制权限")
        if requestedPermission {
            alert.informativeText = String(localized: "请在系统设置中允许 SimpleShot 录制屏幕，然后重新启动应用。")
            alert.addButton(withTitle: String(localized: "打开屏幕录制设置"))
        } else {
            alert.informativeText = String(localized: "允许 SimpleShot 捕获屏幕以便框选。授权后请再次触发截图。")
            alert.addButton(withTitle: String(localized: "请求权限"))
        }
        alert.addButton(withTitle: String(localized: "取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if requestedPermission {
            NSWorkspace.shared.open(AppSettings.screenRecordingSettings)
        } else {
            requestedPermission = true
            _ = CGRequestScreenCaptureAccess()
        }
    }

    private func showAlert(_ title: String, detail: String) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }
}

@MainActor
private final class SettingsWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if isKeyWindow, modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
