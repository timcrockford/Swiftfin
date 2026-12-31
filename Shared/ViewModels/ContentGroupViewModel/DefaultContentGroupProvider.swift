//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Combine
import Defaults
import FactoryKit
import Foundation
import JellyfinAPI
import SwiftUI

struct DefaultContentGroupProvider: ContentGroupProvider {

    @Injected(\.currentUserSession)
    var userSession: UserSession?

    let id: String = "default-content-group-provider"

    var displayText: Text {
        L10n.home
    }

    var refreshRequests: AnyPublisher<ContentGroupRefreshRequest, Never> {
        let libraryChanges: AnyPublisher<ContentGroupRefreshRequest, Never> = userSession?.userLibraryChanges
            .map { ContentGroupRefreshRequest() }
            .eraseToAnyPublisher() ?? Combine.Empty().eraseToAnyPublisher()

        #if os(iOS)
        let settingChanges = Defaults.publisher(
            keys: [
                .Customization.Home.showRecentlyAdded,
                .Customization.Home.showRecentlyPlayed,
                .Customization.Home.customizeRecentlyAdded,
                .Customization.Home.splitRecentlyAddedByMediaType,
                .Customization.Home.splitRecentlyAddedTVByLibrary,
                .Customization.Home.splitRecentlyAddedMoviesByLibrary,
                .Customization.Home.recentlyAddedGrouping,
                .Customization.Home.recentlyAddedTVFirst,
                .Customization.Home.recentlyAddedHideWatched,
                .Customization.Home.recentlyAddedItemLimit,
                .Customization.Home.recentlyAddedShowLatestLibraries,
            ],
            options: []
        )
        .map { ContentGroupRefreshRequest() }
        .receive(on: RunLoop.main)

        return libraryChanges.merge(with: settingChanges).eraseToAnyPublisher()
        #else
        return libraryChanges
        #endif
    }

    func makeGroups(environment: Empty) async throws -> [any ContentGroup] {
        guard let userSession else { return [] }

        let parameters = Paths.GetUserViewsParameters(userID: userSession.user.id)
        let userViewsPath = Paths.getUserViews(parameters: parameters)
        let userViews = try await userSession.send(userViewsPath)
        let excludedLibraryIDs = userSession.userData.configuration?.latestItemsExcludes ?? []

        let resolvedUserViews = (userViews.value.items ?? [])
            .subtracting(excludedLibraryIDs, using: \.id)
            .intersecting(
                [
                    .homevideos,
                    .movies,
                    .musicvideos,
                    .tvshows,
                ],
                using: \.collectionType
            )

        return _makeGroups(userViews: resolvedUserViews)
    }

    @ContentGroupBuilder
    private func _makeGroups(userViews: [BaseItemDto]) -> [any ContentGroup] {
        #if os(tvOS)
        let cinematicSelectionContentGroup = CinematicSelectionContentGroup(
            resumeLibrary: ResumeItemsLibrary(mediaTypes: [.video]),
            recentlyAddedLibrary: RecentlyAddedLibrary()
        )

        cinematicSelectionContentGroup
        #else
        PosterGroup(
            library: ResumeItemsLibrary(mediaTypes: [.video]),
            posterDisplayType: .landscape,
            posterSize: .medium,
            environment: .init(viewContext: .isInResume)
        )
        #endif

        PosterGroup(
            library: NextUpLibrary()
        )

        if Defaults[.Customization.Home.showRecentlyAdded] {
            #if os(tvOS)
            CinematicRecentlyAddedContentGroup(
                viewModel: cinematicSelectionContentGroup.viewModel
            )
            #else
            if Defaults[.Customization.Home.customizeRecentlyAdded] {
                customRecentlyAddedGroups(userViews: userViews)
            } else {
                // The existing Swiftfin Home layout remains the default.
                PosterGroup(
                    library: ItemLibrary(
                        parent: BaseItemDto(name: L10n.recentlyAdded.localizedCapitalized),
                        filters: .init(
                            itemTypes: [.movie, .series],
                            sortBy: [.dateCreated],
                            sortOrder: [.descending]
                        )
                    )
                )
            }
            #endif
        }

        if Defaults[.Customization.Home.showRecentlyPlayed] {
            PosterGroup(
                library: ItemLibrary(
                    parent: BaseItemDto(name: L10n.recentlyPlayed.localizedCapitalized),
                    filters: .init(
                        itemTypes: [.movie, .series],
                        sortBy: [.datePlayed],
                        sortOrder: [.descending],
                        traits: [.isPlayed]
                    )
                )
            )
        }

        PosterGroup(
            id: "programs-recommended",
            library: RecommendedProgramsLibrary(),
            posterDisplayType: .landscape,
            posterSize: .small
        )

        #if os(iOS)
        let showLatest = !Defaults[.Customization.Home.customizeRecentlyAdded] ||
            Defaults[.Customization.Home.recentlyAddedShowLatestLibraries]
        let remainingViews = showLatest ? userViews : []
        #else
        let remainingViews = userViews
        #endif

        remainingViews
            .map(LatestInLibrary.init)
            .map {
                PosterGroup(
                    library: $0,
                    posterDisplayType: .landscape
                )
            }
    }

    #if os(iOS)
    private func customRecentlyAddedGroups(userViews: [BaseItemDto]) -> [any ContentGroup] {
        let grouping = Defaults[.Customization.Home.recentlyAddedGrouping]
        let hideWatched = Defaults[.Customization.Home.recentlyAddedHideWatched]
        let limit = min(50, max(10, Defaults[.Customization.Home.recentlyAddedItemLimit]))
        let split = Defaults[.Customization.Home.splitRecentlyAddedByMediaType]
        let movieViews = userViews.filter { $0.collectionType == .movies && $0.id != nil }
        let tvViews = userViews.filter { $0.collectionType == .tvshows && $0.id != nil }

        func sources(_ views: [BaseItemDto], type: BaseItemKind) -> [CombinedLatestLibrary.Source] {
            views.compactMap { view in
                guard let id = view.id else { return nil }
                return .init(parentID: id, itemType: type)
            }
        }

        func group(
            id: String,
            title: String,
            sources: [CombinedLatestLibrary.Source],
            displayType: PosterDisplayType = .portrait
        ) -> PosterGroup<CombinedLatestLibrary> {
            PosterGroup(
                id: id,
                library: CombinedLatestLibrary(
                    title: title,
                    id: id,
                    sources: sources,
                    grouping: grouping,
                    hideWatched: hideWatched,
                    itemLimit: limit
                ),
                posterDisplayType: displayType,
                pageSize: limit
            )
        }

        let movieSources = sources(movieViews, type: .movie)
        let tvSources = sources(tvViews, type: .episode)

        guard split else {
            let allSources = movieSources + tvSources
            guard !allSources.isEmpty else { return [] }
            return [group(id: "custom-recently-added", title: L10n.recentlyAdded.localizedCapitalized, sources: allSources)]
        }

        var movieGroups: [PosterGroup<CombinedLatestLibrary>] = []
        if Defaults[.Customization.Home.splitRecentlyAddedMoviesByLibrary] {
            for view in movieViews {
                guard let id = view.id else { continue }
                movieGroups.append(group(
                    id: "recently-added-movies-\(id)",
                    title: L10n.recentlyAddedInLibrary(view.displayTitle),
                    sources: sources([view], type: .movie)
                ))
            }
        } else if !movieSources.isEmpty {
            movieGroups.append(group(id: "recently-added-movies", title: L10n.recentlyAddedMovies, sources: movieSources))
        }

        var tvGroups: [PosterGroup<CombinedLatestLibrary>] = []
        let tvDisplayType: PosterDisplayType = grouping == .episode ? .landscape : .portrait
        if Defaults[.Customization.Home.splitRecentlyAddedTVByLibrary] {
            for view in tvViews {
                guard let id = view.id else { continue }
                tvGroups.append(group(
                    id: "recently-added-tv-\(id)",
                    title: L10n.recentlyAddedInLibrary(view.displayTitle),
                    sources: sources([view], type: .episode),
                    displayType: tvDisplayType
                ))
            }
        } else if !tvSources.isEmpty {
            let title: String
            switch grouping {
            case .episode: title = L10n.recentlyAddedEpisodes
            case .season: title = L10n.recentlyAddedSeasons
            case .series: title = L10n.recentlyAddedTVShows
            }
            tvGroups.append(group(id: "recently-added-tv", title: title, sources: tvSources, displayType: tvDisplayType))
        }

        return Defaults[.Customization.Home.recentlyAddedTVFirst]
            ? tvGroups + movieGroups
            : movieGroups + tvGroups
    }
    #endif
}
