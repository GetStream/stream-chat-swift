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
        XCTAssertNil(mask.paintedRects(at: 1))
    }

    func test_paintedRects_followsEachDisposalMethod() throws {
        let topLeft = CGRect(x: 0, y: 0, width: 10, height: 10)
        let topRight = CGRect(x: 10, y: 0, width: 10, height: 10)
        let bottomLeft = CGRect(x: 0, y: 10, width: 10, height: 10)
        let bottomRight = CGRect(x: 10, y: 10, width: 10, height: 10)
        let data = GIFFixtures.gifData(canvasSize: canvasSize, frames: [
            .init(rect: topLeft, disposal: 1),
            .init(rect: topRight, disposal: 3),
            .init(rect: bottomLeft, disposal: 2),
            .init(rect: bottomRight)
        ])

        let mask = try XCTUnwrap(GIFCanvasMask(data: data))

        XCTAssertTrue(mask.needsMasking)
        XCTAssertEqual(mask.paintedRects(at: 0), [topLeft])
        XCTAssertEqual(mask.paintedRects(at: 1), [topLeft, topRight])
        XCTAssertEqual(mask.paintedRects(at: 2), [topLeft, bottomLeft])
        XCTAssertEqual(mask.paintedRects(at: 3), [topLeft, bottomRight])
    }

    func test_init_withTruncatedImageDescriptor_returnsNil() {
        let data = GIFFixtures.gifData(canvasSize: canvasSize, frames: [.init(rect: CGRect(x: 0, y: 0, width: 10, height: 10))])

        XCTAssertNil(GIFCanvasMask(data: data.prefix(40)))
    }
}
