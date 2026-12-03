import CoreGraphics

struct CaptureSelection {
    enum Handle: CaseIterable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

        var horizontal: Int {
            switch self {
            case .topLeft, .left, .bottomLeft: -1
            case .top, .bottom: 0
            case .topRight, .right, .bottomRight: 1
            }
        }

        var vertical: Int {
            switch self {
            case .topLeft, .top, .topRight: -1
            case .left, .right: 0
            case .bottomLeft, .bottom, .bottomRight: 1
            }
        }

        func center(in rect: CGRect) -> CGPoint {
            CGPoint(
                x: rect.midX + CGFloat(horizontal) * rect.width / 2,
                y: rect.midY + CGFloat(vertical) * rect.height / 2
            )
        }

        fileprivate func distance(to point: CGPoint, in rect: CGRect) -> CGFloat {
            let center = center(in: rect)
            return hypot(center.x - point.x, center.y - point.y)
        }
    }

    private enum Drag {
        case create(anchor: CGPoint)
        case move(anchor: CGPoint, initial: CGRect)
        case resize(Handle, anchor: CGPoint, initial: CGRect)
    }

    private static let minimum: CGFloat = 5
    private(set) var rect = CGRect.zero
    private var drag: Drag?
    let bounds: CGRect

    init(bounds: CGRect, selectsEntireImage: Bool = false) {
        self.bounds = bounds
        if selectsEntireImage { rect = bounds }
    }

    var isDragging: Bool { drag != nil }
    var isValid: Bool { rect.width >= Self.minimum && rect.height >= Self.minimum }
    var handleRadius: CGFloat { min(7, min(rect.width, rect.height) / 4) }

    func handle(at point: CGPoint) -> Handle? {
        guard isValid else { return nil }
        let closest = Handle.allCases.min { $0.distance(to: point, in: rect) < $1.distance(to: point, in: rect) }
        guard let closest, closest.distance(to: point, in: rect) <= handleRadius else { return nil }
        return closest
    }

    mutating func begin(at point: CGPoint) {
        if let handle = handle(at: point) {
            drag = .resize(handle, anchor: point, initial: rect)
        } else if isValid && rect.contains(point) {
            drag = .move(anchor: point, initial: rect)
        } else {
            let anchor = bounded(point)
            drag = .create(anchor: anchor)
            rect = CGRect(origin: anchor, size: .zero)
        }
    }

    mutating func update(to point: CGPoint) {
        switch drag {
        case nil:
            return
        case let .create(anchor):
            let end = bounded(point)
            rect = CGRect(x: min(anchor.x, end.x), y: min(anchor.y, end.y),
                          width: abs(end.x - anchor.x), height: abs(end.y - anchor.y))
        case let .move(anchor, initial):
            rect.origin = CGPoint(
                x: min(max(initial.minX + point.x - anchor.x, bounds.minX), bounds.maxX - initial.width),
                y: min(max(initial.minY + point.y - anchor.y, bounds.minY), bounds.maxY - initial.height)
            )
        case let .resize(handle, anchor, initial):
            // Resize from the original edges so grabbing beside a handle doesn't jump the selection.
            let dx = point.x - anchor.x
            let dy = point.y - anchor.y
            var left = initial.minX
            var top = initial.minY
            var right = initial.maxX
            var bottom = initial.maxY
            if handle.horizontal < 0 { left = min(max(left + dx, bounds.minX), right - Self.minimum) }
            if handle.horizontal > 0 { right = max(min(right + dx, bounds.maxX), left + Self.minimum) }
            if handle.vertical < 0 { top = min(max(top + dy, bounds.minY), bottom - Self.minimum) }
            if handle.vertical > 0 { bottom = max(min(bottom + dy, bounds.maxY), top + Self.minimum) }
            rect = CGRect(x: left, y: top, width: right - left, height: bottom - top)
        }
    }

    mutating func end(at point: CGPoint) {
        update(to: point)
        drag = nil
        if !isValid { rect = .zero }
    }

    /// Maps the flipped view selection to snapshot pixels, including partially covered edge pixels.
    func pixelRect(in image: CGImage) -> CGRect? {
        guard isValid else { return nil }
        let sx = CGFloat(image.width) / bounds.width
        let sy = CGFloat(image.height) / bounds.height
        let left = floor((rect.minX - bounds.minX) * sx)
        let top = floor((rect.minY - bounds.minY) * sy)
        let right = ceil((rect.maxX - bounds.minX) * sx)
        let bottom = ceil((rect.maxY - bounds.minY) * sy)
        let pixels = CGRect(x: left, y: top, width: right - left, height: bottom - top)
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return pixels.isEmpty ? nil : pixels
    }

    private func bounded(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX),
                y: min(max(point.y, bounds.minY), bounds.maxY))
    }
}
