import XCTest
import AppKit
@testable import AppCore

final class ImageStitcherTests: XCTestCase {

    /// A tall image whose every row has a distinct brightness, so row signatures
    /// are unique and overlap matching is unambiguous.
    private func rowGradient(width: Int, height: Int) -> CGImage {
        let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for y in 0..<height {
            let v = CGFloat(y) / CGFloat(height - 1)   // 0…1 per row
            ctx.setFillColor(red: v, green: v, blue: v, alpha: 1)
            ctx.fill(CGRect(x: 0, y: y, width: width, height: 1))
        }
        return ctx.makeImage()!
    }

    private func frame(_ source: CGImage, topOffset: Int, height: Int) -> CGImage {
        source.cropping(to: CGRect(x: 0, y: topOffset, width: source.width, height: height))!
    }

    func testScrollDistanceRecoversStep() {
        let source = rowGradient(width: 8, height: 120)
        let frameHeight = 40
        let step = 12

        let base = ImageStitcher.rowSignatures(frame(source, topOffset: 0, height: frameHeight))
        let next = ImageStitcher.rowSignatures(frame(source, topOffset: step, height: frameHeight))

        let distance = ImageStitcher.scrollDistance(base: base, next: next, maxStep: frameHeight)
        XCTAssertEqual(distance, step, accuracy: 1)
    }

    func testIdenticalFramesReportNoProgress() {
        let source = rowGradient(width: 8, height: 120)
        let f = ImageStitcher.rowSignatures(frame(source, topOffset: 20, height: 40))
        XCTAssertEqual(ImageStitcher.scrollDistance(base: f, next: f, maxStep: 40), 0)
    }

    func testRowSignaturesAreDistinctPerRow() {
        // A per-row gradient must yield one strictly-monotonic signature per row.
        let source = rowGradient(width: 8, height: 50)
        let sigs = ImageStitcher.rowSignatures(source)
        XCTAssertEqual(sigs.count, 50)
        XCTAssertEqual(Set(sigs.map { ($0 * 100).rounded() }).count, sigs.count,
                       "each row should have a distinct signature")
    }

    func testVerticalStackSumsHeights() {
        let source = rowGradient(width: 8, height: 120)
        let strips = [
            frame(source, topOffset: 0, height: 40),
            frame(source, topOffset: 40, height: 12),
            frame(source, topOffset: 52, height: 8)
        ]
        let stacked = ImageStitcher.verticalStack(strips, width: 8)
        XCTAssertEqual(stacked?.width, 8)
        XCTAssertEqual(stacked?.height, 60)
    }

    func testScrollHeightUsesTheSmallerHeightAndByteLimits() {
        XCTAssertEqual(ImageStitcher.heightLimit(width: 100, requestedHeight: 1_000), 1_000)
        XCTAssertEqual(ImageStitcher.heightLimit(width: 4_096, requestedHeight: 100_000), 16_384)
        XCTAssertEqual(ImageStitcher.heightLimit(width: 0, requestedHeight: 100_000), 0)
        XCTAssertEqual(ImageStitcher.heightLimit(width: Int.max, requestedHeight: Int.max), 0)
    }

    func testInitialAndFinalStripsStopAtTheHeightLimit() throws {
        let frame = rowGradient(width: 8, height: 100)
        let first = ImageStitcher.rowsToAppend(100, currentHeight: 0, heightLimit: 80)
        XCTAssertEqual(first, 80)
        let initial = try XCTUnwrap(ImageStitcher.copyRows(0..<first, from: frame))
        XCTAssertEqual(ImageStitcher.rowSignatures(initial), Array(ImageStitcher.rowSignatures(frame).prefix(80)))

        let final = ImageStitcher.rowsToAppend(30, currentHeight: 93, heightLimit: 100)
        XCTAssertEqual(final, 7)
        let tail = try XCTUnwrap(ImageStitcher.copyRows(70..<(70 + final), from: frame))
        XCTAssertEqual(ImageStitcher.rowSignatures(tail), Array(ImageStitcher.rowSignatures(frame)[70..<77]))
        XCTAssertEqual(ImageStitcher.rowsToAppend(30, currentHeight: 100, heightLimit: 100), 0)
    }

    func testUniformBottomWithNoiseDoesNotFalseMatchSingleRow() {
        // Simulates page bottom: 200 rows where the last 20 rows and the top row
        // share the same uniform margin luminance, and a tiny cursor blink changes
        // row 10 slightly (making d=0 have a small non-zero MSE while d=199 would
        // have MSE=0 without the minimum-overlap guard).
        var base = (0..<180).map { Double($0) } + Array(repeating: 240.0, count: 20)
        base[0] = 240.0
        var next = base
        next[10] += 5.0
        let distance = ImageStitcher.scrollDistance(base: base, next: next, maxStep: 200)
        XCTAssertEqual(distance, 0, "must not false-match a tiny overlap at the bottom")
    }

    func testExactSearchRecoversStepOnHighFrequencyLargeViewport() {
        let source = (0..<700).map { Double(($0 * 37) % 251) }
        let height = 300
        let step = 137
        let base = Array(source[0..<height])
        let next = Array(source[step..<(step + height)])
        let distance = ImageStitcher.scrollDistance(base: base, next: next, maxStep: height)
        XCTAssertEqual(distance, step)
    }
}
