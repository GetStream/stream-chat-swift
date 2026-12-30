//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

final class ThreadSafeWeakCollection<T: AnyObject & Sendable>: Sendable {
    private struct Storage: @unchecked Sendable {
        let hashTable = NSHashTable<T>.weakObjects()
    }

    private let storage = AllocatedUnfairLock(Storage())

    var allObjects: [T] {
        storage.withLock { $0.hashTable.allObjects }
    }

    var count: Int {
        storage.withLock { $0.hashTable.count }
    }

    func add(_ object: T) {
        storage.withLock { $0.hashTable.add(object) }
    }

    func remove(_ object: T) {
        storage.withLock { $0.hashTable.remove(object) }
    }

    func removeAllObjects() {
        storage.withLock { $0.hashTable.removeAllObjects() }
    }

    func contains(_ anObject: T?) -> Bool {
        storage.withLock { $0.hashTable.contains(anObject) }
    }
}
