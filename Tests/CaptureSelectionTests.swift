import CoreGraphics
import Testing
@testable import SimpleShot

@Test func reverseSelectionIncludesPartialRetinaPixels() throws {
    var selection = CaptureSelection(bounds: CGRect(x: 0, y: 0, width: 120, height: 100))
    selection.begin(at: CGPoint(x: 22.25, y: 30.75))
    selection.end(at: CGPoint(x: 7.5, y: 9.25))

    let context = try #require(CGContext(data: nil, width: 240, height: 200, bitsPerComponent: 8,
                                        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let image = try #require(context.makeImage())
    #expect(selection.pixelRect(in: image) == CGRect(x: 15, y: 18, width: 30, height: 44))
}

@Test func movingSelectionPreservesSizeAtDisplayEdges() {
    var selection = CaptureSelection(bounds: CGRect(x: 0, y: 0, width: 120, height: 100))
    selection.begin(at: CGPoint(x: 20, y: 20))
    selection.end(at: CGPoint(x: 70, y: 60))
    selection.begin(at: CGPoint(x: 45, y: 40))
    selection.end(at: CGPoint(x: 222, y: -80))

    #expect(selection.rect == CGRect(x: 70, y: 0, width: 50, height: 40))
}

@Test func displayLayoutIgnoresMenuBarChangesButDetectsDisconnect() {
    let leftFrame = CGRect(x: -1_200, y: -100, width: 1_200, height: 900)
    let rightFrame = CGRect(x: 0, y: 0, width: 1_512, height: 982)
    let left = CaptureScreen(id: 10, frame: leftFrame, visibleFrame: leftFrame, backingScale: 1, rotation: 0)
    let right = CaptureScreen(id: 11, frame: rightFrame, visibleFrame: rightFrame, backingScale: 2, rotation: 0)
    let rightWithMenuBar = CaptureScreen(id: 11, frame: rightFrame, visibleFrame: rightFrame.insetBy(dx: 0, dy: 20),
                                         backingScale: 2, rotation: 0)

    #expect(CaptureScreen.sameLayout([left, right], [left, rightWithMenuBar]))
    #expect(!CaptureScreen.sameLayout([left, right], [right]))
}
