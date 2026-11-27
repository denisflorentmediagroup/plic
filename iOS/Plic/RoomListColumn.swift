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

/// The room list, or, while a search is typed, the rooms and messages that
/// match it: the Mac's sidebar search, in the search field under the title.
struct RoomListColumn: View {
    @Environment(\.matrixService) private var matrixService
    @Environment(\.errorReporter) private var errorReporter
    @Environment(AppActions.self) private var appActions

    @Binding var selectedRoomId: String?
    @Binding var selectedSpaceId: String?
    @Binding var focusedMessageId: String?

    @State private var searchModel = SearchViewModel()
    @State private var isSearching = false
    @State private var messageSearchService: (any MessageSearchServiceProtocol)?
    @State private var messageSearchTask: Task<Void, Never>?

    var body: some View {
        Group {
            if searchModel.isActive {
                SearchResultsList(
                    rooms: searchModel.filteredRooms(from: matrixService.rooms, spaceId: selectedSpaceId),
                    searchModel: searchModel,
                    selectedRoomId: $selectedRoomId,
                    onLoadMoreMessages: loadMoreMessageResults,
                    onMessageSelected: { roomId, eventId in
                        isSearching = false
                        selectedRoomId = roomId
                        Task {
                            // Once the conversation is on screen to scroll.
                            try? await Task.sleep(for: .milliseconds(300))
                            focusedMessageId = eventId
                        }
                    }
                )
            } else {
                RoomListView(selectedRoomId: $selectedRoomId, selectedSpaceId: $selectedSpaceId)
            }
        }
        .searchable(text: $searchModel.searchText, isPresented: $isSearching, prompt: "Search")
        .onSubmit(of: .search) { triggerMessageSearch() }
        .onChange(of: searchModel.searchText) {
            if searchModel.isActive {
                triggerMessageSearch()
            } else {
                clearMessageResults()
            }
        }
        // Closing the search drops its results, not just hides them: they
        // are decrypted messages.
        .onChange(of: isSearching) { _, searching in
            if !searching { searchModel.dismiss(); clearMessageResults() }
        }
        // ⌘F, from the menu bar or a hardware keyboard.
        .onChange(of: appActions.focusSearch) { _, shouldFocus in
            guard shouldFocus else { return }
            appActions.focusSearch = false
            isSearching = true
        }
        .onAppear {
            messageSearchService = matrixService.makeMessageSearchService()
        }
    }

    private func clearMessageResults() {
        messageSearchTask?.cancel()
        messageSearchService?.cancel()
        searchModel.messageResults = []
        searchModel.hasMoreMessages = false
        searchModel.isSearchingMessages = false
    }

    private func triggerMessageSearch() {
        messageSearchTask?.cancel()
        let term = searchModel.searchText.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty, let service = messageSearchService else {
            clearMessageResults()
            return
        }
        searchModel.isSearchingMessages = true
        messageSearchTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            do {
                try await service.search(term: term, filter: nil)
                // A keystroke landing mid-request supersedes this one.
                guard !Task.isCancelled else { return }
                searchModel.messageResults = service.results
                searchModel.hasMoreMessages = service.hasMore
            } catch {
                // The SDK does not always report cancellation as a
                // CancellationError; the task says whether it was one.
                guard !Task.isCancelled else { return }
                report(error)
            }
            searchModel.isSearchingMessages = false
        }
    }

    private func loadMoreMessageResults() {
        guard let service = messageSearchService, service.hasMore, !searchModel.isSearchingMessages else { return }
        searchModel.isSearchingMessages = true
        messageSearchTask = Task {
            do {
                try await service.loadMore()
                guard !Task.isCancelled else { return }
                searchModel.messageResults = service.results
                searchModel.hasMoreMessages = service.hasMore
            } catch {
                guard !Task.isCancelled else { return }
                report(error)
            }
            searchModel.isSearchingMessages = false
        }
    }

    private func report(_ error: any Error) {
        if let relayError = error as? RelayError {
            errorReporter.report(relayError)
        } else if !(error is CancellationError) {
            errorReporter.report(.searchFailed(error.localizedDescription))
        }
    }
}
