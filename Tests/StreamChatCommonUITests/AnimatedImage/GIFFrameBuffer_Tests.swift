//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import StreamChat
@testable import StreamChatCommonUI
import UIKit
import XCTest

final class GIFFrameBuffer_Tests: XCTestCase {
    func test_updatePlaybackIndex_withinTheBudget_cachesEveryFrameAndDiscardsTheImageSource() {
        let source = makeSource()
        let buffer = makeBuffer(source: source)

        buffer.updatePlaybackIndex(0)

        XCTAssertTrue(waitForFrames(buffer, at: [0, 1, 2, 3, 4, 5]))
        XCTAssertTrue(waitUntil { !source.hasImageSource })
    }

    func test_updatePlaybackIndex_overThePerGIFOrSharedBudget_cachesOnlyAMovingWindow() {
        let source = makeSource()
        let overGIFBudget = makeBuffer(source: source, perGIFByteBudget: 1)
        let overSharedBudget = makeBuffer(source: makeSource(), sharedByteBudget: 1)

        overGIFBudget.updatePlaybackIndex(0)
        overSharedBudget.updatePlaybackIndex(0)
        XCTAssertTrue(waitForFrames(overGIFBudget, at: [0, 1, 2, 3]))
        XCTAssertTrue(waitForFrames(overSharedBudget, at: [0, 1, 2, 3]))
        XCTAssertNil(overSharedBudget.cachedFrame(at: 4))
        overGIFBudget.updatePlaybackIndex(3)

        XCTAssertTrue(waitForFrames(overGIFBudget, at: [0, 3, 4, 5]))
        XCTAssertNil(overGIFBudget.cachedFrame(at: 1))
        XCTAssertNil(overGIFBudget.cachedFrame(at: 2))
        XCTAssertTrue(source.hasImageSource)
    }

    func test_purge_keepsTheGivenFrameReleasesTheBudgetAndStopsCachingEveryFrame() {
        let reservedBytes = AllocatedUnfairLock(0)
        let source = makeSource()
        let buffer = makeBuffer(source: source, sharedReservedBytes: reservedBytes)
        XCTAssertEqual(reservedBytes.withLock { $0 }, source.frameCount * source.bytesPerFrame)
        buffer.updatePlaybackIndex(0)
        XCTAssertTrue(waitForFrames(buffer, at: [0, 1, 2, 3, 4, 5]))

        buffer.purge(keeping: 2)
        XCTAssertEqual(reservedBytes.withLock { $0 }, 0)
        XCTAssertEqual((0..<6).filter { buffer.cachedFrame(at: $0) != nil }, [2])
        buffer.updatePlaybackIndex(2)

        XCTAssertTrue(waitForFrames(buffer, at: [0, 2, 3, 4, 5]))
        XCTAssertNil(buffer.cachedFrame(at: 1))
    }

    func test_cancel_dropsTheFramesAndReleasesTheBudgetOnce() {
        let reservedBytes = AllocatedUnfairLock(0)
        var buffer: GIFFrameBuffer? = makeBuffer(source: makeSource(), sharedReservedBytes: reservedBytes)
        buffer?.updatePlaybackIndex(0)
        XCTAssertTrue(buffer.map { waitForFrames($0, at: [0]) } ?? false)

        buffer?.cancel()
        let reservedAfterCancel = reservedBytes.withLock { $0 }
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertTrue((0..<6).allSatisfy { buffer?.cachedFrame(at: $0) == nil })
        buffer = nil

        XCTAssertEqual(reservedAfterCancel, 0)
        XCTAssertEqual(reservedBytes.withLock { $0 }, 0)
    }

    func test_deinit_releasesTheBudgetAndTheImageSource() {
        let reservedBytes = AllocatedUnfairLock(0)
        var cachingEveryFrame: GIFFrameBuffer? = makeBuffer(source: makeSource(), sharedReservedBytes: reservedBytes)
        let source = makeSource()
        var cachingTheWindow: GIFFrameBuffer? = makeBuffer(source: source, perGIFByteBudget: 0)
        cachingTheWindow?.updatePlaybackIndex(0)
        XCTAssertTrue(cachingTheWindow.map { waitForFrames($0, at: [0, 1, 2, 3]) } ?? false)
        XCTAssertNotNil(cachingEveryFrame)
        XCTAssertGreaterThan(reservedBytes.withLock { $0 }, 0)
        XCTAssertTrue(source.hasImageSource)

        cachingEveryFrame = nil
        cachingTheWindow = nil

        XCTAssertEqual(reservedBytes.withLock { $0 }, 0)
        XCTAssertTrue(waitUntil { !source.hasImageSource })
    }

    // MARK: - Helpers

    private func makeBuffer(
        source: GIFFrameSource,
        perGIFByteBudget: Int = GIFFrameBuffer.perGIFByteBudget,
        sharedByteBudget: Int = 1024 * 1024,
        sharedReservedBytes: AllocatedUnfairLock<Int> = AllocatedUnfairLock(0)
    ) -> GIFFrameBuffer {
        GIFFrameBuffer(
            source: source,
            perGIFByteBudget: perGIFByteBudget,
            sharedByteBudget: sharedByteBudget,
            sharedReservedBytes: sharedReservedBytes
        )
    }

    private func makeSource() -> GIFFrameSource {
        GIFFrameSource(data: GIFFixtures.gifData(frameDelays: Array(repeating: 0.1, count: 6)), targetPixelSize: nil)!
    }

    private func waitUntil(_ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        return condition()
    }

    private func waitForFrames(_ buffer: GIFFrameBuffer, at indices: [Int]) -> Bool {
        waitUntil { indices.allSatisfy { buffer.cachedFrame(at: $0) != nil } }
    }
}
