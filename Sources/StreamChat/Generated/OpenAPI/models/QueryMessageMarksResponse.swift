//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

final class QueryMessageMarksResponse: Sendable, Decodable {
    /// The marks of this page, newest first
    let marks: [MessageMarkWithUserResponse]
    /// Cursor for the next page; absent on the last page
    let next: String?

    init(marks: [MessageMarkWithUserResponse], next: String? = nil) {
        self.marks = marks
        self.next = next
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.marks = try container.decode([MessageMarkWithUserResponse].self, forKey: .marks)
        self.next = try container.decodeIfPresent(String.self, forKey: .next)
    }
}
