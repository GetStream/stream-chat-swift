//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

extension SearchAllResponse {
    func asModel(currentUserId: UserId?) -> UnifiedSearchResults {
        UnifiedSearchResults(
            messages: messages?.asModel(currentUserId: currentUserId),
            users: users?.asModel(),
            channels: channels?.asModel(currentUserId: currentUserId),
            messagesWarning: messages?.resultsWarning?.asModel()
        )
    }
}

extension SearchAllMessagesSection {
    func asModel(currentUserId: UserId?) -> UnifiedSearchSection<UnifiedSearchMessageResult> {
        UnifiedSearchSection(
            items: (results ?? []).compactMap { $0.asModel(currentUserId: currentUserId) },
            next: next,
            error: error?.asModel(),
            isCursorRejected: warning?.code == .cursorRejected
        )
    }
}

extension SearchAllUsersSection {
    func asModel() -> UnifiedSearchSection<ChatUser> {
        UnifiedSearchSection(
            items: (users ?? []).map { $0.asModel() },
            next: next,
            error: error?.asModel(),
            isCursorRejected: warning?.code == .cursorRejected
        )
    }
}

extension SearchAllChannelsSection {
    func asModel(currentUserId: UserId?) -> UnifiedSearchSection<ChatChannel> {
        UnifiedSearchSection(
            items: (channels ?? []).map {
                $0.asModel(
                    currentUserId: currentUserId,
                    currentlyTypingUsers: nil,
                    typingUsers: nil,
                    unreadCount: nil
                )
            },
            next: next,
            error: error?.asModel(),
            isCursorRejected: warning?.code == .cursorRejected
        )
    }
}

extension SearchAllSectionError {
    func asModel() -> UnifiedSearchSectionError {
        UnifiedSearchSectionError(code: .init(rawValue: code.rawValue), message: message)
    }
}

extension SearchWarning {
    func asModel() -> UnifiedSearchMessagesWarning {
        UnifiedSearchMessagesWarning(
            description: warningDescription,
            code: warningCode,
            searchedChannelCount: channelSearchCount
        )
    }
}

extension SearchResult {
    func asModel(currentUserId: UserId?) -> UnifiedSearchMessageResult? {
        message.asModel(currentUserId: currentUserId, matchedTerms: matchedTerms ?? [])
    }
}

extension SearchResultMessage {
    func asModel(currentUserId: UserId?, matchedTerms: [String] = []) -> UnifiedSearchMessageResult? {
        guard let cid = (try? ChannelId(cid: cid)) ?? channel?.cid else {
            log.warning("Skipping search result \(id): the channel id \(self.cid) is invalid")
            return nil
        }
        return UnifiedSearchMessageResult(
            message: asMessageResponse().asModel(cid: cid, currentUserId: currentUserId, channelReads: []),
            channel: channel?.asModel(),
            matchedTerms: matchedTerms
        )
    }
}
