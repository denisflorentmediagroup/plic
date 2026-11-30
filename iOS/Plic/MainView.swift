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

import RelayInterface
import SwiftUI

/// The iOS root after sign-in: the room list and the conversation, in a
/// split view that is a navigation stack on iPhone and two columns on iPad.
///
/// The Mac's main view builds a window with an inspector column, a toolbar
/// title capsule and menu commands; here the same shared lists and timeline
/// sit in iOS navigation, and what the Mac puts in side columns opens as
/// sheets.
struct MainView: View {
    @Environment(\.matrixService) private var matrixService
    @Environment(\.errorReporter) private var errorReporter
    @Environment(AppActions.self) private var appActions
    @Environment(\.callManager) private var callManager
    @Environment(ConversationFocus.self) private var conversationFocus

    @State private var selectedRoomId: String?
    @State private var selectedSpaceId: String?
    @State private var focusedMessageId: String?
    @State private var openThread: ThreadSelection?
    @State private var roomInfo: RoomInfoSelection?
    @State private var showingSettings = false
    @State private var incomingVerificationItem: VerificationItem?
    @State private var previewingLinkedRoom: DirectoryRoom?
    @State private var leaveSpaceItem: LeaveSpaceItem?
    @State private var spaceSettingsItem: SpaceSettingsItem?
    @State private var spaceInviteItem: SpaceInviteItem?

    private var currentRoom: RoomSummary? {
        guard let selectedRoomId else { return nil }
        return matrixService.rooms.first { $0.id == selectedRoomId }
    }

    var body: some View {
        NavigationSplitView {
            RoomListColumn(
                selectedRoomId: $selectedRoomId,
                selectedSpaceId: $selectedSpaceId,
                focusedMessageId: $focusedMessageId
            )
                .navigationTitle(spaceTitle)
                // The iPad sidebar would set it inline, where the toolbar
                // buttons leave it no room; large, as on iPhone, it has a line.
                .navigationBarTitleDisplayMode(.large)
                .toolbar { listToolbar }
        } detail: {
            NavigationStack {
                conversation
            }
        }
        .callPresentation(callManager)
        .onChange(of: selectedRoomId, initial: true) { _, roomId in
            conversationFocus.roomId = roomId
        }
        // A room left stays loaded, within the timeline cache, so it opens
        // again at once.
        .onChange(of: selectedRoomId) {
            openThread = nil
        }
        // Once the rooms are known, the latest ones and those with unread
        // messages load in the background, so they open at once too.
        .task(id: matrixService.rooms.isEmpty) {
            guard !matrixService.rooms.isEmpty else { return }
            let rooms = matrixService.rooms.filter { !$0.isSpace && !$0.isInvited }
            let unread = rooms.filter { $0.notificationCount > 0 }.map(\.id)
            let recent = rooms.prefix(6).map(\.id)
            var ids: [String] = []
            for id in recent + unread where !ids.contains(id) { ids.append(id) }
            await matrixService.prewarmTimelines(roomIds: ids)
        }
        // Initial too: a share picked up at launch sets it before this view exists.
        .onChange(of: appActions.pendingRoomId, initial: true) { _, roomId in
            guard let roomId else { return }
            appActions.pendingRoomId = nil
            selectedRoomId = roomId
        }
        .onChange(of: matrixService.shouldPresentVerificationSheet) { _, shouldPresent in
            guard shouldPresent else { return }
            matrixService.shouldPresentVerificationSheet = false
            Task {
                if let viewModel = try? await matrixService.makeSessionVerificationViewModel(acceptingIncomingRequest: true) {
                    matrixService.pendingVerificationRequest = nil
                    incomingVerificationItem = VerificationItem(viewModel: viewModel)
                }
            }
        }
        .sheet(item: $incomingVerificationItem) { item in
            VerificationSheet(viewModel: item.viewModel)
        }
        .sheet(isPresented: Bindable(appActions).showNewMessage) {
            NewMessageSheet(selectedRoomId: $selectedRoomId)
        }
        .sheet(isPresented: Bindable(appActions).showCreateRoom) {
            CreateEntitySheet(kind: .room, selectedRoomId: $selectedRoomId)
        }
        .sheet(isPresented: Bindable(appActions).showCreateSpace) {
            CreateEntitySheet(kind: .space)
        }
        .sheet(item: $leaveSpaceItem) { item in
            LeaveSpaceSheet(spaceName: item.name, spaceId: item.id, children: item.children)
        }
        .sheet(item: $spaceSettingsItem) { item in
            SpaceSettingsSheet(spaceId: item.id, details: item.details)
        }
        .sheet(item: $spaceInviteItem) { item in
            InviteToSpaceSheet(spaceId: item.id, spaceName: item.name)
        }
        .sheet(isPresented: Bindable(appActions).showJoinRoom) {
            JoinRoomSheet(selectedRoomId: $selectedRoomId)
        }
        .sheet(isPresented: Bindable(appActions).showRoomDirectory) {
            NavigationStack {
                RoomDirectoryView(selectedRoomId: $selectedRoomId)
            }
        }
        .sheet(isPresented: $showingSettings) {
            SettingsSheet()
        }
        .sheet(item: $previewingLinkedRoom) { room in
            RoomPreviewView(
                room: room,
                onJoin: { join(room) },
                onClose: { previewingLinkedRoom = nil }
            )
        }
    }

    // MARK: - Room list

    private var spaceTitle: String {
        if let selectedSpaceId, let space = matrixService.spaces.first(where: { $0.id == selectedSpaceId }) {
            return space.name
        }
        return "Chats"
    }

    @ToolbarContentBuilder
    private var listToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Button("Settings", systemImage: "gearshape") { showingSettings = true }
                if !matrixService.spaces.isEmpty {
                    Picker("Space", selection: $selectedSpaceId) {
                        Label("All Chats", systemImage: "house").tag(String?.none)
                        ForEach(matrixService.spaces) { space in
                            Text(space.name).tag(Optional(space.id))
                        }
                    }
                }
                // What the Mac's space rail offers on a space, for the one shown.
                if let selectedSpaceId, let space = matrixService.spaces.first(where: { $0.id == selectedSpaceId }) {
                    Section(space.name) {
                        Button("Space Settings\u{2026}", systemImage: "gearshape") { openSettings(of: space) }
                        Button("Invite to Space\u{2026}", systemImage: "person.badge.plus") {
                            spaceInviteItem = SpaceInviteItem(id: space.id, name: space.name)
                        }
                        Button("Leave Space", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                            leave(space)
                        }
                    }
                }
                Button("New Space\u{2026}", systemImage: "square.grid.2x2") {
                    appActions.showCreateSpace = true
                }
            } label: {
                AccountAvatar()
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("New Message", systemImage: "square.and.pencil") {
                appActions.showNewMessage = true
            }
        }
    }

    // MARK: - Conversation

    @ViewBuilder
    private var conversation: some View {
        if let selectedRoomId, let summary = currentRoom, !summary.isInvited,
           let viewModel = matrixService.makeTimelineViewModel(roomId: selectedRoomId) {
            TimelineView(
                roomId: selectedRoomId,
                roomName: summary.name,
                roomAvatarURL: summary.avatarURL,
                viewModel: viewModel,
                focusedMessageId: $focusedMessageId,
                onUserTap: { profile in
                    roomInfo = RoomInfoSelection(roomId: selectedRoomId, profile: profile)
                },
                onRoomTap: { identifier in handleRoomTap(identifier) },
                onOpenThread: { rootEventId in
                    openThread = ThreadSelection(roomId: selectedRoomId, rootEventId: rootEventId)
                }
            )
            .id(selectedRoomId)
            .navigationTitle(summary.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    CallMenu(roomId: selectedRoomId, hasOngoingCall: summary.hasRoomCall)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Room Info", systemImage: "info.circle") {
                        roomInfo = RoomInfoSelection(roomId: selectedRoomId, profile: nil)
                    }
                }
            }
            .sheet(item: $openThread) { thread in
                ThreadPanel(roomId: thread.roomId, rootEventId: thread.rootEventId) {
                    openThread = nil
                }
                .presentationDetents([.large])
            }
            .sheet(item: $roomInfo) { info in
                RoomInfoSheet(
                    selection: info,
                    onMessageUser: { userId in messageUser(userId) },
                    onScrollToMessage: { eventId in
                        roomInfo = nil
                        focusedMessageId = eventId
                    }
                )
            }
        } else if let summary = currentRoom, summary.isInvited {
            RoomPreviewView(
                room: DirectoryRoom(roomId: summary.id, name: summary.name, avatarURL: summary.avatarURL),
                onJoin: { Task { try? await matrixService.acceptInvite(roomId: summary.id) } },
                onClose: { selectedRoomId = nil }
            )
        } else {
            ContentUnavailableView(
                "No Conversation Selected",
                systemImage: "bubble.left.and.bubble.right",
                description: Text("Pick a conversation, or start a new one.")
            )
        }
    }

    // MARK: - Actions

    private func messageUser(_ userId: String) {
        Task {
            do {
                let roomId = try await matrixService.createDirectMessage(userId: userId)
                roomInfo = nil
                selectedRoomId = roomId
            } catch {
                errorReporter.report(.dmCreationFailed(error.localizedDescription))
            }
        }
    }

    private func openSettings(of space: RoomSummary) {
        // The sheet edits a snapshot of the space, so it is fetched first
        // rather than shown empty and filled in.
        Task {
            guard let details = await matrixService.roomDetails(roomId: space.id) else {
                errorReporter.report(.roomNotFound(space.name))
                return
            }
            spaceSettingsItem = SpaceSettingsItem(id: space.id, details: details)
        }
    }

    private func leave(_ space: RoomSummary) {
        Task {
            do {
                let children = try await matrixService.leaveSpace(spaceId: space.id)
                leaveSpaceItem = LeaveSpaceItem(id: space.id, name: space.name, children: children)
            } catch {
                errorReporter.report(.roomLeaveFailed(error.localizedDescription))
            }
        }
    }

    private func handleRoomTap(_ identifier: String) {
        if let joined = matrixService.rooms.first(where: { $0.id == identifier || $0.canonicalAlias == identifier }) {
            selectedRoomId = joined.id
            return
        }
        previewingLinkedRoom = identifier.hasPrefix("#")
            ? DirectoryRoom(roomId: identifier, alias: identifier)
            : DirectoryRoom(roomId: identifier)
    }

    private func join(_ room: DirectoryRoom) {
        Task {
            do {
                try await matrixService.joinRoom(idOrAlias: room.alias ?? room.roomId)
                previewingLinkedRoom = nil
                selectedRoomId = matrixService.rooms.first {
                    $0.id == room.roomId || ($0.canonicalAlias != nil && $0.canonicalAlias == room.alias)
                }?.id ?? room.roomId
            } catch {
                errorReporter.report(.roomJoinFailed(error.localizedDescription))
            }
        }
    }
}

/// A thread open over the conversation.
struct ThreadSelection: Identifiable {
    let roomId: String
    let rootEventId: String
    var id: String { rootEventId }
}

/// The room's info sheet, opened on the room or on one of its members.
struct RoomInfoSelection: Identifiable {
    let roomId: String
    let profile: UserProfile?
    var id: String { roomId + (profile?.userId ?? "") }
}

/// The Mac's inspector column, as a sheet.
private struct RoomInfoSheet: View {
    let selection: RoomInfoSelection
    let onMessageUser: (String) -> Void
    let onScrollToMessage: (String) -> Void
    @State private var selectedProfile: UserProfile?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TimelineInspectorView(
                roomId: selection.roomId,
                context: .room,
                selectedProfile: $selectedProfile,
                onMessageUser: onMessageUser,
                onScrollToMessage: onScrollToMessage
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear { selectedProfile = selection.profile }
    }
}

/// The Mac's settings window, as a sheet of the same tabs.
private struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                NavigationLink { SettingsAccountTab().navigationTitle("Account") } label: {
                    Label("Account", systemImage: "person.crop.circle")
                }
                NavigationLink { SettingsAppearanceTab().navigationTitle("Appearance") } label: {
                    Label("Appearance", systemImage: "paintbrush")
                }
                NavigationLink { SettingsBehaviorTab().navigationTitle("Behavior") } label: {
                    Label("Behavior", systemImage: "gearshape")
                }
                NavigationLink { SettingsNotificationsTab().navigationTitle("Notifications") } label: {
                    Label("Notifications", systemImage: "bell")
                }
                NavigationLink { SettingsSessionsTab().navigationTitle("Sessions") } label: {
                    Label("Sessions", systemImage: "iphone")
                }
                NavigationLink { SettingsEncryptionTab().navigationTitle("Encryption") } label: {
                    Label("Encryption", systemImage: "lock.fill")
                }
                NavigationLink { SettingsAcknowledgementsTab().navigationTitle("Acknowledgements") } label: {
                    Label("Acknowledgements", systemImage: "doc.text")
                }
                AppLockSettingsSection()
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// The account's own photo, or its initials, on the button that opens the
/// account and spaces menu, as Messages and Mail show the person signed in.
private struct AccountAvatar: View {
    @Environment(\.matrixService) private var matrixService
    @State private var name = ""
    @State private var avatarURL: String?

    var body: some View {
        AvatarView(name: name.isEmpty ? (matrixService.userId() ?? "?") : name,
                   mxcURL: avatarURL, size: 30, colorID: matrixService.userId())
            .accessibilityLabel("Account and Spaces")
            // Again as sync comes and goes, so a photo changed in the
            // settings or on another device shows up.
            .task(id: matrixService.syncState) {
                name = await matrixService.userDisplayName() ?? ""
                avatarURL = await matrixService.userAvatarURL()
            }
    }
}
