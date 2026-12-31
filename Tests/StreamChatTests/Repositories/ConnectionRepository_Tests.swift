//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

@testable import StreamChat
@testable import StreamChatTestTools
@testable import StreamCore
import XCTest

final class ConnectionRepository_Tests: XCTestCase {
    private var repository: ConnectionRepository!
    private var webSocketClient: WebSocketClient_Mock!
    private var webSocketRequestEncoder: DefaultRequestEncoder!
    private var syncRepository: SyncRepository_Mock!
    private var apiClient: APIClient_Spy!

    override func setUp() {
        super.setUp()
        webSocketClient = WebSocketClient_Mock()
        webSocketRequestEncoder = DefaultRequestEncoder(baseURL: .unique(), apiKey: .init(.unique))
        apiClient = APIClient_Spy()
        syncRepository = SyncRepository_Mock()
        repository = ConnectionRepository(
            isClientInActiveMode: true,
            syncRepository: syncRepository,
            webSocketEncoder: webSocketRequestEncoder,
            webSocketClient: webSocketClient,
            apiClient: apiClient,
            timerType: DefaultTimer.self
        )
    }

    override func tearDown() {
        super.tearDown()
        repository = nil
    }

    func test_concurrentAccess() {
        DispatchQueue.concurrentPerform(iterations: 100) { _ in
            _ = repository.connectionStatus
        }
        DispatchQueue.concurrentPerform(iterations: 100) { _ in
            _ = repository.connectionId
        }
    }

    // MARK: Connect

    func test_connect_notInActiveMode_shouldReturnError() {
        repository = ConnectionRepository(
            isClientInActiveMode: false,
            syncRepository: syncRepository,
            webSocketEncoder: webSocketRequestEncoder,
            webSocketClient: webSocketClient,
            apiClient: apiClient,
            timerType: DefaultTimer.self
        )

        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "connect completes")
        repository.connect {
            receivedError = $0
            expectation.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertTrue(receivedError is ClientError.ClientIsNotInActiveMode)
    }

    func test_connect_existingConnectionId_shouldReturnWithoutTryingToConnect() {
        repository.completeConnectionIdWaiters(connectionId: "123")
        XCTAssertNotNil(repository.connectionId)

        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "connect completes")
        repository.connect {
            receivedError = $0
            expectation.fulfill()
        }

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertNil(receivedError)
        XCTAssertFalse(webSocketClient.connect_called)
    }

    func test_connect_noConnectionId_failure() throws {
        XCTAssertNil(repository.connectionId)

        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "connect completes")
        repository.connect {
            receivedError = $0
            expectation.fulfill()
        }

        // Simulate error scenario (change status + force waiters completion)
        webSocketClient.mockedConnectionState = .authenticating
        repository.completeConnectionIdWaiters(connectionId: nil)

        waitForExpectations(timeout: defaultTimeout)

        let error = try XCTUnwrap(receivedError as? ClientError.ConnectionNotSuccessful)
        XCTAssertNil(error.underlyingError)
        XCTAssertEqual(webSocketClient.connect_calledCounter, 1)
        XCTAssertNil(repository.connectionId)
    }

    func test_connect_noConnectionId_invalidTokenError() throws {
        XCTAssertNil(repository.connectionId)

        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "connect completes")
        repository.connect {
            receivedError = $0
            expectation.fulfill()
        }

        let invalidTokenError = ClientError(with: APIError(
            code: .random(in: ClosedRange.tokenInvalidErrorCodes),
            message: .unique,
            statusCode: .unique
        ))
        webSocketClient.mockedConnectionState = .disconnected(source: .serverInitiated(error: invalidTokenError))
        repository.completeConnectionIdWaiters(connectionId: nil)

        waitForExpectations(timeout: defaultTimeout)

        let error = try XCTUnwrap(receivedError as? ClientError.ConnectionNotSuccessful)
        XCTAssertEqual(error.underlyingError, invalidTokenError)
        XCTAssertEqual(webSocketClient.connect_calledCounter, 1)
        XCTAssertNil(repository.connectionId)
    }

    func test_connect_noConnectionId_success() throws {
        XCTAssertNil(repository.connectionId)

        nonisolated(unsafe) var receivedError: Error?
        let expectation = self.expectation(description: "connect completes")
        repository.connect {
            receivedError = $0
            expectation.fulfill()
        }

        let connectionId = "con123"
        repository.completeConnectionIdWaiters(connectionId: connectionId)

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertNil(receivedError)
        XCTAssertEqual(webSocketClient.connect_calledCounter, 1)
        XCTAssertEqual(repository.connectionId, connectionId)
    }

    func test_connect_connectRequestHasStreamAuthTypeWithoutAuthorization() throws {
        let token = Token.unique(userId: "luke")
        let delegate = ConnectionDetailsProviderDelegate_Spy()
        delegate.provideTokenResult = .success(token)
        webSocketRequestEncoder.connectionDetailsProviderDelegate = delegate
        repository.updateWebSocketEndpoint(with: token, userInfo: nil)

        repository.connect()

        let request = try XCTUnwrap(webSocketClient.connectRequest)
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Stream-Auth-Type"), "jwt")
    }

    // MARK: Disconnect

    func test_disconnect_withConnectionId_notInActiveMode_shouldReturnError() {
        repository.completeConnectionIdWaiters(connectionId: "123")
        XCTAssertNotNil(repository.connectionId)

        repository = ConnectionRepository(
            isClientInActiveMode: false,
            syncRepository: syncRepository,
            webSocketEncoder: webSocketRequestEncoder,
            webSocketClient: webSocketClient,
            apiClient: apiClient,
            timerType: DefaultTimer.self
        )

        let expectation = self.expectation(description: "connect completes")
        repository.disconnect(source: .userInitiated) { expectation.fulfill() }

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertFalse(webSocketClient.disconnect_called)
        XCTAssertCall(APIClient_Spy.Signature.flushRequestsQueue, on: apiClient)
        XCTAssertCall(SyncRepository_Mock.Signature.cancelRecoveryFlow, on: syncRepository)
    }

    func test_disconnect_existingConnectionId_activeMode() throws {
        repository.completeConnectionIdWaiters(connectionId: "123")
        XCTAssertNotNil(repository.connectionId)

        let expectation = self.expectation(description: "connect completes")
        repository.disconnect(source: .userInitiated) { expectation.fulfill() }

        let disconnectCompletion = try XCTUnwrap(webSocketClient.disconnect_completion)
        disconnectCompletion()

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertTrue(webSocketClient.disconnect_called)
        XCTAssertNil(repository.connectionId)
        XCTAssertCall(APIClient_Spy.Signature.flushRequestsQueue, on: apiClient)
        XCTAssertCall(SyncRepository_Mock.Signature.cancelRecoveryFlow, on: syncRepository)
    }

    // MARK: Update WebSocket Endpoint

    func test_updateWebSocketEndpointWithToken() throws {
        let tokenUserId = "123-token-userId"
        let token = Token(rawValue: "", userId: tokenUserId, expiration: nil)

        XCTAssertNil(repository.webSocketConnectEndpoint.value)
        repository.updateWebSocketEndpoint(with: token, userInfo: nil)

        // UserInfo should take priority
        XCTAssertEqual(repository.connectUserInfo.value?.id, tokenUserId)
        XCTAssertEqual(
            repository.webSocketConnectEndpoint.value.map(AnyEndpoint.init),
            AnyEndpoint(.connect())
        )
    }

    func test_updateWebSocketEndpointWithTokenAndUserInfo() throws {
        let userInfoUserId = "123-userId"
        let userInfo = UserInfo(id: userInfoUserId)
        let tokenUserId = "123-token-userId"
        let token = Token(rawValue: "", userId: tokenUserId, expiration: nil)

        XCTAssertNil(repository.webSocketConnectEndpoint.value)
        repository.updateWebSocketEndpoint(with: token, userInfo: userInfo)

        // UserInfo should take priority
        XCTAssertEqual(repository.connectUserInfo.value?.id, userInfoUserId)
        XCTAssertEqual(
            repository.webSocketConnectEndpoint.value.map(AnyEndpoint.init),
            AnyEndpoint(.connect())
        )
    }

    func test_updateWebSocketEndpointWithUserId() throws {
        let userId = "123-userId"
        XCTAssertNil(repository.webSocketConnectEndpoint.value)
        repository.updateWebSocketEndpoint(with: userId)

        XCTAssertEqual(repository.connectUserInfo.value?.id, userId)
        XCTAssertEqual(
            repository.webSocketConnectEndpoint.value.map(AnyEndpoint.init),
            AnyEndpoint(.connect())
        )
    }

    // MARK: Auth frame

    func test_webSocketConnectionEstablished_sendsAuthFrame() throws {
        let engine = WebSocketEngine_Mock()
        let webSocketClient = makeWebSocketClient(engine: engine)
        let token = Token.unique(userId: "luke")
        let delegate = ConnectionDetailsProviderDelegate_Spy()
        delegate.provideTokenResult = .success(token)
        webSocketRequestEncoder.connectionDetailsProviderDelegate = delegate
        repository = makeRepository(webSocketClient: webSocketClient)
        repository.updateWebSocketEndpoint(with: token, userInfo: UserInfo(id: "luke", name: "Luke"))

        webSocketClient.connect()
        engine.simulateConnectionSuccess()

        let frame = try XCTUnwrap(engine.send_jsonMessages.last)
        AssertJSONEqual(frame, [
            "token": token.rawValue,
            "products": ["chat"] as NSArray,
            "user_details": ["id": "luke", "name": "Luke"] as [String: Any]
        ])
    }

    func test_webSocketConnectionEstablished_sendsAuthFrameWithAllUserDetails() throws {
        let engine = WebSocketEngine_Mock()
        let webSocketClient = makeWebSocketClient(engine: engine)
        let token = Token.unique(userId: "luke")
        let delegate = ConnectionDetailsProviderDelegate_Spy()
        delegate.provideTokenResult = .success(token)
        webSocketRequestEncoder.connectionDetailsProviderDelegate = delegate
        repository = makeRepository(webSocketClient: webSocketClient)
        let userInfo = UserInfo(
            id: "luke",
            name: "Luke",
            imageURL: URL(string: "https://path/to/image"),
            isInvisible: true,
            language: .english,
            privacySettings: .init(
                typingIndicators: .init(enabled: true),
                readReceipts: .init(enabled: true),
                deliveryReceipts: .init(enabled: false)
            ),
            extraData: ["color": .string("blue")]
        )
        repository.updateWebSocketEndpoint(with: token, userInfo: userInfo)

        webSocketClient.connect()
        engine.simulateConnectionSuccess()

        let frame = try XCTUnwrap(engine.send_jsonMessages.last)
        AssertJSONEqual(frame, [
            "token": token.rawValue,
            "products": ["chat"] as NSArray,
            "user_details": [
                "id": "luke",
                "name": "Luke",
                "image": "https://path/to/image",
                "invisible": true,
                "language": "en",
                "privacy_settings": [
                    "typing_indicators": ["enabled": true],
                    "read_receipts": ["enabled": true],
                    "delivery_receipts": ["enabled": false]
                ],
                "custom": ["color": "blue"]
            ] as [String: Any]
        ])
    }

    func test_webSocketConnectionEstablished_whenEventProtocolV3Enabled_sendsEventProtocol() throws {
        let engine = WebSocketEngine_Mock()
        let webSocketClient = makeWebSocketClient(engine: engine)
        let token = Token.unique(userId: "luke")
        let delegate = ConnectionDetailsProviderDelegate_Spy()
        delegate.provideTokenResult = .success(token)
        webSocketRequestEncoder.connectionDetailsProviderDelegate = delegate
        repository = makeRepository(webSocketClient: webSocketClient, webSocketEventProtocol: .v3)
        repository.updateWebSocketEndpoint(with: token, userInfo: UserInfo(id: "luke"))

        webSocketClient.connect()
        engine.simulateConnectionSuccess()

        let frame = try XCTUnwrap(engine.send_jsonMessages.last)
        AssertJSONEqual(frame, [
            "token": token.rawValue,
            "products": ["chat"] as NSArray,
            "user_details": ["id": "luke"] as [String: Any],
            "event_protocol": 3
        ])
    }

    func test_webSocketConnectionEstablished_whenNoUserInfo_usesTokenUserId() throws {
        let engine = WebSocketEngine_Mock()
        let webSocketClient = makeWebSocketClient(engine: engine)
        let token = Token.unique(userId: "luke")
        let delegate = ConnectionDetailsProviderDelegate_Spy()
        delegate.provideTokenResult = .success(token)
        webSocketRequestEncoder.connectionDetailsProviderDelegate = delegate
        repository = makeRepository(webSocketClient: webSocketClient)

        webSocketClient.connect()
        engine.simulateConnectionSuccess()

        let frame = try XCTUnwrap(engine.send_jsonMessages.last)
        AssertJSONEqual(frame, [
            "token": token.rawValue,
            "products": ["chat"] as NSArray,
            "user_details": ["id": "luke"] as [String: Any]
        ])
    }

    func test_webSocketConnectionEstablished_whenTokenIsMissing_doesNotSendAuthFrame() {
        let engine = WebSocketEngine_Mock()
        let webSocketClient = makeWebSocketClient(engine: engine)
        let delegate = ConnectionDetailsProviderDelegate_Spy()
        delegate.provideTokenResult = .failure(TestError())
        webSocketRequestEncoder.connectionDetailsProviderDelegate = delegate
        repository = makeRepository(webSocketClient: webSocketClient)

        webSocketClient.connect()
        engine.simulateConnectionSuccess()

        XCTAssertTrue(engine.send_jsonMessages.isEmpty)
    }

    func test_webSocketReconnection_doesNotResendInvisible() throws {
        for isInvisible in [true, false] {
            let engine = WebSocketEngine_Mock()
            let webSocketClient = makeWebSocketClient(engine: engine)
            let token = Token.unique(userId: "luke")
            let delegate = ConnectionDetailsProviderDelegate_Spy()
            delegate.provideTokenResult = .success(token)
            webSocketRequestEncoder.connectionDetailsProviderDelegate = delegate
            repository = makeRepository(webSocketClient: webSocketClient)
            let userInfo = UserInfo(
                id: "luke",
                name: "Luke",
                imageURL: URL(string: "https://path/to/image"),
                isInvisible: isInvisible,
                language: .english,
                privacySettings: .init(typingIndicators: .init(enabled: true)),
                extraData: ["color": .string("blue")]
            )
            repository.updateWebSocketEndpoint(with: token, userInfo: userInfo)

            webSocketClient.connect()
            engine.simulateConnectionSuccess()
            XCTAssertEqual(try invisible(inAuthFrame: engine.send_jsonMessages.last), isInvisible)

            repository.handleConnectionUpdate(
                state: .connected(healthCheckInfo: HealthCheckInfo(connectionId: .unique)),
                onExpiredToken: {}
            )
            engine.simulateDisconnect()
            webSocketClient.connect()
            engine.simulateConnectionSuccess()

            XCTAssertEqual(engine.send_jsonMessages.count, 2)
            let frame = try XCTUnwrap(engine.send_jsonMessages.last)
            AssertJSONEqual(frame, [
                "token": token.rawValue,
                "products": ["chat"] as NSArray,
                "user_details": [
                    "id": "luke",
                    "name": "Luke",
                    "image": "https://path/to/image",
                    "language": "en",
                    "privacy_settings": ["typing_indicators": ["enabled": true]],
                    "custom": ["color": "blue"]
                ] as [String: Any]
            ])
        }
    }

    func test_webSocketReconnection_whenNeverConnected_resendsInvisible() throws {
        let engine = WebSocketEngine_Mock()
        let webSocketClient = makeWebSocketClient(engine: engine)
        let token = Token.unique(userId: "luke")
        let delegate = ConnectionDetailsProviderDelegate_Spy()
        delegate.provideTokenResult = .success(token)
        webSocketRequestEncoder.connectionDetailsProviderDelegate = delegate
        repository = makeRepository(webSocketClient: webSocketClient)
        repository.updateWebSocketEndpoint(with: token, userInfo: UserInfo(id: "luke", isInvisible: true))

        webSocketClient.connect()
        engine.simulateConnectionSuccess()
        repository.handleConnectionUpdate(state: .disconnected(source: .systemInitiated), onExpiredToken: {})
        engine.simulateDisconnect()
        webSocketClient.connect()
        engine.simulateConnectionSuccess()

        XCTAssertEqual(engine.send_jsonMessages.count, 2)
        XCTAssertEqual(try invisible(inAuthFrame: engine.send_jsonMessages.last), true)
    }

    func test_updateWebSocketEndpoint_afterConnected_sendsNewInvisible() throws {
        let engine = WebSocketEngine_Mock()
        let webSocketClient = makeWebSocketClient(engine: engine)
        let token = Token.unique(userId: "luke")
        let delegate = ConnectionDetailsProviderDelegate_Spy()
        delegate.provideTokenResult = .success(token)
        webSocketRequestEncoder.connectionDetailsProviderDelegate = delegate
        repository = makeRepository(webSocketClient: webSocketClient)
        repository.updateWebSocketEndpoint(with: token, userInfo: UserInfo(id: "luke", isInvisible: true))

        webSocketClient.connect()
        engine.simulateConnectionSuccess()
        repository.handleConnectionUpdate(
            state: .connected(healthCheckInfo: HealthCheckInfo(connectionId: .unique)),
            onExpiredToken: {}
        )
        engine.simulateDisconnect()
        repository.updateWebSocketEndpoint(with: token, userInfo: UserInfo(id: "luke", isInvisible: false))
        webSocketClient.connect()
        engine.simulateConnectionSuccess()

        XCTAssertEqual(engine.send_jsonMessages.count, 2)
        XCTAssertEqual(try invisible(inAuthFrame: engine.send_jsonMessages.last), false)
    }

    private func invisible(inAuthFrame frame: Data?) throws -> Bool? {
        let json = try JSONSerialization.jsonObject(with: XCTUnwrap(frame)) as? [String: Any]
        let userDetails = try XCTUnwrap(json?["user_details"] as? [String: Any])
        return userDetails["invisible"] as? Bool
    }

    private func makeWebSocketClient(engine: WebSocketEngine_Mock) -> WebSocketClient {
        var environment = WebSocketClient.Environment.mock
        environment.createEngine = { _, _, _ in engine }
        return WebSocketClient(
            sessionConfiguration: .ephemeral,
            eventDecoder: EventDecoder(),
            eventNotificationCenter: EventNotificationCenter_Mock(database: DatabaseContainer_Spy()),
            webSocketClientType: .coordinator,
            environment: environment,
            connectRequest: URLRequest(url: .unique())
        )
    }

    private func makeRepository(
        webSocketClient: WebSocketClient,
        webSocketEventProtocol: WebSocketEventProtocol = .v2
    ) -> ConnectionRepository {
        ConnectionRepository(
            isClientInActiveMode: true,
            webSocketEventProtocol: webSocketEventProtocol,
            syncRepository: syncRepository,
            webSocketEncoder: webSocketRequestEncoder,
            webSocketClient: webSocketClient,
            apiClient: apiClient,
            timerType: DefaultTimer.self
        )
    }

    // MARK: Handle connection update

    func test_handleConnectionUpdate_setsCorrectConnectionStatus() {
        let invalidTokenError = ClientError(with: APIError(
            code: .random(in: ClosedRange.tokenInvalidErrorCodes),
            message: .unique,
            statusCode: .unique
        ))

        let pairs: [(WebSocketConnectionState, ConnectionStatus)] = [
            (.initialized, .initialized),
            (.connecting, .connecting),
            (.authenticating, .connecting),
            (.connected(healthCheckInfo: HealthCheckInfo(connectionId: "123")), .connected),
            (.disconnecting(source: .userInitiated), .disconnecting),
            (.disconnecting(source: .noPongReceived), .disconnecting),
            (.disconnected(source: .userInitiated), .disconnected(error: nil)),
            (.disconnected(source: .systemInitiated), .connecting),
            (.disconnected(source: .serverInitiated(error: invalidTokenError)), .disconnected(error: invalidTokenError))
        ]

        for (webSocketState, connectionStatus) in pairs {
            repository.handleConnectionUpdate(state: webSocketState, onExpiredToken: {})
            XCTAssertEqual(repository.connectionStatus, connectionStatus)
        }
    }

    func test_handleConnectionUpdate_shouldNotifyWaitersWhenNeeded() {
        let invalidTokenError = ClientError(with: APIError(
            code: StreamErrorCode.accessKeyInvalid,
            message: .unique,
            statusCode: .unique
        ))

        let expiredTokenError = ClientError(with: APIError(
            code: StreamErrorCode.expiredToken,
            message: .unique,
            statusCode: .unique
        ))

        let pairs: [(WebSocketConnectionState, Bool)] = [
            (.initialized, false),
            (.connecting, false),
            (.authenticating, false),
            (.connected(healthCheckInfo: HealthCheckInfo(connectionId: "123")), true),
            (.disconnecting(source: .userInitiated), false),
            (.disconnecting(source: .noPongReceived), false),
            (.disconnected(source: .userInitiated), true),
            (.disconnected(source: .systemInitiated), true),
            (.disconnected(source: .serverInitiated(error: invalidTokenError)), true),
            (.disconnected(source: .serverInitiated(error: expiredTokenError)), false)
        ]

        for (webSocketState, shouldNotify) in pairs {
            let repository = ConnectionRepository(
                isClientInActiveMode: true,
                syncRepository: syncRepository,
                webSocketEncoder: webSocketRequestEncoder,
                webSocketClient: webSocketClient,
                apiClient: apiClient,
                timerType: DefaultTimer.self
            )

            let expectation = shouldNotify ? self.expectation(description: "ConnectionId waiters complete") : nil
            repository.provideConnectionId { [weak repository] result in
                guard repository != nil else { return }

                if result.error is ClientError.WaiterTimeout {
                    XCTFail("\(webSocketState) should not reach timeout")
                } else if let expectation = expectation {
                    expectation.fulfill()
                } else {
                    XCTFail("\(webSocketState) should not notify")
                }
            }

            repository.handleConnectionUpdate(state: webSocketState, onExpiredToken: {})

            if shouldNotify {
                waitForExpectations(timeout: defaultTimeout)
            }
        }
    }

    func test_handleConnectionUpdate_shouldUpdateConnectionId() {
        let pairs: [(WebSocketConnectionState, ConnectionId?)] = [
            (.initialized, nil),
            (.connecting, nil),
            (.authenticating, nil),
            (.connected(healthCheckInfo: HealthCheckInfo(connectionId: "123")), "123"),
            (.disconnecting(source: .userInitiated), nil),
            (.disconnected(source: .userInitiated), nil)
        ]

        for (webSocketState, newConnectionIdValue) in pairs {
            let repository = ConnectionRepository(
                isClientInActiveMode: true,
                syncRepository: syncRepository,
                webSocketEncoder: webSocketRequestEncoder,
                webSocketClient: webSocketClient,
                apiClient: apiClient,
                timerType: DefaultTimer.self
            )

            let originalConnectionId = "original-connection-id"
            repository.completeConnectionIdWaiters(connectionId: originalConnectionId)
            XCTAssertEqual(repository.connectionId, originalConnectionId)

            repository.handleConnectionUpdate(state: webSocketState, onExpiredToken: {})

            XCTAssertEqual(repository.connectionId, newConnectionIdValue)
        }
    }

    func test_handleConnectionUpdate_whenExpiredToken_shouldExecuteExpiredTokenBlock() {
        let expectation = self.expectation(description: "Expired Token Block Not Executed")
        let expiredTokenError = ClientError(with: APIError(
            code: StreamErrorCode.expiredToken,
            message: .unique,
            statusCode: .unique
        ))

        repository.handleConnectionUpdate(state: .disconnected(source: .serverInitiated(error: expiredTokenError)), onExpiredToken: {
            expectation.fulfill()
        })

        waitForExpectations(timeout: defaultTimeout)
    }

    func test_handleConnectionUpdate_whenInvalidToken_shouldNotExecuteExpiredTokenBlock() {
        let expectation = self.expectation(description: "Expired Token Block Not Executed")
        expectation.isInverted = true
        let invalidTokenError = ClientError(with: APIError(
            code: StreamErrorCode.invalidTokenSignature,
            message: .unique,
            statusCode: .unique
        ))

        repository.handleConnectionUpdate(state: .disconnected(source: .serverInitiated(error: invalidTokenError)), onExpiredToken: {
            expectation.fulfill()
        })

        waitForExpectations(timeout: defaultTimeout)
    }

    func test_handleConnectionUpdate_whenInvalidToken_whenDisconnecting_shouldNOTExecuteRefreshTokenBlock() {
        // We only want to refresh the token when it is actually disconnected, not while it is disconnecting, otherwise we trigger refresh token twice.
        let invalidTokenError = ClientError(with: APIError(
            code: .random(in: ClosedRange.tokenInvalidErrorCodes),
            message: .unique,
            statusCode: .unique
        ))

        repository.handleConnectionUpdate(state: .disconnecting(source: .serverInitiated(error: invalidTokenError)), onExpiredToken: {
            XCTFail("Should not execute invalid token block")
        })
    }

    func test_handleConnectionUpdate_whenNoError_shouldNOTExecuteRefreshTokenBlock() {
        let states: [WebSocketConnectionState] = [.connecting, .initialized, .connected(healthCheckInfo: HealthCheckInfo(connectionId: .newUniqueId)), .authenticating]

        for state in states {
            repository.handleConnectionUpdate(state: state, onExpiredToken: {
                XCTFail("Should not execute invalid token block")
            })
        }
    }

    // MARK: Provide ConnectionId

    func test_connectionId_returnsValue_whenAlreadyHasToken() {
        let existingConnectionId = "existing-connection-id"
        repository.completeConnectionIdWaiters(connectionId: existingConnectionId)

        nonisolated(unsafe) var result: Result<ConnectionId, Error>?
        let expectation = self.expectation(description: "Provide Connection Id Completion")
        repository.provideConnectionId(timeout: defaultTimeout) {
            result = $0
            expectation.fulfill()
        }

        // Sync execution
        XCTAssertNotNil(result)

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertEqual(result?.value, existingConnectionId)
    }

    func test_connectionId_returnsErrorOnTimeout() {
        nonisolated(unsafe) var result: Result<ConnectionId, Error>?
        let expectation = self.expectation(description: "Provide Token Completion")
        repository.provideConnectionId(timeout: 0.01) {
            result = $0
            expectation.fulfill()
        }
        XCTAssertNil(result)

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertTrue(result?.error is ClientError.WaiterTimeout)
    }

    func test_connectionId_returnsErrorOnTimeout_threadSafe() {
        let expectation = self.expectation(description: "Provide Token Completion")
        expectation.expectedFulfillmentCount = 100

        DispatchQueue.concurrentPerform(iterations: 100) { _ in
            expectation.fulfill()
            repository.provideConnectionId(timeout: 0.1) { _ in }
        }

        waitForExpectations(timeout: defaultTimeout)
    }

    func test_connectionId_returnsErrorOnMissingValue() {
        nonisolated(unsafe) var result: Result<ConnectionId, Error>?
        let expectation = self.expectation(description: "Provide Token Completion")
        repository.provideConnectionId(timeout: defaultTimeout) {
            result = $0
            expectation.fulfill()
        }
        XCTAssertNil(result)

        // Complete with nil
        repository.completeConnectionIdWaiters(connectionId: nil)
        waitForExpectations(timeout: defaultTimeout)

        XCTAssertTrue(result?.error is ClientError.MissingConnectionId)
    }

    func test_connectionId_returnsValue_whenCompletingTokenWaiters() {
        nonisolated(unsafe) var result: Result<ConnectionId, Error>?
        let expectation = self.expectation(description: "Provide Token Completion")
        repository.provideConnectionId(timeout: defaultTimeout) {
            result = $0
            expectation.fulfill()
        }
        XCTAssertNil(result)

        // Complete with connection id
        let connectionId = "connection-id"
        repository.completeConnectionIdWaiters(connectionId: connectionId)
        waitForExpectations(timeout: defaultTimeout)

        XCTAssertEqual(result?.value, connectionId)
    }

    func test_connectionId_triggersCompletions_whenConcurrentlyCalled() {
        let iterations = 100
        let expectations = (0..<iterations).map { XCTestExpectation(description: "\($0)") }
        DispatchQueue.concurrentPerform(iterations: 100) { index in
            repository.provideConnectionId(timeout: 0) { _ in
                expectations[index].fulfill()
            }
        }
        // Trigger another complete for making sure that _connectionIdWaiters were correctly cleaned up as part of provideConnectionId (expectation is not fulfilled twice)
        repository.completeConnectionIdWaiters(connectionId: "newId")
        wait(for: expectations, timeout: defaultTimeout)
    }

    // MARK: Complete ConnectionId Waiters

    func test_completeConnectionIdWaiters_nil_connectionId() {
        // Set initial connectionId
        let initialConnectionId = "initial-connection-id"
        repository.handleConnectionUpdate(
            state: .connected(healthCheckInfo: HealthCheckInfo(connectionId: initialConnectionId)),
            onExpiredToken: {}
        )
        XCTAssertEqual(repository.connectionId, initialConnectionId)

        repository.completeConnectionIdWaiters(connectionId: nil)

        // Clears connectionId
        XCTAssertNil(repository.connectionId)
    }

    func test_completeConnectionIdWaiters_valid_connectionId_completesWaiters() {
        nonisolated(unsafe) var result: Result<ConnectionId, Error>?
        let expectation = self.expectation(description: "Provide Connection Id Completion")
        repository.provideConnectionId(timeout: defaultTimeout) {
            result = $0
            expectation.fulfill()
        }
        XCTAssertNil(result)

        let connectionId = "connection-id"
        repository.completeConnectionIdWaiters(connectionId: connectionId)

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertEqual(result?.value, connectionId)
        XCTAssertEqual(repository.connectionId, connectionId)
    }

    // MARK: Force ConnectionStatus for Inactive Mode

    func test_forceConnectionStatusForInactiveModeIfNeeded_doesNotChangeConnectionStatus_ifActiveMode() {
        repository = ConnectionRepository(
            isClientInActiveMode: true,
            syncRepository: syncRepository,
            webSocketEncoder: webSocketRequestEncoder,
            webSocketClient: webSocketClient,
            apiClient: apiClient,
            timerType: DefaultTimer.self
        )

        XCTAssertEqual(repository.connectionStatus, .initialized)

        repository.forceConnectionStatusForInactiveModeIfNeeded()

        XCTAssertEqual(repository.connectionStatus, .initialized)
    }

    func test_forceConnectionStatusForInactiveModeIfNeeded_setsDisconnectedState_ifNotActiveMode() {
        repository = ConnectionRepository(
            isClientInActiveMode: false,
            syncRepository: syncRepository,
            webSocketEncoder: webSocketRequestEncoder,
            webSocketClient: webSocketClient,
            apiClient: apiClient,
            timerType: DefaultTimer.self
        )
        XCTAssertEqual(repository.connectionStatus, .initialized)

        repository.forceConnectionStatusForInactiveModeIfNeeded()

        XCTAssertEqual(repository.connectionStatus, .disconnected(error: nil))
    }
}
