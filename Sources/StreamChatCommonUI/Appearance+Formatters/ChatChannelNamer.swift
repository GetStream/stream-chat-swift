//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation
import StreamChat

/// Generates a name for the given channel, given the current user's id.
///
/// The priority order is:
/// - Assigned name of the channel, if not empty
/// - Name generated from cached members of the channel
///
/// Examples:
/// - If channel has some name, ie. `Channel 1`, this returns `Channel 1`
/// - If channel has no name and has 2 other members,
/// returns name of the members in alphabetic order: `Leia and Luke`
/// - If channel has no name and has more than 2 other members,
/// returns name of the members in alphabetic order with how many members left: `Leia, Luke and 5 more`
///  - If channel has no name and only the current user as a member, shows the current user's name
///  - If channel has no name and no members, this returns `nil`
///
/// - Parameters:
///   - maxMemberNames: Maximum number of visible members in Channel defaults to `2`
///   - separator: Separator of the members, defaults to `y`
/// - Returns: A closure with 2 parameters carrying `channel` used for name generation and `currentUserId` to decide
/// which members' names are going to be displayed
public func DefaultChatChannelNamer(
    maxMemberNames: Int = 2,
    separator: String = ","
) -> (_ channel: ChatChannel, _ currentUserId: UserId?) -> String? {
    { channel, currentUserId in
        defaultChannelName(
            name: channel.name,
            members: channel.lastActiveMembers,
            currentUserId: currentUserId,
            maxMemberNames: maxMemberNames,
            separator: separator
        )
    }
}

func defaultChannelName(
    name: String?,
    members: [ChatChannelMember],
    currentUserId: UserId?,
    maxMemberNames: Int = 2,
    separator: String = ","
) -> String? {
    if let channelName = name, !channelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        // If there's an assigned name and it's not empty, we use it
        return channelName
    } else {
        // Otherwise we generate the name from members
        let memberNames = members.filter { $0.id != currentUserId }.compactMap(\.name).sorted()
        let prefixedMemberNames = memberNames.prefix(maxMemberNames)
        let channelName: String
        if prefixedMemberNames.isEmpty {
            // This channel only has current user as member
            if let currentUser = members.first(where: { $0.id == currentUserId }) {
                channelName = nameOrId(currentUser.name, currentUser.id)
            } else {
                return nil
            }
        } else {
            // This channel has exactly 2 members
            // Name it as "Darth Maul and Darth Vader
            if memberNames.count == 2 {
                channelName = "\(prefixedMemberNames.first!) \(L10n.Channel.Name.and) \(prefixedMemberNames.last!)"
                // This channel has more than 2 members
                // Name it as "Darth Maul, Darth Vader and <n> more"
            } else {
                channelName = prefixedMemberNames
                    .joined(separator: "\(separator) ")
                    + (
                        memberNames.count > maxMemberNames
                            ? " \(L10n.Channel.Name.andXMore(memberNames.count - maxMemberNames))"
                            : ""
                    )
            }
        }
        return channelName
    }
}

/// Entities such as `User`, `Member` and `Channel` have both `name` and `id`, and `name` is preferred for display.
/// However, `name` and exists but can be empty, in that case we display `id`.
/// This helper encapsulates choosing logic between `name` and `id`
/// - Parameters:
///   - name: name of the entity.
///   - id: id of the entity
/// - Returns: `name` if it exists and not empty, otherwise `id`
private func nameOrId(_ name: String?, _ id: String) -> String {
    if let name = name, !name.isEmpty {
        return name
    } else {
        return id
    }
}
