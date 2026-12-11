//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import StreamChat
@testable import StreamChatCommonUI
import UIKit
import XCTest

@MainActor
final class StreamAnimatedImageEngine_Tests: XCTestCase {
    func test_load_acceptsOnlyAnimatedGIFs() {
        XCTAssertFalse(StreamAnimatedImageEngine().load(data: GIFFixtures.pngData(), targetPixelSize: nil))
        XCTAssertFalse(StreamAnimatedImageEngine().load(data: GIFFixtures.gifData(frameDelays: [0.1]), targetPixelSize: nil))
        XCTAssertTrue(StreamAnimatedImageEngine().load(data: GIFFixtures.gifData(frameDelays: [0.1, 0.1]), targetPixelSize: nil))
    }

    func test_play_deliversTheFirstFrameOnceItIsDecoded() {
        let engine = makeEngine(frameCount: 3)

        engine.play()

        let frame = advanceUntilFrameIsDelivered(engine, by: 0)
        XCTAssertTrue(frame.map { GIFFixtures.isFrame($0, at: 0) } ?? false)
    }

    func test_handleTick_advancesByTheElapsedTimeAndLoops() {
        let engine = makeEngine(frameCount: 3)
        engine.play()
        XCTAssertNotNil(advanceUntilFrameIsDelivered(engine, by: 0))
        waitForDecoding()
        var delivered: [UIImage] = []
        engine.onFrame = { delivered.append($0) }

        engine.handleTick(timestamp: 10)
        engine.handleTick(timestamp: 10.05)
        XCTAssertTrue(delivered.isEmpty)
        engine.handleTick(timestamp: 10.13)
        engine.handleTick(timestamp: 10.38)

        XCTAssertEqual(delivered.count, 2)
        XCTAssertTrue(GIFFixtures.isFrame(delivered[0], at: 1))
        XCTAssertTrue(GIFFixtures.isFrame(delivered[1], at: 0))
    }

    func test_stop_releasesTheBufferAndPlayResumesFromTheCurrentFrame() {
        let engine = makeEngine(frameCount: 3)
        engine.play()
        XCTAssertNotNil(advanceUntilFrameIsDelivered(engine, by: 0))
        XCTAssertNotNil(advanceUntilFrameIsDelivered(engine, by: 0.1))
        weak var buffer = engine.buffer

        engine.stop()
        waitForDecoding()
        XCTAssertNil(buffer)
        engine.play()

        let frame = advanceUntilFrameIsDelivered(engine, by: 0)
        XCTAssertTrue(frame.map { GIFFixtures.isFrame($0, at: 1) } ?? false)
    }

    func test_handleTick_whileInvisible_holdsTheFrameAndReleasesTheBufferAfterFiveTicks() {
        let engine = makeEngine(frameCount: 3)
        engine.play()
        XCTAssertNotNil(advanceUntilFrameIsDelivered(engine, by: 0))
        weak var buffer = engine.buffer
        var delivered: [UIImage] = []
        engine.onFrame = { delivered.append($0) }
        engine.visibilityCheck = { false }

        for tick in 0..<4 {
            engine.handleTick(timestamp: 10 + Double(tick) * 0.2)
        }
        XCTAssertNotNil(buffer)
        engine.handleTick(timestamp: 10.8)
        waitForDecoding()

        XCTAssertTrue(delivered.isEmpty)
        XCTAssertNil(buffer)
        XCTAssertTrue(engine.isPlaying)
    }

    func test_handleTick_afterBecomingVisible_resumesAtTheSameFrameWithoutSkipping() {
        let engine = makeEngine(frameCount: 5)
        engine.play()
        XCTAssertNotNil(advanceUntilFrameIsDelivered(engine, by: 0))
        XCTAssertNotNil(advanceUntilFrameIsDelivered(engine, by: 0.1))
        engine.visibilityCheck = { false }
        for tick in 0..<5 {
            engine.handleTick(timestamp: 10 + Double(tick) * 0.2)
        }
        engine.visibilityCheck = { true }

        let resumedFrame = advanceUntilFrameIsDelivered(engine, by: 0)
        waitForDecoding()
        var delivered: [UIImage] = []
        engine.onFrame = { delivered.append($0) }
        engine.handleTick(timestamp: 13)
        engine.handleTick(timestamp: 13.15)

        XCTAssertTrue(resumedFrame.map { GIFFixtures.isFrame($0, at: 1) } ?? false)
        XCTAssertEqual(delivered.count, 1)
        XCTAssertTrue(delivered.first.map { GIFFixtures.isFrame($0, at: 2) } ?? false)
    }

    func test_updateTargetPixelSize_whilePlaying_redeliversTheCurrentFrameAtTheNewSize() {
        let engine = StreamAnimatedImageEngine()
        let data = GIFFixtures.gifData(frameDelays: [0.1, 0.1, 0.1], size: CGSize(width: 40, height: 20))
        XCTAssertTrue(engine.load(data: data, targetPixelSize: nil))
        engine.play()
        XCTAssertNotNil(advanceUntilFrameIsDelivered(engine, by: 0))
        XCTAssertNotNil(advanceUntilFrameIsDelivered(engine, by: 0.1))

        engine.updateTargetPixelSize(CGSize(width: 10, height: 10))
        let frame = advanceUntilFrameIsDelivered(engine, by: 0)

        XCTAssertEqual(frame?.size, CGSize(width: 20, height: 10))
        XCTAssertTrue(frame.map { GIFFixtures.isFrame($0, at: 1) } ?? false)
    }

    func test_reservation_isHeldOnlyWhilePlaying() {
        let sharedReservedBytes = AllocatedUnfairLock(0)
        let engine = StreamAnimatedImageEngine(sharedReservedBytes: sharedReservedBytes)
        let data = GIFFixtures.gifData(frameDelays: [0.1, 0.1, 0.1, 0.1], size: CGSize(width: 1000, height: 1000))
        XCTAssertTrue(engine.load(data: data, targetPixelSize: nil))
        XCTAssertEqual(sharedReservedBytes.withLock { $0 }, 0)
        engine.play()
        engine.advance(by: 0)
        Thread.sleep(forTimeInterval: 0.005)
        XCTAssertGreaterThan(sharedReservedBytes.withLock { $0 }, 0)

        engine.stop()
        XCTAssertEqual(sharedReservedBytes.withLock { $0 }, 0)
        engine.updateTargetPixelSize(CGSize(width: 10, height: 10))

        XCTAssertEqual(sharedReservedBytes.withLock { $0 }, 0)
    }

    // MARK: - Helpers

    private func makeEngine(frameCount: Int) -> StreamAnimatedImageEngine {
        let engine = StreamAnimatedImageEngine()
        let data = GIFFixtures.gifData(frameDelays: Array(repeating: 0.1, count: frameCount))
        XCTAssertTrue(engine.load(data: data, targetPixelSize: nil))
        return engine
    }

    // Frames are decoded off the main thread, so this keeps advancing by zero until the frame
    // that `delta` leads to is decoded and delivered.
    private func advanceUntilFrameIsDelivered(_ engine: StreamAnimatedImageEngine, by delta: TimeInterval) -> UIImage? {
        var delivered: UIImage?
        engine.onFrame = { delivered = $0 }
        engine.advance(by: delta)
        let deadline = Date().addingTimeInterval(5)
        while delivered == nil, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
            engine.advance(by: 0)
        }
        engine.onFrame = nil
        return delivered
    }

    private func waitForDecoding() {
        Thread.sleep(forTimeInterval: 0.3)
    }
}
