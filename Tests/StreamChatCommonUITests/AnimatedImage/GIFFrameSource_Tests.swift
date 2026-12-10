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
}
