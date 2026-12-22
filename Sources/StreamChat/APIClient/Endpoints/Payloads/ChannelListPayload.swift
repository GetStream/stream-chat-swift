//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

typealias ChannelListPayload = QueryChannelsResponse
typealias ChannelPayload = ChannelStateResponse
typealias ChannelReadPayload = ReadStateResponse
typealias PredefinedFilterPayload = ParsedPredefinedFilterResponse

/// A channel config.
public final class ChannelConfig: Codable, Sendable {
    private enum CodingKeys: String, CodingKey {
        case reactionsEnabled = "reactions"
        case typingEventsEnabled = "typing_events"
        case deliveryEventsEnabled = "delivery_events"
        case readEventsEnabled = "read_events"
        case connectEventsEnabled = "connect_events"
        case uploadsEnabled = "uploads"
        case repliesEnabled = "replies"
        case quotesEnabled = "quotes"
        case searchEnabled = "search"
        case mutesEnabled = "mutes"
        case pollsEnabled = "polls"
        case urlEnrichmentEnabled = "url_enrichment"
        case messageRetention = "message_retention"
        case maxMessageLength = "max_message_length"
        case commands
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case skipLastMsgAtUpdateForSystemMsg = "skip_last_msg_update_for_system_msgs"
        case messageRemindersEnabled = "user_message_reminders"
        case sharedLocationsEnabled = "shared_locations"
        case voiceTranscriptionEnabled = "voice_transcription"
        case scheduledMessagesMaxPerChannel = "scheduled_messages_max_per_channel"
        case scheduledMessagesMaxPerUser = "scheduled_messages_max_per_user"
        case scheduledMessagesMaxLeadTime = "scheduled_messages_max_lead_time_seconds"
        case scheduledMessagesMinLeadTime = "scheduled_messages_min_lead_time_seconds"
        case markTypes = "mark_types"
        case messageEditWindow = "message_edit_window"
        case messageDeleteWindow = "message_delete_window"
    }

    /// If users are allowed to add reactions to messages. Enabled by default.
    public let reactionsEnabled: Bool
    /// Controls if typing indicators are shown. Enabled by default.
    public let typingEventsEnabled: Bool
    /// Controls whether the chat shows how far you've read. Enabled by default.
    public let readEventsEnabled: Bool
    /// Controls whether messages delivered events are handled. Disabled by default.
    public let deliveryEventsEnabled: Bool
    /// Determines if events are fired for connecting and disconnecting to a chat. Enabled by default.
    public let connectEventsEnabled: Bool
    /// Enables uploads.
    public let uploadsEnabled: Bool
    /// Enables message thread replies. Enabled by default.
    public let repliesEnabled: Bool
    /// Enables quoting of messages. Enabled by default.
    public let quotesEnabled: Bool
    /// Controls if messages should be searchable (this is a premium feature). Disabled by default.
    public let searchEnabled: Bool
    /// Determines if users are able to mute other users. Enabled by default.
    public let mutesEnabled: Bool
    /// Determines if URL enrichment enabled to show they as attachments. Enabled by default.
    public let urlEnrichmentEnabled: Bool
    /// A number of days or infinite. Infinite by default.
    public let messageRetention: String
    /// The max message length. 5000 by default.
    public let maxMessageLength: Int
    /// An array of commands, e.g. /giphy.
    public let commands: [Command]
    /// A channel created date.
    public let createdAt: Date
    /// A channel updated date.
    public let updatedAt: Date
    /// Determines if polls are enabled.
    public let pollsEnabled: Bool
    /// Determines if system messages should not update the last message at date.
    public let skipLastMsgAtUpdateForSystemMsg: Bool
    /// Determines if user message reminders are enabled.
    public let messageRemindersEnabled: Bool
    /// Determines if shared locations are enabled.
    public let sharedLocationsEnabled: Bool
    /// Determines if voice recordings sent to the channel are transcribed automatically. Disabled by default.
    ///
    /// Transcripts can still be requested on demand when this is disabled.
    public let voiceTranscriptionEnabled: Bool
    /// How many pending scheduled messages the current user can have in the channel.
    ///
    /// `nil` when scheduled messages are disabled for the app.
    public let scheduledMessagesMaxPerChannel: Int?
    /// How many pending scheduled messages the current user can have across all channels.
    ///
    /// `nil` when scheduled messages are disabled for the app.
    public let scheduledMessagesMaxPerUser: Int?
    /// How far ahead, in seconds, a message can be scheduled.
    ///
    /// `nil` when scheduled messages are disabled for the app.
    public let scheduledMessagesMaxLeadTime: TimeInterval?
    /// The minimum time ahead, in seconds, a message is scheduled for. The server moves an earlier date to the next
    /// whole minute after it, instead of rejecting it.
    ///
    /// `nil` when scheduled messages are disabled for the app.
    public let scheduledMessagesMinLeadTime: TimeInterval?
    /// The mark types members can put on messages in channels of this type, such as ``MessageMarkType/played``.
    ///
    /// Empty when message marks are off for the channel type.
    public let markTypes: [MessageMarkType]
    /// How long, in seconds after sending, the author can edit a message. 0 means no limit.
    ///
    /// Users who can update any message are not limited. See ``ChatChannel/isEditWindowExpired(for:)``.
    public let messageEditWindow: TimeInterval
    /// How long, in seconds after sending, the author can delete a message. 0 means no limit.
    ///
    /// Users who can delete any message are not limited. See ``ChatChannel/isDeleteWindowExpired(for:)``.
    public let messageDeleteWindow: TimeInterval

    public required init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        reactionsEnabled = try container.decode(Bool.self, forKey: .reactionsEnabled)
        typingEventsEnabled = try container.decode(Bool.self, forKey: .typingEventsEnabled)
        readEventsEnabled = try container.decode(Bool.self, forKey: .readEventsEnabled)
        deliveryEventsEnabled = try container.decodeIfPresent(Bool.self, forKey: .deliveryEventsEnabled) ?? false
        connectEventsEnabled = try container.decode(Bool.self, forKey: .connectEventsEnabled)
        uploadsEnabled = try container.decodeIfPresent(Bool.self, forKey: .uploadsEnabled) ?? false
        repliesEnabled = try container.decode(Bool.self, forKey: .repliesEnabled)
        quotesEnabled = try container.decode(Bool.self, forKey: .quotesEnabled)
        searchEnabled = try container.decode(Bool.self, forKey: .searchEnabled)
        mutesEnabled = try container.decode(Bool.self, forKey: .mutesEnabled)
        urlEnrichmentEnabled = try container.decode(Bool.self, forKey: .urlEnrichmentEnabled)
        messageRetention = try container.decode(String.self, forKey: .messageRetention)
        maxMessageLength = try container.decode(Int.self, forKey: .maxMessageLength)
        let commands = try container.decodeIfPresent([Command].self, forKey: .commands) ?? []
        // We exclude the flag commands since it's not implemented by backend
        // and it'll be removed soon.
        // TODO: Remove this line of code when backend stops sending the `flag` command
        self.commands = commands.filter { $0.name != "flag" }

        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        pollsEnabled = try container.decodeIfPresent(Bool.self, forKey: .pollsEnabled) ?? false
        skipLastMsgAtUpdateForSystemMsg = try container.decodeIfPresent(Bool.self, forKey: .skipLastMsgAtUpdateForSystemMsg) ?? false
        messageRemindersEnabled = try container.decodeIfPresent(Bool.self, forKey: .messageRemindersEnabled) ?? false
        sharedLocationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .sharedLocationsEnabled) ?? false
        voiceTranscriptionEnabled = try container.decodeIfPresent(Bool.self, forKey: .voiceTranscriptionEnabled) ?? false
        scheduledMessagesMaxPerChannel = try container.decodeIfPresent(Int.self, forKey: .scheduledMessagesMaxPerChannel)
        scheduledMessagesMaxPerUser = try container.decodeIfPresent(Int.self, forKey: .scheduledMessagesMaxPerUser)
        scheduledMessagesMaxLeadTime = try container.decodeIfPresent(TimeInterval.self, forKey: .scheduledMessagesMaxLeadTime)
        scheduledMessagesMinLeadTime = try container.decodeIfPresent(TimeInterval.self, forKey: .scheduledMessagesMinLeadTime)
        markTypes = try container.decodeIfPresent([MessageMarkType].self, forKey: .markTypes) ?? []
        messageEditWindow = try container.decodeIfPresent(TimeInterval.self, forKey: .messageEditWindow) ?? 0
        messageDeleteWindow = try container.decodeIfPresent(TimeInterval.self, forKey: .messageDeleteWindow) ?? 0
    }

    internal required init(
        reactionsEnabled: Bool = false,
        typingEventsEnabled: Bool = false,
        readEventsEnabled: Bool = false,
        deliveryEventsEnabled: Bool = false,
        connectEventsEnabled: Bool = false,
        uploadsEnabled: Bool = false,
        repliesEnabled: Bool = false,
        quotesEnabled: Bool = false,
        searchEnabled: Bool = false,
        mutesEnabled: Bool = false,
        pollsEnabled: Bool = false,
        urlEnrichmentEnabled: Bool = false,
        skipLastMsgAtUpdateForSystemMsg: Bool = false,
        messageRemindersEnabled: Bool = false,
        sharedLocationsEnabled: Bool = false,
        voiceTranscriptionEnabled: Bool = false,
        scheduledMessagesMaxPerChannel: Int? = nil,
        scheduledMessagesMaxPerUser: Int? = nil,
        scheduledMessagesMaxLeadTime: TimeInterval? = nil,
        scheduledMessagesMinLeadTime: TimeInterval? = nil,
        markTypes: [MessageMarkType] = [],
        messageEditWindow: TimeInterval = 0,
        messageDeleteWindow: TimeInterval = 0,
        messageRetention: String = "",
        maxMessageLength: Int = 0,
        commands: [Command] = [],
        createdAt: Date = .init(),
        updatedAt: Date = .init()
    ) {
        self.reactionsEnabled = reactionsEnabled
        self.typingEventsEnabled = typingEventsEnabled
        self.readEventsEnabled = readEventsEnabled
        self.deliveryEventsEnabled = deliveryEventsEnabled
        self.connectEventsEnabled = connectEventsEnabled
        self.uploadsEnabled = uploadsEnabled
        self.repliesEnabled = repliesEnabled
        self.quotesEnabled = quotesEnabled
        self.searchEnabled = searchEnabled
        self.mutesEnabled = mutesEnabled
        self.urlEnrichmentEnabled = urlEnrichmentEnabled
        self.messageRetention = messageRetention
        self.maxMessageLength = maxMessageLength
        self.commands = commands
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.pollsEnabled = pollsEnabled
        self.skipLastMsgAtUpdateForSystemMsg = skipLastMsgAtUpdateForSystemMsg
        self.messageRemindersEnabled = messageRemindersEnabled
        self.sharedLocationsEnabled = sharedLocationsEnabled
        self.voiceTranscriptionEnabled = voiceTranscriptionEnabled
        self.scheduledMessagesMaxPerChannel = scheduledMessagesMaxPerChannel
        self.scheduledMessagesMaxPerUser = scheduledMessagesMaxPerUser
        self.scheduledMessagesMaxLeadTime = scheduledMessagesMaxLeadTime
        self.scheduledMessagesMinLeadTime = scheduledMessagesMinLeadTime
        self.markTypes = markTypes
        self.messageEditWindow = messageEditWindow
        self.messageDeleteWindow = messageDeleteWindow
    }
}
