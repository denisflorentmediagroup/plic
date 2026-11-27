// Copyright 2026 Denis Florent Media Group SRL
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import SwiftUI
import UIKit

/// Where the homeserver sends this device's notifications, and the token
/// Apple gave the device to receive them.
@Observable
final class PushRegistration {
    /// The one the app delegate fills in and the app reads.
    static let shared = PushRegistration()

    /// Plic's push gateway (`push-gateway/` in this repository), which
    /// passes the homeserver's notifications on to Apple.
    static let gatewayURL = "https://plic-push.dfmg.workers.dev/_matrix/push/v1/notify"

    /// Tells the gateway which of Apple's servers holds the device token:
    /// a debug build is signed for the sandbox, any other for production.
    static let appId: String = {
        #if DEBUG
        "im.plic.ios.dev"
        #else
        "im.plic.ios"
        #endif
    }()

    /// The device token, in hexadecimal, once Apple has given one.
    var deviceToken: String?
}

/// Receives the device token, which only an application delegate is told.
final class PlicAppDelegate: NSObject, UIApplicationDelegate {
    private var push: PushRegistration { .shared }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        push.deviceToken = deviceToken.map { byte in
            let hex = String(byte, radix: 16)
            return byte < 0x10 ? "0" + hex : hex
        }.joined()
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        // Messages still arrive while the app runs; with it closed, nothing
        // does until a later launch registers.
        push.deviceToken = nil
    }
}
