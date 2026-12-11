//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChatCommonUI
import UIKit
import XCTest

final class GIFFrameSource_Tests: XCTestCase {
    func test_init_withDataThatIsNotAGIF_returnsNil() {
        XCTAssertNil(GIFFrameSource(data: Data("not an image".utf8), targetPixelSize: nil))
        XCTAssertNil(GIFFrameSource(data: GIFFixtures.pngData(), targetPixelSize: nil))
    }

    func test_decodeFrame_returnsEachFrame() throws {
        let source = try XCTUnwrap(GIFFrameSource(data: GIFFixtures.gifData(frameDelays: [0.1, 0.1, 0.1]), targetPixelSize: nil))

        XCTAssertEqual(source.frameCount, 3)
        for index in 0..<3 {
            let frame = try XCTUnwrap(source.decodeFrame(at: index))
            XCTAssertTrue(GIFFixtures.isFrame(frame, at: index), "frame \(index) has unexpected pixels")
        }
    }

    func test_decodeFrame_withTargetSize_coversItWithoutUpscaling() {
        let data = GIFFixtures.gifData(frameDelays: [0.1, 0.1], size: CGSize(width: 40, height: 20))

        let smaller = GIFFrameSource(data: data, targetPixelSize: CGSize(width: 10, height: 10))
        let larger = GIFFrameSource(data: data, targetPixelSize: CGSize(width: 400, height: 400))

        XCTAssertEqual(smaller?.decodeFrame(at: 0)?.size, CGSize(width: 20, height: 10))
        XCTAssertEqual(smaller?.bytesPerFrame, 20 * 10 * 4)
        XCTAssertEqual(larger?.decodeFrame(at: 0)?.size, CGSize(width: 40, height: 20))
    }

    func test_decodedPixelSize_neverExceedsTheMaximum() {
        let data = GIFFixtures.gifData(frameDelays: [0.1, 0.1], size: CGSize(width: 5000, height: 10))

        XCTAssertEqual(GIFFrameSource(data: data, targetPixelSize: nil)?.decodedPixelSize.width, 4096)
    }

    func test_decodeFrame_afterDiscardImageSource_decodesFromTheData() throws {
        let source = try XCTUnwrap(GIFFrameSource(data: GIFFixtures.gifData(frameDelays: [0.1, 0.1]), targetPixelSize: nil))
        source.discardImageSource()
        XCTAssertFalse(source.hasImageSource)

        let frame = try XCTUnwrap(source.decodeFrame(at: 1))

        XCTAssertTrue(GIFFixtures.isFrame(frame, at: 1))
        XCTAssertTrue(source.hasImageSource)
    }

    func test_decodeFrame_withPartlyPaintedCanvas_makesUnpaintedPixelsTransparent() throws {
        let data = GIFFixtures.gifData(canvasSize: CGSize(width: 20, height: 20), frames: [
            .init(rect: CGRect(x: 0, y: 5, width: 10, height: 10), disposal: 2, colorIndex: 1),
            .init(rect: CGRect(x: 10, y: 5, width: 10, height: 10), disposal: 2, colorIndex: 2)
        ])
        let source = try XCTUnwrap(GIFFrameSource(data: data, targetPixelSize: nil))

        let frame = try XCTUnwrap(source.decodeFrame(at: 1))

        let painted = try XCTUnwrap(GIFFixtures.rgba(of: frame, x: 15, y: 10))
        XCTAssertEqual(painted[3], 255)
        XCTAssertGreaterThan(painted[1], 200)
        XCTAssertEqual(GIFFixtures.rgba(of: frame, x: 5, y: 10)?[3], 0)
        XCTAssertEqual(GIFFixtures.rgba(of: frame, x: 15, y: 2)?[3], 0)
    }
}
