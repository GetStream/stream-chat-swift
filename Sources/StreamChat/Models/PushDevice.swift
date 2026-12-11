//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// The information required to register a device for push notifications.
public struct PushDevice {
    /// Device token used to register a device for push notifications
    public let deviceId: DeviceId

    /// Provider of the remote push notification service (eg. `APN`, `Firebase`)
    public let pushProvider: PushProvider

    /// Name of your push configuration in the Stream's dashboard.
    public let providerName: String?

    let idType: CreateDeviceRequest.IdType?

    private init(
        deviceId: DeviceId,
        pushProvider: PushProvider,
        providerName: String? = nil,
        idType: CreateDeviceRequest.IdType? = nil
    ) {
        self.deviceId = deviceId
        self.pushProvider = pushProvider
        self.providerName = providerName
        self.idType = idType
    }

    /// Creates a Push Device for APN Push Notifications.
    /// - Parameter token: The device token obtained via `didRegisterForRemoteNotificationsWithDeviceToken` function in `AppDelegate`.
    /// - Parameter providerName: Name of your push configuration in the Stream's dashboard.
    /// The instantiated `PushDevice` struct.
    public static func apn(token: Data, providerName: String? = nil) -> Self {
        .init(
            deviceId: token.deviceId,
            pushProvider: .apn,
            providerName: providerName
        )
    }

    /// Creates a Push Device for Firebase Push Notifications.
    /// - Parameter token: The FCM token.
    /// - Parameter providerName: Name of your push configuration in the Stream's dashboard.
    /// - Returns: The instantiated `PushDevice` struct.
    public static func firebase(token: String, providerName: String? = nil) -> Self {
        .init(
            deviceId: DeviceId(token),
            pushProvider: .firebase,
            providerName: providerName
        )
    }

    /// Creates a Push Device for Firebase Push Notifications registered by a Firebase Installation ID (FID).
    ///
    /// Use it when the app turns on Firebase's FID mode, which stops returning an FCM registration token.
    /// The device registered with the previous FCM token stays registered. Remove it with `removeDevice`.
    /// - Parameter installationId: The Firebase Installation ID.
    /// - Parameter providerName: Name of your push configuration in the Stream's dashboard.
    /// - Returns: The instantiated `PushDevice` struct.
    public static func firebase(installationId: String, providerName: String? = nil) -> Self {
        .init(
            deviceId: DeviceId(installationId),
            pushProvider: .firebase,
            providerName: providerName,
            idType: .fid
        )
    }
}
