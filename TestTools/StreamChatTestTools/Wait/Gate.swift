//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

public actor Gate {
    private var isOpen = false
    private var waiters = [CheckedContinuation<Void, Never>]()

    public init() {}

    public func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    public func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }
}
