//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

extension Endpoint {
    static func unifiedSearch(
        query: UnifiedSearchQuery,
        cursors: [UnifiedSearchEntity: String] = [:]
    ) -> Endpoint<SearchAllResponse> {
        let next = Dictionary(uniqueKeysWithValues: cursors.map { ($0.key.rawValue, $0.value) })
        return .searchAll(
            searchAllRequest: SearchAllRequest(
                channelsMatchMemberNames: query.matchesChannelMemberNames ? true : nil,
                entities: query.orderedEntities.map(\.rawValue),
                limit: query.limit.map { min(max($0, 1), UnifiedSearchQuery.maximumLimit) },
                messagesIncludeMembers: query.includesMessageChannelMembers ? true : nil,
                next: next.isEmpty ? nil : next,
                query: query.trimmedText
            ),
            requiresConnectionId: false
        )
    }
}
