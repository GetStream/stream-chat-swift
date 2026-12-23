//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// The app user's actions on another device. The app under test only receives their events.
public extension BackendRobot {
    /// Marks the channel unread without a message (soft unread).
    @discardableResult
    func markChannelUnreadOnOtherDevice(named channelName: String) -> BackendRobot {
        postUserAction("soft_unread", channelName: channelName)
    }

    /// Marks the channel read.
    @discardableResult
    func markChannelReadOnOtherDevice(named channelName: String) -> BackendRobot {
        postUserAction("read", channelName: channelName)
    }

    /// Sends a message to the channel, without marking it read.
    @discardableResult
    func sendMessageOnOtherDevice(_ text: String, inChannelNamed channelName: String) -> BackendRobot {
        postUserAction("message", channelName: channelName, body: Data(text.utf8))
    }

    /// Reacts to the last message of the channel.
    @discardableResult
    func addReactionOnOtherDevice(inChannelNamed channelName: String) -> BackendRobot {
        postUserAction("reaction", channelName: channelName)
    }

    private func postUserAction(_ action: String, channelName: String, body: Data = Data()) -> BackendRobot {
        waitForMockServerToStart()
        var components = URLComponents()
        components.queryItems = [URLQueryItem(name: "channel_name", value: channelName)]
        _ = mockServer.postRequest(endpoint: "user/\(action)?\(components.percentEncodedQuery ?? "")", body: body)
        return self
    }
}
