//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class ConnectedUser_Tests: XCTestCase {
    private var connectedUser: ConnectedUser!
    private var connectedUserId: UserId!
    private var env: TestEnvironment!
    
    override func setUpWithError() throws {
        connectedUserId = .unique
        env = TestEnvironment()
    }

    override func tearDownWithError() throws {
        env.cleanUp()
        connectedUser = nil
        connectedUserId = nil
        env = nil
    }

    func test_updateUser_whenAPIRequestSucceeds_thenStateUpdates() async throws {
        try await setUpConnectedUser(usesMockedUpdaters: false)
        await XCTAssertEqual("InitialName", connectedUser.state.user.name)
        await XCTAssertEqual(UserRole.admin, connectedUser.state.user.userRole)
        
        let changedName = "Name"
        let updatedUser = FullUserResponse.dummy(
            userId: connectedUserId,
            name: changedName,
            role: .user
        )
        let apiResult = CurrentUserUpdateResponse(users: [updatedUser.id: updatedUser])
        env.client.mockAPIClient.test_mockResponseResult(.success(apiResult))
        try await connectedUser.update(
            name: changedName,
            role: .user
        )

        await XCTAssertEqual(changedName, connectedUser.state.user.name)
        await XCTAssertEqual(UserRole.user, connectedUser.state.user.userRole)
    }
    
    func test_updateUser_whenIsInvisibleProvided_thenRequestHasInvisibleAndStateUpdates() async throws {
        try await setUpConnectedUser(usesMockedUpdaters: false)
        await XCTAssertEqual(true, connectedUser.state.user.isInvisible)

        let updatedUser = FullUserResponse.dummy(userId: connectedUserId, role: .user, isInvisible: false)
        let apiResult = CurrentUserUpdateResponse(users: [updatedUser.id: updatedUser])
        env.client.mockAPIClient.test_mockResponseResult(.success(apiResult))
        try await connectedUser.update(isInvisible: false)

        let endpoint = try XCTUnwrap(env.client.mockAPIClient.request_endpoint)
        XCTAssertEqual(endpoint.path.value, EndpointPath.updateUsersPartial.value)
        AssertDictionary(try endpoint.bodyAsDictionary(), [
            "users": [
                [
                    "id": try XCTUnwrap(connectedUserId),
                    "set": ["invisible": false],
                    "unset": [String]()
                ] as [String: Any]
            ]
        ])
        await XCTAssertEqual(false, connectedUser.state.user.isInvisible)
    }

    func test_markAllChannelsRead_whenAPIRequestSucceeds_thenMarkAllSucceeds() async throws {
        try await setUpConnectedUser(usesMockedUpdaters: true)
        env.currentUserUpdaterMock.markAllRead_completion_result = .success(())
        try await connectedUser.markAllChannelsRead()
    }
    
    func test_loadDevices_whenAPIRequestSucceeds_thenResultsAreReturnedAndStateUpdates() async throws {
        try await setUpConnectedUser(usesMockedUpdaters: false)
        
        let apiResult = ListDevicesResponse.dummy(devices: [.dummy(), .dummy(), .dummy()])
        env.client.mockAPIClient.test_mockResponseResult(.success(apiResult))
        
        let devices = try await connectedUser.loadDevices()
        // There is no sorting for devices, therefore force the order when comparing (stored as Set in DB)
        XCTAssertEqual(apiResult.devices.map(\.id).sorted(), devices.map(\.id).sorted())
        await XCTAssertEqual(apiResult.devices.map(\.id).sorted(), connectedUser.state.user.devices.map(\.id).sorted())
    }
    
    func test_loadDevices_whenExistingFetchedDevices_thenDatabaseIsResetToFetchedDevices() async throws {
        // Set initial state where we have devices stored in DB
        try await env.client.databaseContainer.write { session in
            try session.saveCurrentUser(payload: self.currentUserPayload(deviceCount: 2))
        }
        
        // Fetch devices which resets the device list
        try await setUpConnectedUser(usesMockedUpdaters: false)
        let apiResult = ListDevicesResponse.dummy(devices: [.dummy(), .dummy(), .dummy()])
        env.client.mockAPIClient.test_mockResponseResult(.success(apiResult))
        let devices = try await connectedUser.loadDevices()
        
        XCTAssertEqual(apiResult.devices.map(\.id).sorted(), devices.map(\.id).sorted())
        await XCTAssertEqual(apiResult.devices.map(\.id).sorted(), connectedUser.state.user.devices.map(\.id).sorted())
    }
    
    func test_addDevices_whenAPIRequestSucceeds_thenStateUpdates() async throws {
        try await setUpConnectedUser(usesMockedUpdaters: false)
        await XCTAssertEqual(0, connectedUser.state.user.devices.count)
        
        env.client.mockAPIClient.test_mockResponseResult(.success(EmptyResponse()))
        try await connectedUser.addDevice(.apn(token: Data("test123".utf8)))
        
        // Converted to hex (test123 > 74657374313233)
        await XCTAssertEqual(["74657374313233"], connectedUser.state.user.devices.map(\.id))
    }
    
    func test_addDevice_whenFirebaseInstallationId_thenRequestHasFidIdType() async throws {
        try await setUpConnectedUser(usesMockedUpdaters: false)

        env.client.mockAPIClient.test_mockResponseResult(.success(EmptyResponse()))
        try await connectedUser.addDevice(.firebase(installationId: "fid"))

        let expectedEndpoint = Endpoint<EmptyResponse>.createDevice(
            createDeviceRequest: CreateDeviceRequest(id: "fid", idType: .fid, pushProvider: .firebase)
        )
        XCTAssertEqual(env.client.mockAPIClient.request_endpoint, AnyEndpoint(expectedEndpoint))
        await XCTAssertEqual(["fid"], connectedUser.state.user.devices.map(\.id))
    }

    func test_removeDevice_whenAPIRequestSucceeds_thenStateUpdates() async throws {
        try await setUpConnectedUser(usesMockedUpdaters: false, initialDeviceCount: 2)
        
        env.client.mockAPIClient.test_mockResponseResult(.success(EmptyResponse()))
        var devices = await connectedUser.state.user.devices
        let deviceToRemove = try XCTUnwrap(devices.popLast()?.id)
        try await connectedUser.removeDevice(deviceToRemove)
        
        await XCTAssertEqual(false, connectedUser.state.user.devices.contains(where: { $0.id == deviceToRemove }))
        await XCTAssertEqual(devices.map(\.id).sorted(), connectedUser.state.user.devices.map(\.id))
    }
    
    func test_muteUser_whenUpdatedSucceeds_thenMuteUserSucceeds() async throws {
        try await setUpConnectedUser(usesMockedUpdaters: true)
        
        env.userUpdaterMock.muteUser_completion_result = .success(())
        let id = UserId.unique
        try await connectedUser.muteUser(id)
        XCTAssertEqual(id, env.userUpdaterMock.muteUser_userId)
    }
    
    func test_muteUsers_whenUpdatedSucceeds_thenMuteUsersSucceeds() async throws {
        try await setUpConnectedUser(usesMockedUpdaters: true)

        let mutedUserId = UserId.unique
        env.currentUserUpdaterMock.muteUsers_completion_result = .success(
            MuteUsersResponse(
                mutes: [.init(createdAt: .unique, expires: nil, user: .mock(id: mutedUserId), updatedAt: .unique)],
                nonExistingUsers: nil
            )
        )
        let mutedUsers = try await connectedUser.muteUsers([mutedUserId], expiration: 30)
        XCTAssertEqual([mutedUserId], env.currentUserUpdaterMock.muteUsers_userIds.map(Array.init))
        XCTAssertEqual(30, env.currentUserUpdaterMock.muteUsers_expiration)
        XCTAssertEqual([mutedUserId], mutedUsers.mutes?.map { $0.user?.id })
    }

    func test_unmuteUser_whenUpdatedSucceeds_thenUnmuteUserSucceeds() async throws {
        try await setUpConnectedUser(usesMockedUpdaters: true)
        
        env.userUpdaterMock.unmuteUser_completion_result = .success(())
        let id = UserId.unique
        try await connectedUser.unmuteUser(id)
        XCTAssertEqual(id, env.userUpdaterMock.unmuteUser_userId)
    }

    func test_unmuteUsers_whenUpdatedSucceeds_thenUnmuteUsersSucceeds() async throws {
        try await setUpConnectedUser(usesMockedUpdaters: true)

        let nonExistingUserId = UserId.unique
        env.currentUserUpdaterMock.unmuteUsers_completion_result = .success(
            UnmuteUsersResponse(nonExistingUsers: [nonExistingUserId])
        )
        let unmutedUserId = UserId.unique
        let response = try await connectedUser.unmuteUsers([unmutedUserId])
        XCTAssertEqual([unmutedUserId], env.currentUserUpdaterMock.unmuteUsers_userIds.map(Array.init))
        XCTAssertEqual([nonExistingUserId], response.nonExistingUsers)
    }

    func test_flagUser_whenUpdatedSucceeds_thenFlagUserSucceeds() async throws {
        try await setUpConnectedUser(usesMockedUpdaters: true)
        
        env.userUpdaterMock.flagUser_completion_result = .success(())
        let id = UserId.unique
        let reason = String.unique
        let extraData: [String: RawJSON] = ["key": .string("value")]
        try await connectedUser.flag(id, reason: reason, extraData: extraData)
        XCTAssertEqual(true, env.userUpdaterMock.flagUser_flag)
        XCTAssertEqual(id, env.userUpdaterMock.flagUser_userId)
        XCTAssertEqual(reason, env.userUpdaterMock.flagUser_reason)
        XCTAssertEqual(extraData, env.userUpdaterMock.flagUser_extraData)
    }
    
    @available(*, deprecated, message: "Tests deprecated unflag API")
    func test_unflagUser_whenUpdatedSucceeds_thenUnflagUserSucceeds() async throws {
        try await setUpConnectedUser(usesMockedUpdaters: true)
        
        env.userUpdaterMock.flagUser_completion_result = .success(())
        let id = UserId.unique
        try await connectedUser.unflag(id)
        XCTAssertEqual(false, env.userUpdaterMock.flagUser_flag)
        XCTAssertEqual(id, env.userUpdaterMock.flagUser_userId)
        XCTAssertNil(env.userUpdaterMock.flagUser_reason)
        XCTAssertNil(env.userUpdaterMock.flagUser_extraData)
    }
    
    func test_blockUser_whenUpdatedSucceeds_thenBlockUserSucceeds() async throws {
        try await setUpConnectedUser(usesMockedUpdaters: true)
        
        env.userUpdaterMock.blockUser_completion_result = .success(())
        let id = UserId.unique
        try await connectedUser.blockUser(id)
        XCTAssertEqual(id, env.userUpdaterMock.blockUser_userId)
    }
    
    func test_unblockUser_whenUpdatedSucceeds_thenUnblockUserSucceeds() async throws {
        try await setUpConnectedUser(usesMockedUpdaters: true)
        
        env.userUpdaterMock.unblockUser_completion_result = .success(())
        let id = UserId.unique
        try await connectedUser.unblockUser(id)
        XCTAssertEqual(id, env.userUpdaterMock.unblockUser_userId)
    }
    
    // MARK: - Delete All Attachment Downloads
    
    func test_deleteAllLocalAttachmentDownloads_propagatesErrorFromUpdater() async throws {
        try await setUpConnectedUser(usesMockedUpdaters: true)
        
        let testError = TestError()
        env.currentUserUpdaterMock.deleteAllLocalAttachmentDownloads_completion_result = .failure(testError)
        await XCTAssertAsyncFailure(
            try await connectedUser.deleteAllLocalAttachmentDownloads(),
            testError
        )
    }
    
    func test_deleteAllLocalAttachmentDownloads_success() async throws {
        try await setUpConnectedUser(usesMockedUpdaters: true)
        
        env.currentUserUpdaterMock.deleteAllLocalAttachmentDownloads_completion_result = .success(())
        try await connectedUser.deleteAllLocalAttachmentDownloads()
    }
    
    // MARK: - Test Data
    
    @MainActor private func setUpConnectedUser(usesMockedUpdaters: Bool, loadState: Bool = true, initialDeviceCount: Int = 0) async throws {
        nonisolated(unsafe) var user: CurrentChatUser!
        try await env.client.databaseContainer.write { session in
            user = try session.saveCurrentUser(payload: self.currentUserPayload(deviceCount: initialDeviceCount)).asModel()
        }
        env.client.mockAuthenticationRepository.mockedCurrentUserId = connectedUserId
        connectedUser = ConnectedUser(
            user: user,
            client: env.client,
            environment: env.connectedUserEnvironment(
                usesMockedUpdaters: usesMockedUpdaters
            )
        )
        if loadState {
            _ = connectedUser.state
        }
    }
    
    private func currentUserPayload(name: String = "InitialName", deviceCount: Int = 0, role: UserRole = .admin) -> CurrentUserPayload {
        let devices = (0..<deviceCount).map { _ in Device.dummy() }
        return CurrentUserPayload.dummy(
            userId: connectedUserId,
            name: name,
            role: role,
            devices: devices
        )
    }
}

extension ConnectedUser_Tests {
    final class TestEnvironment {
        let client: ChatClient_Mock
        private(set) var state: MessageSearchState!
        private(set) var currentUserUpdater: CurrentUserUpdater!
        private(set) var currentUserUpdaterMock: CurrentUserUpdater_Mock!
        private(set) var userUpdater: UserUpdater!
        private(set) var userUpdaterMock: UserUpdater_Mock!
        
        func cleanUp() {
            client.cleanUp()
            currentUserUpdaterMock.cleanUp()
            userUpdaterMock.cleanUp()
        }
        
        init() {
            client = ChatClient_Mock(
                config: ChatClient_Mock.defaultMockedConfig
            )
        }
        
        func connectedUserEnvironment(usesMockedUpdaters: Bool) -> ConnectedUser.Environment {
            ConnectedUser.Environment(
                currentUserUpdaterBuilder: { [unowned self] in
                    self.currentUserUpdater = CurrentUserUpdater(database: $0, apiClient: $1)
                    self.currentUserUpdaterMock = CurrentUserUpdater_Mock(database: $0, apiClient: $1)
                    return usesMockedUpdaters ? currentUserUpdaterMock : currentUserUpdater
                },
                userUpdaterBuilder: { [unowned self] in
                    self.userUpdater = UserUpdater(database: $0, apiClient: $1)
                    self.userUpdaterMock = UserUpdater_Mock(database: $0, apiClient: $1)
                    return usesMockedUpdaters ? userUpdaterMock : userUpdater
                }
            )
        }
    }
}
