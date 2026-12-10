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
            items: (results ?? []).compactMap { $0.message.asModel(currentUserId: currentUserId) },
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

extension SearchResultMessage {
    func asModel(currentUserId: UserId?) -> UnifiedSearchMessageResult? {
        guard let cid = (try? ChannelId(cid: cid)) ?? channel?.cid else {
            log.warning("Skipping search result \(id): the channel id \(self.cid) is invalid")
            return nil
        }
        return UnifiedSearchMessageResult(
            message: asMessageResponse().asModel(cid: cid, currentUserId: currentUserId, channelReads: []),
            channel: channel?.asModel()
        )
    }
}

extension UnifiedSearchResults {
    // When every requested section fails, which a request for one entity does as soon as its
    // section fails, the server answers with an error for the whole request instead of a section
    // error: 503 with code 132 if a failure can be retried, otherwise 500 or 403. Its message
    // lists the failures as "all sections failed: users=backend_timeout, channels=unsupported".
    // They are mapped back to failed sections, so a failure looks the same however many
    // entities were requested.
    init?(allSectionsFailedError error: Error, query: UnifiedSearchQuery) {
        guard let apiError = (error as? ClientError)?.apiError else { return nil }
        let isUnavailable = apiError.code == Self.allSectionsUnavailableErrorCode
        guard isUnavailable || apiError.message.contains("all sections failed") else { return nil }

        let fallbackCode: UnifiedSearchSectionError.Code = if isUnavailable || apiError.statusCode == 503 {
            .backendUnavailable
        } else if apiError.statusCode == 403 {
            .unsupported
        } else {
            .internalError
        }
        func sectionError(for entity: UnifiedSearchEntity) -> UnifiedSearchSectionError? {
            guard query.entities.contains(entity) else { return nil }
            let code = apiError.message
                .range(of: entity.rawValue + "=")
                .map { apiError.message[$0.upperBound...].prefix { $0.isLetter || $0 == "_" } }
                .flatMap { $0.isEmpty ? nil : UnifiedSearchSectionError.Code(rawValue: String($0)) }
            return UnifiedSearchSectionError(code: code ?? fallbackCode, message: apiError.message)
        }
        self.init(
            messages: sectionError(for: .messages).map { UnifiedSearchSection(error: $0) },
            users: sectionError(for: .users).map { UnifiedSearchSection(error: $0) },
            channels: sectionError(for: .channels).map { UnifiedSearchSection(error: $0) }
        )
    }

    private static let allSectionsUnavailableErrorCode = 132
}
