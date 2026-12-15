//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation
import XCTest

enum SpringBoard {
    static var bundleId = "com.apple.springboard"

    static var app: XCUIApplication {
        XCUIApplication(bundleIdentifier: bundleId)
    }

    static var notificationBanner: XCUIElement {
        // iOS 26.5 exposes the banner as a BannerNotification element, not inside otherElements["Notification"].
        app.descendants(matching: .any)
            .matching(identifier: "NotificationShortLookView")
            .firstMatch
    }

    static var testAppIcon: XCUIElement {
        app.icons["Chat UI Tests"]
    }
}
