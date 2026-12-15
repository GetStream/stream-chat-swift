//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import CoreData
@testable import StreamChat
@testable import StreamChatTestTools
import XCTest

final class APIClient_Tests: XCTestCase {
    var apiClient: APIClient!

    var apiKey: APIKey!
    var baseURL: URL!
    var sessionConfiguration: URLSessionConfiguration!

    var uniqueHeaderValue: String!

    var encoder: RequestEncoder_Spy!
    var decoder: RequestDecoder_Spy!
    var attachmentDownloader: AttachmentDownloader_Spy!
    var cdnStorage: CDNStorage_Spy!
    var tokenRefresher: ((@escaping () -> Void) -> Void)!
    var queueOfflineRequest: QueueOfflineRequestBlock!

    override func setUp() {
        super.setUp()

        apiKey = APIKey(.unique)
        baseURL = .unique()

        // Prepare the URL protocol test environment
        sessionConfiguration = .ephemeral
        RequestRecorderURLProtocol_Mock.startTestSession(with: &sessionConfiguration)
        URLProtocol_Mock.startTestSession(with: &sessionConfiguration)
        sessionConfiguration.httpMaximumConnectionsPerHost = Int.max

        // Some random value to ensure the headers are respected
        uniqueHeaderValue = .unique
        sessionConfiguration.httpAdditionalHeaders?["unique_value"] = uniqueHeaderValue

        encoder = RequestEncoder_Spy(baseURL: baseURL, apiKey: apiKey)
        decoder = RequestDecoder_Spy()
        attachmentDownloader = AttachmentDownloader_Spy()
        cdnStorage = CDNStorage_Spy()
        tokenRefresher = { _ in }
        queueOfflineRequest = { _ in }

        apiClient = APIClient(
            sessionConfiguration: sessionConfiguration,
            requestEncoder: encoder,
            requestDecoder: decoder,
            attachmentDownloader: attachmentDownloader,
            cdnStorage: cdnStorage
        )
        apiClient.tokenRefresher = tokenRefresher
        apiClient.queueOfflineRequest = queueOfflineRequest
    }

    override func tearDown() {
        RequestRecorderURLProtocol_Mock.reset()
        URLProtocol_Mock.reset()
        AssertAsync.canBeReleased(&apiClient)

        apiClient = nil
        baseURL = nil
        sessionConfiguration = nil
        uniqueHeaderValue = nil
        encoder = nil
        decoder = nil
        attachmentDownloader = nil
        cdnStorage = nil
        tokenRefresher = nil
        queueOfflineRequest = nil

        super.tearDown()
    }

    func test_isInitializedWithCorrectValues() {
        XCTAssert(apiClient.encoder as AnyObject === encoder)
        XCTAssert(apiClient.decoder as AnyObject === decoder)
        XCTAssertTrue(apiClient.session.configuration.isTestEqual(to: sessionConfiguration))
    }

    // MARK: - Request

    func test_requestEncoderIsCalledWithEndpoint() {
        // Setup mock encoder response (it's not actually used, we just need to return something)
        let request = URLRequest(url: .unique())
        encoder.encodeRequest = .success(request)

        // Create a test endpoint
        let testEndpoint = Endpoint<Data>(path: .createGuest, method: .post, queryItems: nil, requiresConnectionId: false, body: nil)

        // Create a request
        waitUntil(timeout: defaultTimeout) { done in
            apiClient.request(endpoint: testEndpoint) { _ in
                done()
            }
        }

        // Check the encoder is called with the correct endpoint
        XCTAssertEqual(encoder.encodeRequest_endpoints.first, AnyEndpoint(testEndpoint))
        XCTEnsureRequestsWereExecuted(times: 1)
    }

    func test_requestEncoderFailingToEncode() throws {
        // Setup mock encoder response to fail with `testError`
        let testError = TestError()
        encoder.encodeRequest = .failure(testError)

        // Create a test endpoint
        let testEndpoint = Endpoint<Data>.mock()

        // Create a request and assert the result is failure
        let result = try waitFor { apiClient.request(endpoint: testEndpoint, completion: $0) }
        AssertResultFailure(result, testError)
        XCTAssertCall("encodeRequest(for:completion:)", on: encoder, times: 1)
        XCTAssertNotCall("decodeRequestResponse(request:session:data:response:error:)", on: decoder)
    }

    func test_requestEncoder_tokenWaiterTimeout() throws {
        // We want to manually control the encoder
        encoder.encodeRequest = nil

        // Create a test endpoint
        let testEndpoint = Endpoint<Data>.mock()

        // Create a request and wait for its completion
        let requestCompletesExpectation = expectation(description: "APIClient receives request result")
        let firstEncodeRequestExpectation = expectation(description: "First encode request is called")
        encoder.onEncodeRequestCall = {
            firstEncodeRequestExpectation.fulfill()
        }
        nonisolated(unsafe) var result: Result<Data, Error>?
        apiClient.request(endpoint: testEndpoint) {
            result = $0
            requestCompletesExpectation.fulfill()
        }

        wait(for: [firstEncodeRequestExpectation], timeout: defaultTimeout)

        // Returning WaiterTimeout should retry the request.
        // We only want to return it in the first try, and set another expected failure
        // for the following execution.
        let secondEncodeRequestExpectation = expectation(description: "Second encode request is called")
        encoder.onEncodeRequestCall = {
            secondEncodeRequestExpectation.fulfill()
        }
        let secondCallError = TestError()
        encoder.encodeRequest = .failure(secondCallError) // This is for the following execution
        encoder.encodeRequest_completion?(.failure(ClientError.WaiterTimeout())) // This is for the initial execution, which we want to complete now.

        waitForExpectations(timeout: defaultTimeout)

        XCTAssertEqual(result?.error, secondCallError)
        // Should retry once, as the waiter timeout is only returned in the first try
        XCTAssertCall("encodeRequest(for:completion:)", on: encoder, times: 2)
        XCTAssertNotCall("decodeRequestResponse(request:session:data:response:error:)", on: decoder)
    }

    func test_callingRequest_createsNetworkRequest() throws {
        // Create a test request and set it as a response from the encoder
        let uniquePath: String = .unique
        let uniqueQueryItem: String = .unique
        var testRequest = URLRequest(url: URL(string: "test://test.test/\(uniquePath)?item=\(uniqueQueryItem)")!)
        testRequest.httpMethod = "post"
        testRequest.httpBody = try! JSONEncoder.stream.encode(TestUser(name: "Leia", age: 1))
        testRequest.allHTTPHeaderFields?["surname"] = "Organa"
        encoder.encodeRequest = .success(testRequest)

        // Create a test endpoint (it's actually ignored, because APIClient uses the testRequest returned from the encoder)
        let testEndpoint = Endpoint<Data>.mock()

        // Create a request
        waitUntil(timeout: defaultTimeout) { done in
            apiClient.request(endpoint: testEndpoint) { _ in done() }
        }

        // Check a network request is made with the values from `testRequest`
        AssertNetworkRequest(
            method: .post,
            path: "/" + uniquePath,
            // the "name" header value comes from the request, "unique_value" from the session config
            headers: ["surname": "Organa", "unique_value": uniqueHeaderValue],
            queryParameters: ["item": uniqueQueryItem],
            body: try JSONEncoder().encode(["name": "Leia", "age": "1"])
        )
        XCTAssertCall("encodeRequest(for:completion:)", on: encoder, times: 1)
        XCTEnsureRequestsWereExecuted(times: 1)
    }

    func test_requestSuccess() throws {
        // Create a test request and set it as a response from the encoder
        let testRequest = URLRequest(url: .unique())
        encoder.encodeRequest = .success(testRequest)

        // Set up a successful mock network response for the request
        let mockNetworkResponseData = try JSONEncoder.stream.encode(TestUser(name: "Network Response"))
        URLProtocol_Mock.mockResponse(request: testRequest, statusCode: 234, responseBody: mockNetworkResponseData)

        // Set up a decoder response
        // ⚠️ Watch out: the user is different there, so we can distinguish between the incoming data
        // to the encoder, and the outgoing data).
        let mockDecoderResponseData = TestUser(name: "Decoder Response")
        decoder.decodeRequestResponse = .success(mockDecoderResponseData)

        // Create a test endpoint (it's actually ignored, because APIClient uses the testRequest returned from the encoder)
        let testEndpoint = Endpoint<TestUser>.mock()

        // Create a request and wait for the completion block
        let result = try waitFor { apiClient.request(endpoint: testEndpoint, completion: $0) }

        // Check the incoming data to the encoder is the URLResponse and data from the network
        XCTAssertEqual(decoder.decodeRequestResponse_data, mockNetworkResponseData)
        XCTAssertEqual(decoder.decodeRequestResponse_response?.statusCode, 234)

        // Check the outgoing data from the encoder is the result data
        AssertResultSuccess(result, mockDecoderResponseData)
        XCTEnsureRequestsWereExecuted(times: 1)
    }

    func test_requestFailure() throws {
        // Create a test request and set it as a response from the encoder
        let testRequest = URLRequest(url: .unique())
        encoder.encodeRequest = .success(testRequest)

        // We cannot use `TestError` since iOS14 wraps this into another error
        let networkError = NSError(domain: "TestNetworkError", code: -1, userInfo: nil)
        let encoderError = TestError()

        // Set up a mock network response from the request
        URLProtocol_Mock.mockResponse(request: testRequest, statusCode: 444, error: networkError)

        // Set up a decoder response to return `encoderError`
        decoder.decodeRequestResponse = .failure(encoderError)

        // Create a test endpoint (it's actually ignored, because APIClient uses the testRequest returned from the encoder)
        let testEndpoint = Endpoint<TestUser>.mock()

        // Create a request and wait for the completion block
        let result = try waitFor { apiClient.request(endpoint: testEndpoint, completion: $0) }

        // Check the incoming error to the encoder is the error from the response
        XCTAssertNotNil(decoder.decodeRequestResponse_error)
        // We have to compare error codes, since iOS14 wraps network errors into `NSURLError`
        // in which we cannot retrieve the wrapper error
        XCTAssertEqual((decoder.decodeRequestResponse_error as NSError?)?.code, networkError.code)

        // Check the outgoing error from the encoder is the result data
        AssertResultFailure(result, encoderError)
        XCTEnsureRequestsWereExecuted(times: 1)
    }

    func test_requestConnectionFailure() throws {
        // Set up a decoder response to return `NSURLErrorNotConnectedToInternet` error.
        let networkError = NSError(domain: "", code: NSURLErrorNotConnectedToInternet, userInfo: nil)
        decoder.decodeRequestResponse = .failure(networkError)

        var offlineRequestQueued = false
        createClient(queueOfflineRequest: { _ in
            offlineRequestQueued = true
        })

        // Create a test endpoint (it's actually ignored, because APIClient uses the testRequest returned from the encoder)
        let testEndpoint = Endpoint<TestUser>.mock()

        // Create a request and wait for the completion block
        let result = try waitFor { apiClient.request(endpoint: testEndpoint, completion: $0) }

        // When reaching the maximum retries, it gets the request queued
        AssertResultFailure(result, networkError)
        XCTEnsureRequestsWereExecuted(times: 4)
        XCTAssertTrue(offlineRequestQueued)
    }

    func test_startingMultipleRequestsAtTheSameTimeShouldResultInParallelRequests() {
        createClient(tokenRefresher: { _ in
            // If token refresh never completes, it will never complete the request
        })

        let decoderExp = expectation(description: "should call decoder twice")
        decoderExp.expectedFulfillmentCount = 2
        decoder.decodeRequestResponse = .failure(ClientError.ExpiredToken())
        decoder.onDecodeRequestResponseCall = {
            decoderExp.fulfill()
        }

        let encoderExp = expectation(description: "should call encoder twice")
        encoderExp.expectedFulfillmentCount = 2
        encoder.onEncodeRequestCall = {
            encoderExp.fulfill()
        }

        // We run two operations at the same time. None of them will complete
        apiClient.request(endpoint: Endpoint<TestUser>.mock(), completion: { _ in
            XCTFail()
        })
        apiClient.request(endpoint: Endpoint<TestUser>.mock(), completion: { _ in
            XCTFail()
        })

        waitForExpectations(timeout: defaultTimeout)
    }

    // MARK: - Request retries

    func test_runningARequestWithConnectivityIssues() {
        let networkError = NSError(domain: "", code: NSURLErrorNotConnectedToInternet, userInfo: nil)
        decoder.decodeRequestResponse = .failure(networkError)

        let expectation = self.expectation(description: "Request completes")
        apiClient.request(endpoint: Endpoint<TestUser>.mock(), completion: { _ in
            expectation.fulfill()
        })
        waitForExpectations(timeout: defaultTimeout, handler: nil)

        // Retries until the maximum amount
        XCTEnsureRequestsWereExecuted(times: 4)
    }

    func test_runningARequestAndSwitchingToRecoveryMode() {
        let networkError = NSError(domain: "", code: NSURLErrorNotConnectedToInternet, userInfo: nil)
        decoder.decodeRequestResponse = .failure(networkError)

        let expectation = self.expectation(description: "Request completes")
        apiClient.request(endpoint: Endpoint<TestUser>.mock(), completion: { _ in
            expectation.fulfill()
        })
        apiClient.enterRecoveryMode()

        // We expect only one request (the initial one) to go through
        AssertAsync.willBeTrue(decoder.numberOfCalls(on: "decodeRequestResponse(request:session:data:response:error:)") == 1)

        // Gets enqueued because we switched to recovery mode
        XCTEnsureRequestsWereExecuted(times: 1)

        // We restart the regular queue
        decoder.decodeRequestResponse = .success(TestUser(name: .unique))
        apiClient.exitRecoveryMode()

        waitForExpectations(timeout: defaultTimeout, handler: nil)
        XCTEnsureRequestsWereExecuted(times: 2)
    }

    // MARK: - CDN Storage

    func test_uploadAttachment_calls_CDNStorage() throws {
        let attachment = AnyChatMessageAttachment.dummy()
        let mockedProgress: Double = 42
        let mockedURL = URL(string: "https://hello.com")!
        cdnStorage.uploadAttachmentProgress = mockedProgress
        cdnStorage.uploadAttachmentResult = .success(
            UploadedFile(fileURL: mockedURL)
        )

        nonisolated(unsafe) var receivedProgress: Double?
        nonisolated(unsafe) var receivedResult: Result<UploadedAttachment, Error>?
        waitUntil(timeout: defaultTimeout) { done in
            apiClient.uploadAttachment(
                attachment,
                progress: { receivedProgress = $0 },
                completion: { receivedResult = $0; done() }
            )
        }

        XCTAssertCall("uploadAttachment(_:options:completion:)", on: cdnStorage, times: 1)
        XCTAssertEqual(receivedProgress, mockedProgress)
        XCTAssertEqual(receivedResult?.value?.remoteURL, receivedResult?.value?.remoteURL)
    }

    func test_uploadAttachment_connectionError() throws {
        let attachment = AnyChatMessageAttachment.dummy()
        let mockedProgress: Double = 42
        cdnStorage.uploadAttachmentProgress = mockedProgress
        let networkError = NSError(domain: "", code: NSURLErrorNotConnectedToInternet, userInfo: nil)
        cdnStorage.uploadAttachmentResult = .failure(networkError)

        nonisolated(unsafe) var receivedProgress: Double?
        nonisolated(unsafe) var receivedResult: Result<UploadedAttachment, Error>?
        let expectation = self.expectation(description: "Upload completes")
        apiClient.uploadAttachment(
            attachment,
            progress: { receivedProgress = $0 },
            completion: { receivedResult = $0; expectation.fulfill() }
        )

        waitForExpectations(timeout: defaultTimeout, handler: nil)
        // Should retry up to 3 times
        XCTAssertCall("uploadAttachment(_:options:completion:)", on: cdnStorage, times: 4)
        XCTAssertEqual(receivedProgress, mockedProgress)
        XCTAssertEqual(receivedResult?.error as NSError?, networkError)
    }

    func test_uploadAttachment_randomError() throws {
        let attachment = AnyChatMessageAttachment.dummy()
        let mockedProgress: Double = 42
        cdnStorage.uploadAttachmentProgress = mockedProgress
        let error = NSError(domain: "", code: 1, userInfo: nil)
        cdnStorage.uploadAttachmentResult = .failure(error)

        nonisolated(unsafe) var receivedProgress: Double?
        nonisolated(unsafe) var receivedResult: Result<UploadedAttachment, Error>?
        let expectation = self.expectation(description: "Upload completes")
        apiClient.uploadAttachment(
            attachment,
            progress: { receivedProgress = $0 },
            completion: { receivedResult = $0; expectation.fulfill() }
        )

        waitForExpectations(timeout: defaultTimeout, handler: nil)
        // Should only try 1
        XCTAssertCall("uploadAttachment(_:options:completion:)", on: cdnStorage, times: 1)
        XCTAssertEqual(receivedProgress, mockedProgress)
        XCTAssertEqual(receivedResult?.error as NSError?, error)
    }

    func test_uploadAttachment_usesStorageReturnedAttachment_whenProvided() throws {
        let attachment = AnyChatMessageAttachment.dummy(
            payload: "original".data(using: .utf8)!
        )
        let mutatedAttachment = AnyChatMessageAttachment.dummy(
            id: attachment.id,
            payload: "mutated".data(using: .utf8)!
        )
        let mockedURL = URL(string: "https://hello.com")!
        cdnStorage.uploadAttachmentResult = .success(
            UploadedFile(fileURL: mockedURL, attachment: mutatedAttachment)
        )

        nonisolated(unsafe) var receivedResult: Result<UploadedAttachment, Error>?
        waitUntil(timeout: defaultTimeout) { done in
            apiClient.uploadAttachment(
                attachment,
                progress: nil,
                completion: { receivedResult = $0; done() }
            )
        }

        XCTAssertEqual(receivedResult?.value?.remoteURL, mockedURL)
        XCTAssertEqual(receivedResult?.value?.attachment.payload, mutatedAttachment.payload)
    }

    func test_uploadAttachment_fallsBackToOriginalAttachment_whenStorageDoesNotReturnAttachment() throws {
        let attachment = AnyChatMessageAttachment.dummy()
        let mockedURL = URL(string: "https://hello.com")!
        cdnStorage.uploadAttachmentResult = .success(
            UploadedFile(fileURL: mockedURL)
        )

        nonisolated(unsafe) var receivedResult: Result<UploadedAttachment, Error>?
        waitUntil(timeout: defaultTimeout) { done in
            apiClient.uploadAttachment(
                attachment,
                progress: nil,
                completion: { receivedResult = $0; done() }
            )
        }

        XCTAssertEqual(receivedResult?.value?.remoteURL, mockedURL)
        XCTAssertEqual(receivedResult?.value?.attachment.id, attachment.id)
    }

    // MARK: - Token Refresh

    func test_requestFailedWithExpiredToken_refreshesToken() throws {
        var tokenRefresherWasCalled = false
        createClient(tokenRefresher: { _ in
            tokenRefresherWasCalled = true
        })

        let encoderError = ClientError.ExpiredToken()
        decoder.decodeRequestResponse = .failure(encoderError)

        let testEndpoint = Endpoint<TestUser>.mock()
        apiClient.request(endpoint: testEndpoint, completion: { _ in })

        AssertAsync.willBeTrue(tokenRefresherWasCalled)
        XCTEnsureRequestsWereExecuted(times: 1)
    }

    func test_requestFailedWithExpiredToken_requeuedOperationAndRetries() throws {
        var completeTokenRefresh = {}
        let tokenRefreshIsCalled = expectation(description: "Token refresh is called")
        createClient(tokenRefresher: { completion in
            tokenRefreshIsCalled.fulfill()
            completeTokenRefresh = completion
        })

        let encoderError = ClientError.ExpiredToken()
        decoder.decodeRequestResponse = .failure(encoderError)

        nonisolated(unsafe) var result: Result<TestUser, Error>?
        apiClient.request(
            endpoint: Endpoint<TestUser>.mock(),
            completion: {
                result = $0
            }
        )
        wait(for: [tokenRefreshIsCalled], timeout: defaultTimeout)

        let testUser = TestUser(name: "test")
        decoder.decodeRequestResponse = .success(testUser)
        completeTokenRefresh()

        AssertAsync.willBeTrue(result != nil)

        if case let .success(user) = result {
            XCTAssertEqual(user, testUser)
        } else {
            XCTFail()
        }
        XCTEnsureRequestsWereExecuted(times: 2)
    }

    // MARK: - Cancellable Request

    func test_cancellableRequest_whenRequestSucceeds_thenResponseIsReturned() async throws {
        let testRequest = URLRequest(url: .unique())
        encoder.encodeRequest = .success(testRequest)
        URLProtocol_Mock.mockResponse(request: testRequest, statusCode: 201, responseBody: Data("{}".utf8))
        let testUser = TestUser(name: "test")
        decoder.decodeRequestResponse = .success(testUser)

        let result = try await apiClient.cancellableRequest(endpoint: Endpoint<TestUser>.mock())

        XCTAssertEqual(testUser, result)
        XCTAssertEqual(201, decoder.decodeRequestResponse_response?.statusCode)
        XCTEnsureRequestsWereExecuted(times: 1)
    }

    func test_cancellableRequest_whenConnectionFails_thenItIsNotRetriedNorQueuedOffline() async throws {
        nonisolated(unsafe) var offlineRequestQueued = false
        createClient(queueOfflineRequest: { _ in offlineRequestQueued = true })
        let networkError = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet, userInfo: nil)
        decoder.decodeRequestResponse = .failure(networkError)

        await XCTAssertAsyncFailure(
            try await apiClient.cancellableRequest(endpoint: Endpoint<TestUser>.mock())
        ) { ($0 as NSError).code == NSURLErrorNotConnectedToInternet }

        XCTEnsureRequestsWereExecuted(times: 1)
        XCTAssertFalse(offlineRequestQueued)
    }

    func test_cancellableRequest_whenTaskIsCancelled_thenDataTaskIsCancelledWithoutRetryOrOfflineQueue() async throws {
        nonisolated(unsafe) var offlineRequestQueued = false
        sessionConfiguration.protocolClasses?.insert(PendingURLProtocol.self, at: 0)
        createClient(queueOfflineRequest: { _ in offlineRequestQueued = true })
        encoder.encodeRequest = .success(URLRequest(url: PendingURLProtocol.url))
        decoder.decodeRequestResponse = .failure(TestError())

        let task = Task { [apiClient] in
            try await apiClient!.cancellableRequest(endpoint: Endpoint<TestUser>.mock())
        }
        await fulfillment(of: [PendingURLProtocol.startTestSession()], timeout: defaultTimeout)
        task.cancel()

        await XCTAssertAsyncFailure(try await task.value) { $0 is CancellationError }
        AssertAsync.willBeEqual((decoder.decodeRequestResponse_error as NSError?)?.code, NSURLErrorCancelled)
        XCTEnsureRequestsWereExecuted(times: 1)
        XCTAssertFalse(offlineRequestQueued)
    }

    func test_cancellableRequest_whenTaskIsAlreadyCancelled_thenNoRequestIsMade() async throws {
        let task = Task { [apiClient] in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await apiClient!.cancellableRequest(endpoint: Endpoint<TestUser>.mock())
        }

        await XCTAssertAsyncFailure(try await task.value) { $0 is CancellationError }
        XCTAssertTrue(encoder.encodeRequest_endpoints.isEmpty)
    }

    func test_cancellableRequest_whenTokenIsExpired_thenTokenIsRefreshedAndRequestIsRetried() async throws {
        nonisolated(unsafe) var completeTokenRefresh = {}
        let tokenRefreshIsCalled = expectation(description: "Token refresh is called")
        createClient(tokenRefresher: { completion in
            completeTokenRefresh = completion
            tokenRefreshIsCalled.fulfill()
        })
        decoder.decodeRequestResponse = .failure(ClientError.ExpiredToken())

        let task = Task { [apiClient] in
            try await apiClient!.cancellableRequest(endpoint: Endpoint<TestUser>.mock())
        }
        await fulfillment(of: [tokenRefreshIsCalled], timeout: defaultTimeout)

        let testUser = TestUser(name: "test")
        decoder.decodeRequestResponse = .success(testUser)
        completeTokenRefresh()

        let result = try await task.value
        XCTAssertEqual(testUser, result)
        XCTEnsureRequestsWereExecuted(times: 2)
    }

    func test_cancellableRequest_whenRequestsQueueIsFlushedBeforeItStarts_thenItFails() async throws {
        apiClient.enterTokenFetchMode()
        let task = Task { [apiClient] in
            try await apiClient!.cancellableRequest(endpoint: Endpoint<TestUser>.mock())
        }
        try await Task.sleep(nanoseconds: 100_000_000)

        apiClient.flushRequestsQueue()

        await XCTAssertAsyncFailure(try await task.value) { $0 is ClientError }
        apiClient.exitTokenFetchMode()
        XCTAssertTrue(encoder.encodeRequest_endpoints.isEmpty)
    }

    func test_cancellableRequest_whenRequestsQueueIsFlushedWhileInRecoveryMode_thenItFailsImmediately() async throws {
        apiClient.enterRecoveryMode()
        let task = Task { [apiClient] in
            try await apiClient!.cancellableRequest(endpoint: Endpoint<TestUser>.mock())
        }
        try await Task.sleep(nanoseconds: 100_000_000)

        apiClient.flushRequestsQueue()

        await XCTAssertAsyncFailure(try await task.value) { $0 is ClientError }
        apiClient.exitRecoveryMode()
        XCTAssertTrue(encoder.encodeRequest_endpoints.isEmpty)
    }

    func test_cancellableRequest_whenTokenIsExpiredWithoutTokenRefresher_thenItFailsWithoutHanging() async throws {
        apiClient.tokenRefresher = nil
        decoder.decodeRequestResponse = .failure(ClientError.ExpiredToken())

        await XCTAssertAsyncFailure(
            try await apiClient.cancellableRequest(endpoint: Endpoint<TestUser>.mock())
        ) { $0 is ClientError.ExpiredToken }
        XCTEnsureRequestsWereExecuted(times: 1)
    }

    // MARK: - Flush

    func test_flushRequestsQueue_whenThereAreOperationsOngoing_shouldStopQueuedOnes() {
        var completeTokenRefresh = {}
        let tokenRefreshIsCalled = expectation(description: "Token refresh is called")
        createClient(tokenRefresher: { completion in
            tokenRefreshIsCalled.fulfill()
            completeTokenRefresh = completion
        })

        let requestsAreCancelled = expectation(description: "Requests are cancelled")
        requestsAreCancelled.expectedFulfillmentCount = 6
        let completion: @Sendable (Result<TestUser, Error>) -> Void = { result in
            XCTAssertEqual((result.error as? URLError)?.code, .cancelled)
            requestsAreCancelled.fulfill()
        }

        let encoderError = ClientError.ExpiredToken()
        decoder.decodeRequestResponse = .failure(encoderError)
        apiClient.request(endpoint: Endpoint<TestUser>.mock(), completion: completion)

        wait(for: [tokenRefreshIsCalled], timeout: defaultTimeout)
        // The queue is now paused waiting for a token refresh response

        // 1. We add 5 more requests to the queue
        (1...5).forEach { _ in
            self.apiClient.request(endpoint: Endpoint<TestUser>.mock(), completion: completion)
        }

        // 2. We make sure they succeed if they are ever executed
        let testUser = TestUser(name: "test")
        decoder.decodeRequestResponse = .success(testUser)

        // 3. We flush the queue
        apiClient.flushRequestsQueue()

        // 4. We restart the queue by completing the token refresh
        completeTokenRefresh()

        // 5. All requests complete as cancelled, and only the initial one went through
        wait(for: [requestsAreCancelled], timeout: defaultTimeout)
        XCTEnsureRequestsWereExecuted(times: 1)
    }

    func test_flushRequestsQueue_whenInRecoveryMode_completesQueuedRequest() throws {
        decoder.decodeRequestResponse = .success(TestUser(name: "test"))
        apiClient.enterRecoveryMode()

        let result: Result<TestUser, Error> = try waitFor { completion in
            apiClient.request(endpoint: Endpoint<TestUser>.mock(), completion: completion)
            apiClient.flushRequestsQueue()
            apiClient.exitRecoveryMode()
        }

        XCTAssertNotNil(result.error)
        XCTAssertNotCall("encodeRequest(for:completion:)", on: encoder)
    }

    func test_flushRequestsQueue_whenInTokenFetchMode_completesQueuedRequest() throws {
        decoder.decodeRequestResponse = .success(TestUser(name: "test"))
        apiClient.enterTokenFetchMode()

        let result: Result<TestUser, Error> = try waitFor { completion in
            apiClient.request(endpoint: Endpoint<TestUser>.mock(), completion: completion)
            apiClient.flushRequestsQueue()
            apiClient.exitTokenFetchMode()
        }

        XCTAssertNotNil(result.error)
        XCTAssertNotCall("encodeRequest(for:completion:)", on: encoder)
    }

    func test_flushRequestsQueue_whenRequestIsRunning_completesRequest() throws {
        let testUser = TestUser(name: "test")
        decoder.decodeRequestResponse = .success(testUser)
        // Without an encoder result, the request keeps running until `encodeRequest_completion` is called
        encoder.encodeRequest = nil
        let requestIsRunning = expectation(description: "Request is running")
        encoder.onEncodeRequestCall = { requestIsRunning.fulfill() }

        let result: Result<TestUser, Error> = try waitFor { completion in
            apiClient.request(endpoint: Endpoint<TestUser>.mock(), completion: completion)
            wait(for: [requestIsRunning], timeout: defaultTimeout)
            apiClient.flushRequestsQueue()
            encoder.encodeRequest_completion?(.success(URLRequest(url: .unique())))
        }

        AssertResultSuccess(result, testUser)
        XCTEnsureRequestsWereExecuted(times: 1)
    }

    func test_flushRequestsQueue_whenRunningRequestWaitsForTokenRefresh_completesRequest() throws {
        var completeTokenRefresh = {}
        let tokenRefreshIsCalled = expectation(description: "Token refresh is called")
        createClient(tokenRefresher: { completion in
            completeTokenRefresh = completion
            tokenRefreshIsCalled.fulfill()
        })
        decoder.decodeRequestResponse = .failure(ClientError.ExpiredToken())

        let result: Result<TestUser, Error> = try waitFor { completion in
            apiClient.request(endpoint: Endpoint<TestUser>.mock(), completion: completion)
            wait(for: [tokenRefreshIsCalled], timeout: defaultTimeout)
            apiClient.flushRequestsQueue()
            completeTokenRefresh()
        }

        XCTAssertNotNil(result.error)
    }

    func test_flushRequestsQueue_whenLocalDataIsRemovedRightAfter_leavesNoQueuedRequest() throws {
        let database = DatabaseContainer_Spy(kind: .inMemory)
        try database.createCurrentUser()
        let offlineRequestsRepository = OfflineRequestsRepository(
            messageRepository: MessageRepository_Mock(database: database, apiClient: apiClient),
            database: database,
            apiClient: apiClient,
            maxHoursThreshold: 12
        )
        let requestIsQueuedOffline = expectation(description: "Request is queued offline")
        apiClient.queueOfflineRequest = { [weak offlineRequestsRepository] endpoint in
            offlineRequestsRepository?.queueOfflineRequest(endpoint: endpoint) {
                requestIsQueuedOffline.fulfill()
            }
        }
        let requestIsCompleted = expectation(description: "Request is completed")
        apiClient.enterRecoveryMode()
        apiClient.request(endpoint: Endpoint<TestUser>.mock(path: .sendMessage(type: "messaging", id: .unique))) { _ in
            requestIsCompleted.fulfill()
        }

        // ChatClient.logout disconnects, which flushes the queue and ends the recovery, and removes all local data
        apiClient.flushRequestsQueue()
        apiClient.exitRecoveryMode()
        let dataIsRemoved = expectation(description: "Local data is removed")
        database.removeAllData { _ in
            dataIsRemoved.fulfill()
        }
        wait(for: [requestIsCompleted, requestIsQueuedOffline, dataIsRemoved], timeout: defaultTimeout)

        let queuedRequestCount = try database.readSynchronously { session in
            QueuedRequestDTO.loadAllPendingRequests(context: session as! NSManagedObjectContext).count
        }
        XCTAssertEqual(queuedRequestCount, 0)
    }

    func test_flushRequestsQueue_queuesFlushedRequestOffline() throws {
        var offlineRequestQueued = false
        createClient(queueOfflineRequest: { _ in
            offlineRequestQueued = true
        })
        apiClient.enterRecoveryMode()

        let result: Result<TestUser, Error> = try waitFor { completion in
            apiClient.request(endpoint: Endpoint<TestUser>.mock(), completion: completion)
            apiClient.flushRequestsQueue()
            apiClient.exitRecoveryMode()
        }

        XCTAssertEqual((result.error as? URLError)?.code, .cancelled)
        XCTAssertTrue(offlineRequestQueued)
    }

    func test_flushRequestsQueue_cancelsOtherOperations() {
        apiClient.enterRecoveryMode()
        let operation = BlockOperation {}
        apiClient.operationQueue.addOperation(operation)

        apiClient.flushRequestsQueue()
        apiClient.exitRecoveryMode()

        XCTAssertTrue(operation.isCancelled)
    }

    func test_cancelledRequest_whenNotFlushed_isNotQueuedOffline() throws {
        var offlineRequestQueued = false
        createClient(queueOfflineRequest: { _ in
            offlineRequestQueued = true
        })
        apiClient.enterRecoveryMode()

        let result: Result<TestUser, Error> = try waitFor { completion in
            apiClient.request(endpoint: Endpoint<TestUser>.mock(), completion: completion)
            apiClient.operationQueue.cancelAllOperations()
            apiClient.exitRecoveryMode()
        }

        XCTAssertEqual((result.error as? URLError)?.code, .cancelled)
        XCTAssertFalse(offlineRequestQueued)
    }

    // MARK: - Recovery mode

    func test_whenInRecoveryModeRegularRequestsShouldNotGoThrough() {
        apiClient.enterRecoveryMode()

        let testUser = TestUser(name: "test")
        decoder.decodeRequestResponse = .success(testUser)
        (1...5).forEach { _ in
            self.apiClient.request(endpoint: Endpoint<TestUser>.mock(), completion: { _ in })
        }

        // 5. We apply a delay to verify that no requests are going through
        waitUntil(timeout: defaultTimeout) { done in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
                done()
            }
        }
        XCTAssertNotCall("encodeRequest(for:completion:)", on: encoder)
        XCTAssertNotCall("decodeRequestResponse(request:session:data:response:error:)", on: decoder)
    }

    func test_whenInRecoveryModeRecoveryRequestsShouldGoThrough() {
        apiClient.enterRecoveryMode()

        let testUser = TestUser(name: "test")
        decoder.decodeRequestResponse = .success(testUser)
        let lastRequestExpectation = expectation(description: "Last request completed")
        (1...5).forEach { index in
            let channelId = ChannelId(type: .messaging, id: "\(index)")
            self.apiClient.recoveryRequest(endpoint: Endpoint<TestUser>.mock(path: .sendMessage(type: channelId.type.rawValue, id: channelId.id))) { _ in
                if index == 5 {
                    lastRequestExpectation.fulfill()
                }
            }
        }

        waitForExpectations(timeout: defaultTimeout, handler: nil)
        XCTEnsureRequestsWereExecuted(times: 5)
    }

    func test_whenInRegularModeRecoveryRequestsShouldThrowAnAssert() {
        let testUser = TestUser(name: "test")
        decoder.decodeRequestResponse = .success(testUser)
        let Logger_Spy = Logger_Spy()
        Logger_Spy.injectMock()

        let lastRequestExpectation = expectation(description: "Last request completed")
        (1...5).forEach { index in
            self.apiClient.recoveryRequest(endpoint: Endpoint<TestUser>.mock(), completion: { _ in
                if index == 5 { lastRequestExpectation.fulfill() }
            })
        }

        waitForExpectations(timeout: defaultTimeout, handler: nil)
        XCTAssertEqual(Logger_Spy.assertionFailureCalls, 5)
        XCTAssertCall("encodeRequest(for:completion:)", on: encoder, times: 5)
        XCTAssertCall("decodeRequestResponse(request:session:data:response:error:)", on: decoder, times: 5)
        Logger_Spy.restoreLogger()
    }

    func test_whenInRecoveryMode_startingMultipleRecoveryRequestsAtTheSameTimeShouldRunThemInSerial() {
        apiClient.enterRecoveryMode()

        let testUser = TestUser(name: "test")
        decoder.decodeRequestResponse = .success(testUser)
        decoder.decodeRequestDelay = 0.01

        let lastRequestExpectation = expectation(description: "Last request completed")
        let testBlock: (Int) -> Void = { index in
            // Given a request, the total amount of requests executed should equal the index
            self.XCTEnsureRequestsWereExecuted(times: index)
            if index == 5 {
                lastRequestExpectation.fulfill()
            }
        }
        (1...5).forEach { index in
            let channelId = ChannelId(type: .messaging, id: "\(index)")
            self.apiClient.recoveryRequest(endpoint: Endpoint<TestUser>.mock(path: .sendMessage(type: channelId.type.rawValue, id: channelId.id))) { _ in
                testBlock(index)
            }
        }

        waitForExpectations(timeout: defaultTimeout, handler: nil)
        XCTEnsureRequestsWereExecuted(times: 5)
    }

    func test_whenInRecoveryModeAndARequestFailsOrderShouldBeKeptWhenRetrying() {
        var complete3rdTokenRefresh = {}
        var tokenRefreshCalls = 0
        let tokenRefreshIsCalled3Times = expectation(description: "Token refresh is called")
        createClient(tokenRefresher: { completion in
            tokenRefreshCalls += 1
            if tokenRefreshCalls == 3 {
                tokenRefreshIsCalled3Times.fulfill()
                complete3rdTokenRefresh = completion
            } else {
                completion()
            }
        })

        apiClient.enterRecoveryMode()
        let encoderError = ClientError.ExpiredToken()
        decoder.decodeRequestResponse = .failure(encoderError)

        // Put 5 requests on the queue. Only one should be executed at a time
        let lastRequestExpectation = expectation(description: "Last request completed")
        nonisolated(unsafe) var results: [Result<TestUser, Error>] = []
        (1...5).forEach { index in
            let channelId = ChannelId(type: .messaging, id: "\(index)")
            self.apiClient.recoveryRequest(endpoint: Endpoint<TestUser>.mock(path: .sendMessage(type: channelId.type.rawValue, id: channelId.id))) { result in
                results.append(result)
                if index == 5 {
                    lastRequestExpectation.fulfill()
                }
            }
        }

        wait(for: [tokenRefreshIsCalled3Times], timeout: defaultTimeout)

        // 3 tries, token failure was returned until now
        // -> 1 unique | 3 total
        XCTEnsureRequestsWereExecuted(times: 3)
        let requestPaths = encoder.encodeRequest_endpoints.map(\.path.value)
        XCTAssertEqual(requestPaths.count, 3)
        XCTAssertEqual(Set(requestPaths).count, 1)

        // From now on we will let it through
        let testUser = TestUser(name: "test")
        decoder.decodeRequestResponse = .success(testUser)

        complete3rdTokenRefresh()

        waitForExpectations(timeout: defaultTimeout, handler: nil)

        // Request 1: 3 token failures + 1 success = 4
        // Requests 2-5: 1 success each = 4
        // -> 5 unique | 8 total
        XCTEnsureRequestsWereExecuted(times: 8)
        let totalRequests = encoder.encodeRequest_endpoints.map(\.path.value)
        XCTAssertEqual(totalRequests.count, 8)
        XCTAssertEqual(Set(totalRequests).count, 5)
    }

    // MARK: - Unmanaged Requests

    func test_unmanagedRequest_noRecoveryNoTokenFetching_requestSucceeds() throws {
        try executeUnmanagedRequestThatSucceeds()
    }

    func test_unmanagedRequest_recoveryNoTokenFetching_requestSucceeds() throws {
        apiClient.enterRecoveryMode()
        try executeUnmanagedRequestThatSucceeds()
    }

    func test_unmanagedRequest_recoveryAndTokenFetching_requestSucceeds() throws {
        apiClient.enterRecoveryMode()
        apiClient.enterTokenFetchMode()
        try executeUnmanagedRequestThatSucceeds()
    }

    func test_unmanagedRequest_noRecoveryButInTokenFetching_requestSucceeds() throws {
        apiClient.enterTokenFetchMode()
        try executeUnmanagedRequestThatSucceeds()
    }

    func test_unmanagedRequest_retriesOnConnectionFailure() throws {
        let networkError = NSError(domain: "", code: NSURLErrorNotConnectedToInternet, userInfo: nil)
        decoder.decodeRequestResponse = .failure(networkError)

        let expectation = self.expectation(description: "Request completes")
        apiClient.unmanagedRequest(endpoint: Endpoint<TestUser>.mock()) { _ in
            expectation.fulfill()
        }
        waitForExpectations(timeout: defaultTimeout, handler: nil)

        // Retries until the maximum amount
        XCTEnsureRequestsWereExecuted(times: 4)
    }
}

// MARK: Helpers

extension APIClient_Tests {
    private func createClient(
        tokenRefresher: ((@escaping () -> Void) -> Void)? = nil,
        queueOfflineRequest: QueueOfflineRequestBlock? = nil
    ) {
        if let tokenRefresher = tokenRefresher {
            self.tokenRefresher = tokenRefresher
        }
        if let queueOfflineRequest = queueOfflineRequest {
            self.queueOfflineRequest = queueOfflineRequest
        }
        apiClient = APIClient(
            sessionConfiguration: sessionConfiguration,
            requestEncoder: encoder,
            requestDecoder: decoder,
            attachmentDownloader: attachmentDownloader,
            cdnStorage: cdnStorage
        )
        apiClient.tokenRefresher = self.tokenRefresher
        apiClient.queueOfflineRequest = self.queueOfflineRequest
    }

    private func executeUnmanagedRequestThatSucceeds() throws {
        // Create a test request and set it as a response from the encoder
        let testRequest = URLRequest(url: .unique())
        encoder.encodeRequest = .success(testRequest)

        // Set up a successful mock network response for the request
        let mockNetworkResponseData = try JSONEncoder.stream.encode(TestUser(name: "Network Response"))
        URLProtocol_Mock.mockResponse(request: testRequest, statusCode: 234, responseBody: mockNetworkResponseData)

        // Set up a decoder response
        // ⚠️ Watch out: the user is different there, so we can distinguish between the incoming data
        // to the encoder, and the outgoing data).
        let mockDecoderResponseData = TestUser(name: "Decoder Response")
        decoder.decodeRequestResponse = .success(mockDecoderResponseData)

        // Create a test endpoint (it's actually ignored, because APIClient uses the testRequest returned from the encoder)
        let testEndpoint = Endpoint<TestUser>.mock()

        // Create a request and wait for the completion block
        let result = try waitFor { apiClient.unmanagedRequest(endpoint: testEndpoint, completion: $0) }

        // Check the incoming data to the encoder is the URLResponse and data from the network
        XCTAssertEqual(decoder.decodeRequestResponse_data, mockNetworkResponseData)
        XCTAssertEqual(decoder.decodeRequestResponse_response?.statusCode, 234)

        // Check the outgoing data from the encoder is the result data
        AssertResultSuccess(result, mockDecoderResponseData)
        XCTEnsureRequestsWereExecuted(times: 1)
    }

    // MARK: - Helpers

    func XCTEnsureRequestsWereExecuted(times: Int, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertCall("encodeRequest(for:completion:)", on: encoder, times: times, file: file, line: line)
        XCTAssertCall("decodeRequestResponse(request:session:data:response:error:)", on: decoder, times: times, file: file, line: line)
    }
}

/// Keeps its requests in flight until they are cancelled.
private final class PendingURLProtocol: URLProtocol, @unchecked Sendable {
    static let url = URL(string: "https://pending.getstream.io/request")!
    private static let didStartLoading = AllocatedUnfairLock<XCTestExpectation?>(nil)

    static func startTestSession() -> XCTestExpectation {
        didStartLoading.withLock { expectation in
            let current = expectation ?? XCTestExpectation(description: "The request is in flight")
            expectation = current
            return current
        }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url == url
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        Self.startTestSession().fulfill()
    }

    override func stopLoading() {
        Self.didStartLoading.withLock { $0 = nil }
    }
}
