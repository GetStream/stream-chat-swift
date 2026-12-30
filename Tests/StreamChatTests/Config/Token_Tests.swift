//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
import XCTest

final class Token_Tests: XCTestCase {
    func test_anonymousToken() {
        let token = Token.anonymous
        XCTAssertEqual(token.expiration, nil)
        // CHA-3448: connect v2 currently requires some value
        XCTAssertEqual(token.rawValue, "anon")
        XCTAssertTrue(!token.userId.isEmpty)
    }

    func test_developmentToken() {
        let expectedUserId = "luke_skywalker"
        let token = Token.development(userId: expectedUserId)
        XCTAssertEqual(token.expiration, nil)
        XCTAssertEqual(token.rawValue, "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ1c2VyX2lkIjoibHVrZV9za3l3YWxrZXIifQ==.devtoken")
        XCTAssertEqual(token.userId, expectedUserId)
    }
}
