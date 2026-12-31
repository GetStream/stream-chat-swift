//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import CoreData

@objc(PollListQueryDTO)
class PollListQueryDTO: NSManagedObject {
    @NSManaged var queryHash: String
    @NSManaged var polls: Set<PollDTO>

    static func load(queryHash: String, context: NSManagedObjectContext) -> PollListQueryDTO? {
        load(
            keyPath: #keyPath(PollListQueryDTO.queryHash),
            equalTo: queryHash,
            context: context
        ).first
    }

    static func loadOrCreate(queryHash: String, context: NSManagedObjectContext) -> PollListQueryDTO {
        if let existing = load(queryHash: queryHash, context: context) {
            return existing
        }

        let request = fetchRequest(
            keyPath: #keyPath(PollListQueryDTO.queryHash),
            equalTo: queryHash
        )
        let new = NSEntityDescription.insertNewObject(into: context, for: request)
        new.queryHash = queryHash
        return new
    }
}

extension PollListQueryDTO {
    override class func prefetchedRelationshipKeyPaths() -> [String] {
        [KeyPath.string(\PollListQueryDTO.polls)]
    }
}
