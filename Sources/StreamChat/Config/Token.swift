//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// The type is designed to store the JWT and the user it is related to.
public typealias Token = UserToken

public extension Token {
    /// The token that can be used when user is unknown.
    ///
    /// Is used by `anonymous` token provider.
    static var anonymous: Self {
        .init(rawValue: "anon", userId: .anonymous, expiration: nil)
    }

    /// The token which can be used during the development.
    ///
    /// Is used by `development(userId:)` token provider.
    static func development(userId: UserId) -> Self {
        log.assert(!userId.isEmpty, "The provided `userId` must not be empty.")

        let header = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9" //  {"alg": "HS256", "typ": "JWT"}
        let payload = #"{"user_id":"\#(userId)"}"#.data(using: .utf8)!.base64EncodedString()
        let devSignature = "devtoken"

        let jwt = [header, payload, devSignature].joined(separator: ".")

        return .init(rawValue: jwt, userId: userId, expiration: nil)
    }
}
