//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

final class SearchAllRequest: Sendable, Encodable, JSONEncodable {
    /// Also match the query as a prefix of a member's name, so a channel without a name, such as a one-to-one conversation, can be found by who is in it. Any member's name counts, the caller's included. Defaults to false
    let channelsMatchMemberNames: Bool?
    /// Which sections to search: any subset of messages, users and channels. Defaults to all three when omitted; must not be empty when provided. EmptyResponse sections always appear in the order messages, users, channels
    let entities: [String]?
    /// Number of results per section, 1-30. Defaults to 10. Applies to every requested section; there is no per-section limit
    let limit: Int?
    /// Include the first members of each result's channel, oldest first, the same members the channels section returns. Defaults to false, which returns each result's channel without members
    let messagesIncludeMembers: Bool?
    /// Opaque pagination cursors from a previous response, keyed by entity. A cursor that fails to decode restarts that section from page 1 with a cursor_rejected warning; the request fails with 400 only when every cursor supplied for a requested entity is invalid. Cursors for entities not in entities are ignored
    let next: [String: String]?
    /// Free-text search phrase, 1-80 characters after trimming whitespace. Required. Matched as a prefix of a user's name or username and of a channel's name, and as full-text against message text
    let query: String?

    init(
        channelsMatchMemberNames: Bool? = nil,
        entities: [String]? = nil,
        limit: Int? = nil,
        messagesIncludeMembers: Bool? = nil,
        next: [String: String]? = nil,
        query: String? = nil
    ) {
        self.channelsMatchMemberNames = channelsMatchMemberNames
        self.entities = entities
        self.limit = limit
        self.messagesIncludeMembers = messagesIncludeMembers
        self.next = next
        self.query = query
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encodeIfPresent(channelsMatchMemberNames, forKey: .channelsMatchMemberNames)
        try container.encodeIfPresent(entities, forKey: .entities)
        try container.encodeIfPresent(limit, forKey: .limit)
        try container.encodeIfPresent(messagesIncludeMembers, forKey: .messagesIncludeMembers)
        try container.encodeIfPresent(next, forKey: .next)
        try container.encodeIfPresent(query, forKey: .query)
    }
}
