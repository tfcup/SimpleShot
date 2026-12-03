import AppKit

enum AnnotationTool {
    case rectangle, arrow, text
}

struct Annotation {
    enum Color: String, CaseIterable {
        case red = "红色"
        case yellow = "黄色"
        case blue = "蓝色"
        case white = "白色"
        case black = "黑色"

        var title: LocalizedStringResource {
            switch self {
            case .red: "红色"
            case .yellow: "黄色"
            case .blue: "蓝色"
            case .white: "白色"
            case .black: "黑色"
            }
        }

        var displayColor: NSColor {
            switch self {
            case .red: .systemRed
            case .yellow: .systemYellow
            case .blue: .systemBlue
            case .white: .white
            case .black: .black
            }
        }
    }

    struct Style {
        static let lineWidths: [CGFloat] = [1, 2, 4, 6]
        static let fontSizes: [CGFloat] = [12, 16, 22, 30, 40]

        var color: Color = .red
        var lineWidth: CGFloat = 2
        var fontSize: CGFloat = 16

        var font: NSFont { .systemFont(ofSize: fontSize) }
    }

    enum Shape {
        case rectangle(CGRect)
        case arrow(start: CGPoint, end: CGPoint)
        case text(frame: CGRect, string: String)
    }

    let id = UUID()
    let shape: Shape
    let style: Style
}
