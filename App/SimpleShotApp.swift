import AppKit
import OSLog
import SwiftUI

@main
struct SimpleShotApp: App {
    @NSApplicationDelegateAdaptor(AppController.self) private var controller

    var body: some Scene {
        MenuBarExtra("SimpleShot", systemImage: "viewfinder") {
            CaptureMenu(controller: controller)
        }
        Settings {
            SettingsView(settings: controller.settings, onShortcut: controller.registerShortcut,
                         onRecordingChange: controller.setShortcutRecording)
        }
    }
}

private struct CaptureMenu: View {
    let controller: AppController
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("截图") { controller.startCapture() }
        Button("设置…") {
            NSApp.activate()
            openSettings()
        }
        .keyboardShortcut(",")
        Divider()
        Button("退出 SimpleShot") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let settings = AppSettings()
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
        _ = registerShortcut(settings.shortcut)
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkey.unregister()
        captureTask?.cancel()
        finishCapture()
        for panel in pinnedPanels { panel.close() }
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
        let pointer = NSEvent.mouseLocation
        let preferredDisplay = screens.first { $0.frame.contains(pointer) }?.id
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
                presentCapture(snapshots, currentScreens: current, preferredDisplay: preferredDisplay, previousApp: frontmost)
            } catch {
                if !Task.isCancelled {
                    showAlert(String(localized: "无法截图"), detail: error.localizedDescription)
                }
            }
        }
    }

    private func presentCapture(_ snapshots: [DisplaySnapshot], currentScreens: [CaptureScreen],
                                preferredDisplay: CGDirectDisplayID?, previousApp: NSRunningApplication?) {
        self.previousApp = previousApp
        var preferred: CaptureWindow?
        windows = snapshots.map { snapshot in
            let screen = currentScreens.first { $0.id == snapshot.screen.id } ?? snapshot.screen
            let overlay = CaptureWindow(screenFrame: screen.frame, snapshot: snapshot.image,
                                        visibleScreenFrame: screen.visibleFrame, preferences: settings.capture)
            overlay.onFinish = { [weak self] in self?.finishCapture() }
            overlay.onSelectionStarted = { [weak self, weak overlay] in
                if let overlay { self?.lockCapture(to: overlay) }
            }
            overlay.onPin = { [weak self] image, frame in self?.pinCapture(image, in: frame) }
            if snapshot.screen.id == preferredDisplay { preferred = overlay }
            return overlay
        }

        NSApp.activate()
        for window in windows { window.orderFrontRegardless() }
        (preferred ?? windows.first)?.makeKeyAndOrderFront(nil)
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
        if restoreFocus, let previousApp, previousApp.processIdentifier != NSRunningApplication.current.processIdentifier {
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
