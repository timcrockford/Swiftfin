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
/// A single chronological home row across the user's eligible libraries.
/// Fetch only the newest page from each library, rather than scanning every item.
struct CombinedLatestLibrary: BaseItemKindLibrary {

    let hasNextPage = false
    let libraryItemTypes: [BaseItemKind]
    let parent: TitledLibraryParent
    let parentIDs: [String]

    init(itemType: BaseItemKind, title: String, id: String, parentIDs: [String]) {
        self.libraryItemTypes = [itemType]
        self.parent = .init(title: title, id: id)
        self.parentIDs = parentIDs
    }

    func retrievePage(
        environment: Empty,
        pageState: LibraryPageState
    ) async throws -> [ItemPatch] {
        guard pageState.pageOffset == 0 else { return [] }

        var candidates: [ItemPatch] = []
        for parentID in parentIDs {
            try Task.checkCancellation()

            var parameters = Paths.GetItemsParameters()
            parameters.userID = pageState.userSession.user.id
            parameters.parentID = parentID
            parameters.includeItemTypes = libraryItemTypes
            parameters.isRecursive = true
            parameters.enableUserData = true
            parameters.enableTotalRecordCount = false
            parameters.fields = PosterSubtitleField.itemFields + [.dateCreated]
            parameters.sortBy = [.dateCreated]
            parameters.sortOrder = [.descending]
            parameters.limit = pageState.pageSize

            let response = try await pageState.userSession.client.send(Paths.getItems(parameters: parameters))
            candidates.append(contentsOf: try response.patches())
        }

        // Each library is already ordered by DateCreated. Sorting their bounded
        // union produces the global newest items without grouping by series.
        var seen = Set<String>()
        let sorted = candidates.sorted {
            let lhs = $0.value.dateCreated ?? .distantPast
            let rhs = $1.value.dateCreated ?? .distantPast
            if lhs == rhs { return ($0.value.id ?? "") < ($1.value.id ?? "") }
            return lhs > rhs
        }

        return Array(sorted.filter { patch in
            guard let id = patch.value.id else { return false }
            return seen.insert(id).inserted
        }.prefix(pageState.pageSize))
    }
}
#endif
