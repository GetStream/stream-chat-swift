//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChatCommonUI
import UIKit
import XCTest

final class GIFFrameSource_Tests: XCTestCase {
    func test_init_withCorruptData_returnsNil() {
        XCTAssertNil(GIFFrameSource(data: GIFFixtures.corruptData, targetPixelSize: nil))
    }

    func test_init_withStaticImageData_returnsNil() {
        XCTAssertNil(GIFFrameSource(data: GIFFixtures.pngData(), targetPixelSize: nil))
    }

    func test_init_parsesFrameCount() {
        let source = GIFFrameSource(data: GIFFixtures.gifData(frameDelays: [0.1, 0.1, 0.1]), targetPixelSize: nil)

        XCTAssertEqual(source?.frameCount, 3)
    }

    func test_frameDelays_replaceUnusableDelaysWithTheDefault() {
        let source = GIFFrameSource(data: GIFFixtures.gifData(frameDelays: [0, 0.25, 0.02]), targetPixelSize: nil)

        XCTAssertEqual(source?.frameDelays ?? [], [0.1, 0.25, 0.02])
    }

    func test_init_withoutPixelSize_returnsNil() {
        XCTAssertNil(GIFFrameSource(data: GIFFixtures.gifDataWithoutPixelSize(), targetPixelSize: nil))
    }

    func test_decodeFrame_returnsTheFrameAtTheGivenIndex() {
        let source = GIFFrameSource(data: GIFFixtures.gifData(frameDelays: [0.1, 0.1, 0.1]), targetPixelSize: nil)

        let frames = (0..<3).compactMap { source?.decodeFrame(at: $0) }

        XCTAssertEqual(frames.count, 3)
        for (index, frame) in frames.enumerated() {
            XCTAssertTrue(GIFFixtures.isFrame(frame, at: index), "frame \(index) has unexpected pixels")
        }
    }

    func test_decodeFrame_withIndexOutOfBounds_returnsNil() {
        let source = GIFFrameSource(data: GIFFixtures.gifData(frameDelays: [0.1, 0.1]), targetPixelSize: nil)

        XCTAssertNil(source?.decodeFrame(at: -1))
        XCTAssertNil(source?.decodeFrame(at: 2))
    }

    func test_decodeFrame_withSmallerTargetSize_downsamples() {
        let data = GIFFixtures.gifData(frameDelays: [0.1, 0.1], size: CGSize(width: 40, height: 20))
        let source = GIFFrameSource(data: data, targetPixelSize: CGSize(width: 10, height: 10))

        XCTAssertEqual(source?.decodeFrame(at: 0)?.size, CGSize(width: 20, height: 10))
    }

    func test_decodeFrame_withLargerTargetSize_doesNotUpscale() {
        let data = GIFFixtures.gifData(frameDelays: [0.1, 0.1], size: CGSize(width: 40, height: 20))
        let source = GIFFrameSource(data: data, targetPixelSize: CGSize(width: 400, height: 400))

        XCTAssertEqual(source?.decodeFrame(at: 0)?.size, CGSize(width: 40, height: 20))
    }

    func test_bytesPerFrame_matchesTheDecodedSize() {
        let data = GIFFixtures.gifData(frameDelays: [0.1, 0.1], size: CGSize(width: 40, height: 20))

        let native = GIFFrameSource(data: data, targetPixelSize: nil)
        let downsampled = GIFFrameSource(data: data, targetPixelSize: CGSize(width: 10, height: 10))

        XCTAssertEqual(native?.bytesPerFrame, 40 * 20 * 4)
        XCTAssertEqual(downsampled?.bytesPerFrame, 20 * 10 * 4)
    }

    func test_decodedPixelSize_withTarget_coversTheTarget() {
        let data = GIFFixtures.gifData(frameDelays: [0.1, 0.1], size: CGSize(width: 40, height: 20))

        let square = GIFFrameSource(data: data, targetPixelSize: CGSize(width: 10, height: 10))
        let wide = GIFFrameSource(data: data, targetPixelSize: CGSize(width: 20, height: 5))

        XCTAssertEqual(square?.decodedPixelSize, CGSize(width: 20, height: 10))
        XCTAssertEqual(wide?.decodedPixelSize, CGSize(width: 20, height: 10))
    }

    func test_decodedPixelSize_neverExceedsTheMaximum() {
        let data = GIFFixtures.gifData(frameDelays: [0.1, 0.1], size: CGSize(width: 5000, height: 10))

        let native = GIFFrameSource(data: data, targetPixelSize: nil)
        let larger = GIFFrameSource(data: data, targetPixelSize: CGSize(width: 10000, height: 20))

        XCTAssertEqual(native?.decodedPixelSize.width, 4096)
        XCTAssertEqual(larger?.decodedPixelSize.width, 4096)
    }

    func test_decodeFrame_withMaximumPixelSize_capsTheDecodedSize() throws {
        let data = GIFFixtures.gifData(frameDelays: [0.1, 0.1], size: CGSize(width: 40, height: 20))

        let source = try XCTUnwrap(GIFFrameSource(data: data, targetPixelSize: nil, maximumPixelSize: 10))
        let frame = try XCTUnwrap(source.decodeFrame(at: 0))

        XCTAssertEqual(source.decodedPixelSize, CGSize(width: 10, height: 5))
        XCTAssertEqual(frame.size, CGSize(width: 10, height: 5))
    }

    // MARK: - Image source

    func test_discardImageSource_releasesIt() throws {
        let source = try XCTUnwrap(GIFFrameSource(data: GIFFixtures.gifData(frameDelays: [0.1, 0.1]), targetPixelSize: nil))

        source.discardImageSource()

        XCTAssertFalse(source.hasImageSource)
    }

    func test_decodeFrame_afterDiscardImageSource_decodesFromTheData() throws {
        let source = try XCTUnwrap(GIFFrameSource(data: GIFFixtures.gifData(frameDelays: [0.1, 0.1]), targetPixelSize: nil))
        source.discardImageSource()

        let frame = try XCTUnwrap(source.decodeFrame(at: 1))

        XCTAssertTrue(GIFFixtures.isFrame(frame, at: 1))
        XCTAssertTrue(source.hasImageSource)
    }

    // MARK: - Canvas mask

    func test_decodeFrame_withPartlyPaintedCanvas_makesUnpaintedPixelsTransparent() throws {
        let data = GIFFixtures.gifData(canvasSize: CGSize(width: 20, height: 20), frames: [
            .init(rect: CGRect(x: 0, y: 5, width: 10, height: 10), disposal: 2, colorIndex: 1),
            .init(rect: CGRect(x: 10, y: 5, width: 10, height: 10), disposal: 2, colorIndex: 2)
        ])
        let source = try XCTUnwrap(GIFFrameSource(data: data, targetPixelSize: nil))

        let first = try XCTUnwrap(source.decodeFrame(at: 0))
        let second = try XCTUnwrap(source.decodeFrame(at: 1))

        assertColor(first, x: 5, y: 10, isRed: true)
        XCTAssertEqual(GIFFixtures.rgba(of: first, x: 15, y: 10)?[3], 0)
        assertColor(second, x: 15, y: 10, isRed: false)
        XCTAssertEqual(GIFFixtures.rgba(of: second, x: 5, y: 10)?[3], 0)
        XCTAssertEqual(GIFFixtures.rgba(of: second, x: 15, y: 2)?[3], 0)
    }

    func test_decodeFrame_withPartlyPaintedCanvasAndTargetSize_scalesTheMask() throws {
        let data = GIFFixtures.gifData(canvasSize: CGSize(width: 30, height: 30), frames: [
            .init(rect: CGRect(x: 0, y: 0, width: 10, height: 10), disposal: 2, colorIndex: 1),
            .init(rect: CGRect(x: 7, y: 7, width: 16, height: 16), disposal: 2, colorIndex: 2)
        ])
        let source = try XCTUnwrap(GIFFrameSource(data: data, targetPixelSize: CGSize(width: 20, height: 20)))

        let frame = try XCTUnwrap(source.decodeFrame(at: 1))

        XCTAssertEqual(frame.size, CGSize(width: 20, height: 20))
        assertColor(frame, x: 10, y: 10, isRed: false)
        XCTAssertEqual(GIFFixtures.rgba(of: frame, x: 5, y: 10)?[3], 255)
        XCTAssertEqual(GIFFixtures.rgba(of: frame, x: 4, y: 10)?[3], 0)
        XCTAssertEqual(GIFFixtures.rgba(of: frame, x: 15, y: 10)?[3], 0)
        XCTAssertEqual(GIFFixtures.rgba(of: frame, x: 2, y: 2)?[3], 0)
    }

    func test_decodeFrame_withFullCanvasFrames_keepsTheOpaqueFrame() throws {
        let data = GIFFixtures.gifData(canvasSize: CGSize(width: 20, height: 20), frames: [
            .init(rect: CGRect(x: 0, y: 0, width: 20, height: 20), colorIndex: 1),
            .init(rect: CGRect(x: 5, y: 5, width: 5, height: 5), colorIndex: 2)
        ])
        let source = try XCTUnwrap(GIFFrameSource(data: data, targetPixelSize: nil))

        let frame = try XCTUnwrap(source.decodeFrame(at: 1)?.cgImage)

        XCTAssertTrue([.none, .noneSkipFirst, .noneSkipLast].contains(frame.alphaInfo))
    }

    func test_decodeFrame_withTransparencyFlag_keepsImageIOAlpha() throws {
        let data = GIFFixtures.gifData(canvasSize: CGSize(width: 20, height: 20), frames: [
            .init(rect: CGRect(x: 0, y: 5, width: 10, height: 10), disposal: 2, colorIndex: 1, hasTransparency: true),
            .init(rect: CGRect(x: 10, y: 5, width: 10, height: 10), disposal: 2, colorIndex: 2, hasTransparency: true)
        ])
        let source = try XCTUnwrap(GIFFrameSource(data: data, targetPixelSize: nil))

        let frame = try XCTUnwrap(source.decodeFrame(at: 1))

        assertColor(frame, x: 15, y: 10, isRed: false)
        XCTAssertEqual(GIFFixtures.rgba(of: frame, x: 5, y: 10)?[3], 0)
    }

    // MARK: - Helpers

    // Red for index 1, green for index 2, both fully opaque.
    private func assertColor(_ image: UIImage, x: Int, y: Int, isRed: Bool, file: StaticString = #filePath, line: UInt = #line) {
        guard let pixel = GIFFixtures.rgba(of: image, x: x, y: y) else {
            return XCTFail("No pixel", file: file, line: line)
        }
        XCTAssertEqual(pixel[3], 255, file: file, line: line)
        XCTAssertGreaterThan(isRed ? pixel[0] : pixel[1], 200, file: file, line: line)
        XCTAssertLessThan(isRed ? pixel[1] : pixel[0], 50, file: file, line: line)
    }
}
