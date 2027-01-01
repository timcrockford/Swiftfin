//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import Defaults
import Engine
import SwiftUI

extension CustomizeSettingsView {

    struct HomeSection: View {

        @Default(.Customization.Home.showRecentlyAdded)
        private var showRecentlyAdded
        @Default(.Customization.Home.showRecentlyPlayed)
        private var showRecentlyPlayed
        @Default(.Customization.Home.maxNextUp)
        private var maxNextUp
        @Default(.Customization.Home.resumeNextUp)
        private var resumeNextUp
        @Default(.Customization.Home.nextUpStartingPoint)
        private var nextUpStartingPoint

        @Router
        private var router

        @ContentBuilder
        var body: some View {
            Section(L10n.home) {
                HStack(spacing: 12) {
                    ChevronButton(L10n.recentlyAdded) {
                        guard showRecentlyAdded else { return }
                        router.route(to: .recentlyAddedSettings)
                    }
                    #if os(iOS)
                    // Avoid Form's automatic row-wide button action when a
                    // separate switch also occupies this row.
                    .buttonStyle(.borderless)
                    #endif
                    .accessibilityLabel(Text(L10n.recentlyAddedCustomize))
                    .disabled(!showRecentlyAdded)

                    Toggle(L10n.recentlyAdded, isOn: $showRecentlyAdded)
                        .labelsHidden()
                        .fixedSize(horizontal: true, vertical: false)
                }

                Toggle(L10n.recentlyPlayed, isOn: $showRecentlyPlayed)
                ChevronButton {
                    router.route(to: .nextUpStartingPointSettings)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.nextUpStartingPoint)

                        Text(nextUpStartingPoint.title)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Toggle(L10n.nextUpRewatch, isOn: $resumeNextUp)
                    .disabled(nextUpStartingPoint != .serverDefault)

                StateAdapter(initialValue: false) { isNextUpDaysPresented in
                    ChevronButton {
                        isNextUpDaysPresented.wrappedValue = true
                    } label: {
                        LabeledContent {
                            if maxNextUp > 0 {
                                Text(
                                    Duration.seconds(maxNextUp),
                                    format: .units(allowed: [.days], width: .abbreviated)
                                )
                                .foregroundStyle(.secondary)
                            } else {
                                Text(L10n.disabled)
                                    .foregroundStyle(.secondary)
                            }
                        } label: {
                            Text(L10n.nextUpDays)
                        }
                    }
                    .alert(
                        L10n.nextUpDays,
                        isPresented: isNextUpDaysPresented
                    ) {
                        TextField(
                            L10n.days,
                            value: $maxNextUp,
                            format: .dayInterval(range: 0 ... 1000)
                        )
                        .keyboardType(.numberPad)
                    } message: {
                        Text(L10n.nextUpDaysDescription)
                    }
                }
            }
        }
    }

    struct RecentlyAddedSettings: View {

        @Default(.Customization.Home.customizeRecentlyAdded)
        private var customizeRecentlyAdded
        @Default(.Customization.Home.splitRecentlyAddedByMediaType)
        private var splitRecentlyAddedByMediaType
        @Default(.Customization.Home.splitRecentlyAddedTVByLibrary)
        private var splitRecentlyAddedTVByLibrary
        @Default(.Customization.Home.splitRecentlyAddedMoviesByLibrary)
        private var splitRecentlyAddedMoviesByLibrary
        @Default(.Customization.Home.recentlyAddedTVFirst)
        private var recentlyAddedTVFirst
        @Default(.Customization.Home.recentlyAddedGrouping)
        private var recentlyAddedGrouping
        @Default(.Customization.Home.recentlyAddedHideWatched)
        private var recentlyAddedHideWatched
        @Default(.Customization.Home.recentlyAddedItemLimit)
        private var recentlyAddedItemLimit
        @Default(.Customization.Home.recentlyAddedInfiniteScroll)
        private var recentlyAddedInfiniteScroll
        @Default(.Customization.Home.recentlyAddedShowLatestLibraries)
        private var recentlyAddedShowLatestLibraries

        @Router
        private var router

        @ContentBuilder
        private var options: some View {
            Section {
                Toggle(L10n.recentlyAddedCustomize, isOn: $customizeRecentlyAdded)

                if customizeRecentlyAdded {
                    Toggle(L10n.recentlyAddedSplitMediaType, isOn: $splitRecentlyAddedByMediaType)
                    Toggle(L10n.recentlyAddedSplitTV, isOn: $splitRecentlyAddedTVByLibrary)
                        .disabled(!splitRecentlyAddedByMediaType)
                    Toggle(L10n.recentlyAddedSplitMovies, isOn: $splitRecentlyAddedMoviesByLibrary)
                        .disabled(!splitRecentlyAddedByMediaType)
                    Toggle(L10n.recentlyAddedTVFirst, isOn: $recentlyAddedTVFirst)
                        .disabled(!splitRecentlyAddedByMediaType)

                    ChevronButton {
                        router.route(to: .recentlyAddedGroupingSettings)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L10n.recentlyAddedTVGrouping)

                            Text(recentlyAddedGrouping.title)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Toggle(L10n.recentlyAddedHideWatched, isOn: $recentlyAddedHideWatched)

                    Picker(L10n.recentlyAddedItemLimit, selection: $recentlyAddedItemLimit) {
                        ForEach([10, 20, 30, 50], id: \.self) { count in
                            Text(String(count)).tag(count)
                        }
                    }

                    Toggle(L10n.recentlyAddedInfiniteScroll, isOn: $recentlyAddedInfiniteScroll)

                    Toggle(L10n.recentlyAddedShowLatestLibraries, isOn: $recentlyAddedShowLatestLibraries)
                }
            }
        }

        @ContentBuilder
        var body: some View {
            #if os(tvOS)
            Form(L10n.recentlyAddedCustomize, systemImage: "clock") {
                options
            }
            #else
            Form {
                options
            }
            .navigationTitle(L10n.recentlyAddedCustomize)
            .toolbarTitleDisplayMode(.inline)
            #endif
        }
    }

    struct RecentlyAddedGroupingSettings: View {

        @Default(.Customization.Home.recentlyAddedGrouping)
        private var recentlyAddedGrouping

        @ContentBuilder
        private var choices: some View {
            Section {
                ForEach(RecentlyAddedGrouping.allCases, id: \.self) { grouping in
                    Button {
                        recentlyAddedGrouping = grouping
                    } label: {
                        HStack {
                            Text(grouping.title)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            if recentlyAddedGrouping == grouping {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.accentColor)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(recentlyAddedGrouping == grouping ? .isSelected : [])
                }
            }
        }

        @ContentBuilder
        var body: some View {
            #if os(tvOS)
            Form(L10n.recentlyAddedTVGrouping, systemImage: "tv") {
                choices
            }
            #else
            Form {
                choices
            }
            .navigationTitle(L10n.recentlyAddedTVGrouping)
            .toolbarTitleDisplayMode(.inline)
            #endif
        }
    }

    struct NextUpStartingPointSettings: View {

        @Default(.Customization.Home.nextUpStartingPoint)
        private var nextUpStartingPoint

        @ContentBuilder
        private var choices: some View {
            Section {
                ForEach(NextUpStartingPoint.allCases, id: \.self) { startingPoint in
                    Button {
                        nextUpStartingPoint = startingPoint
                    } label: {
                        HStack {
                            Text(startingPoint.title)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            if nextUpStartingPoint == startingPoint {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.accentColor)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(nextUpStartingPoint == startingPoint ? .isSelected : [])
                }
            } footer: {
                Text(L10n.nextUpStartingPointDescription)
            }
        }

        @ContentBuilder
        var body: some View {
            #if os(tvOS)
            Form(L10n.nextUpStartingPoint, systemImage: "tv") {
                choices
            }
            #else
            Form {
                choices
            }
            .navigationTitle(L10n.nextUpStartingPoint)
            .toolbarTitleDisplayMode(.inline)
            #endif
        }
    }
}
