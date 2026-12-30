//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// A page of polls returned by ``ChatClient/queryPolls(with:)``.
public struct PollPage: Sendable {
    /// The polls of the page.
    public let polls: [Poll]
    /// The cursor of the next page, or `nil` on the last page.
    public let next: String?

    public init(polls: [Poll], next: String?) {
        self.polls = polls
        self.next = next
    }
}
