//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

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

#if os(iOS)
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

    let hasNextPage = false
    let libraryItemTypes: [BaseItemKind]
    let parent: TitledLibraryParent
    let sources: [Source]
    let grouping: RecentlyAddedGrouping
    let hideWatched: Bool
    let itemLimit: Int

    init(
        title: String,
        id: String,
        sources: [Source],
        grouping: RecentlyAddedGrouping,
        hideWatched: Bool,
        itemLimit: Int
    ) {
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
        guard pageState.pageOffset == 0 else { return [] }

        var candidates: [Candidate] = []
        for source in sources {
            candidates.append(contentsOf: try await latestCandidates(from: source, pageState: pageState))
        }

        // Each source contributes its newest distinct items. Merge by episode/movie
        // date, discarding duplicate IDs before limiting the combined collection.
        var seen = Set<String>()
        let sorted = candidates.sorted {
            if $0.date == $1.date { return $0.id < $1.id }
            return $0.date > $1.date
        }
        let selected = Array(sorted.filter { seen.insert($0.id).inserted }.prefix(itemLimit))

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

    private func latestCandidates(from source: Source, pageState: LibraryPageState) async throws -> [Candidate] {
        let isGrouped = source.itemType == .episode && grouping != .episode
        // Fetch further pages only when multiple episodes collapse into one card.
        let batchSize = isGrouped ? max(itemLimit, 100) : itemLimit
        var offset = 0
        var seen = Set<String>()
        var candidates: [Candidate] = []

        while candidates.count < itemLimit {
            try Task.checkCancellation()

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
}
#endif
