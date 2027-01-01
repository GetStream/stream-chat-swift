//
// Copyright © 2027 Stream.io Inc. All rights reserved.
//

import Foundation

extension KeyPath {
    static func string(_ keyPath: KeyPath) -> String {
        NSExpression(forKeyPath: keyPath).keyPath
    }
}
