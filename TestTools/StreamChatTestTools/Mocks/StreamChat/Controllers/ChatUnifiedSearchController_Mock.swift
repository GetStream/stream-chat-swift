//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation
@testable import StreamChat

/// A `ChatUnifiedSearchController` which runs on a ``UnifiedSearch_Mock``, so it makes no requests.
///
/// Set the results and handlers on ``unifiedSearch``: the controller forwards its calls to it and
/// takes its results from it, as it does with a real `UnifiedSearch`.
public class ChatUnifiedSearchController_Mock: ChatUnifiedSearchController, @unchecked Sendable {
    /// The mocked search the controller runs on.
    public let unifiedSearch: UnifiedSearch_Mock

    public static func mock(client: ChatClient? = nil) -> ChatUnifiedSearchController_Mock {
        let client = client ?? .mock(bundle: Bundle(for: Self.self))
        return .init(client: client, unifiedSearch: .mock(client: client))
    }

    init(client: ChatClient, unifiedSearch: UnifiedSearch_Mock) {
        self.unifiedSearch = unifiedSearch
        super.init(client: client, unifiedSearch: unifiedSearch)
    }
}
