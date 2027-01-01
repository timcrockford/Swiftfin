//
// Swiftfin is subject to the terms of the Mozilla Public
// License, v2.0. If a copy of the MPL was not distributed with this
// file, you can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Jellyfin & Jellyfin Contributors
//

import SwiftUI

extension EnvironmentValues {

    @Entry
    var frameForParentView: [CoordinateSpace: FrameAndSafeAreaInsets] = [:]

    @Entry
    var isEditing: Bool = false

    @Entry
    var isHighlighted: Bool = true

    @Entry
    var isSelected: Bool = false

    // TODO: figure out this directional response stuff
    @Entry
    var panGestureDirection: Direction = .all

    @Entry
    var posterConfiguration: PosterConfiguration = .default

    @Entry
    var posterDisplayType: PosterDisplayType = .portrait

    /// Whether a poster row contains seasons or episodes. Nil means the
    /// surrounding view does not provide row-level information.
    @Entry
    var reservesSeriesNameRow: Bool? = nil

    @Entry
    var theme: AppTheme.Value = .init()
}
