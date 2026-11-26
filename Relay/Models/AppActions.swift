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


import Observation

/// Shared observable state that bridges menu commands with the main view hierarchy.
///
/// ``AppActions`` is created at the app level and injected into both the SwiftUI
/// environment (for views) and the ``FileMenuCommands`` struct. ``MainView``
/// observes these flags and presents the corresponding UI.
@Observable
final class AppActions {
    var showNewMessage = false
    var showCreateRoom = false
    var showCreateSpace = false
    var showJoinRoom = false
    var showRoomDirectory = false
    var focusSearch = false
    /// A room to open, asked for from outside the window: a notification, a
    /// share from another app or a Share menu suggestion. The main view
    /// takes it and clears it.
    var pendingRoomId: String?
    var showQuickSwitch = false
    /// Requests to move the selection in the sidebar: incremented for the
    /// next conversation, decremented for the previous one.
    var roomStep = 0
    /// Asks the open room's compose bar to present the poll composer.
    var showCreatePoll = false
}
