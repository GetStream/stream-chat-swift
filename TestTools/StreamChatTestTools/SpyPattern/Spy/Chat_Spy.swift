//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation
@testable import StreamChat

final class Chat_Spy: Chat_Mock, @unchecked Sendable {
    override func recoverWatch(in syncRepository: SyncRepository) async throws -> Bool {
        try await watch()
        return true
    }
}
