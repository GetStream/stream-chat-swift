# Design patterns by layer

New code follows the pattern of the layer it joins. Paths are relative to `Sources/StreamChat/`. Each rule has a label:

- `required`: holds across the layer's current code. A deviation needs a reason the reviewer accepts.
- `convention`: the direction for new code. Older files differ.

"Follow" names files to copy the shape from. "Do not copy" names files that predate the pattern or are exceptions on purpose.

## Updaters (`Workers/*Updater.swift`)

- `required` An updater is stateless. It subclasses `Worker` (`database`, `apiClient`) and stores only injected dependencies as `let`. No caches, flags or results between calls.
- `required` The usual method shape is: API request, then a database write that saves the payload, then the result. A write that returns a value uses `database.write(converting:)`.
- `convention` A new method is `async throws`, does one job on one item and takes plain arguments. Add a completion variant only when a caller needs one. Most existing async methods are continuation wrappers around a completion method. Do not add new wrappers of that kind.
- `convention` The caller decides, the updater acts. Checks such as "should this load at all" belong in the controller, the state-layer object or the sync operation. Pass the decision in as an argument, as `UserListUpdater.update(userListQuery:policy:)` does.
- `convention` Newer features put API and database access in a repository and add no new updater.
- Follow: `Workers/ReactionListUpdater.swift`, `Workers/UserListUpdater.swift`, and `resetGroupedChannelsToFirstPage` and `unlinkGroupedChannels` in `Workers/ChannelListUpdater.swift` for natively async methods.
- Do not copy: the pagination guards inside `ChannelUpdater.loadMessages`, the multi-page loop in `ChannelListUpdater.refreshLoadedChannels`, and the size of `ChannelUpdater.swift` and `MessageUpdater.swift`.

## Repositories (`Repositories/`)

- `required` A repository that loads or stores API data is stateless. It stores only `database`, `apiClient` and other injected dependencies.
- `convention` New repository methods are `async throws`. Completion variants exist where a controller needs them.
- Follow: `Repositories/UnifiedSearchRepository.swift`, `Repositories/ChannelRepository.swift`, `Repositories/ScheduledMessagesRepository.swift`.
- Do not copy: `AuthenticationRepository`, `ConnectionRepository` and `SyncRepository` own session state, queues and waiters on purpose. `MessageRepository.interceptor` is a mutable property set once by `ChatClient`.

## Background workers (`Workers/Background/`)

- `required` A background worker subclasses `Worker`, starts a database observer in `init` and processes queued items.
- Follow: `Workers/Background/MessageScheduler.swift`, `Workers/Background/MessageEditor.swift`.
- Do not copy: `Workers/TypingEventsSender.swift` (timers and cleanup in `deinit`) and the `internal var` test hooks in `AttachmentQueueUploader` and `ActiveLiveLocationsEndTimeTracker`.

## Controllers (`Controllers/`)

- `required` A controller is `public class X: DataController, DelegateCallable, DataStoreProvider`. Delegates go through a `MulticastDelegate`. Public completions are `@MainActor` and are called through `callback { }`, which hops to the main thread.
- `required` Combine publishers live in `X+Combine.swift`. A `BasePublishers` object registers itself as an additional delegate and feeds the subjects from the delegate methods. Do not send to a subject from the controller.
- `required` Long-lived closures use `[weak self]`: database observers, stored handlers, timers.
- `convention` A one-shot completion that only forwards a result captures `self` strongly, so the caller's completion is called even when the caller did not keep the controller. `callback` does not retain `self`, so `self?.callback` drops the completion when the controller is gone. Existing code is mixed.
- `convention` A new controller wraps its state-layer object instead of owning updaters. `ChatUnifiedSearchController` wraps `UnifiedSearch`.
- `convention` Controllers are `@unchecked Sendable`, and their completions run on background queues. A new stored property is a `let`, or has a lock, a queue or `@Atomic` behind it. Do not add a `lazy var` that a background completion can be the first to read: build the value where it is used. The existing lazy collaborators predate this.
- Follow: `Controllers/ChannelListController/ChannelListController.swift` and its `+Combine.swift` for the delegate and publisher wiring, `Controllers/ChatUnifiedSearchController/ChatUnifiedSearchController.swift` for a controller over a state-layer object (its completions still use `self?.callback`).
- Do not copy: the size of `ChannelController.swift` and `MessageController.swift`, and `ClientError.FetchFailed` in `ChannelListController.swift`, which does not subclass `ClientError`.

## State layer (`StateLayer/`)

- `required` A feature has an action object and a state object. The action object (`MemberList`) holds an updater or repository and a `@MainActor private var stateBuilder`, exposes `@MainActor public var state`, and has `async throws` methods. It holds no controller.
- `required` The state object (`MemberListState`) is `@MainActor public final class … : ObservableObject` with `@Published` properties that only the SDK can set (`public private(set)` or `public internal(set)`). A database-backed state has a `State+Observer.swift` file with an `Observer` that wraps `StateLayerDatabaseObserver`.
- `required` `ChatClient+Factory.swift` has one `public func makeX(…)` per action object.
- `convention` Decisions such as pagination guards live in the action object. The state object holds observed values and their setters.
- `convention` Collaborators come from an `Environment` struct of builder closures, which tests replace. Make it `Sendable`. A collaborator the whole client shares is read from a `ChatClient` property instead, as `LivestreamChat` does with `client.syncRepository`.
- `convention` Logic that a controller and a state-layer object both need goes into one internal `Sendable` type under `Workers/`, which both call. Do not copy the logic into both, and do not make the action object hold the controller.
- `convention` Prefer `public final class X: Sendable` with `let` properties. Use `@unchecked Sendable` only when the type needs mutable state.
- Follow: `StateLayer/MemberList.swift` with `MemberListState.swift` and `MemberListState+Observer.swift`. `StateLayer/ScheduledMessageList.swift` is the same shape over a repository.
- Do not copy: `Chat.swift` and `ChatState.swift` for size, and the request bookkeeping inside `UnifiedSearchState.swift`.

## Payload, DTO and model (`Database/DTOs/`)

- `required` A DTO is an `NSManagedObject` subclass with `@NSManaged` properties and static `fetchRequest`, `load` and `loadOrCreate` helpers. Dates are `DBDate`, converted with `.bridgeDate`.
- `required` `saveX(payload:)` is a throwing, `@discardableResult` method in an `extension NSManagedObjectContext` in the DTO's file. It returns the DTO. Its session protocol is declared in `Database/DatabaseSession.swift`.
- `required` `asModel()` is an extension on the DTO and returns an immutable model.
- `convention` New DTOs build the model inline in `asModel()`. Older ones delegate to a `create(fromDTO:)` helper.
- `convention` A payload that is not stored converts to a model in `Models/Payload+asModel/`.
- Follow: `Database/DTOs/UserGroupDTO.swift`, `Database/DTOs/MessageReminderDTO.swift`.
- Do not copy: `MessageDTO.swift` for size, and the validation logic inside the session in `ScheduledMessageDTO.swift`.

## Errors

- `required` An error is `final class X: ClientError, @unchecked Sendable` inside an `extension ClientError`, declared next to the code that throws it. Do not add a plain `enum X: Error`.
- `required` A completion for an operation without a result takes `Error?`. One with a result takes `Result<T, Error>`.
- `required` An `async` function throws and returns the value. It never returns `Result`.
- Follow: `Workers/UserUpdater.swift` (`UserDoesNotExist`), `Repositories/ScheduledMessagesRepository.swift` for public, documented errors.

## Public values that can grow

- `required` A set of values the server can extend is a `public struct X: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral` with static constants. Adding a case to a public enum breaks every app that switches over it. Use an enum only for a closed set.
- Follow: `Models/ScheduledMessage/ScheduledMessageStatus.swift`, `UserRole` in `Models/User.swift`.
- Do not copy: `MessageType`, `AttachmentFileType` and the older enum sorting keys in `Query/`.

## Async code

- `convention` Use a plain `Task { try await … }` to call an SDK async method. The StreamChat target does not make nonisolated async methods inherit the caller's actor, so they already run off the main actor. Use `@concurrent` only for real synchronous work before the first `await`.
- `convention` Bridge a completion API into async with `withCheckedThrowingContinuation` and `continuation.resume(with: result)`.
