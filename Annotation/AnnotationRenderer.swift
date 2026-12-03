import AppKit

@MainActor
enum AnnotationRenderer {
    /// Draws in top-left, selection-local points for both the canvas and the image compositor.
    static func draw(_ annotations: [Annotation], in bounds: CGRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: bounds)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        for annotation in annotations {
            let style = annotation.style
            context.setStrokeColor(style.color.displayColor.cgColor)
            context.setLineWidth(style.lineWidth)
            switch annotation.shape {
            case let .rectangle(rect):
                context.stroke(rect)
            case let .arrow(start, end):
                drawArrow(from: start, to: end, lineWidth: style.lineWidth, in: context)
            case let .text(frame, string):
                let text = NSAttributedString(string: string, attributes: [
                    .font: style.font,
                    .foregroundColor: style.color.displayColor
                ])
                text.draw(with: frame, options: [.usesLineFragmentOrigin, .usesFontLeading])
            }
        }
    }

    /// Preserves the outward-rounded crop and maps annotation points to the same backing pixels.
    static func composite(_ snapshot: CGImage, selection: CaptureSelection, annotations: [Annotation],
                          detachesFromSnapshot: Bool = false) -> CGImage? {
        guard let pixels = selection.pixelRect(in: snapshot),
              let crop = snapshot.cropping(to: pixels) else { return nil }
        // A Core Graphics crop retains the source image. Pinned images need their own backing pixels.
        guard detachesFromSnapshot || !annotations.isEmpty else { return crop }

        let colorSpace = crop.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: crop.width, height: crop.height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))

        let sx = CGFloat(snapshot.width) / selection.bounds.width
        let sy = CGFloat(snapshot.height) / selection.bounds.height
        let x = (selection.rect.minX - selection.bounds.minX) * sx - pixels.minX
        let y = (selection.rect.minY - selection.bounds.minY) * sy - pixels.minY
        context.translateBy(x: x, y: pixels.height - y)
        context.scaleBy(x: sx, y: -sy)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw(annotations, in: CGRect(origin: .zero, size: selection.rect.size))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    private static func drawArrow(from start: CGPoint, to end: CGPoint, lineWidth: CGFloat, in context: CGContext) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0 else { return }
        let head = min(max(8, lineWidth * 4), length * 0.55)
        let ux = dx / length
        let uy = dy / length
        let base = CGPoint(x: end.x - head * ux, y: end.y - head * uy)
        let halfWidth = head * 0.46
        context.beginPath()
        context.move(to: start)
        context.addLine(to: end)
        context.move(to: CGPoint(x: base.x - halfWidth * uy, y: base.y + halfWidth * ux))
        context.addLine(to: end)
        context.addLine(to: CGPoint(x: base.x + halfWidth * uy, y: base.y - halfWidth * ux))
        context.strokePath()
    }
}
