//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation
@testable import StreamChat
import XCTest

final class ThreadSafeWeakCollection_Tests: XCTestCase {
    func test_collection_isThreadSafe() {
        let collection = ThreadSafeWeakCollection<NSObject>()

        DispatchQueue.concurrentPerform(iterations: 100) { _ in
            _ = collection.allObjects
        }
        DispatchQueue.concurrentPerform(iterations: 100) { _ in
            let object = NSObject()
            collection.add(object)
            collection.remove(object)
        }
        DispatchQueue.concurrentPerform(iterations: 100) { _ in
            collection.removeAllObjects()
        }
        DispatchQueue.concurrentPerform(iterations: 100) { _ in
            _ = collection.count
        }
        DispatchQueue.concurrentPerform(iterations: 100) { _ in
            _ = collection.contains(NSObject())
        }
    }

    func test_collection_mixedConcurrentReadsAndWrites() {
        let collection = ThreadSafeWeakCollection<NSObject>()
        let retainedObjects = (0..<20).map { _ in NSObject() }

        DispatchQueue.concurrentPerform(iterations: 200) { index in
            let object = retainedObjects[index % retainedObjects.count]
            switch index % 5 {
            case 0:
                collection.add(object)
            case 1:
                _ = collection.allObjects
            case 2:
                _ = collection.contains(object)
            case 3:
                _ = collection.count
            default:
                collection.remove(object)
            }
        }

        collection.removeAllObjects()
        XCTAssertEqual(collection.count, 0)
        XCTAssertTrue(collection.allObjects.isEmpty)
    }
}
