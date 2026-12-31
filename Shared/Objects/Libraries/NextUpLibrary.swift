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

enum NextUpStartingPoint: String, CaseIterable, RawValueStorable {
    case serverDefault
    case earliestSeason
    case earliestEpisode

    var title: String {
        switch self {
        case .serverDefault: L10n.nextUpStartingPointDefault
        case .earliestSeason: L10n.nextUpStartingPointSeason
        case .earliestEpisode: L10n.nextUpStartingPointEpisode
        }
    }
}

struct NextUpLibrary: BaseItemKindLibrary {

    struct Environment: WithDefaultValue {

        var enableRewatching: Bool
        var maxNextUp: TimeInterval

        var startingPoint: NextUpStartingPoint = .serverDefault

        static var `default`: Self {
            .init(
                enableRewatching: Defaults[.Customization.Home.resumeNextUp],
                maxNextUp: Defaults[.Customization.Home.maxNextUp],
                startingPoint: Defaults[.Customization.Home.nextUpStartingPoint]
            )
        }
    }

    let libraryItemTypes: [BaseItemKind] = [.episode]
    let parent: TitledLibraryParent = .init(title: L10n.nextUp, id: "next-up")

    func shouldRefreshForUserDataChange(environment: Environment) -> Bool {
        true
    }

    func retrievePage(
        environment: Environment,
        pageState: LibraryPageState
    ) async throws -> [ItemPatch] {
        if environment.startingPoint != .serverDefault {
            return try await retrieveCustomPage(environment: environment, pageState: pageState)
        }

        var parameters = Paths.GetNextUpParameters()
        parameters.enableRewatching = environment.enableRewatching
        parameters.enableUserData = true
        parameters.fields = PosterSubtitleField.itemFields
        parameters.limit = pageState.pageSize
        parameters.startIndex = pageState.pageOffset

        if environment.maxNextUp > 0 {
            parameters.nextUpDateCutoff = Date.now.addingTimeInterval(-environment.maxNextUp)
        }

        let request = Paths.getNextUp(parameters: parameters)
        let response = try await pageState.userSession.client.send(request)

        return try pageState.items(from: response)
    }

    // Played and resumable history are separate streams: the server's Next Up
    // list alone would miss shows whose newest episode has already been watched.
    private struct HistoryCursor {
        var offset = 0
        var items: [BaseItemDto] = []
        var exhausted = false
    }

    private struct EpisodePosition: Comparable, Hashable {
        let season: Int
        let episode: Int

        init?(_ item: BaseItemDto) {
            // Specials and unnumbered episodes do not define the main watch order.
            guard let season = item.parentIndexNumber, season > 0,
                  let episode = item.indexNumber, episode > 0
            else { return nil }

            self.season = season
            self.episode = episode
        }

        static func < (lhs: Self, rhs: Self) -> Bool {
            (lhs.season, lhs.episode) < (rhs.season, rhs.episode)
        }
    }

    private static let batchSize = 100

    private func episodeParameters(pageState: LibraryPageState) -> Paths.GetItemsParameters {
        var parameters = Paths.GetItemsParameters()
        parameters.userID = pageState.userSession.user.id
        parameters.includeItemTypes = [.episode]
        parameters.isRecursive = true
        parameters.isMissing = false
        parameters.enableUserData = true
        parameters.enableTotalRecordCount = false
        return parameters
    }

    private func fillHistory(
        _ cursor: HistoryCursor,
        filter: JellyfinAPI.ItemFilter,
        pageState: LibraryPageState
    ) async throws -> HistoryCursor {
        guard cursor.items.isEmpty, !cursor.exhausted else { return cursor }
        try Task.checkCancellation()

        var parameters = episodeParameters(pageState: pageState)
        parameters.filters = [filter]
        parameters.sortBy = [.datePlayed]
        parameters.sortOrder = [.descending]
        parameters.limit = Self.batchSize
        parameters.startIndex = cursor.offset

        let response = try await pageState.userSession.client.send(Paths.getItems(parameters: parameters))
        let items = response.value.items ?? []
        return HistoryCursor(
            offset: cursor.offset + items.count,
            items: items,
            exhausted: items.count < Self.batchSize
        )
    }

    private func retrieveCustomPage(
        environment: Environment,
        pageState: LibraryPageState
    ) async throws -> [ItemPatch] {
        let cutoff = environment.maxNextUp > 0
            ? Date.now.addingTimeInterval(-environment.maxNextUp)
            : Date.distantPast
        let end = pageState.pageOffset + pageState.pageSize
        var played = HistoryCursor()
        var resumable = HistoryCursor()
        var seenSeries = Set<String>()
        var selectedIDs: [String] = []

        // Merge the two descending activity streams. Stop once this page is
        // filled instead of downloading the entire user's viewing history.
        while selectedIDs.count < end {
            try Task.checkCancellation()
            played = try await fillHistory(played, filter: .isPlayed, pageState: pageState)
            resumable = try await fillHistory(resumable, filter: .isResumable, pageState: pageState)

            let playedDate = played.items.first?.userData?.lastPlayedDate ?? .distantPast
            let resumableDate = resumable.items.first?.userData?.lastPlayedDate ?? .distantPast
            guard !played.items.isEmpty || !resumable.items.isEmpty else { break }

            let item: BaseItemDto
            if !played.items.isEmpty && (resumable.items.isEmpty || playedDate >= resumableDate) {
                item = played.items.removeFirst()
            } else {
                item = resumable.items.removeFirst()
            }

            if (item.userData?.lastPlayedDate ?? .distantPast) < cutoff { break }
            guard EpisodePosition(item) != nil,
                  let seriesID = item.seriesID,
                  seenSeries.insert(seriesID).inserted
            else { continue }

            if let id = try await nextEpisodeID(
                seriesID: seriesID,
                startingPoint: environment.startingPoint,
                pageState: pageState
            ) {
                selectedIDs.append(id)
            }
        }

        let pageIDs = Array(selectedIDs.dropFirst(pageState.pageOffset))
        guard !pageIDs.isEmpty else { return [] }

        // Only hydrate poster metadata for the actual visible results.
        var parameters = episodeParameters(pageState: pageState)
        parameters.ids = pageIDs
        parameters.fields = PosterSubtitleField.itemFields
        let response = try await pageState.userSession.client.send(Paths.getItems(parameters: parameters))
        var patches: [String: ItemPatch] = [:]
        for patch in try response.patches() {
            if let id = patch.value.id { patches[id] = patch }
        }

        return pageIDs.compactMap { patches[$0] }
    }

    private func nextEpisodeID(
        seriesID: String,
        startingPoint: NextUpStartingPoint,
        pageState: LibraryPageState
    ) async throws -> String? {
        var offset = 0
        var activity = Set<EpisodePosition>()
        var unwatched: [EpisodePosition: String] = [:]

        // Inspect the full series history, including activity older than the
        // Next Up date cutoff. That cutoff applies to the show's latest activity,
        // not to its earliest viewing boundary.
        while true {
            try Task.checkCancellation()

            var parameters = episodeParameters(pageState: pageState)
            parameters.parentID = seriesID
            parameters.sortBy = [.parentIndexNumber, .indexNumber]
            parameters.sortOrder = [.ascending]
            parameters.limit = Self.batchSize
            parameters.startIndex = offset

            let response = try await pageState.userSession.client.send(Paths.getItems(parameters: parameters))
            let items = response.value.items ?? []

            for item in items {
                guard let position = EpisodePosition(item),
                      let id = item.id,
                      let userData = item.userData
                else { continue }

                if userData.isPlayed == true || (userData.playbackPositionTicks ?? 0) > 0 {
                    activity.insert(position)
                } else if unwatched[position] == nil {
                    unwatched[position] = id
                }
            }

            if items.count < Self.batchSize { break }
            offset += items.count
        }

        guard let earliest = activity.min() else { return nil }

        // A watched or partially watched copy disqualifies other copies of
        // the same numbered episode. Resume items stay in Continue Watching.
        let next = unwatched.keys.filter { position in
            guard !activity.contains(position) else { return false }

            switch startingPoint {
            case .serverDefault: return false
            case .earliestSeason: return position.season >= earliest.season
            case .earliestEpisode: return position > earliest
            }
        }.min()

        return next.flatMap { unwatched[$0] }
    }

    func includes(_ element: ItemEntry, environment: Environment) -> Bool {
        guard environment.startingPoint != .serverDefault else { return true }
        let userData = element.item.confirmedUserData
        return userData?.isPlayed != true && (userData?.playbackPositionTicks ?? 0) == 0
    }
}
