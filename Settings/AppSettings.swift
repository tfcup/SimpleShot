import AppKit
import Observation
import ServiceManagement

struct CapturePreferences {
    static let opacityRange = 0.0...0.9

    var shadeOpacity = 0.45
    var showsPixelSize = true
    var annotationStyle = Annotation.Style()
    var ocrLanguage: OCRLanguagePreference = .mixed
    var correctsOCRLanguage = true
    var keepsSelectionAfterOCR = true
}

@Observable
@MainActor
final class AppSettings {
    private enum Key {
        static let shortcut = "captureShortcut"
        static let preferences = "capturePreferences"
        static let showsMenuBarIcon = "showsMenuBarIcon"
    }

    @ObservationIgnored private let defaults: UserDefaults
    private(set) var shortcut: CaptureShortcut
    var shortcutMessage: String?
    private(set) var loginItemStatus: SMAppService.Status = .notRegistered
    private(set) var loginItemMessage: String?
    var showsMenuBarIcon: Bool {
        didSet { defaults.set(showsMenuBarIcon, forKey: Key.showsMenuBarIcon) }
    }
    var capture: CapturePreferences {
        didSet {
            defaults.set([
                "shadeOpacity": capture.shadeOpacity,
                "showsPixelSize": capture.showsPixelSize,
                "color": capture.annotationStyle.color.rawValue,
                "lineWidth": Double(capture.annotationStyle.lineWidth),
                "fontSize": Double(capture.annotationStyle.fontSize),
                "ocrLanguage": capture.ocrLanguage.rawValue,
                "correctsOCRLanguage": capture.correctsOCRLanguage,
                "keepsSelectionAfterOCR": capture.keepsSelectionAfterOCR
            ], forKey: Key.preferences)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showsMenuBarIcon = defaults.object(forKey: Key.showsMenuBarIcon) as? Bool ?? true
        let savedShortcut = defaults.dictionary(forKey: Key.shortcut)
        if let code = savedShortcut?["keyCode"] as? Int,
           let mask = savedShortcut?["modifiers"] as? UInt,
           let candidate = CaptureShortcut(code: code, modifiers: NSEvent.ModifierFlags(rawValue: mask)) {
            shortcut = candidate
        } else {
            shortcut = .defaultShortcut
        }

        var values = CapturePreferences()
        let saved = defaults.dictionary(forKey: Key.preferences)
        if let opacity = saved?["shadeOpacity"] as? Double, CapturePreferences.opacityRange.contains(opacity) {
            values.shadeOpacity = opacity
        }
        values.showsPixelSize = saved?["showsPixelSize"] as? Bool ?? values.showsPixelSize
        if let color = saved?["color"] as? String, let value = Annotation.Color(rawValue: color) {
            values.annotationStyle.color = value
        }
        if let width = saved?["lineWidth"] as? Double, Annotation.Style.lineWidths.contains(CGFloat(width)) {
            values.annotationStyle.lineWidth = CGFloat(width)
        }
        if let size = saved?["fontSize"] as? Double, Annotation.Style.fontSizes.contains(CGFloat(size)) {
            values.annotationStyle.fontSize = CGFloat(size)
        }
        if let language = saved?["ocrLanguage"] as? String, let value = OCRLanguagePreference(rawValue: language) {
            values.ocrLanguage = value
        }
        values.correctsOCRLanguage = saved?["correctsOCRLanguage"] as? Bool ?? values.correctsOCRLanguage
        values.keepsSelectionAfterOCR = saved?["keepsSelectionAfterOCR"] as? Bool ?? values.keepsSelectionAfterOCR
        capture = values
    }

    /// Call only after the system has accepted the new hotkey.
    func saveRegisteredShortcut(_ shortcut: CaptureShortcut) {
        self.shortcut = shortcut
        defaults.set(["keyCode": Int(shortcut.keyCode), "modifiers": shortcut.modifiers.rawValue], forKey: Key.shortcut)
    }

    func refreshLoginItemStatus() {
        let status = SMAppService.mainApp.status
        guard loginItemStatus != status else { return }
        loginItemStatus = status
        loginItemMessage = nil
    }

    /// Reflect the system's registration state even when a change fails or needs approval.
    func setLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        loginItemMessage = nil
        defer { loginItemStatus = service.status }

        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            loginItemMessage = String(localized: "无法更改登录项 · \(error.localizedDescription)")
        }
    }

    static let screenRecordingSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
}
