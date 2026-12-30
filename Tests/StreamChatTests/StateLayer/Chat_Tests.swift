//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class Chat_Tests: XCTestCase {
    private var env: TestEnvironment!
    private var chat: Chat!
    private var channelId: ChannelId!
    private var currentUserId: UserId!
    private var expectedTestError: TestError!
    
    @MainActor override func setUp() async throws {
        channelId = ChannelId.unique
        currentUserId = .unique
        env = TestEnvironment()
        expectedTestError = TestError()
        try await setUpChat(usesMockedUpdaters: true)
    }

    override func tearDownWithError() throws {
        env.cleanUp()
        channelId = nil
        chat = nil
        currentUserId = nil
        env = nil
        expectedTestError = nil
    }
    
    // MARK: - Accessing the State
    
    func test_get_whenLocalStoreHasState_thenGetResetsState() async throws {
        // Existing state
        let initialChannelPayload = makeChannelPayload(
            messageCount: 10,
            memberCount: 9,
            watcherCount: 8,
            createdAtOffset: 0
        )
        env.client.mockAPIClient.test_mockResponseResult(.success(initialChannelPayload))
        try await setUpChat(usesMockedUpdaters: false)
        try await chat.get(watch: true)
        
        // Recreate the chat which simulates a new session and loading the state from the store
        try await setUpChat(usesMockedUpdaters: false)
        await XCTAssertEqual(10, chat.state.messages.count)
        await XCTAssertEqual(9, chat.state.members.count)
        await XCTAssertEqual(8, chat.state.watchers.count)
        
        let nextPayload = makeChannelPayload(
            messageCount: 3,
            memberCount: 2,
            watcherCount: 1,
            createdAtOffset: 0
        )
        env.client.mockAPIClient.test_mockResponseResult(.success(nextPayload))
        try await chat.get(watch: true)
        
        await XCTAssertEqual(3, chat.state.messages.count)
        await XCTAssertEqual(2, chat.state.members.count)
        await XCTAssertEqual(2, chat.state.channel?.reads.count ?? 0)
        await XCTAssertEqual(1, chat.state.watchers.count)
        await XCTAssertEqual(nextPayload.messages.map(\.id), chat.state.messages.map(\.id))
        await XCTAssertEqual(nextPayload.members.map(\.user?.id), chat.state.members.map(\.id))
        await XCTAssertEqual(nextPayload.watchers?.map(\.id), chat.state.watchers.map(\.id))
    }
    
    func test_get_whenLocalStoreHasNoState_thenGetFetchesState() async throws {
        try await setUpChat(usesMockedUpdaters: false)
        await XCTAssertEqual(0, chat.state.messages.count)
        await XCTAssertEqual(0, chat.state.members.count)
        await XCTAssertEqual(0, chat.state.watchers.count)
        
        let nextPayload = makeChannelPayload(
            messageCount: 3,
            memberCount: 2,
            watcherCount: 1,
            createdAtOffset: 0
        )
        env.client.mockAPIClient.test_mockResponseResult(.success(nextPayload))
        try await chat.get(watch: true)
        
        await XCTAssertEqual(3, chat.state.messages.count)
        await XCTAssertEqual(2, chat.state.members.count)
        await XCTAssertEqual(2, chat.state.channel?.reads.count ?? 0)
        await XCTAssertEqual(1, chat.state.watchers.count)
        await XCTAssertEqual(nextPayload.messages.map(\.id), chat.state.messages.map(\.id))
        await XCTAssertEqual(nextPayload.members.map(\.user?.id), chat.state.members.map(\.id))
        await XCTAssertEqual(nextPayload.watchers?.map(\.id), chat.state.watchers.map(\.id))
    }
    
    func test_get_whenDefaultMemberSorting_thenMembersAndChannelReadsAreLoaded() async throws {
        try await setUpChat(usesMockedUpdaters: false, customMemberSorting: false)
        await XCTAssertEqual(0, chat.state.messages.count)
        await XCTAssertEqual(0, chat.state.members.count)
        await XCTAssertEqual(0, chat.state.watchers.count)
        
        let nextPayload = makeChannelPayload(
            messageCount: 3,
            memberCount: 2,
            watcherCount: 1,
            createdAtOffset: 0
        )
        env.client.mockAPIClient.test_mockResponseResult(.success(nextPayload))
        try await chat.get(watch: true)
        
        await XCTAssertEqual(3, chat.state.messages.count)
        await XCTAssertEqual(2, chat.state.members.count)
        await XCTAssertEqual(2, chat.state.channel?.reads.count ?? 0)
        await XCTAssertEqual(1, chat.state.watchers.count)
        await XCTAssertEqual(nextPayload.messages.map(\.id), chat.state.messages.map(\.id))
        await XCTAssertEqual(nextPayload.members.compactMap(\.user?.id).sorted(), chat.state.members.map(\.id).sorted())
        await XCTAssertEqual(nextPayload.watchers?.map(\.id), chat.state.watchers.map(\.id))
    }
        
    func test_startWatching_whenChannelUpdaterSucceeds_thenStartWatchingActionSucceeds() async throws {
        env.channelUpdaterMock.startWatching_completion_result = .success(())
        try await chat.watch()
        XCTAssertEqual(channelId, env.channelUpdaterMock.startWatching_cid)
    }
    
    func test_startWatching_whenChannelUpdaterFails_thenStartWatchingActionSucceeds() async throws {
        env.channelUpdaterMock.startWatching_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(try await chat.watch(), expectedTestError)
        XCTAssertEqual(channelId, env.channelUpdaterMock.startWatching_cid)
    }
    
    func test_stopWatching_whenChannelUpdaterSucceeds_thenStopWatchingActionSucceeds() async throws {
        env.channelUpdaterMock.stopWatching_completion_result = .success(())
        try await chat.stopWatching()
        XCTAssertEqual(channelId, env.channelUpdaterMock.stopWatching_cid)
    }
    
    func test_stopWatching_whenChannelUpdaterFails_thenStopWatchingActionSucceeds() async throws {
        env.channelUpdaterMock.stopWatching_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(try await chat.stopWatching(), expectedTestError)
        XCTAssertEqual(channelId, env.channelUpdaterMock.stopWatching_cid)
    }

    func test_stopWatching_untracksChatAndClearsWatchBeforeHTTPCompletes() async throws {
        env.channelUpdaterMock.startWatching_completion_result = .success(())
        try await chat.watch()
        XCTAssertTrue(env.client.syncRepository.activeChats.contains(chat))
        let watchingBefore = await chat.state.channelQuery.options.contains(.watch)
        XCTAssertTrue(watchingBefore)

        env.channelUpdaterMock.startWatching_completion_result = nil
        env.channelUpdaterMock.stopWatching_completion_result = nil
        let stopStarted = expectation(description: "stopWatching HTTP started")
        env.channelUpdaterMock.stopWatching_onCalled = {
            stopStarted.fulfill()
        }

        let stopTask = Task { try await self.chat.stopWatching() }
        await fulfillment(of: [stopStarted], timeout: defaultTimeout)

        XCTAssertFalse(env.client.syncRepository.activeChats.contains(chat))
        let watchingDuringStop = await chat.state.channelQuery.options.contains(.watch)
        XCTAssertFalse(watchingDuringStop)
        XCTAssertFalse(chat.watchState.isWatching)

        let didRecover = try await chat.recoverWatch(in: env.client.syncRepository)
        XCTAssertFalse(didRecover)
        XCTAssertEqual(env.channelUpdaterMock.startWatching_callCount, 1)

        env.channelUpdaterMock.stopWatching_completion?(nil)
        try await stopTask.value
    }

    func test_watch_whenOverlappedByStopWatching_staysNotWatchingAndSendsCompensatingStop() async throws {
        let watchStarted = expectation(description: "watch HTTP started")
        env.channelUpdaterMock.startWatching_onCalled = {
            watchStarted.fulfill()
        }

        let watchTask = Task { try await self.chat.watch() }
        await fulfillment(of: [watchStarted], timeout: defaultTimeout)
        let delayedWatchCompletion = try XCTUnwrap(env.channelUpdaterMock.startWatching_completion)

        env.channelUpdaterMock.stopWatching_completion_result = .success(())
        try await chat.stopWatching()
        XCTAssertFalse(env.client.syncRepository.activeChats.contains(chat))
        XCTAssertEqual(env.channelUpdaterMock.stopWatching_callCount, 1)

        delayedWatchCompletion(nil)
        try await watchTask.value

        XCTAssertFalse(env.client.syncRepository.activeChats.contains(chat))
        let watchingAfter = await chat.state.channelQuery.options.contains(.watch)
        XCTAssertFalse(watchingAfter)
        XCTAssertFalse(chat.watchState.isWatching)
        XCTAssertEqual(env.channelUpdaterMock.stopWatching_callCount, 2)
    }

    func test_getWatch_whenOverlappedByStopWatching_staysNotWatchingAndSendsCompensatingStop() async throws {
        let updateStarted = expectation(description: "get(watch: true) HTTP started")
        let mockUpdater = env.channelUpdaterMock!
        mockUpdater.update_onCalled = {
            updateStarted.fulfill()
        }

        let getTask = Task { try await self.chat.get(watch: true) }
        await fulfillment(of: [updateStarted], timeout: defaultTimeout)
        let delayedUpdateCompletion = try XCTUnwrap(mockUpdater.update_completion)

        mockUpdater.stopWatching_completion_result = .success(())
        try await chat.stopWatching()
        XCTAssertFalse(env.client.syncRepository.activeChats.contains(chat))
        XCTAssertEqual(mockUpdater.stopWatching_callCount, 1)

        delayedUpdateCompletion(.success(makeChannelPayload(messageCount: 1, createdAtOffset: 0)))
        try await getTask.value

        XCTAssertFalse(env.client.syncRepository.activeChats.contains(chat))
        let watchingAfter = await chat.state.channelQuery.options.contains(.watch)
        XCTAssertFalse(watchingAfter)
        XCTAssertFalse(chat.watchState.isWatching)
        XCTAssertEqual(mockUpdater.stopWatching_callCount, 2)
    }

    func test_watch_whenStopWatchingIsInFlight_waitsForStopBeforeWatching() async throws {
        let stopStarted = expectation(description: "stopWatching HTTP started")
        env.channelUpdaterMock.stopWatching_onCalled = {
            stopStarted.fulfill()
        }

        let stopTask = Task { try await self.chat.stopWatching() }
        await fulfillment(of: [stopStarted], timeout: defaultTimeout)
        let delayedStopCompletion = try XCTUnwrap(env.channelUpdaterMock.stopWatching_completion)

        let watchStarted = expectation(description: "watch HTTP started after stop")
        env.channelUpdaterMock.startWatching_onCalled = {
            watchStarted.fulfill()
        }
        env.channelUpdaterMock.startWatching_completion_result = .success(())

        let watchTask = Task { try await self.chat.watch() }
        await Task.yield()
        XCTAssertEqual(env.channelUpdaterMock.startWatching_callCount, 0)

        delayedStopCompletion(nil)
        try await stopTask.value
        await fulfillment(of: [watchStarted], timeout: defaultTimeout)
        try await watchTask.value

        XCTAssertEqual(env.channelUpdaterMock.startWatching_callCount, 1)
        XCTAssertTrue(env.client.syncRepository.activeChats.contains(chat))
        let watchingAfter = await chat.state.channelQuery.options.contains(.watch)
        XCTAssertTrue(watchingAfter)
    }
    
    // MARK: - Creating a Chat

    @MainActor func test_makeChat_whenMembersHaveRoleAndExtraData_thenChannelInputForwardsThem() async throws {
        env.client.mockAuthenticationRepository.mockedCurrentUserId = currentUserId
        let moderatorId: UserId = .unique
        let memberId: UserId = .unique

        let chat = try env.client.makeChat(
            with: .unique,
            memberInfos: [
                MemberInfo(userId: moderatorId, channelRole: .moderator, extraData: ["department": .string("support")]),
                MemberInfo(userId: memberId)
            ]
        )

        let members = try XCTUnwrap(chat.state.channelQuery.channelInput?.members)
        XCTAssertEqual(Set(members.compactMap(\.userId)), [moderatorId, memberId, currentUserId])
        let moderator = members.first(where: { $0.userId == moderatorId })
        XCTAssertEqual(moderator?.channelRole, "channel_moderator")
        XCTAssertEqual(moderator?.custom, ["department": .string("support")])
        let member = members.first(where: { $0.userId == memberId })
        XCTAssertNil(member?.channelRole)
        XCTAssertNil(member?.custom)
    }

    // MARK: - Archiving and Unarchiving the Channel
    
    func test_archive_whenCurrentUserIdIsNotSet_thenArchivingFails() async throws {
        try await setUpChat(usesMockedUpdaters: true, loggedIn: false)
        await XCTAssertAsyncFailure(
            try await chat.archive(),
            expectedErrorHandler: { error in error is ClientError.CurrentUserDoesNotExist }
        )
    }
    
    func test_archive_whenChannelUpdaterFails_thenExpectedErrorIsThrown() async throws {
        env.memberUpdaterMock.partialUpdate_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(try await chat.archive(), expectedTestError)
        XCTAssertEqual(channelId, env.memberUpdaterMock.partialUpdate_cid)
        XCTAssertEqual(currentUserId, env.memberUpdaterMock.partialUpdate_userId)
        XCTAssertEqual(nil, env.memberUpdaterMock.partialUpdate_request?.unset)
        XCTAssertEqual(["archived": .bool(true)], env.memberUpdaterMock.partialUpdate_request?.set)
    }
    
    func test_archive_whenChannelUpdaterSucceeds_thenArchivingSucceeds() async throws {
        env.memberUpdaterMock.partialUpdate_completion_result = .success(
            ChatChannelMember.mock(
                id: currentUserId,
                pinnedAt: .unique
            )
        )
        try await chat.archive()
        XCTAssertEqual(channelId, env.memberUpdaterMock.partialUpdate_cid)
        XCTAssertEqual(currentUserId, env.memberUpdaterMock.partialUpdate_userId)
        XCTAssertEqual(nil, env.memberUpdaterMock.partialUpdate_request?.unset)
        XCTAssertEqual(["archived": .bool(true)], env.memberUpdaterMock.partialUpdate_request?.set)
    }
    
    func test_unarchive_whenCurrentUserIdIsNotSet_thenUnarchivingFails() async throws {
        try await setUpChat(usesMockedUpdaters: true, loggedIn: false)
        await XCTAssertAsyncFailure(
            try await chat.unarchive(),
            expectedErrorHandler: { error in error is ClientError.CurrentUserDoesNotExist }
        )
    }

    func test_unarchive_whenChannelUpdaterFails_thenExpectedErrorIsThrown() async throws {
        env.memberUpdaterMock.partialUpdate_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(try await chat.unarchive(), expectedTestError)
        XCTAssertEqual(channelId, env.memberUpdaterMock.partialUpdate_cid)
        XCTAssertEqual(currentUserId, env.memberUpdaterMock.partialUpdate_userId)
        XCTAssertEqual(["archived"], env.memberUpdaterMock.partialUpdate_request?.unset)
        XCTAssertEqual(nil, env.memberUpdaterMock.partialUpdate_request?.set)
    }
    
    func test_unarchive_whenChannelUpdaterSucceeds_thenUnarchivingSucceeds() async throws {
        env.memberUpdaterMock.partialUpdate_completion_result = .success(
            ChatChannelMember.mock(
                id: currentUserId,
                pinnedAt: nil
            )
        )
        try await chat.unarchive()
        XCTAssertEqual(channelId, env.memberUpdaterMock.partialUpdate_cid)
        XCTAssertEqual(currentUserId, env.memberUpdaterMock.partialUpdate_userId)
        XCTAssertEqual(["archived"], env.memberUpdaterMock.partialUpdate_request?.unset)
        XCTAssertEqual(nil, env.memberUpdaterMock.partialUpdate_request?.set)
    }
    
    // MARK: - Deleting the Channel
    
    func test_delete_whenChannelUpdaterSucceeds_thenDeleteSucceeds() async throws {
        env.channelUpdaterMock.deleteChannel_completion_result = .success(())
        try await chat.delete()
    }
    
    func test_delete_whenChannelUpdaterFails_thenDeleteFails() async throws {
        env.channelUpdaterMock.deleteChannel_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(try await chat.delete(), expectedTestError)
    }
    
    // MARK: - Disabling/Freezing the Channel
    
    func test_freeze_whenChannelUpdaterSucceeds_thenFreezeSucceeds() async throws {
        env.channelUpdaterMock.freezeChannel_completion_result = .success(())
        try await chat.freeze()
        XCTAssertEqual(channelId, env.channelUpdaterMock.freezeChannel_cid)
        XCTAssertEqual(true, env.channelUpdaterMock.freezeChannel_freeze)
    }
    
    func test_freeze_whenChannelUpdaterFails_thenFreezeFails() async throws {
        env.channelUpdaterMock.freezeChannel_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(try await chat.freeze(), expectedTestError)
        XCTAssertEqual(channelId, env.channelUpdaterMock.freezeChannel_cid)
        XCTAssertEqual(true, env.channelUpdaterMock.freezeChannel_freeze)
    }
    
    func test_unfreeze_whenChannelUpdaterSucceeds_thenUnfreezeSucceeds() async throws {
        env.channelUpdaterMock.freezeChannel_completion_result = .success(())
        try await chat.unfreeze()
        XCTAssertEqual(channelId, env.channelUpdaterMock.freezeChannel_cid)
        XCTAssertEqual(false, env.channelUpdaterMock.freezeChannel_freeze)
    }
    
    func test_unfreeze_whenChannelUpdaterFails_thenUnfreezeFails() async throws {
        env.channelUpdaterMock.freezeChannel_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(try await chat.unfreeze(), expectedTestError)
        XCTAssertEqual(channelId, env.channelUpdaterMock.freezeChannel_cid)
        XCTAssertEqual(false, env.channelUpdaterMock.freezeChannel_freeze)
    }

    // MARK: - Typing Indicators

    func test_keystroke_whenChannelCannotSendTypingEvents_doesNotMakeAPIRequest() async throws {
        try await setUpChatWithLoadedChannel(ownCapabilities: [])

        try await chat.keystroke()

        XCTAssertNil(env.client.mockAPIClient.request_endpoint)
    }

    func test_stopTyping_whenChannelCannotSendTypingEvents_doesNotMakeAPIRequest() async throws {
        try await setUpChatWithLoadedChannel(ownCapabilities: [])

        try await chat.stopTyping()

        XCTAssertNil(env.client.mockAPIClient.request_endpoint)
    }

    func test_keystroke_whenChannelCanSendTypingEvents_makesAPIRequest() async throws {
        try await setUpChatWithLoadedChannel(ownCapabilities: [ChannelCapability.sendTypingEvents.rawValue])
        env.client.mockAPIClient.test_mockResponseResult(Result<EmptyResponse, Error>.success(EmptyResponse()))

        try await chat.keystroke()

        let expectedEndpoint: Endpoint<EmptyResponse> = .startTypingEvent(cid: channelId, parentMessageId: nil)
        XCTAssertEqual(env.client.mockAPIClient.request_endpoint, AnyEndpoint(expectedEndpoint))
    }

    func test_stopTyping_whenChannelCanSendTypingEvents_makesAPIRequest() async throws {
        try await setUpChatWithLoadedChannel(ownCapabilities: [ChannelCapability.sendTypingEvents.rawValue])
        env.client.mockAPIClient.test_mockResponseResult(Result<EmptyResponse, Error>.success(EmptyResponse()))

        try await chat.stopTyping()

        let expectedEndpoint: Endpoint<EmptyResponse> = .stopTypingEvent(cid: channelId, parentMessageId: nil)
        XCTAssertEqual(env.client.mockAPIClient.request_endpoint, AnyEndpoint(expectedEndpoint))
    }

    // MARK: - Invites
    
    func test_acceptInvite_whenChannelUpdaterSucceeds_thenAcceptInviteSucceeds() async throws {
        env.channelUpdaterMock.acceptInvite_completion_result = .success(())
        try await chat.acceptInvite()
        XCTAssertEqual(channelId, env.channelUpdaterMock.acceptInvite_cid)
        XCTAssertEqual(nil, env.channelUpdaterMock.acceptInvite_message)
        
        env.channelUpdaterMock.acceptInvite_completion_result = .success(())
        try await chat.acceptInvite(with: "My system message")
        XCTAssertEqual(channelId, env.channelUpdaterMock.acceptInvite_cid)
        XCTAssertEqual("My system message", env.channelUpdaterMock.acceptInvite_message)
    }
    
    func test_acceptInvite_whenChannelUpdaterFails_thenAcceptInviteFails() async throws {
        env.channelUpdaterMock.acceptInvite_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(try await chat.acceptInvite(), expectedTestError)
        await XCTAssertAsyncFailure(try await chat.acceptInvite(with: "My system message"), expectedTestError)
    }
    
    func test_inviteMembers_whenChannelUpdaterSucceeds_thenInviteMembersSucceeds() async throws {
        let memberIds: [UserId] = [.unique, .unique]
        env.channelUpdaterMock.inviteMembers_completion_result = .success(())
        try await chat.inviteMembers(memberIds)
        XCTAssertEqual(channelId, env.channelUpdaterMock.inviteMembers_cid)
        XCTAssertEqual(memberIds.sorted(), env.channelUpdaterMock.inviteMembers_userIds?.sorted())
    }
    
    func test_inviteMembers_whenChannelUpdaterFails_thenInviteMembersFails() async throws {
        let memberIds: [UserId] = [.unique, .unique]
        env.channelUpdaterMock.inviteMembers_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(try await chat.inviteMembers(memberIds), expectedTestError)
        XCTAssertEqual(channelId, env.channelUpdaterMock.inviteMembers_cid)
        XCTAssertEqual(memberIds.sorted(), env.channelUpdaterMock.inviteMembers_userIds?.sorted())
    }
    
    func test_rejectMembers_whenChannelUpdaterSucceeds_thenRejectMembersSucceeds() async throws {
        env.channelUpdaterMock.rejectInvite_completion_result = .success(())
        try await chat.rejectInvite()
        XCTAssertEqual(channelId, env.channelUpdaterMock.rejectInvite_cid)
    }
    
    func test_rejectMembers_whenChannelUpdaterFails_thenRejectMembersFails() async throws {
        env.channelUpdaterMock.rejectInvite_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(try await chat.rejectInvite(), expectedTestError)
        XCTAssertEqual(channelId, env.channelUpdaterMock.rejectInvite_cid)
    }
    
    // MARK: - Members
    
    func test_addMembers_whenChannelUpdaterSucceeds_thenAddMembersSucceeds() async throws {
        for hideHistory in [true, false] {
            env.channelUpdaterMock.addMembers_completion_result = .success(())
            let members: [MemberInfo] = [.init(userId: .unique, extraData: nil), .init(userId: .unique, extraData: nil)]
            try await chat.addMembers(members, systemMessage: "My system message", hideHistory: hideHistory)
            XCTAssertEqual(channelId, env.channelUpdaterMock.addMembers_cid)
            XCTAssertEqual(members.map(\.userId).sorted(), env.channelUpdaterMock.addMembers_userIds?.sorted())
            XCTAssertEqual("My system message", env.channelUpdaterMock.addMembers_message)
            XCTAssertEqual(hideHistory, env.channelUpdaterMock.addMembers_hideHistory)
        }
    }
    
    func test_addMembers_whenChannelUpdaterFails_thenAddMembersSucceeds() async throws {
        for hideHistory in [true, false] {
            env.channelUpdaterMock.addMembers_completion_result = .failure(expectedTestError)
            let memberIds: [UserId] = [.unique, .unique]
            
            await XCTAssertAsyncFailure(
                try await chat.addMembers(memberIds, systemMessage: "My system message", hideHistory: hideHistory),
                expectedTestError
            )
            
            XCTAssertEqual(channelId, env.channelUpdaterMock.addMembers_cid)
            XCTAssertEqual(memberIds.sorted(), env.channelUpdaterMock.addMembers_userIds?.sorted())
            XCTAssertEqual("My system message", env.channelUpdaterMock.addMembers_message)
            XCTAssertEqual(hideHistory, env.channelUpdaterMock.addMembers_hideHistory)
        }
    }
    
    func test_addMembers_withHideHistoryBefore_whenChannelUpdaterSucceeds_thenAddMembersSucceeds() async throws {
        env.channelUpdaterMock.addMembers_completion_result = .success(())
        let members: [MemberInfo] = [.init(userId: .unique, extraData: nil), .init(userId: .unique, extraData: nil)]
        let hideHistoryBefore = Date()
        
        try await chat.addMembers(
            members,
            systemMessage: "My system message",
            hideHistory: false,
            hideHistoryBefore: hideHistoryBefore
        )
        
        XCTAssertEqual(channelId, env.channelUpdaterMock.addMembers_cid)
        XCTAssertEqual(members.map(\.userId).sorted(), env.channelUpdaterMock.addMembers_userIds?.sorted())
        XCTAssertEqual("My system message", env.channelUpdaterMock.addMembers_message)
        XCTAssertEqual(false, env.channelUpdaterMock.addMembers_hideHistory)
        XCTAssertEqual(hideHistoryBefore, env.channelUpdaterMock.addMembers_hideHistoryBefore)
    }
    
    func test_addMembers_withHideHistoryBefore_takesPrecedenceOverHideHistory() async throws {
        env.channelUpdaterMock.addMembers_completion_result = .success(())
        let members: [MemberInfo] = [.init(userId: .unique, extraData: nil)]
        let hideHistoryBefore = Date()
        
        // Call with both hideHistory and hideHistoryBefore
        try await chat.addMembers(
            members,
            systemMessage: nil as String?,
            hideHistory: true,
            hideHistoryBefore: hideHistoryBefore
        )
        
        // Verify hideHistoryBefore is passed through
        XCTAssertEqual(hideHistoryBefore, env.channelUpdaterMock.addMembers_hideHistoryBefore)
        // Verify hideHistory is also passed (but hideHistoryBefore takes precedence in the endpoint)
        XCTAssertEqual(true, env.channelUpdaterMock.addMembers_hideHistory)
    }
    
    func test_removeMembers_whenChannelUpdaterSucceeds_thenRemoveMembersSucceeds() async throws {
        env.channelUpdaterMock.removeMembers_completion_result = .success(())
        let memberIds: [UserId] = [.unique, .unique]
        try await chat.removeMembers(memberIds, systemMessage: "My system message")
        XCTAssertEqual(channelId, env.channelUpdaterMock.removeMembers_cid)
        XCTAssertEqual(memberIds.sorted(), env.channelUpdaterMock.removeMembers_userIds?.sorted())
        XCTAssertEqual("My system message", env.channelUpdaterMock.removeMembers_message)
    }
    
    func test_removeMembers_whenChannelUpdaterFails_thenRemoveMembersSucceeds() async throws {
        env.channelUpdaterMock.removeMembers_completion_result = .failure(expectedTestError)
        let memberIds: [UserId] = [.unique, .unique]
        
        await XCTAssertAsyncFailure(
            try await chat.removeMembers(memberIds, systemMessage: "My system message"),
            expectedTestError
        )
        
        XCTAssertEqual(channelId, env.channelUpdaterMock.removeMembers_cid)
        XCTAssertEqual(memberIds.sorted(), env.channelUpdaterMock.removeMembers_userIds?.sorted())
        XCTAssertEqual("My system message", env.channelUpdaterMock.removeMembers_message)
    }
    
    func test_addMembers_withSystemMessageExtraData_passesSystemMessageToChannelUpdater() async throws {
        env.channelUpdaterMock.addMembers_completion_result = .success(())
        let members: [MemberInfo] = [.init(userId: .unique, extraData: nil)]
        let systemMessage = SystemMessage(text: "My system message", extraData: ["warning": .bool(true)])

        try await chat.addMembers(members, systemMessage: systemMessage)

        XCTAssertEqual(systemMessage, env.channelUpdaterMock.addMembers_systemMessage)
        XCTAssertEqual(["warning": .bool(true)], env.channelUpdaterMock.addMembers_systemMessage?.extraData)
    }

    func test_removeMembers_withSystemMessageExtraData_passesSystemMessageToChannelUpdater() async throws {
        env.channelUpdaterMock.removeMembers_completion_result = .success(())
        let memberIds: [UserId] = [.unique]
        let systemMessage = SystemMessage(text: "My system message", extraData: ["warning": .bool(true)])

        try await chat.removeMembers(memberIds, systemMessage: systemMessage)

        XCTAssertEqual(systemMessage, env.channelUpdaterMock.removeMembers_systemMessage)
        XCTAssertEqual(["warning": .bool(true)], env.channelUpdaterMock.removeMembers_systemMessage?.extraData)
    }

    func test_loadMembers_whenAPIRequestSucceeds_thenStateUpdates() async throws {
        try await setUpChat(usesMockedUpdaters: false)
        
        let apiResponse = makeChannelPayload(messageCount: 5, memberCount: 5, createdAtOffset: 0)
        env.client.mockAPIClient.test_mockResponseResult(.success(apiResponse))
        let paginationMembers = try await chat.loadMembers(with: Pagination(pageSize: 5))
        XCTAssertEqual(apiResponse.members.map(\.user?.id), paginationMembers.map(\.id))
        await XCTAssertEqual(apiResponse.members.map(\.user?.id), chat.state.members.map(\.id))
        
        let channel = try await MainActor.run { try XCTUnwrap(chat.state.channel) }
        XCTAssertEqual(try XCTUnwrap(apiResponse.read).map(\.user.id).sorted(), channel.reads.map(\.user.id).sorted())
    }
    
    func test_loadMoreMembers_whenAPIRequestSucceeds_thenStateUpdates() async throws {
        try await setUpChat(usesMockedUpdaters: false)
        
        // Initial load
        let initialResponse = makeChannelPayload(messageCount: 5, memberCount: 3, createdAtOffset: 0)
        env.client.mockAPIClient.test_mockResponseResult(.success(initialResponse))
        try await chat.loadMembers(with: Pagination(pageSize: 3))
        
        // More
        let moreResponse = makeChannelPayload(messageCount: 0, memberCount: 5, createdAtOffset: 3)
        env.client.mockAPIClient.test_mockResponseResult(.success(moreResponse))
        let paginationMembers = try await chat.loadMoreMembers(limit: 5)
        XCTAssertEqual(moreResponse.members.map(\.user?.id), paginationMembers.map(\.id))
        
        let allMembers = initialResponse.members + moreResponse.members
        let allReads = try XCTUnwrap(initialResponse.read) + XCTUnwrap(moreResponse.read)
        await XCTAssertEqual(allMembers.map(\.user?.id), chat.state.members.map(\.id))
        
        let channel = try await MainActor.run { try XCTUnwrap(chat.state.channel) }
        XCTAssertEqual(allReads.map(\.user.id).sorted(), channel.reads.map(\.user.id).sorted())
    }
    
    // MARK: - Member Moderation
    
    func test_banMember_whenMemberUpdaterSucceeds_thenBanMemberSucceeds() async throws {
        env.memberUpdaterMock.banMember_completion_result = .success(())
        let reason = "Test reason"
        let timeout = 5
        let memberId: UserId = .unique
        try await chat.banMember(memberId, reason: reason, timeout: timeout)
        XCTAssertEqual(channelId, env.memberUpdaterMock.banMember_cid)
        XCTAssertEqual(memberId, env.memberUpdaterMock.banMember_userId)
        XCTAssertEqual(reason, env.memberUpdaterMock.banMember_reason)
        XCTAssertEqual(timeout, env.memberUpdaterMock.banMember_timeoutInMinutes)
        XCTAssertEqual(false, env.memberUpdaterMock.banMember_shadow)
    }
    
    func test_banMember_whenMemberUpdaterFails_thenBanMemberSucceeds() async throws {
        env.memberUpdaterMock.banMember_completion_result = .failure(expectedTestError)
        let reason = "Test reason"
        let timeout = 5
        let memberId: UserId = .unique
        
        await XCTAssertAsyncFailure(
            try await chat.banMember(memberId, reason: reason, timeout: timeout),
            expectedTestError
        )
        
        XCTAssertEqual(channelId, env.memberUpdaterMock.banMember_cid)
        XCTAssertEqual(memberId, env.memberUpdaterMock.banMember_userId)
        XCTAssertEqual(reason, env.memberUpdaterMock.banMember_reason)
        XCTAssertEqual(timeout, env.memberUpdaterMock.banMember_timeoutInMinutes)
        XCTAssertEqual(false, env.memberUpdaterMock.banMember_shadow)
    }
    
    func test_shadowBanMember_whenMemberUpdaterSucceeds_thenShadowBanMemberSucceeds() async throws {
        env.memberUpdaterMock.banMember_completion_result = .success(())
        let reason = "Test reason"
        let timeout = 5
        let memberId: UserId = .unique
        try await chat.shadowBanMember(memberId, reason: reason, timeout: timeout)
        XCTAssertEqual(channelId, env.memberUpdaterMock.banMember_cid)
        XCTAssertEqual(memberId, env.memberUpdaterMock.banMember_userId)
        XCTAssertEqual(reason, env.memberUpdaterMock.banMember_reason)
        XCTAssertEqual(timeout, env.memberUpdaterMock.banMember_timeoutInMinutes)
        XCTAssertEqual(true, env.memberUpdaterMock.banMember_shadow)
    }
    
    func test_shadowBanMember_whenMemberUpdaterFails_thenShadowBanMemberSucceeds() async throws {
        env.memberUpdaterMock.banMember_completion_result = .failure(expectedTestError)
        let reason = "Test reason"
        let timeout = 5
        let memberId: UserId = .unique
        
        await XCTAssertAsyncFailure(
            try await chat.shadowBanMember(memberId, reason: reason, timeout: timeout),
            expectedTestError
        )
        
        XCTAssertEqual(channelId, env.memberUpdaterMock.banMember_cid)
        XCTAssertEqual(memberId, env.memberUpdaterMock.banMember_userId)
        XCTAssertEqual(reason, env.memberUpdaterMock.banMember_reason)
        XCTAssertEqual(timeout, env.memberUpdaterMock.banMember_timeoutInMinutes)
        XCTAssertEqual(true, env.memberUpdaterMock.banMember_shadow)
    }
    
    func test_unbanMember_whenMemberUpdaterSucceeds_thenUnbanMemberSucceeds() async throws {
        env.memberUpdaterMock.unbanMember_completion_result = .success(())
        let memberId: UserId = .unique
        try await chat.unbanMember(memberId)
        XCTAssertEqual(channelId, env.memberUpdaterMock.unbanMember_cid)
        XCTAssertEqual(memberId, env.memberUpdaterMock.unbanMember_userId)
    }
    
    func test_unbanMember_whenMemberUpdaterFails_thenUnbanMemberSucceeds() async throws {
        env.memberUpdaterMock.unbanMember_completion_result = .failure(expectedTestError)
        let memberId: UserId = .unique
        await XCTAssertAsyncFailure(try await chat.unbanMember(memberId), expectedTestError)
        XCTAssertEqual(channelId, env.memberUpdaterMock.unbanMember_cid)
        XCTAssertEqual(memberId, env.memberUpdaterMock.unbanMember_userId)
    }
    
    func test_queryBannedUsers_whenMemberUpdaterSucceeds_thenQueryBannedUsersSucceeds() async throws {
        let expectedBans: [BannedUser] = [
            .mock(user: .mock(id: "1"), cid: channelId),
            .mock(user: .mock(id: "2"), cid: channelId)
        ]
        env.memberUpdaterMock.queryBannedUsers_completion_result = .success(expectedBans)

        let bans = try await chat.queryBannedUsers(
            with: BannedUserListQuery(
                filter: .equal(.bannedById, to: "leia"),
                sort: [Sorting(key: .createdAt, isAscending: true)],
                pagination: Pagination(pageSize: 10, offset: 20),
                excludeExpiredBans: true
            )
        )

        XCTAssertEqual(expectedBans.map(\.user.id), bans.map(\.user.id))

        let query = try XCTUnwrap(env.memberUpdaterMock.queryBannedUsers_query)
        XCTAssertEqual(10, query.pagination.pageSize)
        XCTAssertEqual(20, query.pagination.offset)
        XCTAssertEqual(true, query.excludeExpiredBans)
        XCTAssertEqual([Sorting(key: BannedUserListSortingKey.createdAt, isAscending: true)], query.sort)
        let expectedFilter: [String: Any] = [
            "$and": [
                ["channel_cid": ["$eq": channelId.rawValue]],
                ["banned_by_id": ["$eq": "leia"]]
            ]
        ]
        AssertJSONEqual(
            try JSONEncoder.default.encode(XCTUnwrap(query.filter)),
            try JSONSerialization.data(withJSONObject: expectedFilter, options: [])
        )
    }

    func test_queryBannedUsers_whenNoFilterIsGiven_thenQueryIsScopedToTheChannel() async throws {
        env.memberUpdaterMock.queryBannedUsers_completion_result = .success([])

        let bans = try await chat.queryBannedUsers()

        XCTAssertTrue(bans.isEmpty)

        let query = try XCTUnwrap(env.memberUpdaterMock.queryBannedUsers_query)
        XCTAssertEqual(Int.bannedUsersPageSize, query.pagination.pageSize)
        XCTAssertEqual(0, query.pagination.offset)
        XCTAssertEqual(false, query.excludeExpiredBans)
        XCTAssertTrue(query.sort.isEmpty)
        AssertJSONEqual(
            try JSONEncoder.default.encode(XCTUnwrap(query.filter)),
            ["channel_cid": ["$eq": channelId.rawValue]]
        )
    }

    func test_queryBannedUsers_whenMemberUpdaterFails_thenQueryBannedUsersFails() async throws {
        env.memberUpdaterMock.queryBannedUsers_completion_result = .failure(expectedTestError)

        await XCTAssertAsyncFailure(try await chat.queryBannedUsers(), expectedTestError)

        XCTAssertNotNil(env.memberUpdaterMock.queryBannedUsers_query)
    }

    // MARK: - Messages
    
    func test_deleteMessage_whenMessageUpdaterSucceeds_thenDeleteMessageSucceeds() async throws {
        for hard in [true, false] {
            env.messageUpdaterMock.deleteMessage_completion_result = .success(())
            let messageId: MessageId = .unique
            try await chat.deleteMessage(messageId, hard: hard)
            XCTAssertEqual(messageId, env.messageUpdaterMock.deleteMessage_messageId)
            XCTAssertEqual(hard, env.messageUpdaterMock.deleteMessage_hard)
        }
    }
    
    func test_deleteMessage_whenMessageUpdaterFails_thenDeleteMessageFails() async throws {
        for hard in [true, false] {
            env.messageUpdaterMock.deleteMessage_completion_result = .failure(expectedTestError)
            let messageId: MessageId = .unique
            await XCTAssertAsyncFailure(try await chat.deleteMessage(messageId, hard: hard), expectedTestError)
            XCTAssertEqual(messageId, env.messageUpdaterMock.deleteMessage_messageId)
            XCTAssertEqual(hard, env.messageUpdaterMock.deleteMessage_hard)
        }
    }
    
    func test_downloadAttachment_whenMessageUpdaterSucceeds_thenSucceess() async throws {
        let attachmentId = AttachmentId.unique
        let expected = ChatMessageFileAttachment.mock(id: attachmentId)
        env.messageUpdaterMock.downloadAttachment_completion_result = .success(expected.asAnyAttachment)
        let result = try await chat.downloadAttachment(expected)
        XCTAssertEqual(expected, result)
        XCTAssertEqual(attachmentId, env.messageUpdaterMock.downloadAttachment_attachmentId)
    }
    
    func test_downloadAttachment_whenMessageUpdaterFails_thenFailure() async throws {
        let attachmentId = AttachmentId.unique
        let attachment = ChatMessageFileAttachment.mock(id: attachmentId)
        let expected = TestError()
        env.messageUpdaterMock.downloadAttachment_completion_result = .failure(expected)
        await XCTAssertAsyncFailure(
            try await chat.downloadAttachment(attachment),
            expected
        )
        XCTAssertEqual(attachmentId, env.messageUpdaterMock.downloadAttachment_attachmentId)
    }

    func test_downloadAttachment_withCustomRequest_propagatesRequestToUpdater() async throws {
        let attachmentId = AttachmentId.unique
        let expected = ChatMessageFileAttachment.mock(id: attachmentId)
        let customURL = URL(string: "https://cdn.example.com/signed?token=abc123")!
        let customRequest = URLRequest(url: customURL)
        env.messageUpdaterMock.downloadAttachment_completion_result = .success(expected.asAnyAttachment)
        let result = try await chat.downloadAttachment(expected, request: customRequest)
        XCTAssertEqual(expected, result)
        XCTAssertEqual(attachmentId, env.messageUpdaterMock.downloadAttachment_attachmentId)
        XCTAssertEqual(customURL, env.messageUpdaterMock.downloadAttachment_request?.url)
    }

    func test_downloadAttachment_withoutRequest_propagatesNilToUpdater() async throws {
        let attachmentId = AttachmentId.unique
        let expected = ChatMessageFileAttachment.mock(id: attachmentId)
        env.messageUpdaterMock.downloadAttachment_completion_result = .success(expected.asAnyAttachment)
        let result = try await chat.downloadAttachment(expected)
        XCTAssertEqual(expected, result)
        XCTAssertEqual(attachmentId, env.messageUpdaterMock.downloadAttachment_attachmentId)
        XCTAssertNil(env.messageUpdaterMock.downloadAttachment_request)
    }
    
    func test_deleteLocalAttachmentDownload_whenMessageUpdaterSucceeds_thenSucceess() async throws {
        let attachmentId = AttachmentId.unique
        env.messageUpdaterMock.deleteLocalAttachmentDownload_completion_result = .success(())
        try await chat.deleteLocalAttachmentDownload(for: attachmentId)
        XCTAssertEqual(attachmentId, env.messageUpdaterMock.deleteLocalAttachmentDownload_attachmentId)
    }
    
    func test_deleteLocalAttachmentDownload_whenMessageUpdaterFails_thenFailure() async throws {
        let attachmentId = AttachmentId.unique
        let expected = TestError()
        env.messageUpdaterMock.deleteLocalAttachmentDownload_completion_result = .failure(expected)
        await XCTAssertAsyncFailure(
            try await chat.deleteLocalAttachmentDownload(for: attachmentId),
            expected
        )
        XCTAssertEqual(attachmentId, env.messageUpdaterMock.deleteLocalAttachmentDownload_attachmentId)
    }
    
    func test_resendAttachment_whenAPIRequestSucceeds_thenResendAttachmentSucceeds() async throws {
        try await setUpChat(usesMockedUpdaters: false)
        
        try await env.client.mockDatabaseContainer.write { session in
            let dto = try session.saveChannel(payload: self.makeChannelPayload(messageCount: 1, createdAtOffset: 0))
            let messageId = try XCTUnwrap(dto.messages.first?.id)
            let attachmentId = AttachmentId(cid: self.channelId, messageId: messageId, index: 0)
            let attachment = AnyAttachmentPayload.mockImage
            let attachmentDto = try session.createNewAttachment(attachment: attachment, id: attachmentId)
            attachmentDto.localState = .uploadingFailed
        }
        
        let attachmentMessage = try await MainActor.run { try XCTUnwrap(chat.state.messages.first) }
        let attachmentId = AttachmentId(cid: channelId, messageId: attachmentMessage.id, index: 0)
        let uploadingState = try XCTUnwrap(attachmentMessage.attachment(with: attachmentId)?.uploadingState)
        XCTAssertEqual(LocalAttachmentState.uploadingFailed, uploadingState.state)
        
        env.client.mockAPIClient.uploadFile_completion_result = .success(.dummy())
        let result = try await chat.resendAttachment(attachmentId)
        XCTAssertEqual(nil, result.attachment.uploadingState?.state)
    }
    
    func test_resendAttachment_whenAPIRequestFails_thenResendAttachmentFails() async throws {
        try await setUpChat(usesMockedUpdaters: false)
        
        try await env.client.mockDatabaseContainer.write { session in
            let dto = try session.saveChannel(payload: self.makeChannelPayload(messageCount: 1, createdAtOffset: 0))
            let messageId = try XCTUnwrap(dto.messages.first?.id)
            let attachmentId = AttachmentId(cid: self.channelId, messageId: messageId, index: 0)
            let attachment = AnyAttachmentPayload.mockImage
            let attachmentDto = try session.createNewAttachment(attachment: attachment, id: attachmentId)
            attachmentDto.localState = .uploadingFailed
        }
        
        let attachmentMessage = try await MainActor.run { try XCTUnwrap(chat.state.messages.first) }
        let attachmentId = AttachmentId(cid: channelId, messageId: attachmentMessage.id, index: 0)
        var uploadingState = try XCTUnwrap(attachmentMessage.attachment(with: attachmentId)?.uploadingState)
        XCTAssertEqual(LocalAttachmentState.uploadingFailed, uploadingState.state)
        
        env.client.mockAPIClient.uploadFile_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(
            try await chat.resendAttachment(attachmentId),
            expectedTestError
        )
        
        uploadingState = try XCTUnwrap(attachmentMessage.attachment(with: attachmentId)?.uploadingState)
        XCTAssertEqual(LocalAttachmentState.uploadingFailed, uploadingState.state)
    }
    
    func test_resendMessage_whenAPIRequestSucceeds_thenSendMessageSucceeds() async throws {
        try await setUpChat(usesMockedUpdaters: false)
        await XCTAssertEqual(0, chat.state.messages.count)

        let typingIndicatorResponse = EmptyResponse()
        env.client.mockAPIClient.test_mockResponseResult(.success(typingIndicatorResponse))
        // Fail the send message call
        env.client.mockAPIClient.test_mockResponseResult(Result<SendMessageResponsePayload, Error>.failure(expectedTestError))
        let text = "Text"
        let messageId: MessageId = "abc"
        await XCTAssertAsyncFailure(
            try await chat.sendMessage(
                with: text,
                messageId: messageId
            ),
            MessageRepositoryError.failedToSendMessage(expectedTestError)
        )
        await XCTAssertEqual(1, chat.state.messages.count)
        await XCTAssertEqual(LocalMessageState.sendingFailed, chat.state.messages.first?.localState)
        
        // Resend and sending succeeds
        let apiResponse = SendMessageResponsePayload.dummy(
            message: .dummy(
                messageId: messageId,
                text: text,
                cid: channelId
            )
        )
        env.client.mockAPIClient.test_mockResponseResult(.success(apiResponse))
        let message = try await chat.resendMessage(messageId)
        
        XCTAssertEqual(text, message.text)
        await XCTAssertEqual(1, chat.state.messages.count)
        let messages = await chat.state.messages
        let stateMessage = try XCTUnwrap(messages.first)
        XCTAssertEqual(text, stateMessage.text)
        XCTAssertEqual(nil, stateMessage.localState)
    }
    
    func test_sendMessageAction_whenTappingCancel_thenSendMessageActionSucceedsWithoutAPIRequest() async throws {
        try await setUpChat(usesMockedUpdaters: false)
        try await env.client.databaseContainer.write { session in
            let dto = try session.saveChannel(payload: self.makeChannelPayload(messageCount: 1, createdAtOffset: 0))
            dto.messages.first?.type = MessageType.ephemeral.rawValue
        }
        
        let messageId = try await MainActor.run { try XCTUnwrap(chat.state.messages.first?.id) }
        let action = AttachmentAction(name: "name", value: "cancel", style: .default, type: .button, text: "text")
        
        try await chat.sendMessageAction(in: messageId, action: action)
        let message = try await MainActor.run { try XCTUnwrap(chat.localMessage(for: messageId)) }
        XCTAssertNotNil(message.deletedAt)
        XCTAssertEqual(nil, env.client.mockAPIClient.request_endpoint, "Cancel should not make any API requests")
    }
    
    func test_sendMessageAction_whenAPIRequestSucceds_thenSendMessageActionSucceeds() async throws {
        try await setUpChat(usesMockedUpdaters: false)
        try await env.client.databaseContainer.write { session in
            let dto = try session.saveChannel(payload: self.makeChannelPayload(messageCount: 1, createdAtOffset: 0))
            dto.messages.first?.type = MessageType.ephemeral.rawValue
        }
        
        let messageId = try await MainActor.run { try XCTUnwrap(chat.state.messages.first?.id) }
        let action = AttachmentAction(name: "name", value: "value", style: .default, type: .button, text: "text")
        
        let apiResponse = MessageActionResponse.dummy(message: .dummy(type: .ephemeral, messageId: messageId, text: "TextChanged", cid: channelId))
        env.client.mockAPIClient.test_mockResponseResult(.success(apiResponse))
        try await chat.sendMessageAction(in: messageId, action: action)
        let message = try await MainActor.run { try XCTUnwrap(chat.localMessage(for: messageId)) }
        XCTAssertEqual(nil, message.deletedAt)
        XCTAssertEqual("TextChanged", message.text)
    }
    
    func test_sendMessageAction_whenAPIRequestFails_thenSendMessageActionFails() async throws {
        try await setUpChat(usesMockedUpdaters: false)
        try await env.client.databaseContainer.write { session in
            let dto = try session.saveChannel(payload: self.makeChannelPayload(messageCount: 1, createdAtOffset: 0))
            dto.messages.first?.type = MessageType.ephemeral.rawValue
        }
        
        let initialMessage = try await MainActor.run { try XCTUnwrap(chat.state.messages.first) }
        let messageId = initialMessage.id
        let action = AttachmentAction(name: "name", value: "value", style: .default, type: .button, text: "text")
        
        env.client.mockAPIClient.test_mockResponseResult(Result<MessageActionResponse, Error>.failure(expectedTestError))
        await XCTAssertAsyncFailure(
            try await chat.sendMessageAction(in: messageId, action: action),
            expectedTestError
        )
        let message = try await MainActor.run { try XCTUnwrap(chat.localMessage(for: messageId)) }
        XCTAssertEqual(nil, message.deletedAt)
        XCTAssertEqual(initialMessage.text, message.text)
    }
    
    func test_sendMessage_whenAPIRequestSucceeds_thenSendMessageSucceeds() async throws {
        try await setUpChat(usesMockedUpdaters: false)
        await XCTAssertEqual(0, chat.state.messages.count)
        
        let typingIndicatorResponse = EmptyResponse()
        env.client.mockAPIClient.test_mockResponseResult(.success(typingIndicatorResponse))
        
        let text = "Text"
        let apiResponse = SendMessageResponsePayload.dummy(
            message: .dummy(
                messageId: "0",
                text: text,
                cid: channelId
            )
        )
        env.client.mockAPIClient.test_mockResponseResult(.success(apiResponse))
        let message = try await chat.sendMessage(
            with: apiResponse.message.text,
            messageId: apiResponse.message.id
        )
        
        XCTAssertEqual(text, message.text)
        await XCTAssertEqual(1, chat.state.messages.count)
        let messages = await chat.state.messages
        let stateMessage = try XCTUnwrap(messages.first)
        XCTAssertEqual(text, stateMessage.text)
        XCTAssertEqual(nil, stateMessage.localState)
    }
    
    func test_sendMessage_whenNotTyping_thenStopTypingEventIsNotSent() async throws {
        try await setUpChatWithLoadedChannel(ownCapabilities: [ChannelCapability.sendTypingEvents.rawValue])

        let apiResponse = SendMessageResponsePayload.dummy(message: .dummy(messageId: "0", text: "Text", cid: channelId))
        env.client.mockAPIClient.test_mockResponseResult(.success(apiResponse))
        try await chat.sendMessage(with: apiResponse.message.text, messageId: apiResponse.message.id)

        XCTAssertEqual(recordedEventTypes(), [])
    }

    func test_sendMessage_whenTyping_thenStopTypingEventIsSent() async throws {
        try await setUpChatWithLoadedChannel(ownCapabilities: [ChannelCapability.sendTypingEvents.rawValue])
        env.client.mockAPIClient.test_mockResponseResult(Result<EmptyResponse, Error>.success(EmptyResponse()))
        try await chat.keystroke()

        let apiResponse = SendMessageResponsePayload.dummy(message: .dummy(messageId: "0", text: "Text", cid: channelId))
        env.client.mockAPIClient.test_mockResponseResult(.success(apiResponse))
        try await chat.sendMessage(with: apiResponse.message.text, messageId: apiResponse.message.id)

        XCTAssertEqual(recordedEventTypes(), [EventType.userStartTyping.rawValue, EventType.userStopTyping.rawValue])
    }

    func test_sendMessage_whenAPIRequestFails_thenSendMessageFails() async throws {
        try await setUpChat(usesMockedUpdaters: false)
        await XCTAssertEqual(0, chat.state.messages.count)
        
        let typingIndicatorResponse = EmptyResponse()
        env.client.mockAPIClient.test_mockResponseResult(.success(typingIndicatorResponse))
        
        let text = "Text"
        let apiResponse = SendMessageResponsePayload.dummy(
            message: .dummy(
                messageId: "0",
                text: text
            )
        )
        env.client.mockAPIClient.test_mockResponseResult(Result<SendMessageResponsePayload, Error>.failure(expectedTestError))
        await XCTAssertAsyncFailure(
            try await chat.sendMessage(
                with: apiResponse.message.text,
                messageId: apiResponse.message.id
            ),
            MessageRepositoryError.failedToSendMessage(expectedTestError)
        )
        let messages = await chat.state.messages
        XCTAssertEqual(1, messages.count)
        let stateMessage = try XCTUnwrap(messages.first)
        XCTAssertEqual(text, stateMessage.text)
        XCTAssertEqual(LocalMessageState.sendingFailed, stateMessage.localState)
    }

    func test_sendSystemMessage_whenAPIRequestSucceeds_thenSendMessageSucceeds() async throws {
        try await setUpChat(usesMockedUpdaters: false)
        await XCTAssertEqual(0, chat.state.messages.count)

        let text = "Text"
        let apiResponse = SendMessageResponsePayload.dummy(
            message: .dummy(
                type: .system,
                messageId: "0",
                text: text,
                cid: channelId
            )
        )
        env.client.mockAPIClient.test_mockResponseResult(.success(apiResponse))
        
        let message = try await chat.sendSystemMessage(
            with: text,
            messageId: "0"
        )

        let body = env.client.mockAPIClient.request_endpoint?.body?.encodable as? SendMessageRequest
        XCTAssertEqual(body?.message.type, .system)
        
        XCTAssertEqual(text, message.text)
        XCTAssertEqual(.system, message.type)
    }

    func test_updateMessage_whenAPIRequestSucceeds_thenUpdateMessageSucceeds() async throws {
        try await env.client.databaseContainer.write { session in
            try session.saveChannel(payload: self.makeChannelPayload(messageCount: 1, createdAtOffset: 0))
        }
        
        try await setUpChat(usesMockedUpdaters: false)
        await XCTAssertEqual(1, chat.state.messages.count)
        let messages = await chat.state.messages
        let messageId = try XCTUnwrap(messages.first?.id)
        
        // Typing indicator and edit message
        env.client.mockAPIClient.test_mockResponseResult(.success(EmptyResponse()))
        env.client.mockAPIClient.test_mockResponseResult(.success(UpdateMessageResponse.dummy(message: .dummy())))
        
        let message = try await chat.updateMessage(messageId, text: "New Text")
        XCTAssertEqual("New Text", message.text)
        XCTAssertEqual(nil, message.localState)
    }
    
    func test_updateMessage_whenTwoConsequtiveTextUpdates_thenWebSocketEventDoesNotResetTextToTheFirstEdit() async throws {
        try await env.client.databaseContainer.write { session in
            try session.saveChannel(payload: self.makeChannelPayload(messageCount: 1, createdAtOffset: 0))
        }
        try await setUpChat(usesMockedUpdaters: false)
        await XCTAssertEqual(1, chat.state.messages.count)
        let messages = await chat.state.messages
        let messageId = try XCTUnwrap(messages.first?.id)
        
        // Edit the message twice before web-socket event comes for these edits
        let textUpdate1 = "Editted text 1"
        env.client.mockAPIClient.test_mockResponseResult(.success(EmptyResponse())) // typing indicator
        env.client.mockAPIClient.test_mockResponseResult(.success(UpdateMessageResponse.dummy(message: .dummy()))) // update message
        try await chat.updateMessage(messageId, text: textUpdate1)
        let queuedWSEventPayload1 = MessageUpdatedEventDTO(
            cid: channelId,
            createdAt: Date(),
            message: .dummy(
                messageId: messageId,
                text: textUpdate1,
                cid: channelId,
                messageTextUpdatedAt: Date()
            )
        )

        env.client.mockAPIClient.test_mockResponseResult(.success(EmptyResponse())) // typing indicator
        env.client.mockAPIClient.test_mockResponseResult(.success(UpdateMessageResponse.dummy(message: .dummy()))) // update message
        let textUpdate2 = "Editted text 2"
        try await chat.updateMessage(messageId, text: textUpdate2)
        let queuedWSEventPayload2 = MessageUpdatedEventDTO(
            cid: channelId,
            createdAt: Date(),
            message: .dummy(
                messageId: messageId,
                text: textUpdate2,
                cid: channelId,
                messageTextUpdatedAt: Date()
            )
        )
        
        // Web-socket events coming in with a delay
        try await env.client.databaseContainer.write { session in
            try session.saveEvent(event: .typeMessageUpdatedEvent(queuedWSEventPayload1))
        }
        let currentTextAfterEvent1 = try await MainActor.run { try XCTUnwrap(chat.localMessage(for: messageId)).text }
        XCTAssertEqual(textUpdate2, currentTextAfterEvent1, "Latest edit should persist")
        
        try await env.client.databaseContainer.write { session in
            try session.saveEvent(event: .typeMessageUpdatedEvent(queuedWSEventPayload2))
        }
        let currentTextAfterEvent2 = try await MainActor.run { try XCTUnwrap(chat.localMessage(for: messageId)).text }
        XCTAssertEqual(textUpdate2, currentTextAfterEvent2, "Latest edit should persist")
    }
    
    // MARK: - Message Pagination and State
    
    func test_restoreMessages_whenExistingMessages_thenStateUpdates() async throws {
        // DB has some older messages loaded
        let initialChannelPayload = makeChannelPayload(messageCount: 3, createdAtOffset: 0)
        try await env.client.mockDatabaseContainer.write { session in
            try session.saveChannel(payload: initialChannelPayload)
        }
        
        try await setUpChat(usesMockedUpdaters: false, loadState: false)
        
        // Accessing the state triggers loading the initial states
        await XCTAssertEqual(initialChannelPayload.messages.map(\.id), chat.state.messages.map(\.id))
    }
    
    func test_restoreMessages_whenExistingMessagesWithPendingMessages_thenStateUpdates() async throws {
        // DB has some older messages loaded
        let initialChannelPayload = makeChannelPayload(messageCount: 3, createdAtOffset: 0)
        try await env.client.mockDatabaseContainer.write { session in
            try session.saveChannel(payload: initialChannelPayload)
        }
        
        try await setUpChat(usesMockedUpdaters: false, loadState: false)
        
        // Accessing the state triggers loading the initial states
        let allMessages = initialChannelPayload.messages + (initialChannelPayload.pendingMessages?.compactMap(\.message) ?? [])
        await XCTAssertEqual(allMessages.map(\.id), chat.state.messages.map(\.id))
    }
    
    func test_loadMessages_whenAPIRequestSucceeds_thenStateUpdates() async throws {
        try await setUpChat(usesMockedUpdaters: false)
        let pageSize = 2
        let channelPayload = makeChannelPayload(messageCount: pageSize, createdAtOffset: 0)
        env.client.mockAPIClient.test_mockResponseResult(.success(channelPayload))
        
        let result = try await chat.loadMessages(with: MessagesPagination(pageSize: pageSize))
        XCTAssertEqual(channelPayload.messages.map(\.id), result.map(\.id))
        await MainActor.run {
            XCTAssertEqual(channelPayload.messages.map(\.id), chat.state.messages.map(\.id))
            XCTAssertEqual(false, chat.state.hasLoadedAllOldestMessages)
            XCTAssertEqual(true, chat.state.hasLoadedAllNewestMessages)
            XCTAssertEqual(false, chat.state.isJumpingToMessage)
            XCTAssertEqual(false, chat.state.isLoadingOlderMessages)
            XCTAssertEqual(false, chat.state.isLoadingMiddleMessages)
            XCTAssertEqual(false, chat.state.isLoadingNewerMessages)
        }
    }
    
    func test_loadMessagesFirstPage_whenAPIRequestSucceeds_thenStateIsReset() async throws {
        try await setUpChat(usesMockedUpdaters: false)
        
        // DB has some older messages loaded
        try await env.client.mockDatabaseContainer.write { session in
            try session.saveChannel(payload: self.makeChannelPayload(messageCount: 5, createdAtOffset: 0))
        }
        
        // Load the first page which should reset the state
        let channelPayload = makeChannelPayload(messageCount: 3, createdAtOffset: 5)
        env.client.mockAPIClient.test_mockResponseResult(.success(channelPayload))
        try await chat.loadMessages(with: MessagesPagination(pageSize: 3, parameter: nil))
        
        await MainActor.run {
            XCTAssertEqual(channelPayload.messages.map(\.id), chat.state.messages.map(\.id))
            XCTAssertEqual(false, chat.state.hasLoadedAllOldestMessages)
            XCTAssertEqual(true, chat.state.hasLoadedAllNewestMessages)
            XCTAssertEqual(false, chat.state.isJumpingToMessage)
            XCTAssertEqual(false, chat.state.isLoadingOlderMessages)
            XCTAssertEqual(false, chat.state.isLoadingMiddleMessages)
            XCTAssertEqual(false, chat.state.isLoadingNewerMessages)
        }
    }
    
    func test_loadOlderMessages_whenAPIRequestSucceeds_thenStateUpdates() async throws {
        // DB has some messages loaded
        let initialChannelPayload = makeChannelPayload(messageCount: 5, createdAtOffset: 5)
        try await env.client.mockDatabaseContainer.write { session in
            try session.saveChannel(payload: initialChannelPayload)
        }
        
        try await setUpChat(usesMockedUpdaters: false)

        // Load older
        let channelPayload = makeChannelPayload(messageCount: 5, createdAtOffset: 0)
        env.client.mockAPIClient.test_mockResponseResult(.success(channelPayload))
        try await chat.loadOlderMessages()
        
        let expectedIds = (channelPayload.messages + initialChannelPayload.messages).map(\.id)
        await MainActor.run {
            XCTAssertEqual(expectedIds, chat.state.messages.map(\.id))
            XCTAssertEqual(true, chat.state.hasLoadedAllOldestMessages)
            XCTAssertEqual(true, chat.state.hasLoadedAllNewestMessages)
            XCTAssertEqual(false, chat.state.isJumpingToMessage)
            XCTAssertEqual(false, chat.state.isLoadingOlderMessages)
            XCTAssertEqual(false, chat.state.isLoadingMiddleMessages)
            XCTAssertEqual(false, chat.state.isLoadingNewerMessages)
        }
    }
    
    func test_loadNewerMessages_whenAPIRequestSucceeds_thenStateUpdates() async throws {
        try await setUpChat(usesMockedUpdaters: false)
        
        // Reset has loaded state since we always load newest messages
        let initialChannelPayload = makeChannelPayload(messageCount: 3, createdAtOffset: 0)
        env.client.mockAPIClient.test_mockResponseResult(.success(initialChannelPayload))
        try await chat.loadMessages(around: initialChannelPayload.messages[1].id, limit: 2)
        
        // Load newer
        let channelPayload = makeChannelPayload(messageCount: 3, createdAtOffset: 5)
        env.client.mockAPIClient.test_mockResponseResult(.success(channelPayload))
        try await chat.loadNewerMessages()
        
        let expectedIds = (initialChannelPayload.messages + channelPayload.messages).map(\.id)
        await MainActor.run {
            XCTAssertEqual(expectedIds, chat.state.messages.map(\.id))
            XCTAssertEqual(false, chat.state.hasLoadedAllOldestMessages)
            XCTAssertEqual(true, chat.state.hasLoadedAllNewestMessages)
            XCTAssertEqual(false, chat.state.isJumpingToMessage)
            XCTAssertEqual(false, chat.state.isLoadingOlderMessages)
            XCTAssertEqual(false, chat.state.isLoadingMiddleMessages)
            XCTAssertEqual(false, chat.state.isLoadingNewerMessages)
        }
    }
    
    func test_loadMessagesAround_whenAPIRequestSucceeds_thenStateUpdates() async throws {
        // DB has some older messages loaded
        let initialChannelPayload = makeChannelPayload(messageCount: 5, createdAtOffset: 0)
        try await env.client.mockDatabaseContainer.write { session in
            try session.saveChannel(payload: initialChannelPayload)
        }
        
        try await setUpChat(usesMockedUpdaters: false)
 
        // Jump to a message
        let channelPayload = makeChannelPayload(messageCount: 3, createdAtOffset: 10)
        env.client.mockAPIClient.test_mockResponseResult(.success(channelPayload))
        try await chat.loadMessages(around: channelPayload.messages[1].id, limit: 2)
        
        XCTAssertEqual(channelPayload.messages.map(\.id), await chat.state.messages.map(\.id))
        await MainActor.run {
            XCTAssertEqual(false, chat.state.hasLoadedAllOldestMessages)
            XCTAssertEqual(false, chat.state.hasLoadedAllNewestMessages)
            XCTAssertEqual(true, chat.state.isJumpingToMessage)
            XCTAssertEqual(false, chat.state.isLoadingOlderMessages)
            XCTAssertEqual(false, chat.state.isLoadingMiddleMessages)
            XCTAssertEqual(false, chat.state.isLoadingNewerMessages)
        }
    }
    
    // MARK: - Message Local State
    
    func test_localMessage_whenMessageIsLocallyAvailable_thenMessageIsReturned() async throws {
        let initialPayload = makeChannelPayload(messageCount: 3, createdAtOffset: 0)
        try await env.client.databaseContainer.write { session in
            try session.saveChannel(payload: initialPayload)
        }
        try await setUpChat(usesMockedUpdaters: false)
        for messageId in initialPayload.messages.map(\.id) {
            let message = await chat.localMessage(for: messageId)
            XCTAssertNotNil(message)
        }
    }
    
    func test_localMessage_whenMessageIdIsForDifferentChannel_thenMessageIsNotReturned() async throws {
        let otherChannelPayload = makeChannelPayload(
            cid: .unique,
            messageCount: 1,
            createdAtOffset: 0
        )
        try await env.client.databaseContainer.write { session in
            try session.saveChannel(payload: otherChannelPayload)
        }
        try await setUpChat(usesMockedUpdaters: false)
        let messageId = try XCTUnwrap(otherChannelPayload.messages.first?.id)
        let message = await chat.localMessage(for: messageId)
        XCTAssertNil(message)
    }
    
    func test_messageState_whenMessageIsLocallyAvailable_thenAPIRequestIsSkipped() async throws {
        try await env.client.databaseContainer.write { session in
            try session.saveChannel(payload: self.makeChannelPayload(messageCount: 3, createdAtOffset: 0))
        }
        try await setUpChat(usesMockedUpdaters: false)
        let messageId = try await MainActor.run { try XCTUnwrap(chat.state.messages.first?.id) }
        
        // Set dummy response for failing the API call if it is mistakenly made
        env.client.mockAPIClient.test_mockResponseResult(Result<GetMessageResponse, Error>.failure(expectedTestError))
        let messageState = try await chat.messageState(for: messageId)
        
        XCTAssertEqual(nil, env.client.mockAPIClient.request_endpoint)
        await XCTAssertEqual(messageId, messageState.message.id)
    }
    
    func test_messageState_whenMessageIsNotLocallyAvailable_thenAPIRequestIsTriggeredAndMessageIsReturned() async throws {
        try await setUpChat(usesMockedUpdaters: false)
        
        let messageId = String.unique
        let messagePayload = try XCTUnwrap(makeChannelPayload(messageCount: 1, createdAtOffset: 0).messages.first)
        let apiResponse = GetMessageResponse.dummy(
            message: .dummy(
                messageId: messagePayload.id,
                authorUserId: messagePayload.user.id,
                cid: channelId,
                createdAt: messagePayload.createdAt
            )
        )
        env.client.mockAPIClient.test_mockResponseResult(.success(apiResponse))
        let messageState = try await chat.messageState(for: messageId)
        
        XCTAssertNotNil(env.client.mockAPIClient.request_endpoint)
        await XCTAssertEqual(messagePayload.id, messageState.message.id)
        await XCTAssertEqual(messagePayload.createdAt, messageState.message.createdAt)
    }
    
    // MARK: - Message Flagging
    
    func test_flagMessage_whenMessageUpdaterSucceeds_thenFlagMessageActionSucceeds() async throws {
        let messageId: MessageId = .unique
        let reason: String = .unique
        let extraData: [String: RawJSON] = ["key": .bool(true)]
        env.messageUpdaterMock.flagMessage_completion_result = .success(())
        try await chat.flagMessage(messageId, reason: reason, extraData: extraData)
        XCTAssertEqual(channelId, env.messageUpdaterMock.flagMessage_cid)
        XCTAssertEqual(messageId, env.messageUpdaterMock.flagMessage_messageId)
        XCTAssertEqual(reason, env.messageUpdaterMock.flagMessage_reason)
        XCTAssertEqual(extraData, env.messageUpdaterMock.flagMessage_extraData)
        XCTAssertEqual(true, env.messageUpdaterMock.flagMessage_flag)
    }
    
    func test_flagMessage_whenMessageUpdaterFails_thenFlagMessageActionSucceeds() async throws {
        let messageId: MessageId = .unique
        env.messageUpdaterMock.flagMessage_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(try await chat.flagMessage(messageId), expectedTestError)
        XCTAssertEqual(channelId, env.messageUpdaterMock.flagMessage_cid)
        XCTAssertEqual(messageId, env.messageUpdaterMock.flagMessage_messageId)
        XCTAssertEqual(true, env.messageUpdaterMock.flagMessage_flag)
    }
    
    @available(*, deprecated, message: "Tests deprecated unflag API")
    func test_unflagMessage_whenMessageUpdaterSucceeds_thenUnflagMessageActionSucceeds() async throws {
        let messageId: MessageId = .unique
        env.messageUpdaterMock.flagMessage_completion_result = .success(())
        try await chat.unflagMessage(messageId)
        XCTAssertEqual(channelId, env.messageUpdaterMock.flagMessage_cid)
        XCTAssertEqual(messageId, env.messageUpdaterMock.flagMessage_messageId)
        XCTAssertEqual(false, env.messageUpdaterMock.flagMessage_flag)
    }
    
    @available(*, deprecated, message: "Tests deprecated unflag API")
    func test_unflagMessage_whenMessageUpdaterFails_thenUnflagMessageActionSucceeds() async throws {
        let messageId: MessageId = .unique
        env.messageUpdaterMock.flagMessage_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(try await chat.unflagMessage(messageId), expectedTestError)
        XCTAssertEqual(channelId, env.messageUpdaterMock.flagMessage_cid)
        XCTAssertEqual(messageId, env.messageUpdaterMock.flagMessage_messageId)
        XCTAssertEqual(false, env.messageUpdaterMock.flagMessage_flag)
    }
    
    // MARK: - Message Rich Content
    
    func test_enrichURL_whenChannelUpdaterSucceeds_thenEnrichURLActionSucceeds() async throws {
        let url: URL = .unique()
        let expectedLinkAttachmentPayload = LinkAttachmentPayload(
            originalURL: url,
            title: "Chat API Documentation",
            text: "Stream, scalable news feeds and activity streams as a service.",
            author: "Stream",
            previewURL: TestImages.r2.url
        )
        env.channelUpdaterMock.enrichUrl_completion_result = .success(expectedLinkAttachmentPayload)
        let actualLinkAttachmentPayload = try await chat.enrichURL(url)
        XCTAssertEqual(url, env.channelUpdaterMock.enrichUrl_url)
        XCTAssertEqual(actualLinkAttachmentPayload, expectedLinkAttachmentPayload)
    }
    
    func test_enrichURL_whenChannelUpdaterFails_thenEnrichURLActionSucceeds() async throws {
        let url: URL = .unique()
        env.channelUpdaterMock.enrichUrl_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(_ = try await chat.enrichURL(url), expectedTestError)
        XCTAssertEqual(url, env.channelUpdaterMock.enrichUrl_url)
    }
    
    // MARK: - Message Pinning
    
    func test_pinMessage_whenAPIRequestSucceeds_thenPinMessageSucceeds() async throws {
        try await setUpChat(usesMockedUpdaters: false)
        try await env.client.databaseContainer.write { session in
            try session.saveChannel(payload: self.makeChannelPayload(messageCount: 1, createdAtOffset: 0))
        }
        
        let messageId = try await MainActor.run { try XCTUnwrap(chat.state.messages.first?.id) }
        env.client.mockAPIClient.test_mockResponseResult(.success(UpdateMessagePartialResponse.dummy(message: nil)))
        let pinnedMessage = try await chat.pinMessage(messageId, pinning: .noExpiration)
        XCTAssertEqual(messageId, pinnedMessage.id)
        XCTAssertEqual(true, pinnedMessage.isPinned)
        XCTAssertEqual(nil, pinnedMessage.pinDetails?.expiresAt)
    }
        
    func test_unpinMessage_whenSendingFailedAndAPIRequestSucceeds_thenUnpinMessageSucceeds() async throws {
        try await setUpChat(usesMockedUpdaters: false)
        try await env.client.databaseContainer.write { session in
            let dto = try session.saveChannel(payload: self.makeChannelPayload(messageCount: 1, createdAtOffset: 0))
            dto.messages.first?.pinned = true
        }
        
        let messageId = try await MainActor.run { try XCTUnwrap(chat.state.messages.first?.id) }
        env.client.mockAPIClient.test_mockResponseResult(.success(UpdateMessagePartialResponse.dummy(message: nil)))
        let unpinnedMessage = try await chat.unpinMessage(messageId)
        XCTAssertEqual(messageId, unpinnedMessage.id)
        XCTAssertEqual(false, unpinnedMessage.isPinned)
    }
    
    func test_loadPinnedMessages_whenAPIRequestSucceeds_thenLoadPinnedMessagesSucceeds() async throws {
        let responseMessages: [ChatMessage] = [
            .mock(id: "0"),
            .mock(id: "1")
        ]
        env.channelUpdaterMock.loadPinnedMessages_completion_result = .success(responseMessages)
        
        let pagination = PinnedMessagesPagination.after(.unique, inclusive: true)
        let paginatedMessages = try await chat.loadPinnedMessages(
            with: pagination,
            sort: [Sorting(key: .pinnedAt)],
            limit: 5
        )
        XCTAssertEqual(channelId, env.channelUpdaterMock.loadPinnedMessages_cid)
        XCTAssertEqual(5, env.channelUpdaterMock.loadPinnedMessages_query?.pageSize)
        XCTAssertEqual([Sorting(key: PinnedMessagesSortingKey.pinnedAt)], env.channelUpdaterMock.loadPinnedMessages_query?.sorting)
        XCTAssertEqual(pagination, env.channelUpdaterMock.loadPinnedMessages_query?.pagination)
        XCTAssertEqual(responseMessages.map(\.id), paginatedMessages.map(\.id))
    }
    
    // MARK: - Message Reactions
    
    func test_deleteReaction_whenMessageUpdaterSucceeds_thenDeleteReactionActionSucceeds() async throws {
        let messageId: MessageId = .unique
        let reactionType: MessageReactionType = .init(rawValue: "like")
        env.messageUpdaterMock.deleteReaction_completion_result = .success(())
        try await chat.deleteReaction(from: messageId, with: .init(rawValue: "like"))
        XCTAssertEqual(messageId, env.messageUpdaterMock.deleteReaction_messageId)
        XCTAssertEqual(reactionType, env.messageUpdaterMock.deleteReaction_type)
    }
    
    func test_deleteReaction_whenMessageUpdaterFails_thenDeleteReactionActionSucceeds() async throws {
        let messageId: MessageId = .unique
        let reactionType: MessageReactionType = .init(rawValue: "like")
        env.messageUpdaterMock.deleteReaction_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(
            try await chat.deleteReaction(from: messageId, with: .init(rawValue: "like")),
            expectedTestError
        )
        XCTAssertEqual(messageId, env.messageUpdaterMock.deleteReaction_messageId)
        XCTAssertEqual(reactionType, env.messageUpdaterMock.deleteReaction_type)
    }
    
    func test_sendReaction_whenAPIRequestSucceeds_thenMessageStateUpdates() async throws {
        try await setUpChat(usesMockedUpdaters: false)
        try await env.client.databaseContainer.write { session in
            try session.saveChannel(payload: self.makeChannelPayload(messageCount: 1, createdAtOffset: 0))
        }
        let messageId = try await MainActor.run { try XCTUnwrap(chat.state.messages.first?.id) }
        let messageState = try await chat.messageState(for: messageId)
        await XCTAssertEqual(0, messageState.reactions.count)
        env.client.mockAPIClient.test_mockResponseResult(.success(EmptyResponse()))
        try await chat.sendReaction(to: messageId, with: "like")
        await XCTAssertEqual(1, messageState.reactions.count)
    }
    
    func test_loadReactions_whenAPIRequestSucceeds_thenMessageStateUpdates() async throws {
        try await setUpChat(
            usesMockedUpdaters: false,
            messageCount: 1
        )
        let messageId = try await MainActor.run { try XCTUnwrap(chat.state.messages.first?.id) }
        let messageState = try await chat.messageState(for: messageId)
        
        let apiResponse = makeReactionsPayload(messageId: messageId, count: 5, offset: 0)
        env.client.mockAPIClient.test_mockResponseResult(.success(apiResponse))
        let paginatedReactions = try await chat.loadReactions(
            for: messageId,
            pagination: Pagination(pageSize: apiResponse.reactions.count)
        )
        XCTAssertEqual(apiResponse.reactions.map(\.user.id), paginatedReactions.map(\.author.id))
        await XCTAssertEqual(apiResponse.reactions.map(\.user.id), messageState.reactions.map(\.author.id))
    }
    
    func test_loadMoreReactions_whenAPIRequestSucceeds_thenMessageStateUpdates() async throws {
        try await setUpChat(
            usesMockedUpdaters: false,
            messageCount: 1
        )
        let messageId = try await MainActor.run { try XCTUnwrap(chat.state.messages.first?.id) }
        let messageState = try await chat.messageState(for: messageId)
        
        let initialApiResponse = makeReactionsPayload(messageId: messageId, count: 5, offset: 0)
        env.client.mockAPIClient.test_mockResponseResult(.success(initialApiResponse))
        try await chat.loadReactions(
            for: messageId,
            pagination: Pagination(pageSize: initialApiResponse.reactions.count)
        )
        
        let apiResponse = makeReactionsPayload(messageId: messageId, count: 10, offset: 5)
        env.client.mockAPIClient.test_mockResponseResult(.success(apiResponse))
        let paginatedReactions = try await chat.loadMoreReactions(
            for: messageId,
            limit: apiResponse.reactions.count
        )

        XCTAssertEqual(apiResponse.reactions.map(\.user.id), paginatedReactions.map(\.author.id))
        let all = initialApiResponse.reactions + apiResponse.reactions
        await XCTAssertEqual(all.map(\.user.id), messageState.reactions.map(\.author.id))
    }
    
    // MARK: - Message Reading
    
    func test_markRead_whenAPIRequestSucceeds_thenReadStateUpdates() async throws {
        try await setUpChat(
            usesMockedUpdaters: false,
            messageCount: 3
        )
        let messages = await chat.state.messages
        
        // Modify the read state for allowing markRead to trigger an API request
        try await env.client.databaseContainer.write { session in
            let payload = ChannelPayload.dummy(
                channel: .dummy(
                    cid: self.channelId,
                    lastMessageAt: messages.last?.createdAt,
                    ownCapabilities: [ChannelCapability.markRead.rawValue]
                ),
                channelReads: [
                    ChannelReadPayload(
                        user: .dummy(userId: self.currentUserId),
                        lastReadAt: messages.first?.createdAt ?? .distantPast,
                        lastReadMessageId: nil,
                        unreadMessagesCount: 2,
                        lastDeliveredAt: nil,
                        lastDeliveredMessageId: nil
                    )
                ]
            )
            try session.saveChannel(payload: payload)
        }
        await XCTAssertEqual(1, chat.state.channel?.reads.count)
        await XCTAssertEqual(2, chat.state.channel?.reads.first?.unreadMessagesCount)
        
        env.client.mockAPIClient.test_mockResponseResult(.success(EmptyResponse()))
        try await chat.markRead()
        XCTAssertNotNil(env.client.mockAPIClient.request_endpoint)
        
        await XCTAssertEqual(1, chat.state.channel?.reads.count)
        await XCTAssertEqual(0, chat.state.channel?.reads.first?.unreadMessagesCount)
    }
    
    func test_markUnread_whenAPIRequestSucceeds_thenReadStateUpdates() async throws {
        try await setUpChat(
            usesMockedUpdaters: false,
            messageCount: 3
        )
        let messages = await chat.state.messages
        let firstMessage = try XCTUnwrap(messages.first)
        let lastMessage = try XCTUnwrap(messages.first)
        
        // Create a read state for the current user
        try await env.client.databaseContainer.write { session in
            let payload = ChannelPayload.dummy(
                channel: .dummy(
                    cid: self.channelId,
                    lastMessageAt: lastMessage.createdAt,
                    ownCapabilities: [ChannelCapability.markRead.rawValue]
                ),
                channelReads: [
                    ChannelReadPayload(
                        user: .dummy(userId: self.currentUserId),
                        lastReadAt: lastMessage.createdAt,
                        lastReadMessageId: nil,
                        unreadMessagesCount: 0,
                        lastDeliveredAt: nil,
                        lastDeliveredMessageId: nil
                    )
                ]
            )
            try session.saveChannel(payload: payload)
        }
        
        env.client.mockAPIClient.test_mockResponseResult(.success(EmptyResponse()))
        try await chat.markUnread(from: firstMessage.id)
        XCTAssertNotNil(env.client.mockAPIClient.request_endpoint)
        
        await XCTAssertEqual(1, chat.state.channel?.reads.count)
        await XCTAssertEqual(3, chat.state.channel?.reads.first?.unreadMessagesCount)
    }
    
    func test_markUnread_whenAPIRequestSucceeds_thenReadStateUpdates_messageTimestamp() async throws {
        try await setUpChat(
            usesMockedUpdaters: false,
            messageCount: 3
        )
        let messages = await chat.state.messages
        let firstMessage = try XCTUnwrap(messages.first)
        let lastMessage = try XCTUnwrap(messages.first)
        
        // Create a read state for the current user
        try await env.client.databaseContainer.write { session in
            let payload = ChannelPayload.dummy(
                channel: .dummy(
                    cid: self.channelId,
                    lastMessageAt: lastMessage.createdAt,
                    ownCapabilities: [ChannelCapability.markRead.rawValue]
                ),
                channelReads: [
                    ChannelReadPayload(
                        user: .dummy(userId: self.currentUserId),
                        lastReadAt: lastMessage.createdAt,
                        lastReadMessageId: nil,
                        unreadMessagesCount: 0,
                        lastDeliveredAt: nil,
                        lastDeliveredMessageId: nil
                    )
                ]
            )
            try session.saveChannel(payload: payload)
        }
        
        env.client.mockAPIClient.test_mockResponseResult(.success(EmptyResponse()))
        try await chat.markUnread(from: firstMessage.createdAt)
        XCTAssertNotNil(env.client.mockAPIClient.request_endpoint)
        
        await XCTAssertEqual(1, chat.state.channel?.reads.count)
        await XCTAssertEqual(2, chat.state.channel?.reads.first?.unreadMessagesCount)
    }
    
    func test_markRead_whenMarkReadCapabilityIsMissing_thenNoRequestIsSent() async throws {
        try await setUpChatWithLoadedChannel(ownCapabilities: [ChannelCapability.readEvents.rawValue])

        try await chat.markRead()

        XCTAssertNil(env.client.mockAPIClient.request_endpoint)
    }

    func test_markUnread_whenMarkReadCapabilityIsMissing_thenNoRequestIsSent() async throws {
        try await setUpChatWithLoadedChannel(ownCapabilities: [ChannelCapability.readEvents.rawValue])

        try await chat.markUnread(from: MessageId.unique)

        XCTAssertNil(env.client.mockAPIClient.request_endpoint)
    }

    func test_markUnread_whenMarkReadCapabilityIsMissing_thenNoRequestIsSent_messageTimestamp() async throws {
        try await setUpChatWithLoadedChannel(ownCapabilities: [ChannelCapability.readEvents.rawValue])

        try await chat.markUnread(from: Date())

        XCTAssertNil(env.client.mockAPIClient.request_endpoint)
    }

    // MARK: - Updating the Channel
    
    func test_update_whenChannelUpdaterSucceeds_thenUpdateSucceeds() async throws {
        env.channelUpdaterMock.updateChannel_completion_result = .success(())
        let name = "Updated Channel Name"
        let imageURL = URL(string: "https://example.com/image.png")!
        let team = "team123"
        let members: Set<UserId> = [.unique, .unique]
        let invites: Set<UserId> = [.unique]
        let filterTags: Set<String> = ["tag1", "tag2"]
        let autoTranslationLanguages: Set<TranslationLanguage> = [.english, .french]
        let extraData: [String: RawJSON] = ["custom": .string("value")]
        
        try await chat.update(
            name: name,
            imageURL: imageURL,
            team: team,
            members: members,
            invites: invites,
            filterTags: filterTags,
            autoTranslationLanguages: autoTranslationLanguages,
            extraData: extraData
        )
        
        let arguments = try XCTUnwrap(env.channelUpdaterMock.updateChannel_arguments)
        XCTAssertEqual(arguments.name, name)
        XCTAssertEqual(arguments.imageURL, imageURL)
        XCTAssertEqual(arguments.team, team)
        XCTAssertEqual(arguments.members, members)
        XCTAssertEqual(arguments.invites, invites)
        XCTAssertEqual(arguments.filterTags, filterTags)
        XCTAssertEqual(arguments.autoTranslationLanguages, autoTranslationLanguages)
        XCTAssertEqual(arguments.extraData, extraData)
    }
    
    func test_update_whenChannelUpdaterFails_thenUpdateFails() async throws {
        env.channelUpdaterMock.updateChannel_completion_result = .failure(expectedTestError)
        
        await XCTAssertAsyncFailure(
            try await chat.update(
                name: "Updated Name",
                imageURL: nil,
                team: nil,
                members: [],
                invites: [],
                filterTags: [],
                extraData: [:]
            ),
            expectedTestError
        )
    }
    
    func test_updatePartial_whenChannelUpdaterSucceeds_thenUpdatePartialSucceeds() async throws {
        env.channelUpdaterMock.partialChannelUpdate_completion_result = .success(())
        let name = "Updated Channel Name"
        let imageURL = URL(string: "https://example.com/image.png")!
        let team = "team123"
        let members: [UserId] = [.unique, .unique]
        let invites: [UserId] = [.unique]
        let filterTags: Set<String> = ["tag1", "tag2"]
        let extraData: [String: RawJSON] = ["custom": .string("value")]
        let unsetProperties = ["property1", "property2"]
        
        try await chat.updatePartial(
            name: name,
            imageURL: imageURL,
            team: team,
            members: members,
            invites: invites,
            filterTags: filterTags,
            extraData: extraData,
            unsetProperties: unsetProperties
        )
        
        let arguments = try XCTUnwrap(env.channelUpdaterMock.partialChannelUpdate_arguments)
        XCTAssertEqual(arguments.name, name)
        XCTAssertEqual(arguments.imageURL, imageURL)
        XCTAssertEqual(arguments.team, team)
        XCTAssertEqual(arguments.members, Set(members))
        XCTAssertEqual(arguments.invites, Set(invites))
        XCTAssertEqual(arguments.filterTags, filterTags)
        XCTAssertEqual(arguments.extraData, extraData)
        XCTAssertEqual(env.channelUpdaterMock.partialChannelUpdate_unsetProperties, unsetProperties)
    }
    
    func test_updatePartial_whenChannelUpdaterFails_thenUpdatePartialFails() async throws {
        env.channelUpdaterMock.partialChannelUpdate_completion_result = .failure(expectedTestError)
        
        await XCTAssertAsyncFailure(
            try await chat.updatePartial(
                name: "Updated Name",
                imageURL: nil,
                team: nil,
                members: [],
                invites: [],
                filterTags: [],
                extraData: [:],
                unsetProperties: []
            ),
            expectedTestError
        )
    }
    
    // MARK: - Message Replies
    
    func test_reply_whenAPIRequestSucceeds_thenStateUpdates() async throws {
        try await setUpChat(
            usesMockedUpdaters: false,
            messageCount: 3
        )
        
        let messages = await chat.state.messages
        let lastMessageId = try XCTUnwrap(messages.last?.id)
        
        let typingIndicatorResponse = EmptyResponse()
        env.client.mockAPIClient.test_mockResponseResult(.success(typingIndicatorResponse))
        let apiResponse = SendMessageResponsePayload.dummy(
            message: .dummy(
                messageId: "reply_0",
                parentId: lastMessageId,
                cid: channelId
            )
        )
        env.client.mockAPIClient.test_mockResponseResult(.success(apiResponse))
        
        let notificationExpectation = expectation(
            forNotification: .NewEventReceived,
            object: nil,
            notificationCenter: env.client.eventNotificationCenter
        )
        
        let replyMessage = try await chat.reply(
            to: lastMessageId,
            text: "My Reply",
            messageId: apiResponse.message.id
        )
        XCTAssertEqual(apiResponse.message.id, replyMessage.id)
        
        await fulfillment(of: [notificationExpectation], timeout: defaultTimeout)
        
        let messageState = try await chat.messageState(for: lastMessageId)
        await XCTAssertEqual(lastMessageId, messageState.message.id)
        await XCTAssertEqual(apiResponse.message.id, messageState.replies.last?.id)
    }
    
    func test_loadReplies_whenAPIRequestSucceeds_thenStateUpdates() async throws {
        try await setUpChat(
            usesMockedUpdaters: false,
            messageCount: 3
        )
        
        let messages = await chat.state.messages
        let lastMessageId = try XCTUnwrap(messages.last?.id)
        
        let apiResponse = makeRepliesPayload(parentMessageId: lastMessageId, count: 5, offset: 0)
        env.client.mockAPIClient.test_mockResponseResult(.success(apiResponse))
        
        let paginatedReplies = try await chat.loadReplies(
            for: lastMessageId,
            pagination: MessagesPagination(
                pageSize: apiResponse.messages.count
            )
        )
        XCTAssertEqual(apiResponse.messages.map(\.id), paginatedReplies.map(\.id))
        
        let messageState = try await chat.messageState(for: lastMessageId)
        await XCTAssertEqual(lastMessageId, messageState.message.id)
        await XCTAssertEqual(apiResponse.messages.map(\.id), messageState.replies.map(\.id))
        
        await XCTAssertEqual(false, messageState.hasLoadedAllOldestReplies)
        await XCTAssertEqual(true, messageState.hasLoadedAllNewestReplies)
        await XCTAssertEqual(false, messageState.isLoadingOlderReplies)
        await XCTAssertEqual(false, messageState.isLoadingMiddleReplies)
        await XCTAssertEqual(false, messageState.isLoadingNewerReplies)
    }
    
    func test_loadOlderReplies_whenAPIRequestSucceeds_thenStateUpdates() async throws {
        try await setUpChat(
            usesMockedUpdaters: false,
            messageCount: 3
        )
        
        let messages = await chat.state.messages
        let lastMessageId = try XCTUnwrap(messages.last?.id)
        let initialApiResponse = makeRepliesPayload(parentMessageId: lastMessageId, count: 5, offset: 0)
        env.client.mockAPIClient.test_mockResponseResult(.success(initialApiResponse))
        try await chat.loadReplies(
            for: lastMessageId,
            pagination: MessagesPagination(
                pageSize: initialApiResponse.messages.count
            )
        )
        
        let apiResponse = makeRepliesPayload(parentMessageId: lastMessageId, count: 5, offset: 5)
        env.client.mockAPIClient.test_mockResponseResult(.success(apiResponse))
        try await chat.loadOlderReplies(
            for: lastMessageId,
            limit: apiResponse.messages.count
        )
        
        let messageState = try await chat.messageState(for: lastMessageId)
        let all = initialApiResponse.messages + apiResponse.messages
        await XCTAssertEqual(lastMessageId, messageState.message.id)
        await XCTAssertEqual(all.map(\.id), messageState.replies.map(\.id))
        
        await XCTAssertEqual(false, messageState.hasLoadedAllOldestReplies)
        await XCTAssertEqual(true, messageState.hasLoadedAllNewestReplies)
        await XCTAssertEqual(false, messageState.isLoadingOlderReplies)
        await XCTAssertEqual(false, messageState.isLoadingMiddleReplies)
        await XCTAssertEqual(false, messageState.isLoadingNewerReplies)
    }
    
    func test_loadNewerReplies_whenAPIRequestSucceeds_thenStateUpdates() async throws {
        try await setUpChat(
            usesMockedUpdaters: false,
            messageCount: 3
        )
        
        let messages = await chat.state.messages
        let lastMessageId = try XCTUnwrap(messages.last?.id)
        let initialApiResponse = makeRepliesPayload(parentMessageId: lastMessageId, count: 5, offset: 5)
        env.client.mockAPIClient.test_mockResponseResult(.success(initialApiResponse))
        try await chat.loadReplies(
            around: initialApiResponse.messages[2].id,
            for: lastMessageId,
            limit: initialApiResponse.messages.count
        )
        let messageState = try await chat.messageState(for: lastMessageId)
        await XCTAssertEqual(false, messageState.hasLoadedAllNewestReplies)
        await XCTAssertEqual(false, messageState.isLoadingNewerReplies)
        
        let apiResponse = makeRepliesPayload(parentMessageId: lastMessageId, count: 5, offset: 0)
        env.client.mockAPIClient.test_mockResponseResult(.success(apiResponse))
        try await chat.loadNewerReplies(
            for: lastMessageId,
            limit: apiResponse.messages.count
        )
        
        let all = apiResponse.messages + initialApiResponse.messages
        await XCTAssertEqual(lastMessageId, messageState.message.id)
        await XCTAssertEqual(all.map(\.id), messageState.replies.map(\.id))
        
        await XCTAssertEqual(false, messageState.hasLoadedAllOldestReplies)
        await XCTAssertEqual(false, messageState.hasLoadedAllNewestReplies)
        await XCTAssertEqual(false, messageState.isLoadingOlderReplies)
        await XCTAssertEqual(false, messageState.isLoadingMiddleReplies)
        await XCTAssertEqual(false, messageState.isLoadingNewerReplies)
    }
    
    // MARK: - Message Translations
    
    func test_transcribeMessage_whenMessageUpdaterSucceeds_thenSucceeds() async throws {
        let messageId: MessageId = .unique
        env.messageUpdaterMock.transcribe_completion_result = .success(())
        try await chat.transcribeMessage(messageId)
        XCTAssertEqual(messageId, env.messageUpdaterMock.transcribe_messageId)
    }

    func test_transcribeMessage_whenMessageUpdaterFails_thenThrows() async throws {
        let messageId: MessageId = .unique
        env.messageUpdaterMock.transcribe_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(
            try await chat.transcribeMessage(messageId),
            expectedTestError
        )
        XCTAssertEqual(messageId, env.messageUpdaterMock.transcribe_messageId)
    }

    func test_translateMessageState_whenMessageUpdaterSucceeds_thenTranslateMessageActionSucceeds() async throws {
        let messageId: MessageId = .unique
        let text: String = "Test message"
        let createdAt: Date = .unique
        let language: TranslationLanguage = .turkish
        let message: ChatMessage = .mock(
            id: messageId,
            cid: channelId,
            text: text,
            author: .mock(id: currentUserId),
            createdAt: createdAt,
            isSentByCurrentUser: true
        )
        env.messageUpdaterMock.translate_completion_result = .success(message)
        try await chat.translateMessage(messageId, to: language)
        XCTAssertEqual(messageId, env.messageUpdaterMock.translate_messageId)
        XCTAssertEqual(language, env.messageUpdaterMock.translate_language)
    }
    
    func test_translateMessageState_whenMessageUpdaterFails_thenTranslateMessageActionSucceeds() async throws {
        let messageId: MessageId = .unique
        let _: String = "Test message"
        let _: Date = .unique
        let language: TranslationLanguage = .turkish
        env.messageUpdaterMock.translate_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(
            _ = try await chat.translateMessage(messageId, to: language),
            expectedTestError
        )
        XCTAssertEqual(messageId, env.messageUpdaterMock.translate_messageId)
        XCTAssertEqual(language, env.messageUpdaterMock.translate_language)
    }

    // MARK: - Message Marks

    func test_sendMark_whenMessageUpdaterSucceeds_thenSendMarkSucceeds() async throws {
        let messageId: MessageId = .unique
        env.messageUpdaterMock.addMark_completion_result = .success(())
        try await chat.sendMark(to: messageId, with: .played)
        XCTAssertEqual(channelId, env.messageUpdaterMock.addMark_cid)
        XCTAssertEqual(messageId, env.messageUpdaterMock.addMark_messageId)
        XCTAssertEqual(.played, env.messageUpdaterMock.addMark_type)
    }

    func test_sendMark_whenMessageUpdaterFails_thenSendMarkFails() async throws {
        env.messageUpdaterMock.addMark_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(try await chat.sendMark(to: .unique, with: .played), expectedTestError)
    }

    func test_loadMarks_whenMessageUpdaterSucceeds_thenLoadMarksSucceeds() async throws {
        let messageId: MessageId = .unique
        let page = MessageMarkPage(
            marks: [MessageMark(type: .played, messageId: messageId, userId: .unique, createdAt: .unique)],
            next: "next"
        )
        env.messageUpdaterMock.loadMarks_result = .success(page)
        let result = try await chat.loadMarks(for: messageId, type: .played, limit: 50, next: "cursor")
        XCTAssertEqual(page.marks, result.marks)
        XCTAssertEqual(page.next, result.next)
        XCTAssertEqual(messageId, env.messageUpdaterMock.loadMarks_messageId)
        XCTAssertEqual(.played, env.messageUpdaterMock.loadMarks_type)
        XCTAssertEqual(50, env.messageUpdaterMock.loadMarks_limit)
        XCTAssertEqual("cursor", env.messageUpdaterMock.loadMarks_next)
    }

    func test_loadMarks_whenMessageUpdaterFails_thenLoadMarksFails() async throws {
        env.messageUpdaterMock.loadMarks_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(try await chat.loadMarks(for: .unique), expectedTestError)
    }

    // MARK: - Muting or Hiding the Channel
    
    func test_mute_whenChannelUpdaterSucceeds_thenMuteActionSucceeds() async throws {
        for expiration in [nil, 10] {
            env.channelUpdaterMock.muteChannel_completion_result = .success(())
            try await chat.mute(expiration: expiration)
            XCTAssertEqual(channelId, env.channelUpdaterMock.muteChannel_cid)
            XCTAssertEqual(expiration, env.channelUpdaterMock.muteChannel_expiration)
        }
    }
    
    func test_mute_whenChannelUpdaterFails_thenMuteActionSucceeds() async throws {
        for expiration in [nil, 10] {
            env.channelUpdaterMock.muteChannel_completion_result = .failure(expectedTestError)
            await XCTAssertAsyncFailure(try await chat.mute(expiration: expiration), expectedTestError)
            XCTAssertEqual(channelId, env.channelUpdaterMock.muteChannel_cid)
            XCTAssertEqual(expiration, env.channelUpdaterMock.muteChannel_expiration)
        }
    }
    
    func test_hide_whenChannelUpdaterSucceeds_thenHideActionSucceeds() async throws {
        for clearHistory in [true, false] {
            env.channelUpdaterMock.hideChannel_completion_result = .success(())
            try await chat.hide(clearHistory: clearHistory)
            XCTAssertEqual(channelId, env.channelUpdaterMock.hideChannel_cid)
            XCTAssertEqual(clearHistory, env.channelUpdaterMock.hideChannel_clearHistory)
        }
    }
    
    func test_hide_whenChannelUpdaterFails_thenHideActionSucceeds() async throws {
        for clearHistory in [true, false] {
            env.channelUpdaterMock.hideChannel_completion_result = .failure(expectedTestError)
            await XCTAssertAsyncFailure(try await chat.hide(clearHistory: clearHistory), expectedTestError)
            XCTAssertEqual(channelId, env.channelUpdaterMock.hideChannel_cid)
            XCTAssertEqual(clearHistory, env.channelUpdaterMock.hideChannel_clearHistory)
        }
    }
    
    func test_show_whenChannelUpdaterSucceeds_thenShowActionSucceeds() async throws {
        env.channelUpdaterMock.showChannel_completion_result = .success(())
        try await chat.show()
        XCTAssertEqual(channelId, env.channelUpdaterMock.showChannel_cid)
    }
    
    func test_hide_whenChannelUpdaterFails_thenShowActionSucceeds() async throws {
        env.channelUpdaterMock.showChannel_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(try await chat.show(), expectedTestError)
        XCTAssertEqual(channelId, env.channelUpdaterMock.showChannel_cid)
    }
    
    // MARK: - Pinning and Unpinning the Channel
    
    func test_pin_whenCurrentUserIdIsNotSet_thenPinningFails() async throws {
        try await setUpChat(usesMockedUpdaters: true, loggedIn: false)
        await XCTAssertAsyncFailure(
            try await chat.pin(),
            expectedErrorHandler: { error in error is ClientError.CurrentUserDoesNotExist }
        )
    }
    
    func test_pin_whenChannelUpdaterFails_thenExpectedErrorIsThrown() async throws {
        env.memberUpdaterMock.partialUpdate_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(try await chat.pin(), expectedTestError)
        XCTAssertEqual(channelId, env.memberUpdaterMock.partialUpdate_cid)
        XCTAssertEqual(currentUserId, env.memberUpdaterMock.partialUpdate_userId)
        XCTAssertEqual(nil, env.memberUpdaterMock.partialUpdate_request?.unset)
        XCTAssertEqual(["pinned": .bool(true)], env.memberUpdaterMock.partialUpdate_request?.set)
    }
    
    func test_pin_whenChannelUpdaterSucceeds_thenPinningSucceeds() async throws {
        env.memberUpdaterMock.partialUpdate_completion_result = .success(
            ChatChannelMember.mock(
                id: currentUserId,
                pinnedAt: .unique
            )
        )
        try await chat.pin()
        XCTAssertEqual(channelId, env.memberUpdaterMock.partialUpdate_cid)
        XCTAssertEqual(currentUserId, env.memberUpdaterMock.partialUpdate_userId)
        XCTAssertEqual(nil, env.memberUpdaterMock.partialUpdate_request?.unset)
        XCTAssertEqual(["pinned": .bool(true)], env.memberUpdaterMock.partialUpdate_request?.set)
    }
    
    func test_unpin_whenCurrentUserIdIsNotSet_thenUnpinningFails() async throws {
        try await setUpChat(usesMockedUpdaters: true, loggedIn: false)
        await XCTAssertAsyncFailure(
            try await chat.unpin(),
            expectedErrorHandler: { error in error is ClientError.CurrentUserDoesNotExist }
        )
    }

    func test_unpin_whenChannelUpdaterFails_thenExpectedErrorIsThrown() async throws {
        env.memberUpdaterMock.partialUpdate_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(try await chat.unpin(), expectedTestError)
        XCTAssertEqual(channelId, env.memberUpdaterMock.partialUpdate_cid)
        XCTAssertEqual(currentUserId, env.memberUpdaterMock.partialUpdate_userId)
        XCTAssertEqual(["pinned"], env.memberUpdaterMock.partialUpdate_request?.unset)
        XCTAssertEqual(nil, env.memberUpdaterMock.partialUpdate_request?.set)
    }
    
    func test_unpin_whenChannelUpdaterSucceeds_thenUnpiningSucceeds() async throws {
        env.memberUpdaterMock.partialUpdate_completion_result = .success(
            ChatChannelMember.mock(
                id: currentUserId,
                pinnedAt: nil
            )
        )
        try await chat.unpin()
        XCTAssertEqual(channelId, env.memberUpdaterMock.partialUpdate_cid)
        XCTAssertEqual(currentUserId, env.memberUpdaterMock.partialUpdate_userId)
        XCTAssertEqual(["pinned"], env.memberUpdaterMock.partialUpdate_request?.unset)
        XCTAssertEqual(nil, env.memberUpdaterMock.partialUpdate_request?.set)
    }
    
    // MARK: - Throttling and Slow Mode
    
    func test_enableSlowMode_whenChannelUpdaterSucceeds_thenEnableSlowModeActionSucceeds() async throws {
        let cooldownDuration = 10
        env.channelUpdaterMock.enableSlowMode_completion_result = .success(())
        try await chat.enableSlowMode(cooldownDuration: cooldownDuration)
        XCTAssertEqual(channelId, env.channelUpdaterMock.enableSlowMode_cid)
        XCTAssertEqual(cooldownDuration, env.channelUpdaterMock.enableSlowMode_cooldownDuration)
    }
    
    func test_enableSlowMode_whenChannelUpdaterFails_thenEnableSlowModeActionSucceeds() async throws {
        let cooldownDuration = 10
        env.channelUpdaterMock.enableSlowMode_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(try await chat.enableSlowMode(cooldownDuration: cooldownDuration), expectedTestError)
        XCTAssertEqual(channelId, env.channelUpdaterMock.enableSlowMode_cid)
        XCTAssertEqual(cooldownDuration, env.channelUpdaterMock.enableSlowMode_cooldownDuration)
    }
    
    func test_disableSlowMode_whenChannelUpdaterSucceeds_thenDisableSlowModeActionSucceeds() async throws {
        env.channelUpdaterMock.enableSlowMode_completion_result = .success(())
        try await chat.disableSlowMode()
        XCTAssertEqual(channelId, env.channelUpdaterMock.enableSlowMode_cid)
        XCTAssertEqual(0, env.channelUpdaterMock.enableSlowMode_cooldownDuration)
    }
    
    func test_disableSlowMode_whenChannelUpdaterFails_thenDisableSlowModeActionSucceeds() async throws {
        env.channelUpdaterMock.enableSlowMode_completion_result = .failure(expectedTestError)
        await XCTAssertAsyncFailure(try await chat.disableSlowMode(), expectedTestError)
        XCTAssertEqual(channelId, env.channelUpdaterMock.enableSlowMode_cid)
        XCTAssertEqual(0, env.channelUpdaterMock.enableSlowMode_cooldownDuration)
    }
    
    // MARK: - Truncating the Channel
    
    func test_truncate_whenChannelUpdaterSucceeds_thenTruncateActionSucceeds() async throws {
        env.channelUpdaterMock.truncateChannel_completion_result = .success(())
        
        var systemMessage: String?
        var hardDelete = true
        var skipPush = true
        try await chat.truncate(systemMessage: systemMessage, hardDelete: hardDelete, skipPush: skipPush)
        XCTAssertEqual(channelId, env.channelUpdaterMock.truncateChannel_cid)
        XCTAssertEqual(skipPush, env.channelUpdaterMock.truncateChannel_skipPush)
        XCTAssertEqual(hardDelete, env.channelUpdaterMock.truncateChannel_hardDelete)
        XCTAssertEqual(systemMessage, env.channelUpdaterMock.truncateChannel_systemMessage)
        
        systemMessage = "Test message"
        hardDelete = true
        skipPush = true
        try await chat.truncate(systemMessage: systemMessage, hardDelete: hardDelete, skipPush: skipPush)
        XCTAssertEqual(channelId, env.channelUpdaterMock.truncateChannel_cid)
        XCTAssertEqual(skipPush, env.channelUpdaterMock.truncateChannel_skipPush)
        XCTAssertEqual(hardDelete, env.channelUpdaterMock.truncateChannel_hardDelete)
        XCTAssertEqual(systemMessage, env.channelUpdaterMock.truncateChannel_systemMessage)
        
        systemMessage = nil
        hardDelete = false
        skipPush = false
        try await chat.truncate(systemMessage: systemMessage, hardDelete: hardDelete, skipPush: skipPush)
        XCTAssertEqual(channelId, env.channelUpdaterMock.truncateChannel_cid)
        XCTAssertEqual(skipPush, env.channelUpdaterMock.truncateChannel_skipPush)
        XCTAssertEqual(hardDelete, env.channelUpdaterMock.truncateChannel_hardDelete)
        XCTAssertEqual(systemMessage, env.channelUpdaterMock.truncateChannel_systemMessage)
        
        systemMessage = "Test message"
        hardDelete = false
        skipPush = false
        try await chat.truncate(systemMessage: systemMessage, hardDelete: hardDelete, skipPush: skipPush)
        XCTAssertEqual(channelId, env.channelUpdaterMock.truncateChannel_cid)
        XCTAssertEqual(skipPush, env.channelUpdaterMock.truncateChannel_skipPush)
        XCTAssertEqual(hardDelete, env.channelUpdaterMock.truncateChannel_hardDelete)
        XCTAssertEqual(systemMessage, env.channelUpdaterMock.truncateChannel_systemMessage)
    }

    func test_truncate_withSystemMessageExtraData_passesSystemMessageToChannelUpdater() async throws {
        env.channelUpdaterMock.truncateChannel_completion_result = .success(())
        let systemMessage = SystemMessage(text: "Channel truncated", extraData: ["warning": .bool(true)])

        try await chat.truncate(systemMessage: systemMessage)

        XCTAssertEqual(systemMessage, env.channelUpdaterMock.truncateChannel_systemMessageModel)
        XCTAssertEqual(["warning": .bool(true)], env.channelUpdaterMock.truncateChannel_systemMessageModel?.extraData)
    }

    func test_truncate_whenChannelUpdaterFails_thenTruncateActionSucceeds() async throws {
        env.channelUpdaterMock.truncateChannel_completion_result = .failure(expectedTestError)
        
        var systemMessage: String?
        var hardDelete = true
        var skipPush = true
        await XCTAssertAsyncFailure(try await chat.truncate(systemMessage: systemMessage, hardDelete: hardDelete, skipPush: skipPush), expectedTestError)
        XCTAssertEqual(channelId, env.channelUpdaterMock.truncateChannel_cid)
        XCTAssertEqual(skipPush, env.channelUpdaterMock.truncateChannel_skipPush)
        XCTAssertEqual(hardDelete, env.channelUpdaterMock.truncateChannel_hardDelete)
        XCTAssertEqual(systemMessage, env.channelUpdaterMock.truncateChannel_systemMessage)
        
        systemMessage = "Test message"
        hardDelete = true
        skipPush = true
        await XCTAssertAsyncFailure(try await chat.truncate(systemMessage: systemMessage, hardDelete: hardDelete, skipPush: skipPush), expectedTestError)
        XCTAssertEqual(channelId, env.channelUpdaterMock.truncateChannel_cid)
        XCTAssertEqual(skipPush, env.channelUpdaterMock.truncateChannel_skipPush)
        XCTAssertEqual(hardDelete, env.channelUpdaterMock.truncateChannel_hardDelete)
        XCTAssertEqual(systemMessage, env.channelUpdaterMock.truncateChannel_systemMessage)
        
        systemMessage = nil
        hardDelete = false
        skipPush = false
        await XCTAssertAsyncFailure(try await chat.truncate(systemMessage: systemMessage, hardDelete: hardDelete, skipPush: skipPush), expectedTestError)
        XCTAssertEqual(channelId, env.channelUpdaterMock.truncateChannel_cid)
        XCTAssertEqual(skipPush, env.channelUpdaterMock.truncateChannel_skipPush)
        XCTAssertEqual(hardDelete, env.channelUpdaterMock.truncateChannel_hardDelete)
        XCTAssertEqual(systemMessage, env.channelUpdaterMock.truncateChannel_systemMessage)
        
        systemMessage = "Test message"
        hardDelete = false
        skipPush = false
        await XCTAssertAsyncFailure(try await chat.truncate(systemMessage: systemMessage, hardDelete: hardDelete, skipPush: skipPush), expectedTestError)
        XCTAssertEqual(channelId, env.channelUpdaterMock.truncateChannel_cid)
        XCTAssertEqual(skipPush, env.channelUpdaterMock.truncateChannel_skipPush)
        XCTAssertEqual(hardDelete, env.channelUpdaterMock.truncateChannel_hardDelete)
        XCTAssertEqual(systemMessage, env.channelUpdaterMock.truncateChannel_systemMessage)
    }

    // MARK: - Scheduling Messages

    func test_scheduleMessage_thenTheScheduledMessageIsSavedLocally() async throws {
        let scheduledAt = Date().addingTimeInterval(3600)

        let scheduledMessage = try await chat.scheduleMessage(
            with: "Later",
            mentionedHere: true,
            mentionedChannel: true,
            mentionedGroupIds: ["group-id"],
            mentionedRoles: ["admin"],
            messageId: "scheduled-id",
            scheduledAt: scheduledAt,
            silent: true,
            skipPushNotification: true
        )

        XCTAssertEqual("scheduled-id", scheduledMessage.id)
        XCTAssertEqual(channelId, scheduledMessage.cid)
        XCTAssertEqual("Later", scheduledMessage.message.text)
        XCTAssertEqual(nil, scheduledMessage.message.parentMessageId)
        XCTAssertEqual(scheduledAt.timeIntervalSince1970, scheduledMessage.scheduledAt.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertEqual(.preparingToSchedule, scheduledMessage.status)
        XCTAssertTrue(scheduledMessage.message.mentionedHere)
        XCTAssertTrue(scheduledMessage.message.mentionedChannel)
        XCTAssertEqual(["admin"], scheduledMessage.message.mentionedRoles)
        XCTAssertTrue(scheduledMessage.message.isSilent)
        let stored = try env.client.databaseContainer.readSynchronously { session in
            let message = session.scheduledMessage(id: "scheduled-id")?.message
            return (message?.mentionedGroupIds, message?.skipPush)
        }
        XCTAssertEqual(["group-id"], stored.0)
        XCTAssertEqual(true, stored.1)
    }

    func test_scheduleReply_thenTheScheduledReplyIsInTheThread() async throws {
        let parentMessageId = MessageId.unique

        let scheduledMessage = try await chat.scheduleReply(
            to: parentMessageId,
            text: "Later",
            showReplyInChannel: true,
            mentionedHere: true,
            mentionedChannel: true,
            mentionedRoles: ["admin"],
            scheduledAt: Date().addingTimeInterval(3600),
            silent: true
        )

        XCTAssertEqual(parentMessageId, scheduledMessage.message.parentMessageId)
        XCTAssertEqual(true, scheduledMessage.message.showReplyInChannel)
        XCTAssertTrue(scheduledMessage.message.mentionedHere)
        XCTAssertTrue(scheduledMessage.message.mentionedChannel)
        XCTAssertEqual(["admin"], scheduledMessage.message.mentionedRoles)
        XCTAssertTrue(scheduledMessage.message.isSilent)
    }

    func test_updateScheduledMessage_thenTheContentIsUpdatedLocally() async throws {
        let scheduledMessage = try await chat.scheduleMessage(with: "Later", scheduledAt: Date().addingTimeInterval(3600))

        let updated = try await chat.updateScheduledMessage(
            id: scheduledMessage.id,
            text: "Edited",
            mentionedHere: true,
            mentionedChannel: true,
            mentionedGroupIds: ["group-id"],
            mentionedRoles: ["admin"],
            silent: true
        )

        XCTAssertEqual("Edited", updated.message.text)
        XCTAssertEqual(scheduledMessage.scheduledAt, updated.scheduledAt)
        XCTAssertTrue(updated.message.mentionedHere)
        XCTAssertTrue(updated.message.mentionedChannel)
        XCTAssertEqual(["admin"], updated.message.mentionedRoles)
        XCTAssertTrue(updated.message.isSilent)
        let groupIds = try env.client.databaseContainer.readSynchronously { $0.scheduledMessage(id: scheduledMessage.id)?.message?.mentionedGroupIds }
        XCTAssertEqual(["group-id"], groupIds)
    }

    func test_rescheduleMessage_thenTheDateIsUpdatedLocally() async throws {
        let scheduledMessage = try await chat.scheduleMessage(with: "Later", scheduledAt: Date().addingTimeInterval(3600))
        let newDate = Date().addingTimeInterval(7200)

        let rescheduled = try await chat.rescheduleMessage(id: scheduledMessage.id, scheduledAt: newDate)

        XCTAssertEqual(newDate.timeIntervalSince1970, rescheduled.scheduledAt.timeIntervalSince1970, accuracy: 0.001)
    }

    func test_deleteScheduledMessage_whenItIsNotOnTheServer_thenItIsDeletedLocally() async throws {
        let scheduledMessage = try await chat.scheduleMessage(with: "Later", scheduledAt: Date().addingTimeInterval(3600))

        try await chat.deleteScheduledMessage(id: scheduledMessage.id)

        let isStored = try env.client.databaseContainer.readSynchronously { $0.scheduledMessage(id: scheduledMessage.id) != nil }
        XCTAssertFalse(isStored)
    }

    func test_deleteScheduledMessage_whenItIsOnTheServer_thenItIsRemovedWithoutWaitingForTheServer() async throws {
        let userId = currentUserId!
        let cid = channelId!
        try await env.client.databaseContainer.write { session in
            try session.saveScheduledMessage(payload: .dummy(id: "scheduled-id", cid: cid, user: .dummy(userId: userId)))
        }

        try await chat.deleteScheduledMessage(id: "scheduled-id")

        let localState = try env.client.databaseContainer.readSynchronously {
            $0.scheduledMessage(id: "scheduled-id")?.message?.localMessageState
        }
        XCTAssertEqual(.deleting, localState)
        let deletePath = EndpointPath.deleteScheduledMessage(id: "scheduled-id").value
        XCTAssertFalse(env.client.mockAPIClient.request_allRecordedCalls.contains { $0.endpoint.path.value == deletePath })
    }

    func test_sendScheduledMessageNow_thenItIsMarkedToBeSent() async throws {
        let scheduledMessage = try await chat.scheduleMessage(with: "Later", scheduledAt: Date().addingTimeInterval(3600))

        try await chat.sendScheduledMessageNow(id: scheduledMessage.id)

        let isPendingSendNow = try env.client.databaseContainer.readSynchronously {
            $0.scheduledMessage(id: scheduledMessage.id)?.isPendingSendNow
        }
        XCTAssertEqual(true, isPendingSendNow)
    }

    func test_scheduledMessagesUsage_whenAMessageIsScheduled_thenItHasTheCountsAndLimits() async throws {
        try saveChannel(config: .mock(scheduledMessagesMaxPerChannel: 1, scheduledMessagesMaxPerUser: 5))
        try await chat.scheduleMessage(with: "Later", scheduledAt: Date().addingTimeInterval(3600))

        let usage = try await chat.scheduledMessagesUsage()

        XCTAssertEqual(ScheduledMessagesUsage(channelCount: 1, channelLimit: 1, userCount: 1, userLimit: 5), usage)
    }

    func test_watch_whenTheQueryIncludesScheduledMessages_thenTheyAreIncludedInTheRequest() async throws {
        var query = ChannelQuery(cid: channelId)
        query.includeScheduledMessages = true
        await chat.state.setChannelQuery(query)
        env.channelUpdaterMock.startWatching_completion_result = .success(())
        try await chat.watch()
        XCTAssertEqual(true, env.channelUpdaterMock.startWatching_includeScheduledMessages)
    }

    private func saveChannel(config: ChannelConfig) throws {
        try env.client.databaseContainer.writeSynchronously { [channelId] session in
            try session.saveChannel(payload: .dummy(channel: .dummy(cid: channelId!, config: config)))
        }
    }

    // MARK: - Test Data
    
    /// Configures chat for testing.
    ///
    /// - Parameter usesMockedChannelUpdater: Set it for false for tests which need to update the local DB and simulate API requests.
    @MainActor private func setUpChat(
        usesMockedUpdaters: Bool,
        loadState: Bool = true,
        loggedIn: Bool = true,
        messageCount: Int = 0,
        memberCount: Int = 0,
        customMemberSorting: Bool = true
    ) async throws {
        let memberSorting: [Sorting<ChannelMemberListSortingKey>] = customMemberSorting ? [Sorting(key: .createdAt, isAscending: true)] : []
        chat = Chat(
            channelQuery: ChannelQuery(cid: channelId),
            messageOrdering: .bottomToTop,
            memberSorting: memberSorting,
            client: env.client,
            environment: env.chatEnvironment(usesMockedUpdaters: usesMockedUpdaters)
        )
        if loadState {
            _ = chat.state
        }
        
        env.client.mockAuthenticationRepository.mockedCurrentUserId = loggedIn ? currentUserId : nil
        try await env.client.databaseContainer.write { session in
            if loggedIn {
                try session.saveCurrentUser(
                    payload: .dummy(userId: self.currentUserId, role: .admin)
                )
            } else {
                session.deleteCurrentUser()
            }
        }
        try await env.client.databaseContainer.write { session in
            try session.saveChannel(payload: self.makeChannelPayload(messageCount: messageCount, createdAtOffset: 0))
        }
    }
    
    /// Sets up a chat backed by real updaters and loads a channel with the given capabilities into the state.
    @MainActor private func setUpChatWithLoadedChannel(ownCapabilities: [String]) async throws {
        try await setUpChat(usesMockedUpdaters: false)
        // `setUpChat` already saved a channel. The watch/get payload must have a newer
        // `updatedAt` or `saveChannel` will skip ownCapabilities from this snapshot.
        let payload = ChannelPayload.dummy(
            channel: .dummy(
                cid: channelId,
                updatedAt: XCTestCase.channelLaterUpdateDate,
                ownCapabilities: ownCapabilities
            )
        )
        env.client.mockAPIClient.test_mockResponseResult(.success(payload))
        try await chat.get(watch: false)
        env.client.mockAPIClient.cleanUp()
    }

    private func recordedEventTypes() -> [String] {
        env.client.mockAPIClient.request_allRecordedCalls.compactMap { call in
            let event = try? call.endpoint.bodyAsDictionary()["event"] as? [String: Any]
            return event?["type"] as? String
        }
    }

    private func makeChannelPayload(
        cid: ChannelId? = nil,
        messageCount: Int,
        pendingMessagesCount: Int = 0,
        memberCount: Int = 0,
        watcherCount: Int = 0,
        createdAtOffset: Int
    ) -> ChannelPayload {
        let channelId = cid ?? self.channelId!
        // Note that message pagination relies on createdAt and cid
        let messages: [MessagePayload] = (0..<messageCount)
            .map {
                .dummy(
                    messageId: String(format: "%03d", $0 + createdAtOffset),
                    createdAt: Date(timeIntervalSinceReferenceDate: TimeInterval($0 + createdAtOffset)),
                    cid: channelId
                )
            }
        let pendingMessages: [MessagePayload] = (0..<pendingMessagesCount)
            .map {
                .dummy(
                    messageId: String(format: "%03d", $0 + createdAtOffset + messageCount),
                    createdAt: Date(timeIntervalSinceReferenceDate: TimeInterval($0 + createdAtOffset + messageCount)),
                    cid: channelId
                )
            }
        // Backend returns channel reads per member
        let membersAndReads: [(member: MemberPayload, read: ChannelReadPayload)] = (0..<memberCount)
            .map {
                let user = UserPayload.dummy(
                    userId: String(format: "%03d", $0 + createdAtOffset)
                )
                let read = ChannelReadPayload(
                    user: user,
                    lastReadAt: .unique,
                    lastReadMessageId: nil,
                    unreadMessagesCount: 0,
                    lastDeliveredAt: nil,
                    lastDeliveredMessageId: nil
                )
                let member = MemberPayload.dummy(
                    user: user,
                    createdAt: Date(timeIntervalSinceReferenceDate: TimeInterval($0 + createdAtOffset))
                )
                return (member: member, read: read)
            }
        let watchers: [UserPayload] = (0..<watcherCount)
            .map {
                .dummy(userId: String(format: "%03d", $0 + createdAtOffset))
            }
        return ChannelPayload.dummy(
            channel: .dummy(cid: channelId),
            watchers: watchers,
            members: membersAndReads.map(\.member),
            messages: messages,
            pendingMessages: pendingMessages,
            channelReads: membersAndReads.map(\.read)
        )
    }
    
    private func makeMemberListPayload(count: Int, offset: Int) -> MembersResponse {
        let members = (0..<count)
            .map { $0 + offset }
            .map {
                MemberPayload.dummy(
                    user: .dummy(
                        userId: String(format: "%03d", $0),
                        name: String(format: "%03d", $0)
                    ),
                    createdAt: Date(timeIntervalSinceReferenceDate: TimeInterval($0))
                )
            }
        return MembersResponse(members: members)
    }
    
    private func makeReactionsPayload(messageId: MessageId, count: Int, offset: Int) -> MessageReactionsPayload {
        let reactions = (0..<count)
            .map { $0 + offset }
            .map {
                MessageReactionPayload.dummy(
                    messageId: messageId,
                    updatedAt: Date(timeIntervalSinceReferenceDate: TimeInterval(-$0)), // last updated first
                    user: .dummy(userId: .unique)
                )
            }
        return MessageReactionsPayload(reactions: reactions)
    }
    
    private func makeRepliesPayload(parentMessageId: MessageId, count: Int, offset: Int) -> MessageRepliesPayload {
        let messages: [MessagePayload] = (0..<count)
            .map { $0 + offset }
            .map {
                .dummy(
                    messageId: String(format: "reply_%03d", $0),
                    parentId: parentMessageId,
                    createdAt: Date(timeIntervalSinceReferenceDate: TimeInterval($0)),
                    cid: channelId
                )
            }
        return MessageRepliesPayload(messages: messages)
    }
}

extension Chat_Tests {
    final class TestEnvironment {
        let client: ChatClient_Mock
        private(set) var chatState: ChatState!
        private(set) var channelUpdater: ChannelUpdater!
        private(set) var channelUpdaterMock: ChannelUpdater_Mock!
        private(set) var memberUpdater: ChannelMemberUpdater!
        private(set) var memberUpdaterMock: ChannelMemberUpdater_Mock!
        private(set) var messageUpdater: MessageUpdater!
        private(set) var messageUpdaterMock: MessageUpdater_Mock!
        private(set) var typingEventsSender: TypingEventsSender!
        private(set) var typingEventsSenderMock: TypingEventsSender_Mock!
        
        func cleanUp() {
            client.cleanUp()
            channelUpdaterMock?.cleanUp()
            memberUpdaterMock?.cleanUp()
            messageUpdaterMock?.cleanUp()
            typingEventsSenderMock?.cleanUp()
        }
        
        init() {
            var config = ChatClient_Mock.defaultMockedConfig
            config.isClientInActiveMode = true
            client = ChatClient_Mock(
                config: config,
                environment: Self.chatClientEnvironment()
            )
            client.addBackgroundWorker(
                MessageEditor(
                    messageRepository: client.messageRepository,
                    database: client.databaseContainer,
                    apiClient: client.apiClient
                )
            )
            client.addBackgroundWorker(
                MessageSender(
                    messageRepository: client.messageRepository,
                    eventsNotificationCenter: client.eventNotificationCenter,
                    database: client.databaseContainer,
                    apiClient: client.apiClient
                )
            )
            client.addBackgroundWorker(
                AttachmentQueueUploader(
                    database: client.databaseContainer,
                    apiClient: client.apiClient,
                    attachmentPostProcessor: nil
                )
            )
        }
        
        func chatEnvironment(usesMockedUpdaters: Bool) -> Chat.Environment {
            Chat.Environment(
                chatStateBuilder: {
                    [unowned self] in
                    self.chatState = ChatState(channelQuery: $0, messageOrder: $1, memberSorting: $2, channelUpdater: $3, client: $4, environment: $5)
                    return self.chatState!
                },
                channelUpdaterBuilder: { [unowned self] in
                    self.channelUpdater = ChannelUpdater(
                        channelRepository: $0,
                        messageRepository: $1,
                        paginationStateHandler: $2,
                        database: $3,
                        apiClient: $4
                    )
                    self.channelUpdaterMock = ChannelUpdater_Mock(
                        channelRepository: $0,
                        messageRepository: $1,
                        paginationStateHandler: $2,
                        database: $3,
                        apiClient: $4
                    )
                    return usesMockedUpdaters ? self.channelUpdaterMock : self.channelUpdater
                },
                memberUpdaterBuilder: { [unowned self] in
                    self.memberUpdater = ChannelMemberUpdater(database: $0, apiClient: $1)
                    self.memberUpdaterMock = ChannelMemberUpdater_Mock(database: $0, apiClient: $1)
                    return usesMockedUpdaters ? self.memberUpdaterMock : self.memberUpdater
                },
                messageUpdaterBuilder: { [unowned self] in
                    self.messageUpdater = MessageUpdater(isLocalStorageEnabled: $0, messageRepository: $1, database: $2, apiClient: $3)
                    self.messageUpdaterMock = MessageUpdater_Mock(isLocalStorageEnabled: $0, messageRepository: $1, database: $2, apiClient: $3)
                    return usesMockedUpdaters ? self.messageUpdaterMock : self.messageUpdater
                },
                typingEventsSenderBuilder: { [unowned self] in
                    self.typingEventsSender = TypingEventsSender(database: $0, apiClient: $1)
                    self.typingEventsSenderMock = TypingEventsSender_Mock(database: $0, apiClient: $1)
                    return usesMockedUpdaters ? self.typingEventsSenderMock : self.typingEventsSender
                }
            )
        }
        
        static func chatClientEnvironment() -> ChatClient.Environment {
            var environment = ChatClient.Environment.mock
            environment.messageRepositoryBuilder = { MessageRepository(database: $0, apiClient: $1) }
            return environment
        }
    }
}
