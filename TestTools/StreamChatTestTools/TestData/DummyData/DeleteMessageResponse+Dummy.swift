//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

import Foundation
@testable import StreamChat

extension DeleteMessageResponse {
    static func dummy(
        message: MessagePayload = .dummy()
    ) -> DeleteMessageResponse {
        DeleteMessageResponse(
            message: message
        )
    }
}
