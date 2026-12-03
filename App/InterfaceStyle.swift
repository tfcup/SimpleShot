import AppKit

@MainActor
enum InterfaceStyle {
    static let surface = color(light: 0xFFFFFF, dark: 0x27272A)
    static let sidebar = color(light: 0xF8F9FA, dark: 0x18181B)
    static let selected = color(light: 0xF1F3F5, dark: 0x3F3F46)
    static let hovered = color(light: 0xECEEF1, dark: 0x52525B)
    static let border = color(light: 0xE5E7EB, dark: 0x3F3F46)
    static let text = color(light: 0x1F2937, dark: 0xF4F4F5)
    static let secondaryText = color(light: 0x4B5563, dark: 0xD4D4D8)
    static let primary = color(light: 0x4B5563, dark: 0x52525B)
    static let primaryHover = color(light: 0x374151, dark: 0x3F3F46)
    static let onPrimary = NSColor(srgbRed: 0.98, green: 0.98, blue: 0.99, alpha: 1)
    static let selectionOutline = color(light: 0x4B5563, dark: 0xD1D5DB)

    static let controlRadius: CGFloat = 8
    static let panelRadius: CGFloat = 12
    static let windowRadius: CGFloat = 16

    private static func color(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                           green: CGFloat((value >> 8) & 0xFF) / 255,
                           blue: CGFloat(value & 0xFF) / 255, alpha: 1)
        }
    }
}

@MainActor
class InterfaceSurface: NSView {
    init(frame: CGRect = .zero, cornerRadius: CGFloat, castsShadow: Bool = false) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.borderWidth = 1
        if castsShadow {
            layer?.masksToBounds = false
            layer?.shadowColor = NSColor.black.cgColor
            layer?.shadowOffset = CGSize(width: 0, height: -3)
            layer?.shadowOpacity = 0.18
            layer?.shadowRadius = 8
        }
        updateColors()
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func layout() {
        super.layout()
        guard let layer, layer.shadowOpacity > 0 else { return }
        layer.shadowPath = CGPath(roundedRect: bounds, cornerWidth: layer.cornerRadius,
                                 cornerHeight: layer.cornerRadius, transform: nil)
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = InterfaceStyle.surface.cgColor
            layer?.borderColor = InterfaceStyle.border.cgColor
        }
    }
}
