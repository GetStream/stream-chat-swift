//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

public typealias TokenProvider = @Sendable (@escaping @Sendable (Result<Token, Error>) -> Void) -> Void

enum EnvironmentState {
    case firstConnection
    case newToken
    case newUser

    init(currentUserId: UserId?, newUserId: UserId) {
        if currentUserId == nil {
            self = .firstConnection
        } else if currentUserId == newUserId {
            self = .newToken
        } else {
            self = .newUser
        }
    }
}

protocol AuthenticationRepositoryDelegate: AnyObject {
    func didFinishSettingUpAuthenticationEnvironment(for state: EnvironmentState)
    func logOutUser(completion: @escaping @MainActor () -> Void)
}

class AuthenticationRepository: @unchecked Sendable {
    private enum Constants {
        /// Maximum amount of consecutive token refresh attempts before failing
        static let maximumTokenRefreshAttempts = 10
    }

    private let tokenQueue: DispatchQueue = DispatchQueue(label: "io.getstream.auth-repository", attributes: .concurrent)
    private let tokenFetchModeLock = AllocatedUnfairLock<Bool>(false)
    private var _isGettingToken: Bool = false

    private var _authGeneration: UInt64 = 0
    private var _consecutiveRefreshFailures: Int = 0
    private var _currentUserId: UserId?
    private var _currentToken: Token?
    private var _tokenExpirationRetryStrategy: RetryStrategy
    private var _tokenProvider: TokenProvider?
    private var _tokenRequestCompletions: [@Sendable (Error?) -> Void] = []
    private var _tokenWaiters: [String: @Sendable (Result<Token, Error>) -> Void] = [:]
    private var _tokenWaiterTimers: [String: TimerControl] = [:]
    private let _tokenProviderTimer = AllocatedUnfairLock<TimerControl?>(nil)

    var authGeneration: UInt64 {
        tokenQueue.sync { _authGeneration }
    }

    private(set) var isGettingToken: Bool {
        get { tokenQueue.sync { _isGettingToken } }
        set {
            tokenQueue.sync(flags: .barrier) { _isGettingToken = newValue }
            syncTokenFetchMode()
        }
    }

    private var consecutiveRefreshFailures: Int {
        tokenQueue.sync { _consecutiveRefreshFailures }
    }

    private(set) var currentUserId: UserId? {
        get { tokenQueue.sync { _currentUserId } }
        set { tokenQueue.sync(flags: .barrier) { _currentUserId = newValue } }
    }

    private(set) var currentToken: Token? {
        get { tokenQueue.sync { _currentToken } }
        set {
            tokenQueue.sync(flags: .barrier) {
                _currentToken = newValue
                _currentUserId = newValue?.userId
            }
        }
    }

    private(set) var tokenProvider: TokenProvider? {
        get { tokenQueue.sync { _tokenProvider } }
        set { tokenQueue.sync(flags: .barrier) { _tokenProvider = newValue } }
    }

    private var tokenProviderTimer: TimerControl? {
        get { _tokenProviderTimer.value }
        set { _tokenProviderTimer.value = newValue }
    }

    weak var delegate: AuthenticationRepositoryDelegate?

    private let apiClient: APIClient
    private let databaseContainer: DatabaseContainer
    private let connectionRepository: ConnectionRepository
    private let timerType: TimerScheduling.Type

    init(
        apiClient: APIClient,
        databaseContainer: DatabaseContainer,
        connectionRepository: ConnectionRepository,
        tokenExpirationRetryStrategy: RetryStrategy,
        timerType: TimerScheduling.Type
    ) {
        self.apiClient = apiClient
        self.databaseContainer = databaseContainer
        self.connectionRepository = connectionRepository
        _tokenExpirationRetryStrategy = tokenExpirationRetryStrategy
        self.timerType = timerType

        fetchCurrentUser()

        if let currentUserId = currentUserId {
            connectionRepository.updateWebSocketEndpoint(with: currentUserId)
        }
    }

    /// Fetches the user saved in the database, if exists
    func fetchCurrentUser() {
        nonisolated(unsafe) var currentUserId: UserId?

        databaseContainer.backgroundReadOnlyContext.performAndWait {
            currentUserId = databaseContainer.backgroundReadOnlyContext.currentUser?.user.id
        }
        self.currentUserId = currentUserId
    }

    /// Sets the user token. This method is only needed to perform API calls without connecting as a user.
    /// You should only use this in special cases like a notification service or other background process
    /// - Parameters:
    ///   - token: The token for the new user
    ///   - completeTokenWaiters: A boolean indicating if the token should be passed to the requests that are awaiting
    func setToken(token: Token, completeTokenWaiters: Bool) {
        updateToken(token: token, notifyTokenWaiters: completeTokenWaiters)
    }

    /// Establishes a connection for a non anonymous user.
    /// - Parameters:
    ///   - userInfo:       The user information that will be created OR updated if it exists.
    ///   - tokenProvider:  The block to be used to get a token.
    func connectUser(userInfo: UserInfo, tokenProvider: @escaping TokenProvider, completion: @escaping @Sendable (Error?) -> Void) {
        var logOutFirst: Bool {
            if let currentUserId = currentUserId, currentUserId.isGuest {
                return true
            }

            let state = EnvironmentState(currentUserId: currentUserId, newUserId: userInfo.id)
            return state == .newUser
        }

        executeTokenFetch(logOutFirst: logOutFirst, userInfo: userInfo, tokenProvider: tokenProvider, completion: completion)
    }

    /// Establishes a connection for a guest user.
    /// - Parameters:
    ///   - userInfo: The user information that will be created OR updated if it exists.
    func connectGuestUser(userInfo: UserInfo, completion: @escaping @Sendable (Error?) -> Void) {
        let tokenProvider: TokenProvider = { [weak self] completion in
            self?.fetchGuestToken(userInfo: userInfo, completion: completion)
        }
        executeTokenFetch(logOutFirst: true, userInfo: userInfo, tokenProvider: tokenProvider, completion: completion)
    }

    /// Establishes a connection for an anonymous user.
    func connectAnonymousUser(completion: @escaping @Sendable (Error?) -> Void) {
        let tokenProvider: TokenProvider = { $0(.success(.anonymous)) }
        executeTokenFetch(logOutFirst: true, userInfo: nil, tokenProvider: tokenProvider, completion: completion)
    }

    private func executeTokenFetch(logOutFirst: Bool, userInfo: UserInfo?, tokenProvider: @escaping TokenProvider, completion: @escaping @Sendable (Error?) -> Void) {
        log.assert(delegate != nil, "Delegate should not be nil at this point")

        let handleTokenFetch = { [weak self] in
            self?.beginTokenFetchSession(with: tokenProvider)
            self?.scheduleTokenFetch(isRetry: false, userInfo: userInfo, tokenProvider: tokenProvider, completion: completion)
        }

        guard logOutFirst else {
            handleTokenFetch()
            return
        }

        if let delegate = delegate {
            delegate.logOutUser {
                handleTokenFetch()
            }
        } else {
            handleTokenFetch()
        }
    }

    private func beginTokenFetchSession(with tokenProvider: @escaping TokenProvider) {
        tokenQueue.sync(flags: .barrier) {
            _authGeneration &+= 1
            _tokenProvider = tokenProvider
        }
    }

    func clearTokenProvider() {
        tokenQueue.sync(flags: .barrier) {
            _tokenProvider = nil
            _isGettingToken = false
        }
        syncTokenFetchMode()
    }

    func reset() {
        tokenProviderTimer?.cancel()
        let waiterTimers: [TimerControl] = tokenQueue.sync(flags: .barrier) {
            _tokenExpirationRetryStrategy.resetConsecutiveFailures()
            let timers = Array(_tokenWaiterTimers.values)
            _tokenWaiterTimers.removeAll()
            return timers
        }
        waiterTimers.forEach { $0.cancel() }
    }

    func logOutUser() {
        log.debug("Logging out user", subsystems: .authentication)
        tokenQueue.sync(flags: .barrier) {
            _authGeneration &+= 1
            _tokenProvider = nil
            _isGettingToken = false
            _currentToken = nil
            _currentUserId = nil
        }
        syncTokenFetchMode()
    }

    func logOutUser(ifGenerationMatches generation: UInt64) {
        let shouldLogOut: Bool = tokenQueue.sync(flags: .barrier) {
            guard _authGeneration == generation else { return false }
            _authGeneration &+= 1
            _tokenProvider = nil
            _isGettingToken = false
            _currentToken = nil
            _currentUserId = nil
            return true
        }
        if shouldLogOut {
            syncTokenFetchMode()
            log.debug("Logging out user", subsystems: .authentication)
        }
    }

    func clearCurrentUserId() {
        currentUserId = nil
    }

    func refreshToken(completion: @escaping @Sendable (Error?) -> Void) {
        guard let tokenProvider = tokenProvider else {
            let error = ClientError.MissingTokenProvider()
            log.assertionFailure(error.localizedDescription)
            completion(error)
            return
        }

        scheduleTokenFetch(isRetry: false, userInfo: nil, tokenProvider: tokenProvider, completion: completion)
    }

    func prepareEnvironment(
        userInfo: UserInfo?,
        newToken: Token
    ) {
        let state = EnvironmentState(currentUserId: currentUserId, newUserId: newToken.userId)

        log.assert(delegate != nil, "Delegate should not be nil at this point")

        if let userInfo = userInfo, !newToken.userId.isGuest {
            log.assert(
                userInfo.id == newToken.userId,
                "The id of the retrieved token should match the user information passed to connect"
            )
        }

        switch state {
        case .firstConnection, .newToken:
            connectionRepository.updateWebSocketEndpoint(with: newToken, userInfo: userInfo)
            setToken(token: newToken, completeTokenWaiters: true)
            delegate?.didFinishSettingUpAuthenticationEnvironment(for: state)

        case .newUser:
            completeTokenWaiters(token: nil)
            connectionRepository.updateWebSocketEndpoint(with: newToken, userInfo: userInfo)
            setToken(token: newToken, completeTokenWaiters: false)
            delegate?.didFinishSettingUpAuthenticationEnvironment(for: state)
        }
    }

    func provideToken(timeout: TimeInterval = 10, completion: @escaping @Sendable (Result<Token, Error>) -> Void) {
        let waiterToken = String.newUniqueId
        let existingToken: Token? = tokenQueue.sync(flags: .barrier) {
            if let token = _currentToken {
                return token
            }
            _tokenWaiters[waiterToken] = completion
            return nil
        }

        if let existingToken {
            completion(.success(existingToken))
            return
        }

        let globalQueue = DispatchQueue.global()
        let timer = timerType.schedule(timeInterval: timeout, queue: globalQueue) { [weak self] in
            guard let self = self else { return }

            let waiter: (@Sendable (Result<Token, Error>) -> Void)? = self.tokenQueue.sync(flags: .barrier) {
                self._tokenWaiterTimers.removeValue(forKey: waiterToken)
                return self._tokenWaiters.removeValue(forKey: waiterToken)
            }
            waiter?(.failure(ClientError.WaiterTimeout()))
        }

        let shouldCancelTimer: Bool = tokenQueue.sync(flags: .barrier) {
            guard _tokenWaiters[waiterToken] != nil else {
                return true
            }
            _tokenWaiterTimers[waiterToken] = timer
            return false
        }
        if shouldCancelTimer {
            timer.cancel()
        }
    }

    func completeTokenWaiters(token: Token?) {
        updateToken(token: token, notifyTokenWaiters: true)
    }

    func completeTokenCompletions(error: Error?) {
        let completionBlocks: [@Sendable (Error?) -> Void]? = tokenQueue.sync(flags: .barrier) {
            let completions = self._tokenRequestCompletions
            self._isGettingToken = false
            self._tokenRequestCompletions = []
            self._consecutiveRefreshFailures = 0
            return completions
        }
        syncTokenFetchMode()
        completionBlocks?.forEach { $0(error) }
    }

    private func syncTokenFetchMode() {
        tokenFetchModeLock.withLock { applied in
            let desired = isGettingToken
            guard applied != desired else { return }
            applied = desired
            desired ? apiClient.enterTokenFetchMode() : apiClient.exitTokenFetchMode()
        }
    }

    private func updateToken(token: Token?, notifyTokenWaiters: Bool) {
        let (waiters, waiterTimers): ([String: @Sendable (Result<Token, Error>) -> Void], [TimerControl]) = tokenQueue.sync(flags: .barrier) {
            if token != nil {
                _authGeneration &+= 1
            }
            _currentToken = token
            _currentUserId = token?.userId
            guard notifyTokenWaiters else { return ([:], []) }
            let waiters = _tokenWaiters
            _tokenWaiters = [:]
            let timers = Array(_tokenWaiterTimers.values)
            _tokenWaiterTimers.removeAll()
            return (waiters, timers)
        }

        waiterTimers.forEach { $0.cancel() }
        waiters.forEach { waiter in
            if let token = token {
                waiter.value(.success(token))
            } else {
                waiter.value(.failure(ClientError.MissingToken()))
            }
        }
    }

    private func scheduleTokenFetch(isRetry: Bool, userInfo: UserInfo?, tokenProvider: @escaping TokenProvider, completion: @escaping @Sendable (Error?) -> Void) {
        let interval: TimeInterval? = tokenQueue.sync(flags: .barrier) {
            guard !_isGettingToken || isRetry else {
                _tokenRequestCompletions.append(completion)
                return nil
            }
            return _tokenExpirationRetryStrategy.getDelayAfterTheFailure()
        }
        guard let interval else { return }

        tokenProviderTimer = timerType.schedule(
            timeInterval: interval,
            queue: .main
        ) { [weak self] in
            log.debug("Firing timer for a new token request", subsystems: .authentication)
            self?.getToken(isRetry: isRetry, userInfo: userInfo, tokenProvider: tokenProvider, completion: completion)
        }
    }

    private func getToken(isRetry: Bool, userInfo: UserInfo?, tokenProvider: @escaping TokenProvider, completion: @escaping @Sendable (Error?) -> Void) {
        let onCompletion: @Sendable (Error?) -> Void = { [weak self] error in
            if let error = error {
                log.error("Error when getting token: \(error)", subsystems: .authentication)
            } else {
                log.debug("Successfully retrieved token", subsystems: .authentication)
            }
            self?.completeTokenCompletions(error: error)
        }

        enum TokenFetchAction {
            case alreadyInFlight
            case tooManyFailures
            case fetch
        }

        let action: TokenFetchAction = tokenQueue.sync(flags: .barrier) {
            _tokenRequestCompletions.append(completion)
            guard !_isGettingToken || isRetry else {
                return .alreadyInFlight
            }
            _isGettingToken = true
            guard _consecutiveRefreshFailures < Constants.maximumTokenRefreshAttempts else {
                return .tooManyFailures
            }
            return .fetch
        }

        switch action {
        case .alreadyInFlight:
            log.debug("Trying to get a token while already getting one", subsystems: .authentication)
            return
        case .tooManyFailures:
            syncTokenFetchMode()
            onCompletion(ClientError.TooManyFailedTokenRefreshAttempts())
            return
        case .fetch:
            syncTokenFetchMode()
        }

        let onTokenReceived: @Sendable (Token) -> Void = { [weak self, weak connectionRepository] token in
            self?.isGettingToken = false
            self?.prepareEnvironment(userInfo: userInfo, newToken: token)
            // We manually change the `connectionStatus` for passive client
            // to `disconnected` when environment was prepared correctly
            // (e.g. current user session is successfully restored).
            connectionRepository?.forceConnectionStatusForInactiveModeIfNeeded()
            connectionRepository?.connect(completion: onCompletion)
        }

        let retryFetchIfPossible: @Sendable (Error?) -> Void = { [weak self] error in
            guard let self = self else { return }
            let failures: Int = self.tokenQueue.sync(flags: .barrier) {
                self._consecutiveRefreshFailures += 1
                return self._consecutiveRefreshFailures
            }
            guard failures < Constants.maximumTokenRefreshAttempts else {
                onCompletion(error ?? ClientError.TooManyFailedTokenRefreshAttempts())
                return
            }

            // We don't need to pass the completion again, as it is already present in `tokenRequestCompletions`
            self.scheduleTokenFetch(isRetry: true, userInfo: userInfo, tokenProvider: tokenProvider, completion: { _ in })
        }

        log.debug("Requesting a new token", subsystems: .authentication)
        tokenProvider { [weak self] result in
            switch result {
            case let .success(newToken):
                onTokenReceived(newToken)
                self?.tokenQueue.sync(flags: .barrier) {
                    self?._tokenExpirationRetryStrategy.resetConsecutiveFailures()
                }
            case let .failure(error):
                log.info("Failed fetching token with error: \(error)")
                retryFetchIfPossible(error)
            }
        }
    }

    private func fetchGuestToken(
        userInfo: UserInfo,
        completion: @escaping @Sendable (Result<Token, Error>) -> Void
    ) {
        let endpoint: Endpoint<CreateGuestResponse> = .createGuest(
            createGuestRequest: CreateGuestRequest(
                user: UserRequest(
                    custom: userInfo.extraData.isEmpty ? nil : userInfo.extraData,
                    id: userInfo.id,
                    image: userInfo.imageURL?.absoluteString,
                    name: userInfo.name
                )
            )
        )

        /// We need to ensure that the request to fetch the userToken will be executed. As APIClient's
        /// operationQueue may be suspended (due to the getToken operation) we are firing an
        /// unmanagedRequest/Operation that will be added on the `OperationQueue.main`
        apiClient.unmanagedRequest(endpoint: endpoint) {
            switch $0 {
            case let .success(response):
                do {
                    completion(.success(try response.validatedToken()))
                } catch {
                    log.error(error)
                    completion(.failure(error))
                }
            case let .failure(error):
                log.error(error)
                completion(.failure(error))
            }
        }
    }
}

extension ClientError {
    public final class TooManyFailedTokenRefreshAttempts: ClientError, @unchecked Sendable {
        override public var localizedDescription: String {
            """
                Token fetch has failed more than 10 times.
                Please make sure that your `tokenProvider` is correctly functioning.
            """
        }
    }
}

private extension UserId {
    var isGuest: Bool {
        hasPrefix(UserRole.guest.rawValue)
    }
}

extension CreateGuestResponse {
    /// The access token of the guest user, verified to belong to the returned user.
    func validatedToken() throws -> Token {
        let token = try Token(rawValue: accessToken)
        guard token.userId == user.id else {
            throw ClientError.InvalidToken("Token has different user_id")
        }
        return token
    }
}
