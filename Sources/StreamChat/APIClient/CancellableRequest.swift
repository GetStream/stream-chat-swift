//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

// The state of a request made with `APIClient.cancellableRequest(endpoint:)`.
//
// It completes exactly once: with the response, with the failure, or with `CancellationError`
// as soon as it is cancelled, without waiting for the data task to report its cancellation.
final class CancellableRequest<Response: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var completion: (@Sendable (Result<Response, Error>) -> Void)?
    private var pendingResult: Result<Response, Error>?
    private var isCompleted = false
    private var cancelled = false
    private weak var operation: Operation?
    private var task: URLSessionDataTask?
    private var scheduledAttempts = 0
    private var startedAttempts = 0

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func setCompletion(_ completion: @escaping @Sendable (Result<Response, Error>) -> Void) {
        lock.lock()
        if let pendingResult {
            self.pendingResult = nil
            lock.unlock()
            completion(pendingResult)
            return
        }
        self.completion = completion
        lock.unlock()
    }

    func complete(_ result: Result<Response, Error>) {
        lock.lock()
        guard !isCompleted else {
            lock.unlock()
            return
        }
        isCompleted = true
        operation = nil
        task = nil
        guard let completion else {
            pendingResult = result
            lock.unlock()
            return
        }
        self.completion = nil
        lock.unlock()
        completion(result)
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let operation = self.operation
        self.operation = nil
        let task = self.task
        lock.unlock()
        operation?.cancel()
        task?.cancel()
        complete(.failure(CancellationError()))
    }

    // Returns `false` when the request was already cancelled and the operation must not be queued.
    func setOperation(_ operation: Operation) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled, !isCompleted else { return false }
        self.operation = operation
        return true
    }

    // Returns `false` when the request was already cancelled and the task must not start.
    func setTask(_ task: URLSessionDataTask) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled, !isCompleted else { return false }
        self.task = task
        return true
    }

    func scheduleAttempt() -> Int {
        lock.lock()
        defer { lock.unlock() }
        scheduledAttempts += 1
        return scheduledAttempts
    }

    func markStarted(_ attempt: Int) {
        lock.lock()
        defer { lock.unlock() }
        operation = nil
        startedAttempts = max(startedAttempts, attempt)
    }

    func hasStarted(_ attempt: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return startedAttempts >= attempt
    }
}
