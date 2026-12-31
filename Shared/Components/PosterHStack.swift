//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import CollectionHStack
import JellyfinAPI
import SwiftUI

struct PosterHStack<
    Data: Collection
>: View where Data.Element: Poster, Data.Index == Int {

    @AdaptiveLayout
    private var viewLayout

    let elements: Data
    let displayType: PosterDisplayType
    let size: PosterDisplayType.Size
    let action: (Data.Element, Namespace.ID) -> Void

    private var layout: CollectionHStackLayout {
        #if os(tvOS)
        .grid(
            columns: displayType == .landscape ? 5 : 7,
            rows: 1,
            columnTrailingInset: 0
        )
        #else
        .minimumWidth(
            columnWidth: viewLayout.posterMinimumWidth(for: displayType, size: size),
            rows: 1,
            columnFraction: 0.5
        )
        #endif
    }

    #if os(iOS)
    /// Use a single label height for all cards in a row. Avoid extra space in
    /// rows without episodes or seasons.
    @MainActor
    private func needsParentSeriesName(_ poster: any Poster) -> Bool {
        if let entry = poster as? ItemEntry {
            return entry.value?.type == .episode || entry.value?.type == .season
        }
        if let item = poster as? BaseItemDto {
            return item.type == .episode || item.type == .season
        }
        if let erased = poster as? AnyPoster {
            return needsParentSeriesName(erased._poster)
        }
        return false
    }
    #endif

    @ContentBuilder
    var body: some View {
        #if os(iOS)
        let reserveSeriesNameRow = elements.contains { needsParentSeriesName($0) }
        #endif
        CollectionHStack(
            uniqueElements: elements,
            layout: layout
        ) { item in
            PosterButton(
                item: item,
                displayType: displayType,
                size: size
            ) { namespace in
                action(item, namespace)
            }
            #if os(iOS)
            .environment(\.reservesSeriesNameRow, .some(reserveSeriesNameRow))
            #endif
        }
        .clipsToBounds(false)
        .insets(horizontal: viewLayout.edgePadding)
        .itemSpacing(viewLayout.itemSpacing)
        .scrollBehavior(.continuousLeadingEdge)
        .contentInsetAdjustmentBehavior(.never)
        .withViewContext(.isThumb)
    }
}
