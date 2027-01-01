//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

import CoreData
import Foundation

@objc(ChannelFilterTagDTO)
class ChannelFilterTagDTO: NSManagedObject {
    @NSManaged var name: String
    @NSManaged var channel: ChannelDTO?
}
