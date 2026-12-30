//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

final class ChannelWatchState: Sendable {
    private struct State: Sendable {
        var intentGeneration: UInt64 = 0
        var stopGeneration: UInt64 = 0
        var isWatching: Bool
        var inFlightStops: Int = 0
        var stopWaiters: [@Sendable () -> Void] = []
    }

    private let state: AllocatedUnfairLock<State>

    init(isWatching: Bool = false) {
        state = AllocatedUnfairLock(State(isWatching: isWatching))
    }

    deinit {
        let waiters = state.withLock { state -> [@Sendable () -> Void] in
            let waiters = state.stopWaiters
            state.stopWaiters.removeAll()
            return waiters
        }
        waiters.forEach { $0() }
    }

    var isWatching: Bool {
        state.withLock { $0.isWatching }
    }

    func beginWatching() -> UInt64 {
        state.withLock { state in
            state.intentGeneration &+= 1
            state.isWatching = true
            return state.stopGeneration
        }
    }

    func currentWatchStopGeneration() -> UInt64? {
        state.withLock { state in
            state.isWatching ? state.stopGeneration : nil
        }
    }

    @discardableResult
    func beginStopping() -> UInt64 {
        state.withLock { state in
            state.intentGeneration &+= 1
            state.stopGeneration &+= 1
            state.isWatching = false
            state.inFlightStops += 1
            return state.intentGeneration
        }
    }

    func endStopping() {
        let waiters = state.withLock { state -> [@Sendable () -> Void] in
            state.inFlightStops = max(0, state.inFlightStops - 1)
            guard state.inFlightStops == 0 else { return [] }
            let waiters = state.stopWaiters
            state.stopWaiters.removeAll()
            return waiters
        }
        waiters.forEach { $0() }
    }

    func whenStopsComplete(_ action: @escaping @Sendable () -> Void) {
        let shouldRunNow = state.withLock { state -> Bool in
            if state.inFlightStops == 0 {
                return true
            }
            state.stopWaiters.append(action)
            return false
        }
        if shouldRunNow {
            action()
        }
    }

    func waitForInFlightStops() async {
        let hasInFlightStops = state.withLock { $0.inFlightStops > 0 }
        guard hasInFlightStops else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            whenStopsComplete {
                continuation.resume()
            }
        }
    }

    func wasSupersededByStop(stopGeneration: UInt64) -> Bool {
        state.withLock { state in
            state.stopGeneration != stopGeneration
        }
    }

    func beginCompensatingStopIfNeeded(after stopGeneration: UInt64) -> Bool {
        state.withLock { state in
            guard !state.isWatching && state.stopGeneration != stopGeneration else {
                return false
            }
            state.inFlightStops += 1
            return true
        }
    }

    func isCurrentIntent(generation: UInt64) -> Bool {
        state.withLock { state in
            state.intentGeneration == generation
        }
    }
}
