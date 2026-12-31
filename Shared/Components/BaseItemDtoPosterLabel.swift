//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import JellyfinAPI
import SwiftUI

struct BaseItemDtoPosterLabel: View {

    @Environment(\.posterConfiguration)
    private var posterConfiguration
    @Environment(\.posterDisplayType)
    private var posterDisplayType
    @Environment(\.reservesSeriesNameRow)
    private var reservesSeriesNameRow

    @SharedBaseItem
    var item: BaseItemDto

    private var isTitlePresented: Bool {
        switch item.type {
        case .audio, .audioBook, .book, .boxSet, .episode, .liveTvProgram, .movie, .musicAlbum, .musicVideo,
             .photo, .photoAlbum, .playlist, .program, .recording, .season, .series, .trailer, .tvProgram, .video:
            posterConfiguration.isTitlePresented
        default:
            true
        }
    }

    private var reservesThirdLabelLine: Bool {
        #if os(iOS)
        // Reserve the same height for series, season and episode cards in
        // mixed collections, even when an individual card has no third label.
        posterConfiguration.showEpisodeSeriesName &&
            posterConfiguration.isTitlePresented &&
            (reservesSeriesNameRow ?? true)
        #else
        false
        #endif
    }

    private var showSeriesName: Bool {
        #if os(iOS)
        posterConfiguration.showEpisodeSeriesName && isTitlePresented
        #else
        false
        #endif
    }

    private var parentSeriesName: String? {
        guard showSeriesName,
              item.type == .episode || item.type == .season,
              let name = item.seriesName,
              !name.isEmpty else { return nil }
        return name
    }

    private var emphasizesPrimaryTitle: Bool {
        // In a row containing seasons or episodes, every primary title has
        // the same weight. A season or episode with a parent title already
        // emphasizes its series name, so its own title stays regular.
        showSeriesName && reservesSeriesNameRow == true && parentSeriesName == nil
    }

    private var episodeLocator: EpisodeLocator? {
        guard item.type == .episode else { return nil }

        return item.seasonEpisodeLocator ?? item.episodeLocator
    }

    private var subtitle: String? {
        guard let subtitle = item.posterSubtitle(using: posterConfiguration.subtitleField),
              item.extraType != nil || subtitle != item.displayTitle else { return nil }

        return subtitle
    }

    private var isProgram: Bool {
        item.type == .program || item.type == .liveTvProgram || item.type == .tvProgram
    }

    private var hasSubtitle: Bool {
        isProgram || episodeLocator != nil || subtitle != nil
    }

    @ContentBuilder
    private var programSchedule: some View {
        if let startDate = item.startDate {
            ViewThatFits {
                SeparatorHStack {
                    Text(String.hyphen)
                } content: {
                    programStartDate(startDate)

                    if let endDate = item.endDate {
                        Text(endDate, style: .time)
                    }
                }

                programStartDate(startDate)
            }
        } else {
            Text(String.emptyRuntime)
        }
    }

    @ContentBuilder
    private func programStartDate(_ date: Date) -> some View {
        if Calendar.current.isDateInToday(date) {
            Text(date, style: .time)
        } else {
            Text(date, format: .dateTime.weekday(.abbreviated).hour().minute())
        }
    }

    @ContentBuilder
    private var subtitleView: some View {
        if isProgram {
            DotHStack {
                programSchedule
                    .layoutPriority(1)

                if posterDisplayType == .landscape, let channelName = item.channelName {
                    Text(channelName)
                }
            }
        } else if hasSubtitle {
            DotHStack {
                if let episodeLocator {
                    episodeLocator.displayText
                        .fixedSize()
                        .layoutPriority(1)
                }

                if let subtitle {
                    Text(subtitle)
                }
            }
        }
    }

    @ContentBuilder
    var body: some View {
        AlternateLayoutView(alignment: .topLeading) {
            VStack(spacing: 2) {
                if reservesThirdLabelLine {
                    Text(String.space)
                }
                Text(String.space)
                Text(String.space)
            }
            .font(.footnote)
            .frame(maxWidth: .infinity)
        } content: {
            if isTitlePresented || hasSubtitle {
                VStack(alignment: .leading, spacing: 2) {
                    if let parentSeriesName {
                        Text(parentSeriesName)
                            .font(.footnote)
                            .fontWeight(.semibold)
                            .lineLimit(1)
                    }

                    if isTitlePresented {
                        item.displayText
                            .font(.footnote)
                            .fontWeight(emphasizesPrimaryTitle ? .semibold : nil)
                            .multilineTextAlignment(.leading)
                            .lineLimit(hasSubtitle ? 1 : 2, reservesSpace: true)
                    }

                    subtitleView
                        .font(.caption)
                        .fontWeight(.medium)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
