import AppKit
import ScreenCaptureKit

struct CaptureScreen: Equatable, Sendable {
    let id: CGDirectDisplayID
    let frame: CGRect
    let visibleFrame: CGRect
    let backingScale: CGFloat
    let rotation: Double

    @MainActor
    static func current() -> [CaptureScreen] {
        NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            return CaptureScreen(id: id.uint32Value, frame: screen.frame, visibleFrame: screen.visibleFrame,
                                 backingScale: screen.backingScaleFactor, rotation: CGDisplayRotation(id.uint32Value))
        }.sorted { $0.id < $1.id }
    }

    // Menu bar or Dock visibility can change without invalidating the display coordinates.
    static func sameLayout(_ first: [CaptureScreen], _ second: [CaptureScreen]) -> Bool {
        first.count == second.count && zip(first, second).allSatisfy { lhs, rhs in
            lhs.id == rhs.id && lhs.frame == rhs.frame && lhs.backingScale == rhs.backingScale
                && lhs.rotation == rhs.rotation
        }
    }
}

struct DisplaySnapshot: Sendable {
    let screen: CaptureScreen
    let image: CGImage
}

@MainActor
enum CaptureService {
    private enum CaptureError: LocalizedError {
        case unavailableDisplay
        case missingImage

        var errorDescription: String? {
            switch self {
            case .unavailableDisplay: String(localized: "显示器已不可用，请重新截图。")
            case .missingImage: String(localized: "系统没有返回屏幕图像。")
            }
        }
    }

    @MainActor
    private final class DisplaySource {
        private let displays: [SCDisplay]

        init(_ displays: [SCDisplay]) { self.displays = displays }

        func capture(_ screen: CaptureScreen) async throws -> DisplaySnapshot {
            guard let display = displays.first(where: { $0.displayID == screen.id }) else {
                throw CaptureError.unavailableDisplay
            }
            guard let image = try await CaptureService.snapshot(display) else { throw CaptureError.missingImage }
            return DisplaySnapshot(screen: screen, image: image)
        }
    }

    static func snapshots(for screens: [CaptureScreen]) async throws -> [DisplaySnapshot] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let source = DisplaySource(content.displays)
        var snapshots: [DisplaySnapshot] = []

        // Limit simultaneous captures and finish all snapshots before presenting any overlay.
        for start in stride(from: 0, to: screens.count, by: 2) {
            try Task.checkCancellation()
            let batch = screens[start..<min(start + 2, screens.count)]
            try await withThrowingTaskGroup(of: DisplaySnapshot.self) { group in
                for screen in batch {
                    group.addTask { try await source.capture(screen) }
                }
                for try await snapshot in group { snapshots.append(snapshot) }
            }
        }
        return snapshots
    }

    /// Captures a static SDR image at the display's backing resolution.
    static func snapshot(_ display: SCDisplay) async throws -> CGImage? {
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let configuration = SCScreenshotConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        configuration.width = Int((filter.contentRect.width * scale).rounded())
        configuration.height = Int((filter.contentRect.height * scale).rounded())
        configuration.showsCursor = false
        // ScreenCaptureKit ignores window framing by default, including popover shadows.
        configuration.ignoreShadows = false
        configuration.displayIntent = .local

        let result = try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: configuration)
        return result.sdrImage
    }
}
