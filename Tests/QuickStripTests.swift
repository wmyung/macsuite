// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum QuickStripTests {
    static func run(_ suite: TestSuite) {
        let all = Set(QuickStripItemID.allCases)

        // 1. Default state: empty hiddenRaw & customOrderRaw keeps all available items pinned in canonical order
        let defaultPart = QuickStripSupport.partitionItems(available: all, hiddenRaw: "", customOrderRaw: "")
        suite.expect(defaultPart.pinned == QuickStripItemID.allCases && defaultPart.overflow.isEmpty,
                     "Default quick strip keeps all available items pinned in canonical order")

        // 2. Decode/encode deduplicates and ignores unknown/corrupt tokens safely
        let decoded = QuickStripSupport.decodeIDs("tailIME, invalid_foo, tailIME, cloudDriveMount,  winampPlayer ")
        suite.expect(decoded == [.tailIME, .cloudDriveMount, .winampPlayer],
                     "decodeIDs ignores unknown tokens and deduplicates")
        suite.expect(QuickStripSupport.encodeIDs([.cloudDriveMount, .tailIME, .cloudDriveMount]) == "cloudDriveMount,tailIME",
                     "encodeIDs produces stable comma-separated unique raw values")

        // 3. Hiding items moves them to overflow while keeping remaining pinned items intact
        var hiddenRaw = ""
        hiddenRaw = QuickStripSupport.toggleHidden(.qrCodeGenerator, hiddenRaw: hiddenRaw)
        hiddenRaw = QuickStripSupport.toggleHidden(.skyObservatory, hiddenRaw: hiddenRaw)
        let part1 = QuickStripSupport.partitionItems(available: all, hiddenRaw: hiddenRaw, customOrderRaw: "")
        suite.expect(part1.overflow == [.qrCodeGenerator, .skyObservatory]
                     && !part1.pinned.contains(.qrCodeGenerator)
                     && !part1.pinned.contains(.skyObservatory)
                     && part1.pinned.count == QuickStripItemID.allCases.count - 2,
                     "toggleHidden moves unchecked items into overflow menu cleanly")

        // Toggling again restores item to pinned
        hiddenRaw = QuickStripSupport.toggleHidden(.qrCodeGenerator, hiddenRaw: hiddenRaw)
        let part2 = QuickStripSupport.partitionItems(available: all, hiddenRaw: hiddenRaw, customOrderRaw: "")
        suite.expect(part2.overflow == [.skyObservatory] && part2.pinned.contains(.qrCodeGenerator),
                     "toggleHidden twice restores item back to pinned grid")

        // 4. Custom order + newly available items appended cleanly + moveItem bounds safety
        // Canonical order within subset is: tailIME, displayMode, winampPlayer, cloudDriveMount.
        let subset: Set<QuickStripItemID> = [.tailIME, .displayMode, .winampPlayer, .cloudDriveMount]
        let movedUp = QuickStripSupport.moveItem(.cloudDriveMount, delta: -1, available: subset, customOrderRaw: "")
        let orderedAfterMove = QuickStripSupport.orderedAvailableItems(available: subset, customOrderRaw: movedUp)
        suite.expect(orderedAfterMove == [.tailIME, .displayMode, .cloudDriveMount, .winampPlayer],
                     "moveItem(-1) swaps cloudDriveMount ahead of winampPlayer")

        // Boundary moves are no-ops without crashing
        let atTop = QuickStripSupport.moveItem(.tailIME, delta: -1, available: subset, customOrderRaw: movedUp)
        suite.expect(QuickStripSupport.orderedAvailableItems(available: subset, customOrderRaw: atTop) == orderedAfterMove,
                     "moveItem(-1) at index 0 is a safe no-op")

        // Preserves unavailable entries in customOrderRaw when reordering a subset
        let orderWithUnavailable = "skyObservatory,tailIME,displayMode,cloudDriveMount,winampPlayer"
        let movedSubset = QuickStripSupport.moveItem(.winampPlayer, delta: -1, available: subset, customOrderRaw: orderWithUnavailable)
        let decodedAfter = QuickStripSupport.decodeIDs(movedSubset)
        suite.expect(decodedAfter.contains(.skyObservatory)
                     && QuickStripSupport.orderedAvailableItems(available: subset, customOrderRaw: movedSubset) == [.tailIME, .displayMode, .winampPlayer, .cloudDriveMount],
                     "moveItem preserves unavailable entries while reordering available ones")

        // 5. 2-column row packing leaves zero empty slots
        let rows5 = QuickStripSupport.pairRows([1, 2, 3, 4, 5])
        suite.expect(rows5 == [[1, 2], [3, 4], [5]] && QuickStripSupport.pairRows([Int]()).isEmpty,
                     "pairRows packs arbitrary item counts cleanly into 2-column rows")

        // 6. Labels & portable backup registration
        for item in QuickStripItemID.allCases {
            suite.expect(!item.label(korean: true).isEmpty && !item.label(korean: false).isEmpty && !item.sfSymbol.isEmpty,
                         "QuickStripItemID.\(item.rawValue) has non-empty Korean/English labels and SF Symbol")
        }
        suite.expect(SettingsBackupSupport.unregisteredPreferenceKeys.contains(DefaultsKey.panelQuickStripHiddenIDs)
                     && SettingsBackupSupport.unregisteredPreferenceKeys.contains(DefaultsKey.panelQuickStripAddedIDs)
                     && SettingsBackupSupport.unregisteredPreferenceKeys.contains(DefaultsKey.panelQuickStripOrder),
                     "Quick strip customization keys (hidden, added, order) are registered as portable settings")

        // 7. v1.14.0 Universal Favorites: ANY menu/feature/setting/page can be added, reordered, and removed
        let allFeatures = Set(AppFeature.allCases)
        var addedRaw = ""
        var favHiddenRaw = ""
        let batteryFav = QuickStripFavoriteID.feature(.batteryLimit)
        let finderFav = QuickStripFavoriteID.setting(.finderContextMenu)
        let shortcutsPageFav = QuickStripFavoriteID.page(.shortcuts)
        suite.expect(!QuickStripSupport.isFavoritePinned(batteryFav, addedRaw: addedRaw, hiddenRaw: favHiddenRaw)
                     && !QuickStripSupport.isFavoritePinned(finderFav, addedRaw: addedRaw, hiddenRaw: favHiddenRaw)
                     && !QuickStripSupport.isFavoritePinned(shortcutsPageFav, addedRaw: addedRaw, hiddenRaw: favHiddenRaw),
                     "non-classic menus start unpinned until explicitly added by the user")

        (addedRaw, favHiddenRaw) = QuickStripSupport.toggleFavorite(batteryFav, addedRaw: addedRaw, hiddenRaw: favHiddenRaw)
        (addedRaw, favHiddenRaw) = QuickStripSupport.toggleFavorite(finderFav, addedRaw: addedRaw, hiddenRaw: favHiddenRaw)
        (addedRaw, favHiddenRaw) = QuickStripSupport.toggleFavorite(shortcutsPageFav, addedRaw: addedRaw, hiddenRaw: favHiddenRaw)
        let univPart = QuickStripSupport.partitionFavorites(
            availableFeatures: allFeatures,
            addedRaw: addedRaw,
            hiddenRaw: favHiddenRaw,
            customOrderRaw: ""
        )
        suite.expect(univPart.pinned.contains(batteryFav)
                     && univPart.pinned.contains(finderFav)
                     && univPart.pinned.contains(shortcutsPageFav),
                     "any AppFeature, SettingsSectionAnchor, or core SettingsPage can be added to Favorites")

        let reorderedUniv = QuickStripSupport.moveFavorite(shortcutsPageFav, delta: -1, in: univPart.pinned, customOrderRaw: "")
        let univAfterMove = QuickStripSupport.partitionFavorites(
            availableFeatures: allFeatures,
            addedRaw: addedRaw,
            hiddenRaw: favHiddenRaw,
            customOrderRaw: reorderedUniv
        )
        if let idxFinder = univAfterMove.pinned.firstIndex(of: finderFav),
           let idxShortcuts = univAfterMove.pinned.firstIndex(of: shortcutsPageFav) {
            suite.expect(idxShortcuts == idxFinder - 1,
                         "moveFavorite reorders newly added universal favorites cleanly")
        } else {
            suite.expect(false, "moveFavorite keeps newly added universal favorites present")
        }

        // Round-trip token serialization for every catalog item + 100% sidebar coverage
        let catalog = QuickStripSupport.allCatalogFavorites(availableFeatures: allFeatures)
        suite.expect(catalog.count >= AppFeature.allCases.count + QuickStripCorePage.allCases.count
                     && catalog.contains(.setting(.keyboardBrightnessShortcuts))
                     && catalog.contains(.setting(.panelConfiguration))
                     && catalog.contains(.setting(.finderContextMenu))
                     && catalog.contains(.setting(.screenshotScrolling))
                     && catalog.contains(.setting(.monitorAlerts)),
                     "catalog exposes all AppFeatures, all 5 Settings anchors, and core Settings pages for Favorites registration")
        suite.expect(QuickStripSupport.decodeFavoriteIDs(QuickStripSupport.encodeFavoriteIDs(catalog)) == catalog,
                     "all universal favorite storage tokens round-trip losslessly")

        let unmappedFeatures = AppFeature.allCases.filter { QuickStripFavoriteID.fromSidebarID(.feature($0)) == nil }
        let unmappedAnchors = SettingsSectionAnchor.allCases.filter { QuickStripFavoriteID.fromSidebarID(.setting($0)) == nil }
        let unmappedCorePages = QuickStripCorePage.allCases.filter { QuickStripFavoriteID.fromSidebarID(.page($0.settingsPage)) == nil }
        suite.expect(unmappedFeatures.isEmpty && unmappedAnchors.isEmpty && unmappedCorePages.isEmpty,
                     "every AppFeature, SettingsSectionAnchor, and core SettingsPage maps to a registrable QuickStripFavoriteID")
        for fav in catalog {
            suite.expect(!fav.label(s: .ko, language: .ko).isEmpty
                         && !fav.label(s: .enUS, language: .enUS).isEmpty
                         && !fav.sfSymbol.isEmpty,
                         "QuickStripFavoriteID \(fav.storageToken) has non-empty labels and SF Symbol")
        }
    }
}
