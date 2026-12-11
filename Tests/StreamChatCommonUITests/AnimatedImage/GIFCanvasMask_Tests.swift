//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChatCommonUI
import UIKit
import XCTest

final class GIFCanvasMask_Tests: XCTestCase {
    private let canvasSize = CGSize(width: 20, height: 20)

    func test_init_withFullCanvasFrames_doesNotNeedMasking() throws {
        let data = GIFFixtures.gifData(canvasSize: canvasSize, frames: [
            .init(rect: CGRect(x: 0, y: 0, width: 20, height: 20)),
            .init(rect: CGRect(x: 5, y: 5, width: 5, height: 5))
        ])

        let mask = try XCTUnwrap(GIFCanvasMask(data: data))

        XCTAssertFalse(mask.needsMasking)
        XCTAssertNil(mask.paintedRects(at: 0))
        XCTAssertNil(mask.paintedRects(at: 1))
    }

    func test_init_withDataSlice_readsFromTheSliceStart() throws {
        let gif = GIFFixtures.gifData(canvasSize: canvasSize, frames: [
            .init(rect: CGRect(x: 0, y: 4, width: 10, height: 10), disposal: 2),
            .init(rect: CGRect(x: 4, y: 4, width: 10, height: 10), disposal: 2)
        ])
        let padded = Data(repeating: 0, count: 7) + gif
        let slice = padded[7...]

        let mask = try XCTUnwrap(GIFCanvasMask(data: slice))

        XCTAssertEqual(mask.frameCount, 2)
        XCTAssertEqual(mask.paintedRects(at: 1), [CGRect(x: 4, y: 4, width: 10, height: 10)])
    }

    func test_paintedRects_withDisposalBackground_isOnlyTheCurrentFrame() throws {
        let data = GIFFixtures.gifData(canvasSize: canvasSize, frames: [
            .init(rect: CGRect(x: 0, y: 4, width: 10, height: 10), disposal: 2),
            .init(rect: CGRect(x: 4, y: 4, width: 10, height: 10), disposal: 2)
        ])

        let mask = try XCTUnwrap(GIFCanvasMask(data: data))

        XCTAssertTrue(mask.needsMasking)
        XCTAssertEqual(mask.canvasSize, canvasSize)
        XCTAssertEqual(mask.frameCount, 2)
        XCTAssertEqual(mask.paintedRects(at: 0), [CGRect(x: 0, y: 4, width: 10, height: 10)])
        XCTAssertEqual(mask.paintedRects(at: 1), [CGRect(x: 4, y: 4, width: 10, height: 10)])
    }

    func test_paintedRects_withDisposalBackgroundOverABase_removesOnlyTheFrame() throws {
        let data = GIFFixtures.gifData(canvasSize: canvasSize, frames: [
            .init(rect: CGRect(x: 0, y: 0, width: 20, height: 20)),
            .init(rect: CGRect(x: 5, y: 5, width: 10, height: 10), disposal: 2),
            .init(rect: CGRect(x: 0, y: 0, width: 1, height: 1))
        ])

        let mask = try XCTUnwrap(GIFCanvasMask(data: data))
        let rects = try XCTUnwrap(mask.paintedRects(at: 2))

        XCTAssertNil(mask.paintedRects(at: 1))
        XCTAssertTrue(contains(rects, CGPoint(x: 0.5, y: 0.5)))
        XCTAssertTrue(contains(rects, CGPoint(x: 2.5, y: 10.5)))
        XCTAssertTrue(contains(rects, CGPoint(x: 17.5, y: 17.5)))
        XCTAssertFalse(contains(rects, CGPoint(x: 5.5, y: 5.5)))
        XCTAssertFalse(contains(rects, CGPoint(x: 14.5, y: 14.5)))
    }

    func test_paintedRects_withDisposalNone_accumulates() throws {
        let data = GIFFixtures.gifData(canvasSize: canvasSize, frames: [
            .init(rect: CGRect(x: 0, y: 0, width: 10, height: 10)),
            .init(rect: CGRect(x: 10, y: 10, width: 10, height: 10))
        ])

        let mask = try XCTUnwrap(GIFCanvasMask(data: data))

        XCTAssertEqual(mask.paintedRects(at: 0), [CGRect(x: 0, y: 0, width: 10, height: 10)])
        XCTAssertEqual(
            mask.paintedRects(at: 1),
            [CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: 10, y: 10, width: 10, height: 10)]
        )
    }

    func test_paintedRects_withDisposalPrevious_revertsTheFrame() throws {
        let data = GIFFixtures.gifData(canvasSize: canvasSize, frames: [
            .init(rect: CGRect(x: 0, y: 0, width: 10, height: 10)),
            .init(rect: CGRect(x: 10, y: 0, width: 10, height: 10), disposal: 3),
            .init(rect: CGRect(x: 0, y: 10, width: 10, height: 10))
        ])

        let mask = try XCTUnwrap(GIFCanvasMask(data: data))

        XCTAssertEqual(
            mask.paintedRects(at: 1),
            [CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: 10, y: 0, width: 10, height: 10)]
        )
        XCTAssertEqual(
            mask.paintedRects(at: 2),
            [CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: 0, y: 10, width: 10, height: 10)]
        )
    }

    func test_paintedRects_withFramePastTheCanvas_clipsToTheCanvas() throws {
        let data = GIFFixtures.gifData(canvasSize: canvasSize, frames: [
            .init(rect: CGRect(x: 0, y: 5, width: 10, height: 10), disposal: 2),
            .init(rect: CGRect(x: 15, y: 5, width: 10, height: 10), disposal: 2)
        ])

        let mask = try XCTUnwrap(GIFCanvasMask(data: data))

        XCTAssertEqual(mask.paintedRects(at: 1), [CGRect(x: 15, y: 5, width: 5, height: 10)])
    }

    func test_init_skipsExtensionsAndLocalColorTables() throws {
        let data = GIFFixtures.gifData(
            canvasSize: canvasSize,
            frames: [
                .init(rect: CGRect(x: 0, y: 4, width: 10, height: 10), disposal: 2),
                .init(rect: CGRect(x: 4, y: 4, width: 10, height: 10), disposal: 2)
            ],
            includesExtraBlocks: true
        )

        let mask = try XCTUnwrap(GIFCanvasMask(data: data))

        XCTAssertEqual(mask.frameCount, 2)
        XCTAssertEqual(mask.paintedRects(at: 1), [CGRect(x: 4, y: 4, width: 10, height: 10)])
    }

    func test_init_withTruncatedOrCorruptData_returnsNil() {
        let data = GIFFixtures.gifData(canvasSize: canvasSize, frames: [
            .init(rect: CGRect(x: 0, y: 4, width: 10, height: 10), disposal: 2),
            .init(rect: CGRect(x: 4, y: 4, width: 10, height: 10), disposal: 2)
        ])

        XCTAssertNotNil(GIFCanvasMask(data: data))
        XCTAssertNil(GIFCanvasMask(data: data.dropLast()))
        XCTAssertNil(GIFCanvasMask(data: data.prefix(40)))
        XCTAssertNil(GIFCanvasMask(data: GIFFixtures.corruptData))
        XCTAssertNil(GIFCanvasMask(data: GIFFixtures.pngData()))
    }

    func test_init_withTooManyRects_returnsNil() {
        let frames = (0..<65).map { index in
            GIFFixtures.Frame(rect: CGRect(x: index % 10 * 2, y: index / 10 * 2, width: 1, height: 1))
        }

        XCTAssertNil(GIFCanvasMask(data: GIFFixtures.gifData(canvasSize: canvasSize, frames: frames)))
    }

    // MARK: - Helpers

    private func contains(_ rects: [CGRect], _ point: CGPoint) -> Bool {
        rects.contains { $0.contains(point) }
    }
}
