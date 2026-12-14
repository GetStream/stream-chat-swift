//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

extension URL {
    /// The URL with its query removed.
    var withoutQuery: URL {
        var components = URLComponents(url: self, resolvingAgainstBaseURL: false)
        components?.query = nil
        return components?.url ?? self
    }
}
