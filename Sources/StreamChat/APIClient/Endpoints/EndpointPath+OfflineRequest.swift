//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

import Foundation

extension EndpointPath {
    var shouldBeQueuedOffline: Bool {
        switch self {
        case .createDraft,
             .deleteDraft,
             .deleteMessage,
             .deleteReaction,
             .sendMessage,
             .sendReaction,
             .updateMessage,
             .updateMessagePartial:
            return true
        case .addUserGroupMembers,
             .ban,
             .blockUsers,
             .castPollVote,
             .connect,
             .custom,
             .createDevice,
             .createGuest,
             .createMessageMark,
             .createPoll,
             .createPollOption,
             .createReminder,
             .createUserGroup,
             .deleteChannel,
             .deleteChannelFile,
             .deleteChannelImage,
             .deleteDevice,
             .deleteFile,
             .deleteImage,
             .deletePoll,
             .deletePollOption,
             .deletePollVote,
             .deleteReminder,
             .deleteScheduledMessage,
             .deleteUserGroup,
             .flag,
             .getApp,
             .getBlockedUsers,
             .getDraft,
             .getMessage,
             .getOG,
             .getOrCreateChannel,
             .getOrCreateDistinctChannel,
             .getPinnedMessages,
             .getReactions,
             .getReplies,
             .getThread,
             .getUserGroup,
             .getUserLiveLocations,
             .groupedQueryChannels,
             .hideChannel,
             .listDevices,
             .listUserGroups,
             .markChannelsRead,
             .markDelivered,
             .markRead,
             .markUnread,
             .mute,
             .muteChannel,
             .queryBannedUsers,
             .queryChannels,
             .queryDrafts,
             .queryMembers,
             .queryMessageMarks,
             .queryPollVotes,
             .queryPolls,
             .queryReactions,
             .queryReminders,
             .queryScheduledMessages,
             .queryThreads,
             .queryUsers,
             .removeUserGroupMembers,
             .runMessageAction,
             .search,
             .searchAll,
             .searchRoles,
             .searchUserGroups,
             .sendEvent,
             .sendScheduledMessageNow,
             .showChannel,
             .stopWatchingChannel,
             .sync,
             .transcribeMessage,
             .translateMessage,
             .truncateChannel,
             .unban,
             .unblockUsers,
             .unmute,
             .unmuteChannel,
             .unreadCounts,
             .updateChannel,
             .updateChannelPartial,
             .updateLiveLocation,
             .updateMemberPartial,
             .updatePoll,
             .updatePollOption,
             .updatePollPartial,
             .updatePushNotificationPreferences,
             .updateReminder,
             .updateScheduledMessage,
             .updateThreadPartial,
             .updateUserGroup,
             .updateUsersPartial,
             .uploadChannelFile,
             .uploadChannelImage,
             .uploadFile,
             .uploadImage:
            return false
        }
    }
}

extension Endpoint {
    var shouldBeQueuedOffline: Bool {
        // The `MessageScheduler` sends a scheduled message again once connected, and replaying it would add it to the channel.
        if (body as? SendMessageRequest)?.scheduledAt != nil {
            return false
        }
        return path.shouldBeQueuedOffline
    }
}
