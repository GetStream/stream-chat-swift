//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChatCommonUI
import UIKit
import XCTest

final class UIImage_Extensions_Tests: XCTestCase {
    func test_tinted_keepsRightToLeftFlipping() throws {
        let image = try XCTUnwrap(UIImage(systemName: "chevron.left"))
        let flippingImage = image.imageFlippedForRightToLeftLayoutDirection()

        XCTAssertEqual(image.tinted(with: .red)?.flipsForRightToLeftLayoutDirection, false)
        XCTAssertEqual(flippingImage.tinted(with: .red)?.flipsForRightToLeftLayoutDirection, true)
    }
}
