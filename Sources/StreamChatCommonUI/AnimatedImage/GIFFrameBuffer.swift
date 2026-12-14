//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import StreamChat
import UIKit

/// Decodes frames off the main thread. A GIF that fits the per-GIF and shared byte budgets is
/// cached in full, and its image source is discarded once every frame is decoded. Otherwise only
/// a window of upcoming frames is kept, with frame 0 pinned so looping never starves. Lookups
/// never decode: a missing frame makes the caller hold the previous one.
final class GIFFrameBuffer: Sendable {
    private enum Mode {
        case cacheAll
        case window
    }

    private struct State {
        var frames: [Int: UIImage] = [:]
        var pending: Set<Int> = []
        var failed: Set<Int> = []
        var generation = 0
        var mode: Mode
        var playbackIndex = 0
        var reservedBytes: Int
    }

    /// Caps the decoded bytes of one fully cached GIF, so a large GIF plays from a window and
    /// leaves the shared budget to the other GIFs.
    static let perGIFByteBudget = 16 * 1024 * 1024
    /// Caps the decoded bytes that all fully cached GIFs hold together.
    static let sharedByteBudget = 50 * 1024 * 1024
    static let sharedReservedBytes = AllocatedUnfairLock(0)

    /// The number of frames kept decoded for a GIF that doesn't cache all its frames, counting
    /// the one on screen. Frame 0 is kept in addition to these.
    private static let windowLength = 4

    private let source: GIFFrameSource
    private let sharedReservedBytes: AllocatedUnfairLock<Int>
    private let state: AllocatedUnfairLock<State>

    init(
        source: GIFFrameSource,
        perGIFByteBudget: Int = GIFFrameBuffer.perGIFByteBudget,
        sharedByteBudget: Int = GIFFrameBuffer.sharedByteBudget,
        sharedReservedBytes: AllocatedUnfairLock<Int> = GIFFrameBuffer.sharedReservedBytes
    ) {
        self.source = source
        self.sharedReservedBytes = sharedReservedBytes
        let totalBytes = source.frameCount * source.bytesPerFrame
        let cachesAll = totalBytes <= perGIFByteBudget && sharedReservedBytes.withLock { reservedBytes in
            guard reservedBytes + totalBytes <= sharedByteBudget else { return false }
            reservedBytes += totalBytes
            return true
        }
        state = AllocatedUnfairLock(State(mode: cachesAll ? .cacheAll : .window, reservedBytes: cachesAll ? totalBytes : 0))
    }

    /// Runs after any decoding in flight, which holds the buffer, so no decode creates the image
    /// source again.
    deinit {
        let releasedBytes = state.withLock { $0.reservedBytes }
        sharedReservedBytes.withLock { $0 -= releasedBytes }
        source.discardImageSource()
    }

    func cachedFrame(at index: Int) -> UIImage? {
        state.withLock { $0.frames[index] }
    }

    /// Records the frame being displayed and schedules decoding of the missing frames, the
    /// ones needed soonest first.
    func updatePlaybackIndex(_ index: Int) {
        let frameCount = source.frameCount
        let (missing, generation): ([Int], Int) = state.withLock { state in
            state.playbackIndex = index
            let candidates: [Int]
            switch state.mode {
            case .cacheAll:
                guard state.frames.count + state.pending.count + state.failed.count < frameCount else {
                    return ([], state.generation)
                }
                candidates = (0..<frameCount).map { (index + $0) % frameCount }
            case .window:
                state.frames = state.frames.filter { Self.isInWindow($0.key, around: index, frameCount: frameCount) }
                candidates = Self.windowIndices(around: index, frameCount: frameCount)
            }
            let missing = candidates.filter {
                state.frames[$0] == nil && !state.pending.contains($0) && !state.failed.contains($0)
            }
            state.pending.formUnion(missing)
            return (missing, state.generation)
        }
        for index in missing {
            scheduleDecoding(of: index, generation: generation)
        }
    }

    /// Drops every decoded frame except the given one and stops caching the whole animation.
    func purge(keeping index: Int) {
        let releasedBytes = state.withLock { state in
            state.generation += 1
            state.pending.removeAll()
            state.mode = .window
            state.frames = state.frames.filter { $0.key == index }
            defer { state.reservedBytes = 0 }
            return state.reservedBytes
        }
        sharedReservedBytes.withLock { $0 -= releasedBytes }
    }

    /// Drops every decoded frame and releases the reservation right away. A decode in flight
    /// keeps the buffer alive until it finishes, and its result is discarded.
    func cancel() {
        let releasedBytes = state.withLock { state in
            state.generation += 1
            state.pending.removeAll()
            state.frames.removeAll()
            defer { state.reservedBytes = 0 }
            return state.reservedBytes
        }
        sharedReservedBytes.withLock { $0 -= releasedBytes }
    }

    static func windowIndices(around index: Int, frameCount: Int) -> [Int] {
        var indices = (0..<min(windowLength, frameCount)).map { (index + $0) % frameCount }
        if !indices.contains(0) {
            indices.append(0)
        }
        return indices
    }

    // MARK: - Private

    private static func isInWindow(_ index: Int, around playbackIndex: Int, frameCount: Int) -> Bool {
        index == 0 || (index - playbackIndex + frameCount) % frameCount < windowLength
    }

    private func scheduleDecoding(of index: Int, generation: Int) {
        source.decodeQueue.async { [weak self] in
            guard let self else { return }
            guard state.withLock({ $0.generation == generation }) else { return }
            let frame = source.decodeFrame(at: index)
            let isComplete = state.withLock { state in
                guard state.generation == generation else { return false }
                state.pending.remove(index)
                if let frame {
                    if state.mode == .cacheAll
                        || Self.isInWindow(index, around: state.playbackIndex, frameCount: source.frameCount) {
                        state.frames[index] = frame
                    }
                } else {
                    state.failed.insert(index)
                }
                return state.mode == .cacheAll && state.frames.count + state.failed.count == source.frameCount
            }
            if isComplete {
                source.discardImageSource()
            }
        }
    }
}
