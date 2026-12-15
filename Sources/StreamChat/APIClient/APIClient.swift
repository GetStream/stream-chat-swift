//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// An object allowing making request to Stream Chat servers.
class APIClient: @unchecked Sendable {
    /// The URL session used for all requests.
    let session: URLSession

    /// `APIClient` uses this object to encode `Endpoint` objects into `URLRequest`s.
    let encoder: RequestEncoder

    /// `APIClient` uses this object to decode the results of network requests.
    let decoder: RequestDecoder

    /// Used for reobtaining tokens when they expire and API client receives token expiration error
    var tokenRefresher: ((@escaping @Sendable () -> Void) -> Void)?

    /// Used to queue requests that happen while we are offline
    var queueOfflineRequest: QueueOfflineRequestBlock?

    /// The attachment downloader.
    let attachmentDownloader: AttachmentDownloader

    /// The CDN storage for uploading and deleting attachments.
    let cdnStorage: CDNStorage

    /// Queue in charge of handling incoming requests
    let operationQueue: OperationQueue = {
        let operationQueue = OperationQueue()
        operationQueue.name = "com.stream.api-client"
        return operationQueue
    }()

    /// Queue in charge of handling recovery related requests. Handles operations in serial
    private let recoveryQueue: OperationQueue = {
        let operationQueue = OperationQueue()
        operationQueue.name = "com.stream.api-client.recovery"
        operationQueue.maxConcurrentOperationCount = 1
        return operationQueue
    }()

    /// Determines whether the APIClient is in recovery mode. During recovery period we limit the concurrent operations to 1, and we only allow recovery related
    /// requests to be run,
    @Atomic private var isInRecoveryMode: Bool = false

    /// Shows whether the token is being refreshed at the moment
    @Atomic private var isRefreshingToken: Bool = false

    /// Maximum amount of times a request can be retried
    private let maximumRequestRetries = 3

    // Tracks cancellable requests queued on `operationQueue` so flushing or deallocating
    // completes them even while the queue is suspended (when `Operation.completionBlock` does not run).
    private let queuedCancellableRequests = AllocatedUnfairLock<[UUID: @Sendable (Error) -> Void]>([:])

    deinit {
        failQueuedCancellableRequests(with: ClientError("APIClient was deallocated"))
        operationQueue.cancelAllOperations()
        recoveryQueue.cancelAllOperations()
    }

    /// Creates a new `APIClient`.
    init(
        sessionConfiguration: URLSessionConfiguration,
        requestEncoder: RequestEncoder,
        requestDecoder: RequestDecoder,
        attachmentDownloader: AttachmentDownloader,
        cdnStorage: CDNStorage
    ) {
        encoder = requestEncoder
        decoder = requestDecoder
        session = URLSession(configuration: sessionConfiguration)
        self.attachmentDownloader = attachmentDownloader
        self.cdnStorage = cdnStorage
    }

    /// Performs a network request and retries in case of network failures
    ///
    /// - Parameters:
    ///   - endpoint: The `Endpoint` used to create the network request.
    ///   - completion: Called when the networking request is finished.
    func request<Response: Decodable & Sendable>(
        endpoint: Endpoint<Response>,
        completion: @escaping @Sendable (Result<Response, Error>) -> Void
    ) {
        let requestOperation = operation(endpoint: endpoint, isRecoveryOperation: false, completion: completion)
        operationQueue.addOperation(requestOperation)
    }

    /// Performs a network request and retries in case of network failures.
    ///
    /// - Parameter endpoint: The `Endpoint` used to create the network request.
    /// - Returns: The decoded response.
    @discardableResult
    func request<Response: Decodable & Sendable>(
        endpoint: Endpoint<Response>
    ) async throws -> Response {
        try await withCheckedThrowingContinuation { continuation in
            request(endpoint: endpoint) { result in
                continuation.resume(with: result)
            }
        }
    }

    // Performs a network request which is aborted when the calling task is cancelled.
    //
    // Cancelling the task cancels the underlying `URLSessionDataTask` and throws `CancellationError`.
    // Unlike `request(endpoint:)`, a failed request is not retried and is never queued for offline
    // replay. It still waits for token refreshes and recovery mode, and is sent again after an expired
    // token was refreshed.
    func cancellableRequest<Response: Decodable & Sendable>(
        endpoint: Endpoint<Response>
    ) async throws -> Response {
        try Task.checkCancellation()
        let request = CancellableRequest<Response>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                request.setCompletion { continuation.resume(with: $0) }
                guard !request.isCancelled else { return }
                enqueueCancellableRequest(
                    endpoint: endpoint,
                    request: request,
                    remainingTokenRefreshes: maximumRequestRetries
                )
            }
        } onCancel: {
            request.cancel()
        }
    }

    /// Performs a network request and retries in case of network failures
    ///
    /// - Parameters:
    ///   - endpoint: The `Endpoint` used to create the network request.
    ///   - completion: Called when the networking request is finished.
    func recoveryRequest<Response: Decodable & Sendable>(
        endpoint: Endpoint<Response>,
        completion: @escaping @Sendable (Result<Response, Error>) -> Void
    ) {
        if !isInRecoveryMode {
            log.assertionFailure("We should not call this method if not in recovery mode")
        }

        let requestOperation = operation(endpoint: endpoint, isRecoveryOperation: true, completion: completion)
        recoveryQueue.addOperation(requestOperation)
    }

    /// Performs a network request and retries in case of network failures. The network operation
    /// won't be managed by the APIClient instance. Instead it will be added on the `OperationQueue.main`
    ///
    /// - Parameters:
    ///   - endpoint: The `Endpoint` used to create the network request.
    ///   - completion: Called when the networking request is finished.
    func unmanagedRequest<Response: Decodable & Sendable>(
        endpoint: Endpoint<Response>,
        completion: @escaping @Sendable (Result<Response, Error>) -> Void
    ) {
        OperationQueue.main.addOperation(
            unmanagedOperation(endpoint: endpoint, completion: completion)
        )
    }

    private func operation<Response: Decodable & Sendable>(
        endpoint: Endpoint<Response>,
        isRecoveryOperation: Bool,
        completion: @escaping @Sendable (Result<Response, Error>) -> Void
    ) -> AsyncOperation {
        AsyncOperation(maxRetries: maximumRequestRetries, onCancelled: { [weak self] operation in
            if operation.isFlushed {
                self?.queueOfflineRequest?(endpoint.withDataResponse)
            }
            completion(.failure(URLError(.cancelled)))
        }) { [weak self] operation, done in
            guard let self = self else {
                done(.continue)
                return
            }

            guard !self.isRefreshingToken else {
                // Requeue request
                self.request(endpoint: endpoint, completion: completion)
                done(.continue)
                return
            }

            self.executeRequest(endpoint: endpoint) { [weak self] result in
                switch result {
                case .failure(_ as ClientError.RefreshingToken):
                    // Requeue request
                    self?.request(endpoint: endpoint, completion: completion)
                    done(.continue)
                case .failure(_ as ClientError.TokenRefreshed):
                    // Retry request. Expired token has been refreshed
                    operation.resetRetries()
                    done(.retry)
                case .failure(_ as ClientError.WaiterTimeout):
                    // When waiters timeout, chances are that we are still connecting. We are going to retry until we reach max retries
                    if operation.canRetry {
                        done(.retry)
                    } else {
                        completion(result)
                        done(.continue)
                    }
                case let .failure(error) where self?.isConnectionError(error) == true:
                    // If a non recovery request comes in while we are in recovery mode, we want to queue if still has
                    // retries left
                    let inRecoveryMode = self?.isInRecoveryMode == true
                    if inRecoveryMode && !isRecoveryOperation && operation.canRetry {
                        self?.request(endpoint: endpoint, completion: completion)
                        done(.continue)
                        return
                    }

                    // Do not retry unless its a connection problem and we still have retries left
                    if operation.canRetry {
                        done(.retry)
                        return
                    }

                    if inRecoveryMode {
                        completion(.failure(ClientError.ConnectionError()))
                    } else {
                        // Offline Queuing
                        self?.queueOfflineRequest?(endpoint.withDataResponse)
                        completion(result)
                    }

                    done(.continue)
                case .success, .failure:
                    log.debug("Request completed for /\(endpoint.path)", subsystems: .offlineSupport)
                    completion(result)
                    done(.continue)
                }
            }
        }
    }

    private func unmanagedOperation<Response: Decodable & Sendable>(
        endpoint: Endpoint<Response>,
        completion: @escaping @Sendable (Result<Response, Error>) -> Void
    ) -> AsyncOperation {
        AsyncOperation(maxRetries: maximumRequestRetries) { [weak self] operation, done in
            self?.executeRequest(endpoint: endpoint) { [weak self] result in
                switch result {
                case let .failure(error) where self?.isConnectionError(error) == true:
                    // Do not retry unless its a connection problem and we still have retries left
                    if operation.canRetry {
                        done(.retry)
                        return
                    }

                    completion(result)
                    done(.continue)
                case .success, .failure:
                    log.debug("Request succeeded /\(endpoint.path)", subsystems: .offlineSupport)
                    completion(result)
                    done(.continue)
                }
            }
        }
    }

    /// Performs a network request.
    ///
    /// - Parameters:
    ///   - endpoint: The `Endpoint` used to create the network request.
    ///   - completion: Called when the networking request is finished.
    private func executeRequest<Response: Decodable & Sendable>(
        endpoint: Endpoint<Response>,
        completion: @escaping @Sendable (Result<Response, Error>) -> Void
    ) {
        encoder.encodeRequest(for: endpoint) { [weak self] (requestResult) in
            let urlRequest: URLRequest
            do {
                urlRequest = try requestResult.get()
            } catch {
                log.error(error, subsystems: .httpRequests)
                completion(.failure(error))
                return
            }

            guard let self = self else {
                log.warning("Callback called while self is nil", subsystems: .httpRequests)
                completion(.failure(ClientError("APIClient was deallocated")))
                return
            }
            let task = self.session.dataTask(with: urlRequest) { [decoder = self.decoder, session = self.session] (data, response, error) in
                do {
                    let decodedResponse: Response = try decoder.decodeRequestResponse(
                        request: urlRequest,
                        session: session,
                        data: data,
                        response: response,
                        error: error
                    )
                    completion(.success(decodedResponse))
                } catch {
                    if error is ClientError.ExpiredToken == false {
                        completion(.failure(error))
                        return
                    }

                    /// If the error is ExpiredToken, we need to refresh it. There are 2 possibilities here:
                    /// 1. The token is not being refreshed, so we start the refresh, and we wait until it is completed. Then the request will be retried.
                    /// 2. The token is already being refreshed, so we just put back the request to the queue (Cannot happen when running the queue in serial)
                    ///
                    /// This is done leveraging 2 error types. When ClientError.RefreshingToken is returned, we put back the request on the queue.
                    /// But when ClientError.TokenRefreshed is returned, just retry the execution.
                    /// This is done because we want to make sure that when the queue is running serial, there order is kept.
                    self.refreshToken { refreshResult in
                        completion(.failure(refreshResult))
                    }
                }
            }
            task.resume()
        }
    }

    // Goes through the operation queue so the request waits while the queue is suspended
    // for a token refresh or for recovery mode.
    private func enqueueCancellableRequest<Response: Decodable & Sendable>(
        endpoint: Endpoint<Response>,
        request: CancellableRequest<Response>,
        remainingTokenRefreshes: Int
    ) {
        guard !request.isCancelled else { return }
        let attempt = request.scheduleAttempt()
        let queuedId = UUID()
        queuedCancellableRequests.withLock {
            $0[queuedId] = { error in
                guard !request.hasStarted(attempt) else { return }
                request.complete(.failure(error))
            }
        }
        let operation = BlockOperation { [weak self] in
            self?.queuedCancellableRequests.withLock { _ = $0.removeValue(forKey: queuedId) }
            request.markStarted(attempt)
            guard let self else {
                request.complete(.failure(ClientError("APIClient was deallocated")))
                return
            }
            self.executeCancellableRequest(
                endpoint: endpoint,
                request: request,
                remainingTokenRefreshes: remainingTokenRefreshes
            )
        }
        // An operation flushed from the queue never runs its block. The caller did not cancel
        // its task, so it must not get a `CancellationError`.
        operation.completionBlock = { [weak self] in
            self?.queuedCancellableRequests.withLock { _ = $0.removeValue(forKey: queuedId) }
            guard !request.hasStarted(attempt) else { return }
            request.complete(.failure(ClientError("The request was discarded before it was sent")))
        }
        guard request.setOperation(operation) else {
            queuedCancellableRequests.withLock { _ = $0.removeValue(forKey: queuedId) }
            return
        }
        operationQueue.addOperation(operation)
    }

    private func executeCancellableRequest<Response: Decodable & Sendable>(
        endpoint: Endpoint<Response>,
        request: CancellableRequest<Response>,
        remainingTokenRefreshes: Int
    ) {
        guard !request.isCancelled else { return }
        encoder.encodeRequest(for: endpoint) { [weak self] requestResult in
            guard !request.isCancelled else { return }
            let urlRequest: URLRequest
            do {
                urlRequest = try requestResult.get()
            } catch {
                log.error(error, subsystems: .httpRequests)
                request.complete(.failure(error))
                return
            }

            guard let self else {
                request.complete(.failure(ClientError("APIClient was deallocated")))
                return
            }
            let task = self.session.dataTask(
                with: urlRequest
            ) { [weak self, decoder = self.decoder, session = self.session] data, response, error in
                do {
                    let decodedResponse: Response = try decoder.decodeRequestResponse(
                        request: urlRequest,
                        session: session,
                        data: data,
                        response: response,
                        error: error
                    )
                    request.complete(.success(decodedResponse))
                } catch {
                    guard error is ClientError.ExpiredToken, remainingTokenRefreshes > 0, !request.isCancelled else {
                        request.complete(.failure(error))
                        return
                    }
                    guard let self else {
                        request.complete(.failure(ClientError("APIClient was deallocated")))
                        return
                    }
                    // Whether this call refreshed the token or a refresh was already running,
                    // the request is sent again once the operation queue resumes.
                    self.refreshToken { [weak self] refreshError in
                        guard !request.isCancelled else { return }
                        if refreshError is ClientError.MissingToken {
                            request.complete(.failure(error))
                            return
                        }
                        guard let self else {
                            request.complete(.failure(ClientError("APIClient was deallocated")))
                            return
                        }
                        self.enqueueCancellableRequest(
                            endpoint: endpoint,
                            request: request,
                            remainingTokenRefreshes: remainingTokenRefreshes - 1
                        )
                    }
                }
            }
            if request.setTask(task) {
                task.resume()
            } else {
                task.cancel()
            }
        }
    }

    private func refreshToken(completion: @escaping @Sendable (ClientError) -> Void) {
        guard !isRefreshingToken else {
            completion(ClientError.RefreshingToken())
            return
        }

        guard let tokenRefresher else {
            completion(ClientError.MissingToken("Token refresher is not set."))
            return
        }

        enterTokenFetchMode()

        tokenRefresher { [weak self] in
            self?.exitTokenFetchMode()
            completion(ClientError.TokenRefreshed())
        }
    }

    private func isConnectionError(_ error: Error) -> Bool {
        // We only retry transient errors like connectivity stuff or HTTP 5xx errors
        ClientError.isEphemeral(error: error)
    }
    
    func downloadFile(
        _ request: URLRequest,
        to localURL: URL,
        progress: (@Sendable (Double) -> Void)?,
        completion: @escaping @Sendable (Error?) -> Void
    ) {
        let downloadOperation = AsyncOperation(maxRetries: maximumRequestRetries, onCancelled: { _ in
            completion(URLError(.cancelled))
        }) { [weak self] operation, done in
            self?.attachmentDownloader.download(request, to: localURL, progress: progress) { [weak self] error in
                if let error, self?.isConnectionError(error) == true {
                    // Do not retry unless its a connection problem and we still have retries left
                    if operation.canRetry {
                        done(.retry)
                    } else {
                        completion(error)
                        done(.continue)
                    }
                } else {
                    completion(error)
                    done(.continue)
                }
            }
        }
        operationQueue.addOperation(downloadOperation)
    }
    
    func uploadAttachment(
        _ attachment: AnyChatMessageAttachment,
        progress: (@Sendable (Double) -> Void)?,
        completion: @escaping @Sendable (Result<UploadedAttachment, Error>) -> Void
    ) {
        let uploadOperation = AsyncOperation(maxRetries: maximumRequestRetries, onCancelled: { _ in
            completion(.failure(URLError(.cancelled)))
        }) { [weak self] operation, done in
            self?.cdnStorage.uploadAttachment(attachment, options: .init(progress: progress)) { [weak self] result in
                let mappedResult = result.map { file in
                    UploadedAttachment(
                        attachment: file.attachment ?? attachment,
                        remoteURL: file.fileURL,
                        thumbnailURL: file.thumbnailURL
                    )
                }
                switch mappedResult {
                case let .failure(error) where self?.isConnectionError(error) == true:
                    if operation.canRetry {
                        done(.retry)
                    } else {
                        completion(mappedResult)
                        done(.continue)
                    }
                case .success, .failure:
                    completion(mappedResult)
                    done(.continue)
                }
            }
        }
        operationQueue.addOperation(uploadOperation)
    }

    func flushRequestsQueue() {
        failQueuedCancellableRequests(with: ClientError("The request was discarded before it was sent"))
        for operation in operationQueue.operations {
            (operation as? AsyncOperation)?.isFlushed = true
            operation.cancel()
        }
    }

    private func failQueuedCancellableRequests(with error: Error) {
        let handlers = queuedCancellableRequests.withLock { requests in
            let values = Array(requests.values)
            requests.removeAll()
            return values
        }
        handlers.forEach { $0(error) }
    }

    func enterRecoveryMode() {
        // Pauses all the regular requests until recovery is completed.
        log.debug("Entering recovery mode", subsystems: .offlineSupport)
        isInRecoveryMode = true
        operationQueue.isSuspended = true
    }

    func exitRecoveryMode() {
        // Once recovery is done, regular requests can go through again.
        log.debug("Leaving recovery mode", subsystems: .offlineSupport)
        isInRecoveryMode = false
        operationQueue.isSuspended = false
    }

    func enterTokenFetchMode() {
        // We stop the queue so no more operations are triggered during the refresh
        isRefreshingToken = true
        operationQueue.isSuspended = true
    }

    func exitTokenFetchMode() {
        // We restart the queue now that token refresh is completed
        isRefreshingToken = false
        operationQueue.isSuspended = false
    }
}
