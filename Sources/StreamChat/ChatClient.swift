//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Combine
import CoreData
import Foundation

/// The root object representing a Stream Chat.
///
/// Typically, an app contains just one instance of `ChatClient`. However, it's possible to have multiple instances if your use
/// case requires it (i.e. more than one window with different workspaces in a Slack-like app).
///
/// - Important: When using multiple instances of `ChatClient` at the same time, it is required to use a different ``ChatClientConfig/localStorageFolderURL`` for each instance. For example, adding an additional path component to the default URL.
public class ChatClient: @unchecked Sendable {
    /// The `UserId` of the currently logged in user.
    public var currentUserId: UserId? {
        authenticationRepository.currentUserId
    }

    /// The token of the current user.
    var currentToken: Token? {
        authenticationRepository.currentToken
    }

    /// The app configuration settings. It is automatically fetched when `connectUser` is called.
    /// Can be manually refetched by calling `loadAppSettings()`.
    public private(set) var appSettings: AppSettings?

    /// The current connection status of the client.
    ///
    /// To observe changes in the connection status, create an instance of `ChatConnectionController`, and use it to receive
    /// callbacks when the connection status changes.
    ///
    public var connectionStatus: ConnectionStatus {
        connectionRepository.connectionStatus
    }

    /// The config object of the `ChatClient` instance.
    ///
    /// This value can't be mutated and can only be set when initializing a new `ChatClient` instance.
    ///
    public let config: ChatClientConfig

    /// A `Worker` represents a single atomic piece of functionality.
    ///
    /// `ChatClient` initializes a set of background workers that keep observing the current state of the system and perform
    /// work if needed (i.e. when a new message pending sent appears in the database, a worker tries to send it.)
    private(set) var backgroundWorkers: [Worker] = []

    /// Background worker that takes care about client connection recovery when the Internet comes back OR app transitions from background to foreground.
    private(set) var connectionRecoveryHandler: ConnectionRecoveryHandler?

    /// The notification center used to send and receive notifications about incoming events.
    private(set) var eventNotificationCenter: PersistentEventNotificationCenter

    /// The registry that contains all the attachment payloads associated with their attachment types.
    /// For the meantime this is a static property to avoid breaking changes. On v5, this can be changed.
    private(set) nonisolated(unsafe) static var attachmentTypesRegistry: [AttachmentType: AttachmentPayload.Type] = [
        .image: ImageAttachmentPayload.self,
        .video: VideoAttachmentPayload.self,
        .audio: AudioAttachmentPayload.self,
        .file: FileAttachmentPayload.self,
        .voiceRecording: VoiceRecordingAttachmentPayload.self
    ]

    let connectionRepository: ConnectionRepository

    let authenticationRepository: AuthenticationRepository

    let messageRepository: MessageRepository

    let offlineRequestsRepository: OfflineRequestsRepository

    let syncRepository: SyncRepository

    let channelRepository: ChannelRepository
    
    let pollsRepository: PollsRepository

    /// Tracker for managing channel delivery status and throttling
    let channelDeliveryTracker: ChannelDeliveryTracker

    let channelListDeliveryMarker: ChannelListDeliveryMarker

    /// Repository for handling draft messages
    lazy var draftMessagesRepository: DraftMessagesRepository = {
        environment.draftMessagesRepositoryBuilder(databaseContainer, apiClient)
    }()
    
    /// Repository for handling message reminders
    lazy var remindersRepository: RemindersRepository = {
        environment.remindersRepositoryBuilder(databaseContainer, apiClient)
    }()

    /// Repository for handling scheduled messages.
    lazy var scheduledMessagesRepository: ScheduledMessagesRepository = {
        ScheduledMessagesRepository(database: databaseContainer, apiClient: apiClient)
    }()

    /// Repository for handling user groups.
    lazy var userGroupsRepository: UserGroupsRepository = {
        environment.userGroupsRepositoryBuilder(databaseContainer, apiClient)
    }()

    /// Repository for searching roles.
    lazy var rolesRepository: RolesRepository = {
        environment.rolesRepositoryBuilder(apiClient)
    }()

    lazy var unifiedSearchRepository: UnifiedSearchRepository = {
        environment.unifiedSearchRepositoryBuilder(apiClient)
    }()

    let channelListUpdater: ChannelListUpdater

    /// Handler for watching channels and preventing duplicate watch requests.
    ///
    /// If a channel is created and belongs to multiple queries at the same time,
    /// we want to make sure we only watch it one time, not for every query it belongs.
    let channelWatcherHandler: ChannelWatcherHandling

    func makeMessagesPaginationStateHandler() -> MessagesPaginationStateHandling {
        MessagesPaginationStateHandler()
    }

    /// The `APIClient` instance `Client` uses to communicate with Stream REST API.
    let apiClient: APIClient

    /// The `WebSocketClient` instance `Client` uses to communicate with Stream WS servers.
    let webSocketClient: WebSocketClient?
    let webSocketEncoder: RequestEncoder?

    /// The `DatabaseContainer` instance `Client` uses to store and cache data.
    let databaseContainer: DatabaseContainer

    /// The component responsible to timeout the user connection if it takes more time than the `ChatClientConfig.reconnectionTimeout`.
    var reconnectionTimeoutHandler: StreamTimer?

    /// The environment object containing all dependencies of this `Client` instance.
    private let environment: Environment
    
    static let activeLocalStorageURLs = AllocatedUnfairLock(Set<URL>())

    /// The default configuration of URLSession to be used for both the `APIClient` and `WebSocketClient`. It contains all
    /// required header auth parameters to make a successful request.
    private var urlSessionConfiguration: URLSessionConfiguration

    /// Creates a new instance of `ChatClient`.
    /// - Parameter config: The config object for the `Client`. See `ChatClientConfig` for all configuration options.
    public convenience init(
        config: ChatClientConfig
    ) {
        var environment = Environment()

        if !config.isClientInActiveMode {
            environment.webSocketClientBuilder = nil
        }

        self.init(
            config: config,
            environment: environment,
            factory: .init(config: config, environment: environment)
        )
    }

    /// Creates a new instance `ChatClient`.
    ///
    /// - Parameters:
    ///   - config: The config object for the `ChatClient`.
    ///   - environment: An object with all external dependencies the new `ChatClient` instance should use.
    ///   - factory: A factory component to help creating all `ChatClient` dependencies.
    init(
        config: ChatClientConfig,
        environment: Environment,
        factory: ChatClientFactory
    ) {
        self.config = config
        self.environment = environment
        
        urlSessionConfiguration = factory.makeUrlSessionConfiguration()
        var apiClientEncoder = factory.makeApiClientRequestEncoder()
        var webSocketEncoder = factory.makeWebSocketRequestEncoder()
        let databaseContainer = factory.makeDatabaseContainer()
        let apiClient = factory.makeApiClient(
            encoder: apiClientEncoder,
            urlSessionConfiguration: urlSessionConfiguration
        )
        let currentUserUpdater = environment.currentUserUpdaterBuilder(
            databaseContainer,
            apiClient
        )
        let channelDeliveryTracker = environment.channelDeliveryTrackerBuilder(
            currentUserUpdater
        )
        let eventNotificationCenter = factory.makeEventNotificationCenter(
            databaseContainer: databaseContainer,
            currentUserId: {
                nil
            },
            currentUserUpdater: currentUserUpdater,
            channelDeliveryTracker: channelDeliveryTracker
        )
        let messageRepository = environment.messageRepositoryBuilder(
            databaseContainer,
            apiClient
        )
        let offlineRequestsRepository = environment.offlineRequestsRepositoryBuilder(
            messageRepository,
            databaseContainer,
            apiClient,
            config.queuedActionsMaxHoursThreshold
        )
        let channelListUpdater = environment.channelListUpdaterBuilder(
            databaseContainer,
            apiClient
        )
        let syncRepository = environment.syncRepositoryBuilder(
            config,
            offlineRequestsRepository,
            eventNotificationCenter,
            databaseContainer,
            apiClient,
            channelListUpdater
        )
        let webSocketClient = factory.makeWebSocketClient(
            urlSessionConfiguration: urlSessionConfiguration,
            eventNotificationCenter: eventNotificationCenter
        )
        let connectionRepository = environment.connectionRepositoryBuilder(
            config.isClientInActiveMode,
            config.webSocketEventProtocol,
            syncRepository,
            webSocketEncoder,
            webSocketClient,
            apiClient,
            environment.timerType
        )
        let authRepository = environment.authenticationRepositoryBuilder(
            apiClient,
            databaseContainer,
            connectionRepository,
            environment.tokenExpirationRetryStrategy,
            environment.timerType
        )

        self.channelListUpdater = channelListUpdater
        self.databaseContainer = databaseContainer
        self.apiClient = apiClient
        self.webSocketClient = webSocketClient
        self.webSocketEncoder = webSocketEncoder
        self.eventNotificationCenter = eventNotificationCenter
        self.offlineRequestsRepository = offlineRequestsRepository
        self.connectionRepository = connectionRepository
        self.messageRepository = messageRepository
        self.syncRepository = syncRepository
        authenticationRepository = authRepository
        channelRepository = environment.channelRepositoryBuilder(
            databaseContainer,
            apiClient
        )
        pollsRepository = environment.pollsRepositoryBuilder(databaseContainer, apiClient)
        self.channelDeliveryTracker = channelDeliveryTracker
        channelListDeliveryMarker = ChannelListDeliveryMarker(
            database: databaseContainer,
            currentUserUpdater: currentUserUpdater
        )
        channelWatcherHandler = ChannelWatcherHandler(
            channelListUpdater: channelListUpdater
        )

        authRepository.delegate = self
        apiClientEncoder.connectionDetailsProviderDelegate = self
        webSocketEncoder.connectionDetailsProviderDelegate = self
        webSocketClient?.connectionStateDelegate = self

        setupTokenRefresher()
        setupOfflineRequestQueue()
        setupConnectionRecoveryHandler(with: environment)
        validateIntegrity()

        let interceptor = config.sendMessageInterceptorFactory?.makeSendMessageInterceptor(client: self)
        messageRepository.setInterceptor(interceptor)

        reconnectionTimeoutHandler = environment.reconnectionHandlerBuilder(config)
        reconnectionTimeoutHandler?.onChange = { [weak self] in
            self?.timeout()
        }
    }

    deinit {
        Self.activeLocalStorageURLs.withLock { $0.subtract(databaseContainer.persistentStoreDescriptions.compactMap(\.url)) }
        completeConnectionIdWaiters(connectionId: nil)
        completeTokenWaiters(token: nil)
        reconnectionTimeoutHandler?.stop()
    }

    func setupTokenRefresher() {
        apiClient.tokenRefresher = { [weak self] completion in
            self?.refreshToken { _ in
                completion()
            }
        }
    }

    func setupOfflineRequestQueue() {
        apiClient.queueOfflineRequest = { [weak self] endpoint in
            self?.syncRepository.queueOfflineRequest(endpoint: endpoint)
        }
    }

    func setupConnectionRecoveryHandler(with environment: Environment) {
        guard let webSocketClient = webSocketClient else {
            return
        }

        connectionRecoveryHandler = nil
        connectionRecoveryHandler = environment.connectionRecoveryHandlerBuilder(
            webSocketClient,
            eventNotificationCenter,
            environment.backgroundTaskSchedulerBuilder(),
            environment.internetConnection(eventNotificationCenter, environment.internetMonitor),
            config.staysConnectedInBackground
        )
    }
    
    private func validateIntegrity() {
        Self.activeLocalStorageURLs.withLock { urls in
            let existingCount = urls.count
            urls.formUnion(databaseContainer.persistentStoreDescriptions.compactMap(\.url).filter { $0.path != "/dev/null" })
            guard existingCount == urls.count, !urls.isEmpty else { return }
            log.error(
                """
                There are multiple ChatClient instances using the same `ChatClientConfig.localStorageFolderURL` - this is disallowed.
                Either create a shared instance or make sure the previous instance of `ChatClient` is deallocated.
                """
            )
        }
    }

    /// Register a custom attachment payload.
    ///
    /// Example:
    /// ```
    /// registerAttachment(CustomAttachmentPayload.self)
    /// ```
    ///
    /// - Parameter payloadType: The payload type of the attachment.
    public func registerAttachment<Payload: AttachmentPayload>(_ payloadType: Payload.Type) {
        Self.attachmentTypesRegistry[Payload.type] = payloadType
    }

    // MARK: - Connecting to the Client
    
    /// Connects the client with the given user.
    ///
    /// - Parameters:
    ///   - userInfo: The user info passed to `connect` endpoint.
    ///   - tokenProvider: The closure used to retrieve a token. Token provider will be used to establish the initial connection and also to obtain the new token when the previous one expires.
    ///   - completion: The completion that will be called once the **first** user session for the given token is setup.
    ///
    /// - Note: Connect endpoint uses an upsert mechanism. If the user does not exist, it will be created with the given `userInfo`. If user already exists, it will get updated with non-nil fields from the `userInfo`.
    public func connectUser(
        userInfo: UserInfo,
        tokenProvider: @escaping TokenProvider,
        completion: (@MainActor (Error?) -> Void)? = nil
    ) {
        reconnectionTimeoutHandler?.start()
        connectionRecoveryHandler?.start()
        connectionRepository.initialize()

        authenticationRepository.connectUser(
            userInfo: userInfo,
            tokenProvider: tokenProvider,
            completion: { error in
                StreamConcurrency.onMain { completion?(error) }
            }
        )

        // Whenever the user is connected, we trigger an app settings configuration refetch.
        loadAppSettings()
    }
    
    /// Connects the client with the given user.
    ///
    /// - Parameters:
    ///   - userInfo: The user info passed to `connect` endpoint.
    ///   - tokenProvider: The closure used to retrieve a token. Token provider will be used to establish the initial connection and also to obtain the new token when the previous one expires.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: A type representing the connected user and its state.
    @discardableResult public func connectUser(
        userInfo: UserInfo,
        tokenProvider: @escaping TokenProvider
    ) async throws -> ConnectedUser {
        try await withCheckedThrowingContinuation { continuation in
            connectUser(userInfo: userInfo, tokenProvider: tokenProvider) { error in
                continuation.resume(with: error)
            }
        }
        return try await retrieveConnectedUser()
    }

    /// Connects the client with the given user.
    ///
    /// - Parameters:
    ///   - userInfo: User info that is passed to the `connect` endpoint for user creation
    ///   - token: Authorization token for the user.
    ///   - completion: The completion that will be called once the **first** user session for the given token is setup.
    ///
    /// - Note: Connect endpoint uses an upsert mechanism. If the user does not exist, it will be created with the given `userInfo`. If user already exists, it will get updated with non-nil fields from the `userInfo`.
    ///
    /// - Important: This method can only be used when `token` does not expire. If the token expires, the `connect` API with token provider has to be used.
    public func connectUser(
        userInfo: UserInfo,
        token: Token,
        completion: (@MainActor (Error?) -> Void)? = nil
    ) {
        guard token.expiration == nil else {
            let error = ClientError.MissingTokenProvider()
            log.error(error.localizedDescription, subsystems: .authentication)
            StreamConcurrency.onMain {
                completion?(error)
            }
            return
        }

        connectUser(
            userInfo: userInfo,
            tokenProvider: { $0(.success(token)) },
            completion: completion
        )
    }
    
    /// Connects the client with the given user.
    ///
    /// - Note: Connect endpoint uses an upsert mechanism. If the user does not exist, it will be created with the given `userInfo`. If user already exists, it will get updated with non-nil fields from the `userInfo`.
    /// - Important: This method can only be used when `token` does not expire. If the token expires, the `connect` API with token provider has to be used.
    ///
    /// - Parameters:
    ///   - userInfo: User info that is passed to the `connect` endpoint for user creation
    ///   - token: Authorization token for the user.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: A type representing the connected user and its state.
    @discardableResult public func connectUser(
        userInfo: UserInfo,
        token: Token
    ) async throws -> ConnectedUser {
        try await withCheckedThrowingContinuation { continuation in
            connectUser(userInfo: userInfo, token: token) { error in
                continuation.resume(with: error)
            }
        }
        return try await retrieveConnectedUser()
    }

    /// Connects a guest user.
    /// - Parameters:
    ///   - userInfo: User info that is passed to the `connect` endpoint for user creation
    ///   - extraData: Extra data for user that is passed to the `connect` endpoint for user creation.
    ///   - completion: The completion that will be called once the **first** user session for the given token is setup.
    public func connectGuestUser(
        userInfo: UserInfo,
        completion: (@MainActor (Error?) -> Void)? = nil
    ) {
        connectionRepository.initialize()
        connectionRecoveryHandler?.start()
        reconnectionTimeoutHandler?.start()
        authenticationRepository.connectGuestUser(userInfo: userInfo, completion: { error in
            StreamConcurrency.onMain {
                completion?(error)
            }
        })
    }
    
    /// Connects a guest user.
    ///
    /// - Parameters:
    ///   - userInfo: User info that is passed to the `connect` endpoint for user creation
    ///   - extraData: Extra data for user that is passed to the `connect` endpoint for user creation.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: A type representing the connected user and its state.
    @discardableResult public func connectGuestUser(userInfo: UserInfo) async throws -> ConnectedUser {
        try await withCheckedThrowingContinuation { continuation in
            connectGuestUser(userInfo: userInfo) { error in
                continuation.resume(with: error)
            }
        }
        return try await retrieveConnectedUser()
    }

    /// Connects an anonymous user
    /// - Parameter completion: The completion that will be called once the **first** user session for the given token is setup.
    public func connectAnonymousUser(completion: (@MainActor (Error?) -> Void)? = nil) {
        connectionRepository.initialize()
        reconnectionTimeoutHandler?.start()
        connectionRecoveryHandler?.start()
        authenticationRepository.connectAnonymousUser(
            completion: { error in
                StreamConcurrency.onMain {
                    completion?(error)
                }
            }
        )
    }
    
    /// Connects an anonymous user.
    ///
    /// - Throws: An error while communicating with the Stream API.
    /// - Returns: A type representing the connected user and its state.
    @discardableResult public func connectAnonymousUser() async throws -> ConnectedUser {
        try await withCheckedThrowingContinuation { continuation in
            connectAnonymousUser { error in
                continuation.resume(with: error)
            }
        }
        return try await retrieveConnectedUser()
    }
    
    /// Sets the user token to the client, this method is only needed to perform API calls
    /// without connecting as a user.
    /// You should only use this in special cases like a notification service or other background process
    public func setToken(token: Token) {
        authenticationRepository.setToken(token: token, completeTokenWaiters: true)
    }

    /// Disconnects the chat client from the chat servers. No further updates from the servers
    /// are received.
    public func disconnect(completion: @escaping @MainActor () -> Void) {
        connectionRepository.disconnect(source: .userInitiated) {
            log.info("The `ChatClient` has been disconnected.", subsystems: .webSocket)
            StreamConcurrency.onMain {
                completion()
            }
        }
        authenticationRepository.clearTokenProvider()
        authenticationRepository.reset()
    }

    /// Disconnects the chat client from the chat servers. No further updates from the servers
    /// are received.
    public func disconnect() async {
        await withCheckedContinuation { continuation in
            disconnect {
                continuation.resume()
            }
        }
    }

    /// Disconnects the chat client from the chat servers and removes all the local data related.
    /// - Parameters:
    ///  - removeDevice: If `true`, it removes the current device from the user's registered devices automatically.
    ///  By default it is enabled.
    public func logout(
        removeDevice: Bool = true,
        completion: @escaping @MainActor () -> Void
    ) {
        let currentUserController = currentUserController()
        if removeDevice, let currentUserDevice = currentUserController.currentUser?.currentDevice {
            currentUserController.removeDevice(id: currentUserDevice.id) { [weak self] error in
                if let error {
                    log.error(error)
                }
                self?.authenticationRepository.logOutUser()
            }
        } else {
            authenticationRepository.logOutUser()
        }

        // Clear current user id instantly even if pending removing device.
        authenticationRepository.clearCurrentUserId()

        // Stop tracking active components
        syncRepository.removeAllTracked()

        let group = DispatchGroup()
        group.enter()
        disconnect {
            group.leave()
        }

        group.enter()
        databaseContainer.removeAllData { error in
            if let error = error {
                log.error("Logging out current user failed with error \(error)", subsystems: .authentication)
            } else {
                log.debug("Logging out current user successfully.", subsystems: .authentication)
            }
            group.leave()
        }

        group.notify(queue: .main) {
            StreamConcurrency.onMain {
                completion()
            }
        }
    }
    
    /// Disconnects the chat client form the chat servers and removes all the local data related.
    public func logout() async {
        await withCheckedContinuation { continuation in
            logout {
                continuation.resume()
            }
        }
    }
    
    // MARK: - Listening for Client Events
    
    /// Subscribes to web-socket events of the specified event type.
    ///
    /// - Note: The handler is always called on the main thread.
    ///
    /// An example of observing connection status changes:
    /// ```swift
    /// client.subscribe(toEvent: ConnectionStatusUpdated.self) { connectionEvent in
    ///     switch connectionEvent.connectionStatus {
    ///         case .connected:
    ///           …
    ///     }
    /// }
    /// ```
    ///
    /// - SeeAlso: ``Chat.subscribe(toEvent:handler:)`` for subscribing to channel specific events.
    ///
    /// - Parameters:
    ///   - event: The event type to subscribe to (e.g. ``ConnectionStatusUpdated``).
    ///   - handler: The handler closure which is called when the event happens.
    ///
    /// - Returns: A cancellable instance, which you use when you end the subscription. Deallocation of the result will tear down the subscription stream.
    public func subscribe<E>(toEvent event: E.Type, handler: @escaping (E) -> Void) -> AnyCancellable where E: Event {
        eventNotificationCenter.subscribe(to: E.self, handler: handler)
    }

    /// Subscribes to all the web-socket events.
    ///
    /// - SeeAlso: ``Chat.subscribe(handler:)`` for subscribing to channel specific events.
    ///
    /// - Parameter handler: The handler closure which is called when the event happens.
    ///
    /// - Returns: A cancellable instance, which you use when you end the subscription. Deallocation of the result will tear down the subscription stream.
    public func subscribe(_ handler: @escaping (Event) -> Void) -> AnyCancellable {
        eventNotificationCenter.subscribe(handler: handler)
    }
    
    // MARK: - App Settings

    /// Fetches the app settings and updates the ``ChatClient/appSettings``.
    /// - Parameter completion: The completion block once the app settings has finished fetching.
    public func loadAppSettings(
        completion: (@Sendable (Result<AppSettings, Error>) -> Void)? = nil
    ) {
        apiClient.request(endpoint: .getApp()) { [weak self] result in
            switch result {
            case let .success(payload):
                let appSettings = payload.app
                self?.appSettings = appSettings
                try? self?.backgroundWorker(of: AttachmentQueueUploader.self)
                    .setAppSettings(appSettings)
                completion?(.success(appSettings))
            case let .failure(error):
                completion?(.failure(error))
            }
        }
    }
    
    /// Fetches the app settings and updates the ``ChatClient/appSettings``.
    ///
    /// - Returns: The latest state of app settings.
    public func loadAppSettings() async throws -> AppSettings {
        try await withCheckedThrowingContinuation { continuation in
            loadAppSettings { continuation.resume(with: $0) }
        }
    }
    
    // MARK: - Grouped Channels

    /// Fetches the first page of channels for the requested groups in a single request.
    ///
    /// To observe and paginate a group's channels, create a ``ChannelList`` for its
    /// ``ChannelGroup/groupKey`` via ``ChatClient/makeChannelList(with:)-(String)`` and read
    /// ``ChannelListState/channels``.
    ///
    /// Marks the latest message of the returned channels as delivered when delivery receipts apply.
    ///
    /// - Parameters:
    ///   - groups: The group keys to fetch.
    ///   - limit: The number of channels to return per group. `nil` uses the backend default.
    ///   - presence: When `true`, includes presence info and streams presence updates over the WebSocket.
    ///   - watch: When `true`, subscribes to WebSocket events for the returned channels.
    ///
    /// - Returns: The fetched ``ChannelGroup`` values.
    /// - Throws: An error while communicating with the Stream API.
    @discardableResult public func queryGroupedChannels(
        groups: [String],
        limit: Int? = nil,
        presence: Bool = false,
        watch: Bool = true
    ) async throws -> [ChannelGroup] {
        let groupRequests: [String: GroupedChannelsGroupRequest]? = groups.isEmpty ? nil : groups.reduce(into: [:]) { result, key in
            result[key] = GroupedChannelsGroupRequest(limit: limit, next: nil)
        }
        let channelGroups = try await channelListUpdater.queryGroupedChannels(
            groups: groupRequests,
            limit: groupRequests == nil ? limit : nil,
            watch: watch,
            presence: presence
        )
        await channelListDeliveryMarker.markLatestMessagesAsDelivered(in: channelGroups.flatMap(\.channels))
        return channelGroups
    }

    /// Fetches the first page of channels for the groups in the query in a single request.
    ///
    /// A group's filter and the query's sort are reused when its channels are paginated and refreshed.
    ///
    /// Marks the latest message of the returned channels as delivered when delivery receipts apply.
    ///
    /// - Parameter query: The query describing the groups, their filters, the sort and the limit.
    /// - Returns: The fetched ``ChannelGroup`` values.
    /// - Throws: An error while communicating with the Stream API.
    @discardableResult public func queryGroupedChannels(with query: GroupedChannelsQuery) async throws -> [ChannelGroup] {
        let channelGroups = try await channelListUpdater.queryGroupedChannels(
            groups: query.groupRequests,
            limit: query.limit,
            sort: query.sortRequests,
            watch: query.watch,
            presence: query.presence
        )
        await channelListDeliveryMarker.markLatestMessagesAsDelivered(in: channelGroups.flatMap(\.channels))
        return channelGroups
    }
    
    // MARK: - Polls

    /// Fetches a page of the polls that match the query.
    ///
    /// The returned polls aren't stored or updated when they change, and their ``Poll/ownVotes`` is empty.
    /// Use ``PollController`` to observe a poll and the votes of the current user.
    ///
    /// - Parameter query: The query with the filter, the sort and the pagination.
    /// - Returns: The matching polls and the cursor of the next page.
    /// - Throws: An error while communicating with the Stream API.
    public func queryPolls(with query: PollListQuery) async throws -> PollPage {
        try await pollsRepository.queryPolls(query)
    }

    // MARK: - Upload attachments
    
    /// Uploads an attachment to the specified CDN.
    /// Uploads a file from a local URL to the CDN.
    ///
    /// - Parameters:
    ///  - localUrl: The local file URL to be uploaded.
    ///  - progress: A closure that broadcasts upload progress (0.0 to 1.0).
    ///  - completion: Called when the upload completes with the uploaded file information.
    public func uploadAttachment(
        localUrl: URL,
        progress: (@Sendable (Double) -> Void)?,
        completion: @escaping @Sendable (Result<UploadedFile, Error>) -> Void
    ) {
        apiClient.cdnStorage.uploadAttachment(
            localUrl: localUrl,
            options: .init(progress: progress),
            completion: completion
        )
    }

    /// Deletes the attachment from the CDN, given the remote URL.
    /// - Parameters:
    ///   - remoteUrl: The remote url of the attachment.
    ///   - completion: Returns an error in case the delete operation fails.
    public func deleteAttachment(
        remoteUrl: URL,
        completion: @escaping @Sendable (Error?) -> Void
    ) {
        apiClient.cdnStorage.deleteAttachment(
            remoteUrl: remoteUrl,
            options: .init(),
            completion: completion
        )
    }

    // MARK: - Internal

    func createBackgroundWorkers() {
        guard config.isClientInActiveMode else { return }

        // All production workers
        backgroundWorkers = [
            MessageSender(
                messageRepository: messageRepository,
                eventsNotificationCenter: eventNotificationCenter,
                database: databaseContainer,
                apiClient: apiClient
            ),
            MessageEditor(messageRepository: messageRepository, database: databaseContainer, apiClient: apiClient),
            MessageScheduler(
                scheduledMessagesRepository: scheduledMessagesRepository,
                eventNotificationCenter: eventNotificationCenter,
                database: databaseContainer,
                apiClient: apiClient
            ),
            AttachmentQueueUploader(
                database: databaseContainer,
                apiClient: apiClient,
                attachmentPostProcessor: config.uploadedAttachmentPostProcessor
            ),
            ActiveLiveLocationsEndTimeTracker(
                database: databaseContainer,
                apiClient: apiClient
            )
        ]
        try? backgroundWorker(of: AttachmentQueueUploader.self)
            .setAppSettings(appSettings)
    }

    func completeConnectionIdWaiters(connectionId: String?) {
        connectionRepository.completeConnectionIdWaiters(connectionId: connectionId)
    }

    func completeTokenWaiters(token: Token?) {
        authenticationRepository.completeTokenWaiters(token: token)
    }

    /// Starts the process to  refresh the token
    /// - Parameter completion: A block to be executed when the process is completed. Contains an error if something went wrong
    private func refreshToken(completion: (@Sendable (Error?) -> Void)?) {
        authenticationRepository.refreshToken {
            completion?($0)
        }
    }

    private func timeout() {
        completeConnectionIdWaiters(connectionId: nil)
        authenticationRepository.completeTokenCompletions(error: ClientError.ReconnectionTimeout())
        completeTokenWaiters(token: nil)
        authenticationRepository.reset()
        let webSocketConnectionState = webSocketClient?.connectionState ?? .initialized
        connectionRepository.disconnect(source: .timeout(from: webSocketConnectionState)) {}
    }
}

extension ChatClient: AuthenticationRepositoryDelegate {
    func logOutUser(completion: @escaping @MainActor () -> Void) {
        logout(removeDevice: false, completion: completion)
    }

    func didFinishSettingUpAuthenticationEnvironment(for state: EnvironmentState) {
        switch state {
        case .firstConnection, .newUser:
            createBackgroundWorkers()
        case .newToken:
            if backgroundWorkers.isEmpty {
                createBackgroundWorkers()
            }
        }
    }
}

extension ChatClient: ConnectionStateDelegate {
    public func webSocketClient(_ client: WebSocketClient, didUpdateConnectionState state: WebSocketConnectionState) {
        connectionRepository.handleConnectionUpdate(
            state: state,
            onExpiredToken: { [weak self] in
                self?.refreshToken(completion: nil)
            }
        )
        connectionRecoveryHandler?.webSocketClient(client, didUpdateConnectionState: state)
        try? backgroundWorker(of: MessageSender.self).didUpdateConnectionState(state)
        try? backgroundWorker(of: MessageScheduler.self).didUpdateConnectionState(state)

        switch state {
        case .connecting:
            if reconnectionTimeoutHandler?.isRunning == false {
                reconnectionTimeoutHandler?.start()
            }
        case .connected:
            reconnectionTimeoutHandler?.stop()
        default:
            break
        }
    }
}

/// `Client` provides connection details for the `RequestEncoder`s it creates.
extension ChatClient: ConnectionDetailsProviderDelegate {
    func provideToken(timeout: TimeInterval = 10, completion: @escaping @Sendable (Result<Token, Error>) -> Void) {
        authenticationRepository.provideToken(timeout: timeout, completion: completion)
    }

    func provideConnectionId(timeout: TimeInterval = 10, completion: @escaping @Sendable (Result<ConnectionId, Error>) -> Void) {
        connectionRepository.provideConnectionId(timeout: timeout, completion: completion)
    }

    @discardableResult
    func provideConnectionId(timeout: TimeInterval = 10) async throws -> ConnectionId {
        try await withCheckedThrowingContinuation { continuation in
            provideConnectionId(timeout: timeout) { result in
                continuation.resume(with: result)
            }
        }
    }
}

extension ChatClient {
    func backgroundWorker<T>(of type: T.Type) throws -> T {
        if let worker = backgroundWorkers.compactMap({ $0 as? T }).first {
            return worker
        }
        if currentUserId == nil {
            throw ClientError.CurrentUserDoesNotExist()
        }
        if !config.isClientInActiveMode {
            throw ClientError.ClientIsNotInActiveMode()
        }
        throw ClientError("Background worker of type \(T.self) is not set up")
    }
}

extension ClientError {
    public final class MissingLocalStorageURL: ClientError, @unchecked Sendable {
        override public var localizedDescription: String { "The URL provided in ChatClientConfig is `nil`." }
    }

    public final class ConnectionNotSuccessful: ClientError, @unchecked Sendable {
        override public var localizedDescription: String {
            """
            Connection to the API has failed.
            You can read more about making a successful connection in our docs:
            https://getstream.io/chat/docs/sdk/ios/uikit/getting-started/
            \n
            API Error: \(String(describing: errorDescription))
            """
        }
    }

    public final class ReconnectionTimeout: ClientError, @unchecked Sendable {
        override public var localizedDescription: String {
            """
            The reconnection process has timed out after surpassing the value from `ChatClientConfig.reconnectionTimeout`.
            """
        }
    }

    public final class MissingToken: ClientError, @unchecked Sendable {}
    final class WaiterTimeout: ClientError, @unchecked Sendable {}

    public final class ClientIsNotInActiveMode: ClientError, @unchecked Sendable {
        override public var localizedDescription: String {
            """
                ChatClient is in connectionless mode, it cannot connect to websocket.
                Please check `ChatClientConfig.isClientInActiveMode` for additional info.
            """
        }
    }

    public final class ConnectionWasNotInitiated: ClientError, @unchecked Sendable {
        override public var localizedDescription: String {
            """
                Before performing any other actions on chat client it's required to connect by using \
                one of the available `connect` methods e.g. `connectUser`.
            """
        }
    }

    public final class ClientHasBeenDeallocated: ClientError, @unchecked Sendable {
        override public var localizedDescription: String {
            "ChatClient has been deallocated, make sure to keep at least one strong reference to it."
        }
    }

    public final class MissingTokenProvider: ClientError, @unchecked Sendable {
        override public var localizedDescription: String {
            """
                Missing token refresh provider to get a new token
                When using expiring tokens you need to provide a way to refresh it by passing `tokenProvider` when \
                calling `ChatClient.connectUser()`.
            """
        }
    }
}
