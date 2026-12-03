import AppKit
import ImageIO
import UniformTypeIdentifiers

@MainActor
enum ImageExporter {
    private enum ExportError: LocalizedError {
        case invalidPNG

        var errorDescription: String? { String(localized: "无法编码 PNG 图片。") }
    }

    /// Encodes the image in memory before replacing the pasteboard contents.
    static func copy(_ image: CGImage, to pasteboard: NSPasteboard) -> Bool {
        guard let png = try? pngData(for: image) else { return false }
        let item = NSPasteboardItem()
        guard item.setData(png, forType: .png) else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }

    static func save(_ image: CGImage, to url: URL) throws {
        try pngData(for: image).write(to: url, options: .atomic)
    }

    static func makeSavePanel() -> NSSavePanel {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "'Screenshot_'yyyy-MM-dd_HH-mm-ss'.png'"
        panel.nameFieldStringValue = formatter.string(from: .now)
        return panel
    }

    private static func pngData(for image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw ExportError.invalidPNG
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw ExportError.invalidPNG }
        return data as Data
    }
}
