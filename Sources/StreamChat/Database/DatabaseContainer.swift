//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

@preconcurrency import CoreData
import Foundation

/// Convenience subclass of `NSPersistentContainer` allowing easier setup of the database stack.
class DatabaseContainer: NSPersistentContainer, @unchecked Sendable {
    enum Kind: Equatable {
        /// The database lives only in memory. This option is used typically for anonymous users, when the local
        /// persistence is not enabled, or in tests.
        case inMemory

        /// The database file is stored on the disk and is persisted between application launches.
        case onDisk(databaseFileURL: URL)
    }

    let fetchCache = FetchCache()

    override func newBackgroundContext() -> NSManagedObjectContext {
        let context = super.newBackgroundContext()
        context.mergePolicy = NSMergePolicy.mergeByPropertyObjectTrump
        context.setChatClientConfig(chatClientConfig)
        context.setFetchCache(fetchCache)
        return context
    }

    /// We use `writableContext` for having just one place to save changes
    /// so it’s not possible to have conflicts when saving payloads from various sources.
    /// All writes are happening serially using this context and its `write { }` methods.
    lazy var writableContext: NSManagedObjectContext = {
        let context = newBackgroundContext()
        context.automaticallyMergesChangesFromParent = true
        return context
    }()

    /// The read-only context used for all the background reads and database observers.
    ///
    /// The context is refreshed when a write happens, therefore database observers react to changes
    /// immediately. For example, here the state.messages needs to react before loadMessages finishes.
    /// ```swift
    /// try await chat.loadMessages()
    /// let messages = chat.state.messages
    /// ```
    ///
    /// Updating DTOs from this context will lead to issues.
    /// Use `writableContext` to mutate database entities.
    lazy var backgroundReadOnlyContext: NSManagedObjectContext = {
        let context = newBackgroundContext()
        // Changes are merged manually (synchronously on save) instead of automatically. This keeps the
        // context up to date by the time a write completes, which allows the background observers to
        // serve reads from their in-memory cache without a per-read `performAndWait` while preserving
        // read-your-writes semantics.
        context.automaticallyMergesChangesFromParent = false
        backgroundReadOnlyContextRefreshObservers = [
            context.observeChanges(in: writableContext),
            context.observeChanges(in: viewContext)
        ]
        return context
    }()

    private var backgroundReadOnlyContextRefreshObservers = [NSObjectProtocol]()
    private var loggerNotificationObserver: NSObjectProtocol?

    let chatClientConfig: ChatClientConfig
    private let isAppExtension: Bool

    // The file outlives the process, so the next launch knows that the store needs to be recreated.
    private var corruptionMarkerURL: URL? {
        guard let storeURL = persistentStoreDescriptions.first?.url, storeURL.path != "/dev/null" else { return nil }
        return storeURL.appendingPathExtension("corrupt")
    }

    // Set when the on-disk store could not be loaded and was left untouched, so its data is still on the disk.
    private var skippedStoreMarkerURL: URL?

    private var isMarkedCorrupted: Bool {
        corruptionMarkerURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    static let cachedModels = AllocatedUnfairLock([String: NSManagedObjectModel]())

    /// All `NSManagedObjectContext`s this container owns.
    private(set) lazy var allContext: [NSManagedObjectContext] = [viewContext, backgroundReadOnlyContext, writableContext]

    /// Creates a new `DatabaseContainer` instance.
    ///
    /// The full initialization of the container is asynchronous. Use `completion` to be notified when the container
    /// finishes its initialization.
    ///
    /// - Parameters:
    ///   - kind: The kind of `DatabaseContainer` that should be created.
    ///   - shouldFlushOnStart: Flag indicating that all local data should be deleted on `DatabaseContainer` creation.
    ///   (non-recoverable operation)
    ///   - modelName: The name of the model the container loads.
    ///   - localCachingSettings: The defaults used for model serialization.
    ///
    init(
        kind: Kind,
        modelName: String = "StreamChatModel",
        bundle: Bundle? = .streamChat,
        chatClientConfig: ChatClientConfig,
        isAppExtension: Bool = Bundle.main.isAppExtension
    ) {
        let managedObjectModel: NSManagedObjectModel
        if let cachedModel = Self.cachedModels.withLock({ $0[modelName] }) {
            managedObjectModel = cachedModel
        } else {
            // It's safe to unwrap the following values because this is not settable by users and it's always a programmer error.
            let bundle = bundle ?? Bundle(for: DatabaseContainer.self)
            let modelURL = bundle.url(forResource: modelName, withExtension: "momd")!
            let model = NSManagedObjectModel(contentsOf: modelURL)!
            managedObjectModel = model
            Self.cachedModels.withLock { $0[modelName] = model }
        }

        self.chatClientConfig = chatClientConfig
        self.isAppExtension = isAppExtension

        super.init(name: modelName, managedObjectModel: managedObjectModel)

        setUpPersistentStoreDescription(with: kind)

        let persistentStoreCreatedCompletion: (Error?) -> Void = { [weak self] error in
            if let error = error {
                log.error("Failed to initialize the local storage with error: \(error). Falling back to the in-memory option.")
                self?.skippedStoreMarkerURL = self?.corruptionMarkerURL
                self?.setUpPersistentStoreDescription(with: .inMemory)
                self?.recreatePersistentStore { error in
                    if let error = error {
                        fatalError(
                            "Failed to initialize the in-memory storage with error: \(error). This is a non-recoverable error."
                        )
                    }
                    if chatClientConfig.isClientInActiveMode {
                        self?.resetEphemeralValues()
                    }
                }
                return
            }
            if chatClientConfig.isClientInActiveMode {
                self?.resetEphemeralValues()
            }
        }

        if chatClientConfig.shouldFlushLocalStorageOnStart || (!isAppExtension && isMarkedCorrupted) {
            recreatePersistentStore(completion: persistentStoreCreatedCompletion)
        } else {
            setupPersistentStore(completion: persistentStoreCreatedCompletion)
        }

        viewContext.mergePolicy = NSMergePolicy.mergeByPropertyObjectTrump
        viewContext.automaticallyMergesChangesFromParent = true
        viewContext.setChatClientConfig(chatClientConfig)
        viewContext.setFetchCache(fetchCache)

        fetchCache.clear()

        setupLoggerForDatabaseChanges()
    }

    deinit {
        backgroundReadOnlyContextRefreshObservers.forEach { observer in
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = loggerNotificationObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func setUpPersistentStoreDescription(with kind: Kind) {
        let description = NSPersistentStoreDescription()

        switch kind {
        case .inMemory:
            description.url = URL(fileURLWithPath: "/dev/null")

        case let .onDisk(databaseFileURL):
            description.url = databaseFileURL
        }

        persistentStoreDescriptions = [description]
    }

    /// Use this method to safely mutate the content of the database. This method is asynchronous.
    ///
    /// - Parameter actions: A block that performs the actual mutation.
    func write(_ actions: @escaping @Sendable (DatabaseSession) throws -> Void) {
        write(actions, completion: { _ in })
    }

    // This 👆 overload shouldn't be needed, but when a default parameter for completion 👇 is used,
    // the compiler gets confused and incorrectly evaluates `write { /* changes */ }`.

    /// Use this method to safely mutate the content of the database. This method is asynchronous.
    ///
    /// - Parameters:
    ///   - actions: A block that performs the actual mutation.
    ///   - completion: Called when the changes are saved to the DB. If the changes can't be saved, called with an error.
    func write(_ actions: @escaping @Sendable (DatabaseSession) throws -> Void, completion: @escaping @Sendable (Error?) -> Void) {
        writableContext.perform {
            log.debug("Starting a database session.", subsystems: .database)
            do {
                self.fetchCache.clear()
                try actions(self.writableContext)
                self.fetchCache.clear()

                if self.writableContext.hasChanges {
                    log.debug("Context has changes. Saving.", subsystems: .database)
                    try self.writableContext.save()
                    self.fetchCache.clear()
                } else {
                    log.debug("Context has no changes. Skipping save.", subsystems: .database)
                }

                log.debug("Database session successfully saved.", subsystems: .database)
                completion(nil)
            } catch {
                log.error("Failed to save data to DB. Error: \(error)", subsystems: .database)
                self.handleStoreError(error)
                self.writableContext.reset()
                self.fetchCache.clear()
                completion(error)
            }
        }
    }
    
    func write(_ actions: @escaping @Sendable (DatabaseSession) throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            write(actions) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }
    
    func write<T>(converting actions: @escaping @Sendable (DatabaseSession) throws -> T, completion: @escaping @Sendable (Result<T, Error>) -> Void) where T: Sendable {
        nonisolated(unsafe) var result: T?
        write { session in
            result = try actions(session)
        } completion: { error in
            // Note: actions can pass which returns a value, but underlying write can fail
            if let error {
                completion(.failure(error))
            } else if let result {
                completion(.success(result))
            } else {
                completion(.failure(ClientError.Unknown()))
            }
        }
    }
        
    func read<T>(_ actions: @escaping @Sendable (DatabaseSession) throws -> T, completion: @escaping @Sendable (Result<T, Error>) -> Void) {
        let context = backgroundReadOnlyContext
        context.perform {
            do {
                let changeCounts = context.currentChangeCounts()
                let results = try actions(context)
                if changeCounts != context.currentChangeCounts() {
                    assertionFailure("Context is read only, but actions created changes: (updated=\(context.updatedObjects), inserted=\(context.insertedObjects), deleted=\(context.deletedObjects)")
                }
                completion(.success(results))
            } catch {
                completion(.failure(error))
            }
        }
    }
    
    func read<T>(_ actions: @escaping @Sendable (DatabaseSession) throws -> T) async throws -> T where T: Sendable {
        try await withCheckedThrowingContinuation { continuation in
            read(actions) { result in
                continuation.resume(with: result)
            }
        }
    }
    
    func readAndWait<T>(_ actions: @Sendable (DatabaseSession) throws -> T) throws -> T where T: Sendable {
        let context = backgroundReadOnlyContext
        nonisolated(unsafe) var result: T?
        nonisolated(unsafe) var readError: Error?
        context.performAndWait {
            do {
                result = try actions(context)
            } catch {
                readError = error
            }
        }
        if let result {
            return result
        } else {
            throw readError ?? ClientError.Unknown()
        }
    }

    private func handleStoreError(_ error: Error) {
        guard error.isSQLiteCorruption, let corruptionMarkerURL else { return }
        FileManager.default.createFile(atPath: corruptionMarkerURL.path, contents: nil)
    }

    /// Removes all data from the local storage.
    func removeAllData(completion: (@Sendable (Error?) -> Void)? = nil) {
        // The skipped store can't be cleared now, so the next launch recreates it instead of loading the removed data.
        if !isAppExtension, let skippedStoreMarkerURL,
           !FileManager.default.createFile(atPath: skippedStoreMarkerURL.path, contents: nil) {
            log.error("Failed to mark the skipped store for removal", subsystems: .database)
        }
        let entityNames = managedObjectModel.entities.compactMap(\.name)
        writableContext.perform { [weak self] in
            let requests = entityNames
                .map { NSFetchRequest<NSFetchRequestResult>(entityName: $0) }
                .map { fetchRequest in
                    let batchDelete = NSBatchDeleteRequest(fetchRequest: fetchRequest)
                    batchDelete.resultType = .resultTypeObjectIDs
                    return batchDelete
                }
            var lastEncounteredError: Error?
            var deletedObjectIds = [NSManagedObjectID]()
            for request in requests {
                do {
                    let result = try self?.writableContext.execute(request) as? NSBatchDeleteResult
                    if let objectIds = result?.result as? [NSManagedObjectID] {
                        deletedObjectIds.append(contentsOf: objectIds)
                    }
                } catch {
                    log.error("Batch delete request failed with error \(error)")
                    lastEncounteredError = error
                    self?.handleStoreError(error)
                }
            }
            self?.fetchCache.clear()
            // Main may be waiting for the writer, so the writer must never wait for main.
            if !deletedObjectIds.isEmpty, let writableContext = self?.writableContext, let backgroundReadOnlyContext = self?.backgroundReadOnlyContext {
                log.debug("Merging \(deletedObjectIds.count) deletions to contexts", subsystems: .database)
                // Merging changes triggers DB observers to react to deletions which clears the state
                NSManagedObjectContext.mergeChanges(
                    fromRemoteContextSave: [NSDeletedObjectsKey: deletedObjectIds],
                    into: [writableContext, backgroundReadOnlyContext]
                )
            }
            // Finally reset states of all the contexts after batch delete and deletion propagation.
            if let writableContext = self?.writableContext, let backgroundReadOnlyContext = self?.backgroundReadOnlyContext {
                writableContext.invalidateCurrentUserCache()
                writableContext.reset()
                
                backgroundReadOnlyContext.performAndWait {
                    backgroundReadOnlyContext.invalidateCurrentUserCache()
                    backgroundReadOnlyContext.reset()
                }
                
                let downloadsDirectory = URL.streamAttachmentDownloadsDirectory(
                    baseURL: self?.chatClientConfig.localAttachmentDownloadsFolderURL
                )
                if FileManager.default.fileExists(atPath: downloadsDirectory.path) {
                    do {
                        try FileManager.default.removeItem(at: downloadsDirectory)
                    } catch {
                        log.debug("Failed to remove local downloads", subsystems: .database)
                    }
                }
            }
            guard let viewContext = self?.viewContext else {
                completion?(lastEncounteredError)
                return
            }
            viewContext.perform { [deletedObjectIds, lastEncounteredError] in
                if !deletedObjectIds.isEmpty {
                    NSManagedObjectContext.mergeChanges(
                        fromRemoteContextSave: [NSDeletedObjectsKey: deletedObjectIds],
                        into: [viewContext]
                    )
                }
                viewContext.invalidateCurrentUserCache()
                viewContext.reset()
                completion?(lastEncounteredError)
            }
        }
    }

    /// Set up listener to changes in the writable context and logs the changes.
    private func setupLoggerForDatabaseChanges() {
        loggerNotificationObserver = NotificationCenter.default
            .addObserver(
                forName: Notification.Name.NSManagedObjectContextDidSave,
                object: writableContext,
                queue: nil
            ) { notification in
                let inserted = (notification.userInfo?[NSInsertedObjectsKey] as? Set<NSManagedObject>)?.count ?? 0
                let updated = (notification.userInfo?[NSUpdatedObjectsKey] as? Set<NSManagedObject>)?.count ?? 0
                let deleted = (notification.userInfo?[NSDeletedObjectsKey] as? Set<NSManagedObject>)?.count ?? 0
                log.debug(
                    "Data saved to DB: inserted=\(inserted) updated=\(updated) deleted=\(deleted)",
                    subsystems: .database
                )
            }
    }

    /// Tries to load a persistent store.
    ///
    /// If it fails, for example because of non-matching models, it removes the store, recreates is, and tries to load it again.
    /// An app extension never removes the store because the app might be using it.
    ///
    private func setupPersistentStore(completion: ((Error?) -> Void)? = nil) {
        loadPersistentStores { _, error in
            if let error = error {
                guard !self.isAppExtension, error.isRecoverableByStoreRecreation else {
                    completion?(error)
                    return
                }
                log.debug("Persistent store setup failed with \(error). Trying to recreate persistent store")
                self.recreatePersistentStore(completion: completion)
            } else {
                completion?(nil)
            }
        }
    }

    /// Removes the loaded persistent store and tries to recreate it.
    func recreatePersistentStore(completion: ((Error?) -> Void)? = nil) {
        log.assert(
            persistentStoreDescriptions.count == 1,
            "DatabaseContainer always assumes 1 persistent store description. Existing descriptions: \(persistentStoreDescriptions)",
            subsystems: .database
        )

        guard let storeDescription = persistentStoreDescriptions.first else {
            completion?(ClientError("No persistent store descriptions available."))
            return
        }

        log.debug("Removing DB persistent store", subsystems: .database)

        // Remove all loaded persistent stores first
        do {
            try persistentStoreCoordinator.persistentStores.forEach { store in
                try persistentStoreCoordinator.remove(store)
            }
        } catch {
            completion?(error)
            return
        }

        log.debug("Removing DB file", subsystems: .database)

        // If the store was SQLite store, remove the actual DB file
        if storeDescription.type == NSSQLiteStoreType,
           let storeURL = storeDescription.url,
           storeURL.absoluteString.hasSuffix("/dev/null") == false {
            do {
                try persistentStoreCoordinator.destroyPersistentStore(at: storeURL, ofType: NSSQLiteStoreType, options: nil)
            } catch {
                completion?(error)
                return
            }
            if let corruptionMarkerURL {
                try? FileManager.default.removeItem(at: corruptionMarkerURL)
            }
        }

        log.debug("Reloading persistent store", subsystems: .database)

        loadPersistentStores { _, error in
            if let error = error {
                log.error("Persistent store reload error: \(error)")
            } else {
                log.debug("Persistent store reloaded")
            }
            completion?(error)
        }
    }

    /// Resets property values tied to container's lifetime.
    ///
    /// - Note: CoreData's transient property feature is not used due to lack of support in predicates.
    /// - Important: Batch updates can't be used for relationships, therefore DTOs need to be loaded.
    func resetEphemeralValues() {
        nonisolated(unsafe) var updatedObjectIDs = [NSManagedObjectID]()
        writableContext.performAndWait {
            let dtoClasses = managedObjectModel.entities
                .compactMap(\.name)
                .compactMap { NSClassFromString($0) }

            // Reset relationships
            for dtoClass in dtoClasses {
                dtoClass.resetEphemeralRelationshipValues?(in: writableContext)
            }

            if writableContext.hasChanges {
                do {
                    fetchCache.clear()
                    try writableContext.save()
                    fetchCache.clear()
                } catch {
                    fetchCache.clear()
                    log.error("Error resetting ephemeral values: \(error)", subsystems: .database)
                    handleStoreError(error)
                    writableContext.reset()
                }
            }

            // Reset properties without relationships
            let allRequests: [NSBatchUpdateRequest] = dtoClasses
                .compactMap { $0.resetEphemeralValuesBatchRequests?() }
                .flatMap { $0 }
            allRequests.forEach { request in
                do {
                    request.resultType = .updatedObjectIDsResultType
                    let result = try writableContext.execute(request) as? NSBatchUpdateResult
                    if let ids = result?.result as? [NSManagedObjectID] {
                        updatedObjectIDs.append(contentsOf: ids)
                    }
                } catch {
                    log.error("Resetting values failed with error \(error)", subsystems: .database)
                    handleStoreError(error)
                }
            }
            guard !updatedObjectIDs.isEmpty else { return }
            log.debug("Merging \(updatedObjectIDs.count) ephemeral updates to contexts", subsystems: .database)
            // Main may be waiting for the writer, so the writer must never wait for main.
            NSManagedObjectContext.mergeChanges(
                fromRemoteContextSave: [NSUpdatedObjectsKey: updatedObjectIDs],
                into: [writableContext, backgroundReadOnlyContext]
            )
            fetchCache.clear()
            log.debug("Ephemeral values reset.", subsystems: .database)
        }

        guard !updatedObjectIDs.isEmpty else { return }
        let idsToMerge = updatedObjectIDs
        let mergeIntoViewContext = { [viewContext] in
            NSManagedObjectContext.mergeChanges(
                fromRemoteContextSave: [NSUpdatedObjectsKey: idsToMerge],
                into: [viewContext]
            )
        }
        if Thread.isMainThread {
            viewContext.performAndWait(mergeIntoViewContext)
        } else {
            viewContext.perform(mergeIntoViewContext)
        }
    }
}

extension Error {
    var isSQLiteCorruption: Bool {
        let error = self as NSError
        let sqliteCode = error.domain == NSSQLiteErrorDomain ? error.code : error.userInfo[NSSQLiteErrorDomain] as? Int
        // The low byte of an extended code is the primary code: 11 is SQLITE_CORRUPT and 26 is SQLITE_NOTADB.
        if let sqliteCode, [11, 26].contains(sqliteCode & 0xff) {
            return true
        }
        return (error.userInfo[NSUnderlyingErrorKey] as? Error)?.isSQLiteCorruption ?? false
    }

    private var isCausedByStoreEnvironment: Bool {
        let error = self as NSError
        let sqliteCode = error.domain == NSSQLiteErrorDomain ? error.code : error.userInfo[NSSQLiteErrorDomain] as? Int
        // SQLITE_PERM, BUSY, LOCKED, NOMEM, READONLY, IOERR, FULL, CANTOPEN and AUTH.
        if let sqliteCode, [3, 5, 6, 7, 8, 10, 13, 14, 23].contains(sqliteCode & 0xff) {
            return true
        }
        let cocoaCodes = [NSFileReadNoPermissionError, NSFileWriteNoPermissionError, NSFileWriteOutOfSpaceError]
        if error.domain == NSCocoaErrorDomain, cocoaCodes.contains(error.code) {
            return true
        }
        return (error.userInfo[NSUnderlyingErrorKey] as? Error)?.isCausedByStoreEnvironment ?? false
    }

    var isRecoverableByStoreRecreation: Bool {
        if isSQLiteCorruption {
            return true
        }
        // Core Data wraps these in a migration error, but the store itself is intact.
        if isCausedByStoreEnvironment {
            return false
        }
        let error = self as NSError
        if error.domain == NSCocoaErrorDomain {
            let recoverableCodes: Set<Int> = [
                NSFileReadCorruptFileError,
                NSPersistentStoreInvalidTypeError,
                NSPersistentStoreTypeMismatchError,
                NSPersistentStoreIncompatibleSchemaError,
                NSPersistentStoreIncompatibleVersionHashError,
                NSMigrationError,
                NSMigrationConstraintViolationError,
                NSMigrationCancelledError,
                NSMigrationMissingSourceModelError,
                NSMigrationMissingMappingModelError,
                NSMigrationManagerSourceStoreError,
                NSMigrationManagerDestinationStoreError,
                NSEntityMigrationPolicyError,
                NSInferredMappingModelError
            ]
            if recoverableCodes.contains(error.code) {
                return true
            }
        }
        return (error.userInfo[NSUnderlyingErrorKey] as? Error)?.isRecoverableByStoreRecreation ?? false
    }
}

extension NSManagedObjectContext {
    fileprivate func currentChangeCounts() -> [String: Int] {
        [
            "inserted": insertedObjects.count,
            "updated": updatedObjects.count,
            "deleted": deletedObjects.count
        ]
    }
    
    func observeChanges(in otherContext: NSManagedObjectContext) -> NSObjectProtocol {
        assert(!automaticallyMergesChangesFromParent, "Duplicate change handling")
        return NotificationCenter.default
            .addObserver(
                forName: Notification.Name.NSManagedObjectContextDidSave,
                object: otherContext,
                queue: nil
            ) { [weak self] notification in
                guard let self else { return }
                var changes = [AnyHashable: Any]()
                if let inserted = notification.userInfo?[NSInsertedObjectsKey] as? Set<NSManagedObject>, !inserted.isEmpty {
                    changes[NSInsertedObjectsKey] = inserted.map(\.objectID)
                }
                if let updated = notification.userInfo?[NSUpdatedObjectsKey] as? Set<NSManagedObject>, !updated.isEmpty {
                    changes[NSUpdatedObjectsKey] = updated.map(\.objectID)
                }
                if let deleted = notification.userInfo?[NSDeletedObjectsKey] as? Set<NSManagedObject>, !deleted.isEmpty {
                    changes[NSDeletedObjectsKey] = deleted.map(\.objectID)
                }
                guard !changes.isEmpty else { return }
                NSManagedObjectContext.mergeChanges(
                    fromRemoteContextSave: changes,
                    into: [self]
                )
            }
    }
}
