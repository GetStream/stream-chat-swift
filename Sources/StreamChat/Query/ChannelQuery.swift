//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// A channel query.
public struct ChannelQuery: Encodable, Sendable {
    enum CodingKeys: String, CodingKey {
        case data
        case messages
        case members
        case watchers
    }

    /// Channel id this query handles.
    public let id: String?
    /// Channel type this query handles.
    public let type: ChannelType
    /// A pagination for messages (see `MessagesPagination`).
    public var pagination: MessagesPagination?
    /// A number of members for the channel to be retrieved.
    public var membersLimit: Int? { membersPagination?.pageSize }
    /// A number of watchers for the channel to be retrieved.
    public let watchersLimit: Int?
    /// A query options.
    public var options: QueryOptions = .all
    /// Whether the channel is loaded with the current user's scheduled messages in it,
    /// available in ``ChatChannel/scheduledMessages``. Defaults to `false`.
    public var includeScheduledMessages = false
    /// Channel data that is needed only when creating channel
    let channelInput: ChannelInput?
    /// A pagination for members for the channel to be retrieved.
    let membersPagination: Pagination?

    /// `ChannelId` this query handles.
    /// If `id` part is missing then it's impossible to create valid `ChannelId`.
    public var cid: ChannelId? {
        id.map { ChannelId(type: type, id: $0) }
    }

    /// Member IDs provided when creating the channel, or an empty set when none were specified.
    public var memberIds: Set<UserId> {
        Set(channelInput?.members?.compactMap(\.userId) ?? [])
    }

    /// The team the channel is created in, when one is set.
    public var team: TeamId? {
        channelInput?.team
    }

    /// The name provided when creating the channel, when one is set.
    public var name: String? {
        channelInput?.custom?[ChannelCodingKeys.name.rawValue]?.stringValue
    }

    /// The avatar URL provided when creating the channel, when one is set.
    public var imageURL: URL? {
        channelInput?.custom?[ChannelCodingKeys.imageURL.rawValue]?.stringValue.flatMap(URL.init(string:))
    }

    /// Init a channel query.
    /// - Parameters:
    ///   - cid: a channel cid.
    ///   - pageSize: a page size for pagination.
    ///   - paginationParameter: the pagination configuration.
    ///   - membersLimit: a number of members for the channel  to be retrieved.
    ///   - watchersLimit: a number of watchers for the channel to be retrieved.
    public init(
        cid: ChannelId,
        pageSize: Int? = .messagesPageSize,
        paginationParameter: PaginationParameter? = nil,
        membersLimit: Int? = nil,
        watchersLimit: Int? = nil
    ) {
        let membersPagination: Pagination? = {
            guard let membersLimit else { return nil }
            return Pagination(pageSize: membersLimit)
        }()
        let messagesPagination = MessagesPagination(pageSize: pageSize ?? .messagesPageSize, parameter: paginationParameter)
        self.init(
            cid: cid,
            pageSize: pageSize,
            messagesPagination: messagesPagination,
            membersPagination: membersPagination,
            watchersLimit: watchersLimit
        )
    }
    
    /// Init a channel query with base values.
    init(
        cid: ChannelId,
        pageSize: Int?,
        messagesPagination: MessagesPagination?,
        membersPagination: Pagination?,
        watchersLimit: Int?
    ) {
        id = cid.id
        type = cid.type
        channelInput = nil
        pagination = messagesPagination
        self.membersPagination = membersPagination
        self.watchersLimit = watchersLimit
    }

    /// Init a channel query.
    /// - Parameters:
    ///   - type: the type of the channel.
    ///   - id: the id of the channel, `nil` when the backend generates it.
    ///   - channelInput: the data needed for channel creation.
    init(type: ChannelType, id: String?, channelInput: ChannelInput) {
        self.id = id
        self.type = type
        self.channelInput = channelInput
        pagination = nil
        membersPagination = nil
        watchersLimit = nil
    }

    /// Init a channel query.
    /// - Parameters:
    ///   - cid: New `ChannelId` for channel query..
    ///   - channelQuery: ChannelQuery with old cid.
    init(cid: ChannelId, channelQuery: Self) {
        self.init(
            cid: cid,
            pageSize: channelQuery.pagination?.pageSize,
            messagesPagination: channelQuery.pagination,
            membersPagination: channelQuery.membersPagination,
            watchersLimit: channelQuery.watchersLimit
        )
        includeScheduledMessages = channelQuery.includeScheduledMessages
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        try options.encode(to: encoder)

        // Only needed for channel creation
        try container.encodeIfPresent(channelInput, forKey: .data)

        try pagination.map { try container.encode($0, forKey: .messages) }
        try membersPagination.map { try container.encode($0, forKey: .members) }
        try watchersLimit.map { try container.encode(Pagination(pageSize: $0), forKey: .watchers) }
    }
}

extension ChannelQuery {
    var endpoint: Endpoint<ChannelStateResponse> {
        let request = ChannelGetOrCreateRequest(
            data: channelInput,
            includeScheduledMessages: includeScheduledMessages ? true : nil,
            members: membersPagination?.toPaginationParams(),
            messages: pagination?.toMessagePaginationParams(),
            presence: options.contains(.presence),
            state: options.contains(.state),
            watch: options.contains(.watch),
            watchers: watchersLimit.map { Pagination(pageSize: $0).toPaginationParams() }
        )
        let requiresConnectionId = options.contains(oneOf: [.presence, .watch])
        if let id {
            return .getOrCreateChannel(
                type: type.rawValue,
                id: id,
                channelGetOrCreateRequest: request,
                requiresConnectionId: requiresConnectionId
            )
        }
        return .getOrCreateDistinctChannel(
            type: type.rawValue,
            channelGetOrCreateRequest: request,
            requiresConnectionId: requiresConnectionId
        )
    }
}
