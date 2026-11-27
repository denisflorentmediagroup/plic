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

import LocalAuthentication
import SwiftUI
import UIKit

/// Plic behind Face ID, Touch ID or the device passcode, when the user asks
/// for it: locked as it leaves the screen, unlocked on their face or code.
@Observable
final class AppLock {
    static let key = "security.requireDeviceAuthentication"

    private(set) var isLocked = UserDefaults.standard.bool(forKey: AppLock.key)
    private var isAuthenticating = false
    private var asksOnReturn = false

    /// Locks, if the user has asked for the lock, as Plic goes to the background.
    func lockIfEnabled() {
        guard UserDefaults.standard.bool(forKey: Self.key) else { return }
        isLocked = true
        asksOnReturn = true
    }

    /// Asks for the face or code as Plic comes back from the background,
    /// once: the prompt itself makes Plic inactive and active again, and a
    /// cancelled prompt must not come straight back.
    func returnedToForeground() async {
        guard asksOnReturn else { return }
        asksOnReturn = false
        await unlock()
    }

    /// Asks for the user's face, finger or passcode, and opens Plic on it.
    func unlock() async {
        guard isLocked, !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }
        if await Self.authenticate(reason: "Unlock your conversations.") {
            isLocked = false
        }
    }

    /// Whether the device can check its owner: a passcode at least.
    static var isAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    /// What the device checks its owner with, as the system names it.
    static var methodName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
        return switch context.biometryType {
        case .faceID: "Face ID"
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        default: "Passcode"
        }
    }

    /// The system's own prompt: biometrics, falling back to the passcode.
    static func authenticate(reason: String) async -> Bool {
        (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

/// The cover in a window of its own above each of the app's windows, so
/// sheets and full-screen calls are hidden too: an overlay on the main view
/// sits below them.
final class AppLockWindows {
    private var windows: [UIWindow] = []

    func show(_ appLock: AppLock) {
        guard windows.isEmpty else { return }
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            let host = UIHostingController(rootView: AppLockCover(appLock: appLock))
            host.view.backgroundColor = .systemBackground
            window.rootViewController = host
            window.isHidden = false
            windows.append(window)
        }
    }

    func hide() {
        windows.forEach { $0.isHidden = true }
        windows = []
    }
}

/// What covers Plic while it is locked, and in the app switcher.
struct AppLockCover: View {
    let appLock: AppLock

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "lock.fill")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("Plic Is Locked")
                .font(.title2.bold())
            if appLock.isLocked {
                Button("Unlock with \(AppLock.methodName)") {
                    Task { await appLock.unlock() }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }
}

/// The settings row that turns the lock on and off; either way takes the
/// user's face or code, so nobody holding an unlocked phone can switch it.
struct AppLockSettingsSection: View {
    @AppStorage(AppLock.key) private var requireAuthentication = false

    var body: some View {
        Section {
            Toggle("Require \(AppLock.methodName)", isOn: Binding(
                get: { requireAuthentication },
                set: { newValue in
                    Task {
                        let reason = newValue ? "Lock Plic behind \(AppLock.methodName)." : "Stop locking Plic."
                        if await AppLock.authenticate(reason: reason) {
                            requireAuthentication = newValue
                        }
                    }
                }
            ))
            .disabled(!AppLock.isAvailable)
        } header: {
            Text("Lock")
        } footer: {
            Text(AppLock.isAvailable
                 ? "Plic locks whenever it leaves the screen, and hides your conversations in the app switcher."
                 : "Set a passcode for this device to lock Plic.")
        }
    }
}
