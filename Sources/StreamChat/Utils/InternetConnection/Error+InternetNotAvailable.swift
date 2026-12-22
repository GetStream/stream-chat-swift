//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import Foundation

/// The list of know n"internet connection is not available" errors. This list is hardly completely and it's meant
/// to be extended as needed.
private let offlineErrors: [(domain: String, errorCode: Int)] = [
    (NSURLErrorDomain, NSURLErrorNotConnectedToInternet),
    (NSPOSIXErrorDomain, 50)
]

extension Error {
    /// Returns `true` if the error is one of the known errors for internet connection not being available.
    var isInternetOfflineError: Bool {
        let engineError = (self as? WebSocketEngineError)?.engineError
        return offlineErrors.contains {
            self.has(parameters: $0) || (engineError?.has(parameters: $0) ?? false)
        }
    }

    private func has(parameters: (domain: String, errorCode: Int)) -> Bool {
        let error = self as NSError
        return error.domain == parameters.domain && error.code == parameters.errorCode
    }

    var isBackendErrorWith400StatusCode: Bool {
        if let error = (self as? ClientError)?.apiError,
           error.statusCode == 400 {
            return true
        }
        return false
    }
    
    /// The server refused to edit or delete a message because the message's edit or delete window has passed.
    var isMessageWindowExpiredError: Bool {
        (self as? ClientError)?.apiError?.code == 142
    }

    var isBackendNotFound404StatusCode: Bool {
        if let error = (self as? ClientError)?.apiError,
           error.statusCode == 404 {
            return true
        }
        return false
    }

    var isClientError: Bool {
        if let error = (self as? ClientError)?.apiError {
            return error.isClientError
        }
        return false
    }

    var isSocketNotConnectedError: Bool {
        has(parameters: (NSPOSIXErrorDomain, 57))
    }
}
