//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Defaults
import Foundation
import JellyfinAPI

struct RecentlyAddedLibrary: BaseItemKindLibrary {

    let libraryItemTypes: [BaseItemKind] = [.movie, .series]
    let parent: TitledLibraryParent = .init(title: L10n.recentlyAdded.localizedCapitalized, id: "recently-added")

    func retrievePage(
        environment: Empty,
        pageState: LibraryPageState
    ) async throws -> [ItemPatch] {
        var parameters = Paths.GetItemsParameters()
        parameters.enableUserData = true
        parameters.fields = PosterSubtitleField.itemFields
        parameters.includeItemTypes = [.movie, .series]
        parameters.isRecursive = true
        parameters.limit = pageState.pageSize
        parameters.sortBy = [.dateCreated]
        parameters.sortOrder = [.descending]
        parameters.startIndex = pageState.pageOffset
        parameters.userID = pageState.userSession.user.id

        let request = Paths.getItems(parameters: parameters)
        let response = try await pageState.userSession.client.send(request)

        return try pageState.items(from: response)
    }
}

enum RecentlyAddedGrouping: String, CaseIterable, RawValueStorable {
    case episode
    case season
    case series

    var title: String {
        switch self {
        case .episode: L10n.recentlyAddedIndividualEpisodes
        case .season: L10n.recentlyAddedGroupBySeason
        case .series: L10n.recentlyAddedGroupByShow
        }
    }

    var itemType: BaseItemKind {
        switch self {
        case .episode: .episode
        case .season: .season
        case .series: .series
        }
    }

    func groupID(for item: BaseItemDto) -> String? {
        switch self {
        case .episode: item.id
        case .season: item.seasonID
        case .series: item.seriesID
        }
    }
}

/// Combines the latest playable items from the selected, accessible libraries.
/// Grouped TV rows are ranked by the latest eligible episode, not the parent's date.
struct CombinedLatestLibrary: BaseItemKindLibrary {

    struct Source {
        let parentID: String
        let itemType: BaseItemKind
    }

    private struct Candidate {
        let id: String
        let date: Date
        let patch: ItemPatch?
    }

    private struct SourceCursor {
        var offset = 0
        var buffer: [Candidate] = []
        var exhausted = false
    }

    private struct BrowseState {
        var cursors: [SourceCursor]
        var seen = Set<String>()
        var returnedCount = 0
    }

    // Each expanded library has its own cache. Keep raw source offsets and
    // grouping identities across pages, rather than rescanning earlier episodes.
    @MainActor
    private final class BrowseCache {
        var state: BrowseState?
        var requestID: UUID?
    }

    private let browseCache = BrowseCache()
    private let title: String
    var hasNextPage: Bool { itemLimit == nil }
    var preservesLoadedPagesOnBackgroundRefresh: Bool { itemLimit == nil }
    let libraryItemTypes: [BaseItemKind]
    let parent: TitledLibraryParent
    let sources: [Source]
    let grouping: RecentlyAddedGrouping
    let hideWatched: Bool
    let itemLimit: Int?

    init(
        title: String,
        id: String,
        sources: [Source],
        grouping: RecentlyAddedGrouping,
        hideWatched: Bool,
        itemLimit: Int?
    ) {
        self.title = title
        self.parent = .init(title: title, id: id)
        self.sources = sources
        self.grouping = grouping
        self.hideWatched = hideWatched
        self.itemLimit = itemLimit
        var types: [BaseItemKind] = []
        if sources.contains(where: { $0.itemType == .movie }) { types.append(.movie) }
        if sources.contains(where: { $0.itemType == .episode }) { types.append(grouping.itemType) }
        self.libraryItemTypes = types
    }

    func expandedLibrary() -> Self {
        // Read the current preference on navigation; changing it does not
        // require rebuilding the Home preview or refreshing other sections.
        guard Defaults[.Customization.Home.recentlyAddedInfiniteScroll] else { return self }

        // A fresh cursor per navigation, independent of the Home preview.
        return Self(
            title: title,
            id: parent.pagingLibraryID,
            sources: sources,
            grouping: grouping,
            hideWatched: hideWatched,
            itemLimit: nil
        )
    }

    func shouldRefreshForUserDataChange(environment: Empty) -> Bool {
        hideWatched
    }

    func includes(_ element: ItemEntry, environment: Empty) -> Bool {
        guard hideWatched else { return true }
        // A grouped row qualifies because an episode is unwatched. The server's
        // aggregate parent watch state is not the filter for that row.
        if element.value?.type == .series || element.value?.type == .season { return true }
        return element.item.confirmedUserData?.matches([.isUnplayed]) != false
    }

    func retrievePage(
        environment: Empty,
        pageState: LibraryPageState
    ) async throws -> [ItemPatch] {
        guard let itemLimit else {
            return try await retrieveBrowsePage(pageState: pageState)
        }
        guard pageState.pageOffset == 0 else { return [] }

        var candidates: [Candidate] = []
        for source in sources {
            candidates.append(contentsOf: try await latestCandidates(from: source, itemLimit: itemLimit, pageState: pageState))
        }

        // Each source contributes its newest distinct items. Merge by episode/movie
        // date, discarding duplicate IDs before limiting the combined collection.
        var seen = Set<String>()
        let sorted = candidates.sorted {
            if $0.date == $1.date { return $0.id < $1.id }
            return $0.date > $1.date
        }
        let selected = Array(sorted.filter { seen.insert($0.id).inserted }.prefix(itemLimit))

        return try await resolveCandidates(selected, pageState: pageState)
    }

    private func resolveCandidates(_ selected: [Candidate], pageState: LibraryPageState) async throws -> [ItemPatch] {
        // Resolve season/series cards in one request without modifying their dates.
        let parentIDs = selected.filter { $0.patch == nil }.map(\.id)
        var parents: [String: ItemPatch] = [:]
        if !parentIDs.isEmpty {
            var parameters = Paths.GetItemsParameters()
            parameters.userID = pageState.userSession.user.id
            parameters.ids = parentIDs
            parameters.isRecursive = true
            parameters.enableUserData = true
            parameters.enableTotalRecordCount = false
            parameters.fields = PosterSubtitleField.itemFields
            let response = try await pageState.userSession.client.send(Paths.getItems(parameters: parameters))
            for patch in try response.patches() {
                if let id = patch.value.id { parents[id] = patch }
            }
        }

        return selected.compactMap { $0.patch ?? parents[$0.id] }
    }

    private func latestCandidates(
        from source: Source,
        itemLimit: Int,
        pageState: LibraryPageState
    ) async throws -> [Candidate] {
        let isGrouped = source.itemType == .episode && grouping != .episode
        // Fetch further pages only when multiple episodes collapse into one card.
        let batchSize = isGrouped ? max(itemLimit, 100) : itemLimit
        var offset = 0
        var seen = Set<String>()
        var candidates: [Candidate] = []

        while candidates.count < itemLimit {
            try Task.checkCancellation()

            let parameters = sourceParameters(source, offset: offset, batchSize: batchSize, pageState: pageState)
            let response = try await pageState.userSession.client.send(Paths.getItems(parameters: parameters))
            let patches = try response.patches()
            for patch in patches {
                let item = patch.value
                let id = isGrouped ? grouping.groupID(for: item) : item.id
                guard let id, seen.insert(id).inserted else { continue }
                candidates.append(Candidate(id: id, date: item.dateCreated ?? .distantPast, patch: isGrouped ? nil : patch))
                if candidates.count == itemLimit { break }
            }

            if patches.count < batchSize { break }
            offset += patches.count
        }

        return candidates
    }

    private func sourceParameters(
        _ source: Source,
        offset: Int,
        batchSize: Int,
        pageState: LibraryPageState
    ) -> Paths.GetItemsParameters {
        let isGrouped = source.itemType == .episode && grouping != .episode
        var parameters = Paths.GetItemsParameters()
        parameters.userID = pageState.userSession.user.id
        parameters.parentID = source.parentID
        parameters.includeItemTypes = [source.itemType]
        parameters.isRecursive = true
        parameters.enableUserData = true
        parameters.enableTotalRecordCount = false
        parameters.fields = isGrouped ? [.dateCreated] : PosterSubtitleField.itemFields + [.dateCreated]
        parameters.sortBy = [.dateCreated]
        parameters.sortOrder = [.descending]
        parameters.limit = batchSize
        parameters.startIndex = offset
        if source.itemType == .episode {
            parameters.isMissing = false
        }
        if hideWatched {
            parameters.filters = [.isUnplayed]
        }

        return parameters
    }

    private func retrieveBrowsePage(pageState: LibraryPageState) async throws -> [ItemPatch] {
        let requestID = UUID()
        browseCache.requestID = requestID
        let emptyState = BrowseState(cursors: Array(repeating: SourceCursor(), count: sources.count))
        var state = emptyState

        if pageState.pageOffset > 0,
           let cached = browseCache.state,
           cached.returnedCount == pageState.pageOffset {
            state = cached
        }

        // A cancelled or superseded request may leave a mismatched cursor.
        // Rebuild only in that case; normal forward scrolling reuses the cache.
        while state.returnedCount < pageState.pageOffset {
            let count = min(pageState.pageSize, pageState.pageOffset - state.returnedCount)
            let result = try await nextBrowsePage(state: state, count: count, pageState: pageState)
            state = result.state
            guard !result.patches.isEmpty else { return [] }
        }

        let result = try await nextBrowsePage(state: state, count: pageState.pageSize, pageState: pageState)
        try Task.checkCancellation()
        guard browseCache.requestID == requestID else { throw CancellationError() }
        browseCache.state = result.state
        return result.patches
    }

    private func nextBrowsePage(
        state initialState: BrowseState,
        count: Int,
        pageState: LibraryPageState
    ) async throws -> (state: BrowseState, patches: [ItemPatch]) {
        var state = initialState
        var patches: [ItemPatch] = []

        while patches.count < count {
            var selected: [Candidate] = []
            while selected.count < count - patches.count {
                try Task.checkCancellation()

                // Refill only exhausted buffers. Each source is independently
                // sorted newest first, so merge their heads by creation date.
                for index in sources.indices {
                    state.cursors[index] = try await fillCursor(
                        state.cursors[index],
                        source: sources[index],
                        pageState: pageState
                    )
                }

                var bestIndex: Int?
                for index in sources.indices {
                    guard let candidate = state.cursors[index].buffer.first else { continue }
                    if let best = bestIndex {
                        let current = state.cursors[best].buffer[0]
                        if candidate.date > current.date || (candidate.date == current.date && candidate.id < current.id) {
                            bestIndex = index
                        }
                    } else {
                        bestIndex = index
                    }
                }

                guard let bestIndex else { break }
                let candidate = state.cursors[bestIndex].buffer.removeFirst()
                if state.seen.insert(candidate.id).inserted {
                    selected.append(candidate)
                }
            }

            guard !selected.isEmpty else { break }
            // A parent can disappear between the episode and parent requests.
            // Refill the page in that case instead of ending pagination early.
            patches.append(contentsOf: try await resolveCandidates(selected, pageState: pageState))
        }

        state.returnedCount += patches.count
        return (state, patches)
    }

    private func fillCursor(
        _ initialCursor: SourceCursor,
        source: Source,
        pageState: LibraryPageState
    ) async throws -> SourceCursor {
        var cursor = initialCursor
        let isGrouped = source.itemType == .episode && grouping != .episode
        let batchSize = isGrouped ? max(pageState.pageSize, 100) : pageState.pageSize

        while cursor.buffer.isEmpty, !cursor.exhausted {
            try Task.checkCancellation()
            let parameters = sourceParameters(source, offset: cursor.offset, batchSize: batchSize, pageState: pageState)
            let response = try await pageState.userSession.client.send(Paths.getItems(parameters: parameters))
            let rawCount = response.value.items?.count ?? 0
            cursor.offset += rawCount
            cursor.exhausted = rawCount < batchSize

            cursor.buffer = try response.patches().compactMap { patch in
                let item = patch.value
                guard let id = isGrouped ? grouping.groupID(for: item) : item.id else { return nil }
                return Candidate(id: id, date: item.dateCreated ?? .distantPast, patch: isGrouped ? nil : patch)
            }
            .sorted {
                if $0.date == $1.date { return $0.id < $1.id }
                return $0.date > $1.date
            }
        }

        return cursor
    }
}
