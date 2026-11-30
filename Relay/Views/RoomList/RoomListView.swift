// Copyright 2026 Link Dupont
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

import os
import RelayInterface
import SwiftUI

/// The sidebar list of joined rooms with unread indicators, search filtering, and swipe-to-leave.
///
/// Pending invite rows appear at the top of the list, above joined rooms.
struct RoomListView: View {
    @Environment(\.matrixService) private var matrixService
    @Environment(\.errorReporter) private var errorReporter
    @Environment(AppActions.self) private var appActions
    @Binding var selectedRoomId: String?
    @Binding var selectedSpaceId: String?
    @AppStorage("roomSortOrder") private var sortOrder: RoomSortOrder = .lastMessage
    @AppStorage("roomSortDirection") private var sortDirection: RoomSortDirection = .descending
    @AppStorage("roomTypeFilter") private var typeFilter: RoomTypeFilter = .all
    @AppStorage("showArchivedRooms") private var showArchivedRooms = false
    @State private var roomToLeave: RoomSummary?
    @State private var showLeaveConfirmation = false
    @State private var verificationItem: VerificationItem?
    @State private var inviteToDecline: RoomSummary?
    @State private var showDeclineConfirmation = false
    #if os(iOS)
    @State private var hasShownRooms = false
    #endif

    /// How the rows move as rooms come, go and change places.
    private var listAnimation: Animation? {
        #if os(iOS)
        hasShownRooms ? .default : nil
        #else
        .default
        #endif
    }

    var body: some View {
        // Compute filtered results once per body evaluation to avoid
        // redundant filter + O(n log n) sort passes. Previously each
        // access to pinnedRooms / unpinnedRooms recomputed filteredRooms.
        let invites = pendingInvites
        let filtered = filteredRooms
        let pinned = filtered.filter(\.isFavourite)
        let unpinned = filtered.filter { !$0.isFavourite }

        List(selection: $selectedRoomId) {
            if !invites.isEmpty {
                Section {
                    ForEach(invites) { invite in
                        InviteListRow(
                            room: invite,
                            onAccept: { await acceptInvite(invite) },
                            onDecline: { confirmDecline(invite) }
                        )
                        .tag(invite.id)
                        .swipeActions(edge: .trailing) {
                            Button("Decline", systemImage: "xmark", role: .destructive) {
                                confirmDecline(invite)
                            }
                            Button("Accept", systemImage: "checkmark") {
                                Task { await acceptInvite(invite) }
                            }
                        }
                    }
                } header: {
                    Text("Invites")
                }
            }

            if !pinned.isEmpty {
                Section {
                    ForEach(pinned) { room in
                        RoomListRow(room: room)
                            .tag(room.id)
                            .swipeActions(edge: .trailing) {
                                Button("Leave", systemImage: "door.right.hand.open", role: .destructive, action: { confirmLeave(room) })
                                #if os(iOS)
                                muteSwipeButton(room)
                                #endif
                            }
                            #if os(iOS)
                            .swipeActions(edge: .leading) { leadingSwipeButtons(room) }
                            #endif
                            .contextMenu {
                                Button(
                                    room.isFavourite ? "Unpin" : "Pin",
                                    systemImage: room.isFavourite ? "pin.slash" : "pin",
                                    action: { toggleFavourite(room) }
                                )
                                Divider()
                                Button("Leave", systemImage: "door.right.hand.open", role: .destructive, action: { confirmLeave(room) })
                            }
                    }
                } header: {
                    Text("Pinned")
                }
            }

            Section {
                ForEach(unpinned) { room in
                    RoomListRow(room: room)
                        .tag(room.id)
                        .swipeActions(edge: .trailing) {
                            Button("Leave", systemImage: "door.right.hand.open", role: .destructive, action: { confirmLeave(room) })
                            #if os(iOS)
                            muteSwipeButton(room)
                            #endif
                        }
                        #if os(iOS)
                        .swipeActions(edge: .leading) { leadingSwipeButtons(room) }
                        #endif
                        .contextMenu {
                            Button(
                                room.isFavourite ? "Unpin" : "Pin",
                                systemImage: room.isFavourite ? "pin.slash" : "pin",
                                action: { toggleFavourite(room) }
                            )
                            Divider()
                            Button("Leave", systemImage: "door.right.hand.open", role: .destructive, action: { confirmLeave(room) })
                        }
                }
            } header: {
                if !invites.isEmpty || !pinned.isEmpty {
                    Text("Rooms")
                }
            }
        }
        .animation(listAnimation, value: pinned.map(\.id))
        .animation(listAnimation, value: unpinned.map(\.id))
        #if os(iOS)
        // The rooms the list opens with appear in place; only the changes
        // that follow move.
        .onChange(of: filtered.isEmpty, initial: true) { _, isEmpty in
            if !isEmpty { hasShownRooms = true }
        }
        #endif
        .animation(.default, value: invites.map(\.id))
        .focusSectionOnMac()
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                roomDirectoryButton
                sortMenu
            }
        }
        .overlay {
            if matrixService.rooms.isEmpty {
                if matrixService.hasLoadedRooms {
                    ContentUnavailableView(
                        "No Rooms",
                        systemImage: "bubble.left.and.bubble.right",
                        description: Text("Join a room to start chatting.")
                    )
                } else {
                    ProgressView("Syncing...")
                }
            }
        }
        .onChange(of: appActions.roomStep) { oldValue, newValue in
            stepSelection(by: newValue - oldValue)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                OfflineBanner()
                SessionVerificationBanner(verificationItem: $verificationItem)
            }
        }
        .sheet(item: $verificationItem) { item in
            VerificationSheet(viewModel: item.viewModel)
        }
        .alert("Leave Room", isPresented: $showLeaveConfirmation, presenting: roomToLeave) { room in
            Button("Cancel", role: .cancel) {}
            Button("Leave", role: .destructive, action: { leaveRoom(room) })
        } message: { room in
            Text("Are you sure you want to leave \"\(room.name)\"? You'll need to be re-invited or rejoin manually.")
        }
        .alert("Decline Invitation", isPresented: $showDeclineConfirmation, presenting: inviteToDecline) { invite in
            Button("Cancel", role: .cancel) {}
            Button("Decline", role: .destructive, action: { declineInvite(invite) })
        } message: { invite in
            Text("Decline the invitation to \"\(invite.name)\"? You'll need to be re-invited to join later.")
        }
    }

    // MARK: - Public Rooms Directory

    private var roomDirectoryButton: some View {
        Menu {
            Button("New Message\u{2026}") {
                appActions.showNewMessage = true
            }
            Button("Create Room\u{2026}") {
                appActions.showCreateRoom = true
            }
            Button("Join Room\u{2026}") {
                appActions.showJoinRoom = true
            }
            Divider()
            Button("Public Rooms Directory\u{2026}") {
                appActions.showRoomDirectory = true
            }
        } label: {
            Label("Public Rooms Directory", systemImage: "plus.bubble")
        }
        .help("Public Rooms Directory")
    }

    // MARK: - Sort Menu

    private var sortMenu: some View {
        Menu {
            Section("Sort By") {
                ForEach(RoomSortOrder.allCases, id: \.self) { order in
                    Toggle(isOn: Binding(
                        get: { sortOrder == order },
                        set: { isOn in
                            if isOn {
                                withAnimation { sortOrder = order }
                            }
                        }
                    )) {
                        Label(order.label, systemImage: order.icon)
                    }
                }
            }

            Section("Order") {
                Toggle(isOn: Binding(
                    get: { sortDirection == .ascending },
                    set: { _ in withAnimation { sortDirection = .ascending } }
                )) {
                    Label("Ascending", systemImage: "arrow.up")
                }

                Toggle(isOn: Binding(
                    get: { sortDirection == .descending },
                    set: { _ in withAnimation { sortDirection = .descending } }
                )) {
                    Label("Descending", systemImage: "arrow.down")
                }
            }

            Section("Show") {
                ForEach(RoomTypeFilter.allCases, id: \.self) { filter in
                    Toggle(isOn: Binding(
                        get: { typeFilter == filter },
                        set: { isOn in
                            if isOn {
                                withAnimation { typeFilter = filter }
                            }
                        }
                    )) {
                        Label(filter.label, systemImage: filter.icon)
                    }
                }
            }

            Section {
                Toggle(isOn: $showArchivedRooms.animation()) {
                    Label("Archived Rooms", systemImage: "archivebox")
                }
            }
        } label: {
            Label("Sort and Filter", systemImage: "line.3.horizontal.decrease")
        }
        .menuIndicator(.hidden)
    }
}

// MARK: - Actions

extension RoomListView {
    private func confirmLeave(_ room: RoomSummary) {
        roomToLeave = room
        showLeaveConfirmation = true
    }

    private func leaveRoom(_ room: RoomSummary) {
        if selectedRoomId == room.id {
            selectedRoomId = nil
        }
        Task {
            do {
                try await matrixService.leaveRoom(id: room.id)
            } catch {
                errorReporter.report(.roomLeaveFailed(error.localizedDescription))
            }
        }
    }

    /// Async so callers can show progress for the whole operation. The row's
    /// Join button awaits this, so returning early would clear its spinner
    /// before the join finished.
    private func acceptInvite(_ invite: RoomSummary) async {
        do {
            try await matrixService.acceptInvite(roomId: invite.id)
            // Wait briefly for the room list to sync, then select the room.
            try? await Task.sleep(for: .milliseconds(500))
            if let joined = matrixService.rooms.first(where: { $0.id == invite.id }) {
                selectedRoomId = joined.id
            }
        } catch {
            errorReporter.report(.roomJoinFailed(error.localizedDescription))
        }
    }

    #if os(iOS)
    // MARK: - Swipe Actions on iOS

    /// Read and pin, on the leading edge, as Messages and Mail have them.
    @ViewBuilder
    private func leadingSwipeButtons(_ room: RoomSummary) -> some View {
        if room.notificationCount > 0 || room.highlightCount > 0 {
            Button("Read", systemImage: "envelope.open") {
                let sendReceipt = UserDefaults.standard.object(forKey: "safety.sendReadReceipts") as? Bool ?? true
                Task { await matrixService.markAsRead(roomId: room.id, sendPublicReceipt: sendReceipt) }
            }
            .tint(.blue)
        }
        Button(room.isFavourite ? "Unpin" : "Pin", systemImage: room.isFavourite ? "pin.slash" : "pin") {
            toggleFavourite(room)
        }
        .tint(.yellow)
    }

    /// Mute, beside Leave: the room keeps its messages and stops notifying.
    private func muteSwipeButton(_ room: RoomSummary) -> some View {
        Button(room.isMuted ? "Unmute" : "Mute", systemImage: room.isMuted ? "bell" : "bell.slash") {
            Task {
                do {
                    if room.isMuted {
                        try await matrixService.restoreDefaultRoomNotificationMode(roomId: room.id)
                    } else {
                        try await matrixService.setRoomNotificationMode(roomId: room.id, mode: .mute)
                    }
                } catch {
                    errorReporter.report(.notificationSettingsFailed(error.localizedDescription))
                }
            }
        }
        .tint(.indigo)
    }
    #endif

    private func toggleFavourite(_ room: RoomSummary) {
        Task {
            do {
                try await matrixService.setFavourite(roomId: room.id, isFavourite: !room.isFavourite)
            } catch {
                errorReporter.report(.pinFailed(error.localizedDescription))
            }
        }
    }

    private func confirmDecline(_ invite: RoomSummary) {
        inviteToDecline = invite
        showDeclineConfirmation = true
    }

    private func declineInvite(_ invite: RoomSummary) {
        Task {
            do {
                try await matrixService.declineInvite(roomId: invite.id)
            } catch {
                errorReporter.report(.roomLeaveFailed(error.localizedDescription))
            }
        }
    }
}

// MARK: - Filtering & Sorting

extension RoomListView {
    /// Rooms with a pending invitation, shown at the top of the sidebar.
    fileprivate var pendingInvites: [RoomSummary] {
        matrixService.rooms.filter { $0.isInvited }
    }

    private static let perfSignposter = OSSignposter(
        subsystem: "im.plic.performance",
        category: "RoomList"
    )

    /// Moves the selection by `step` rows through the sidebar's current
    /// order, pinned rooms first, wrapping at either end.
    private func stepSelection(by step: Int) {
        let filtered = filteredRooms
        let ordered = filtered.filter(\.isFavourite) + filtered.filter { !$0.isFavourite }
        guard !ordered.isEmpty else { return }
        let current = ordered.firstIndex { $0.id == selectedRoomId } ?? (step > 0 ? -1 : 0)
        let next = ((current + step) % ordered.count + ordered.count) % ordered.count
        selectedRoomId = ordered[next].id
    }

    /// All joined rooms with the current space, type, search filter, and sort applied.
    private var filteredRooms: [RoomSummary] {
        let state = Self.perfSignposter.beginInterval(
            "filterRooms" as StaticString,
            "\(matrixService.rooms.count) total"
        )
        var rooms = matrixService.rooms.filter { !$0.isInvited }

        // Apply space filter.
        if let selectedSpaceId {
            rooms = rooms.filter { $0.parentSpaceIds.contains(selectedSpaceId) }
        }

        // Apply type filter.
        switch typeFilter {
        case .all:
            break
        case .rooms:
            rooms = rooms.filter { !$0.isDirect }
        case .directMessages:
            rooms = rooms.filter { $0.isDirect }
        }

        // Exclude tombstoned (upgraded) rooms unless the user has opted
        // to see archived rooms.
        if !showArchivedRooms {
            rooms = rooms.filter { $0.successorRoomId == nil }
        }

        // Apply sort.
        rooms.sort(by: roomComparator)

        Self.perfSignposter.endInterval(
            "filterRooms" as StaticString,
            state,
            "\(rooms.count) after filter+sort"
        )
        return rooms
    }



    /// A reusable comparator for sorting rooms by the current sort settings.
    private var roomComparator: (RoomSummary, RoomSummary) -> Bool {
        { lhs, rhs in
            // Muted rooms always sort to the bottom, regardless of direction.
            if lhs.isMuted != rhs.isMuted {
                return rhs.isMuted
            }

            let result: ComparisonResult
            switch sortOrder {
            case .lastMessage:
                // Muted rooms don't participate in recency sort; order alphabetically.
                if lhs.isMuted {
                    result = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                } else {
                    switch (lhs.lastMessageTimestamp, rhs.lastMessageTimestamp) {
                    // swiftlint:disable:next identifier_name
                    case (.some(let l), .some(let r)):
                        result = l < r ? .orderedAscending : (l > r ? .orderedDescending : .orderedSame)
                    default:
                        // When one or both rooms lack a cached timestamp,
                        // preserve the SDK's sliding-sync order (which is
                        // recency-based). Swift's sort is stable, so
                        // returning .orderedSame keeps the original position.
                        result = .orderedSame
                    }
                }
            case .name:
                result = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            }

            return sortDirection == .ascending
                ? result == .orderedAscending
                : result == .orderedDescending
        }
    }
}

// MARK: - Previews

#Preview("Room Rows") {
    @Previewable @State var sel: String?
    @Previewable @State var space: String?
    RoomListView(
        selectedRoomId: $sel,
        selectedSpaceId: $space
    )
    .environment(\.matrixService, PreviewMatrixService())
    .environment(AppActions())
    .frame(width: 300, height: 400)
}

#Preview("Empty State") {
    RoomListView(
        selectedRoomId: .constant(nil),
        selectedSpaceId: .constant(nil)
    )
    .environment(AppActions())
    .frame(width: 300, height: 400)
}
