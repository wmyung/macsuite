// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Carbon.HIToolbox
import Foundation

enum RectangleWindowLayoutTests {
    static func run(_ suite: TestSuite) {
        let visible = NSRect(x: 0, y: 0, width: 1600, height: 1000)
        let current = NSRect(x: 300, y: 200, width: 800, height: 500)

        // 1. maximizeHeight preserves X & width, fills display height, and clamps overhang
        let maxH = WindowLayoutGeometry.rect(
            for: .maximizeHeight,
            current: current,
            visibleFrame: visible,
            windowGap: 0,
            screenGap: 10
        )
        suite.expect(maxH.minX == 300 && maxH.width == 800 && maxH.minY == 10 && maxH.height == 980,
                     "maximizeHeight preserves horizontal X/width and stretches vertically within screenGap (got \(maxH))")

        let overhanging = NSRect(x: 1100, y: 100, width: 700, height: 400)
        let clampedMaxH = WindowLayoutGeometry.rect(
            for: .maximizeHeight,
            current: overhanging,
            visibleFrame: visible,
            windowGap: 0,
            screenGap: 10
        )
        suite.expect(clampedMaxH.maxX <= visible.maxX - 10,
                     "maximizeHeight clamps horizontal overhang back inside display bounds")

        // 2. makeSmaller & makeLarger step sizing (points per side, matching Rectangle's sizeOffset)
        let smaller = WindowLayoutGeometry.rect(
            for: .makeSmaller,
            current: current,
            visibleFrame: visible,
            resizeStepPoints: 60
        )
        suite.expect(smaller.width == 680 && smaller.height == 380 && smaller.midX == current.midX && smaller.midY == current.midY,
                     "makeSmaller shrinks symmetrically by resizeStepPoints per side around window center (got \(smaller))")

        let larger = WindowLayoutGeometry.rect(
            for: .makeLarger,
            current: current,
            visibleFrame: visible,
            resizeStepPoints: 60
        )
        suite.expect(larger.width == 920 && larger.height == 620 && larger.midX == current.midX && larger.midY == current.midY,
                     "makeLarger grows symmetrically by resizeStepPoints per side around window center (got \(larger))")

        let tiny = NSRect(x: 100, y: 100, width: 260, height: 260)
        let tinySmaller = WindowLayoutGeometry.rect(for: .makeSmaller, current: tiny, visibleFrame: visible, resizeStepPoints: 80)
        suite.expect(tinySmaller.width == WindowLayoutResizeStep.minimumWindowDimension
                     && tinySmaller.height == WindowLayoutResizeStep.minimumWindowDimension,
                     "makeSmaller clamps to minimum safe window dimensions (\(WindowLayoutResizeStep.minimumWindowDimension)pt)")

        let huge = NSRect(x: 0, y: 0, width: 1580, height: 990)
        let hugeLarger = WindowLayoutGeometry.rect(for: .makeLarger, current: huge, visibleFrame: visible, resizeStepPoints: 100)
        suite.expect(hugeLarger.width <= visible.width && hugeLarger.height <= visible.height,
                     "makeLarger clamps to visible screen frame")

        // 3. Almost Maximize (marginMaximize) uses configurable per-edge margin percent
        let almost = WindowLayoutGeometry.rect(for: .marginMaximize, current: current, visibleFrame: visible, marginPercent: 5)
        suite.expect(almost.width == 1440 && almost.height == 900,
                     "marginMaximize at 5% per edge yields 90% x 90% centered frame matching Rectangle Almost Maximize")

        // 4. Read-only Rectangle plist/JSON import merges alternateDefaultShortcuts + user overrides + empty `{}` clears
        let ctrlOptFlags = Int(NSEvent.ModifierFlags([.control, .option]).rawValue)
        let sampleDict: [String: Any] = [
            "alternateDefaultShortcuts": true,
            "almostMaximizeWidth": 0.88,
            "sizeOffset": 45.0,
            "bottomLeft": ["keyCode": Int(kVK_ANSI_L), "modifierFlags": ctrlOptFlags],
            "maximize": [String: Any](), // Explicit unassigned `{}` in Rectangle
            "restore": ["keyCode": Int(kVK_ForwardDelete), "modifierFlags": ctrlOptFlags], // Forward Delete (117) vs Backspace (51)
        ]

        let preview = RectangleImportSupport.parse(dictionary: sampleDict, sourceLabel: "Rectangle.plist", rectangleRunning: false)
        suite.expect(preview.entries.count == 18, "Rectangle import covers all 18 core actions")

        let leftHalf = preview.entries.first(where: { $0.action == .leftHalf })
        let bottomLeft = preview.entries.first(where: { $0.action == .bottomLeft })
        let maximize = preview.entries.first(where: { $0.action == .maximize })
        let restore = preview.entries.first(where: { $0.action == .restore })
        let centerHalf = preview.entries.first(where: { $0.action == .centerHalf })

        suite.expect(leftHalf?.shortcut?.keyCode == Int64(kVK_LeftArrow) && leftHalf?.fromUserOverride == false,
                     "inherits alternateDefaultShortcuts base shortcut when key is omitted")
        suite.expect(bottomLeft?.shortcut?.keyCode == Int64(kVK_ANSI_L) && bottomLeft?.fromUserOverride == true,
                     "applies user override for bottomLeft")
        suite.expect(maximize?.shortcut == nil && maximize?.fromUserOverride == true,
                     "preserves explicit empty {} as unassigned nil")
        suite.expect(restore?.shortcut?.keyCode == Int64(kVK_ForwardDelete),
                     "preserves distinct Forward Delete keyCode 117 without collapsing to Backspace 51")
        suite.expect(centerHalf?.shortcut == nil,
                     "keeps centerHalf unassigned in recommended preset")
        suite.expect(preview.almostMaximizeMarginPercent == 6.0 && preview.resizeStepPoints == 45.0,
                     "converts almostMaximizeWidth 0.88 -> 6% margin and imports sizeOffset 45pt")

        // 5. Apply imported entries to isolated UserDefaults suite (persists "none" for cleared shortcuts)
        let suiteName = "com.vorssaint.tests.rectangle-import.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        RectangleImportSupport.apply(
            entries: preview.entries,
            marginPercent: preview.almostMaximizeMarginPercent,
            resizeStepPoints: preview.resizeStepPoints,
            to: defaults
        )
        suite.expect(defaults.string(forKey: WindowLayoutAction.maximize.shortcutKey) == WindowLayoutAction.clearedShortcutStorageValue,
                     "persists unassigned shortcuts as explicit cleared sentinel 'none'")
        suite.expect(defaults.double(forKey: DefaultsKey.windowLayoutResizeStepPoints) == 45.0,
                     "persists imported resizeStepPoints cleanly")

        // 6. Direct MacSuiteInputAction resolves WindowLayoutAction without any keyboard shortcut bound
        let directAction = MacSuiteInputAction.windowLayout(actionRawValue: WindowLayoutAction.maximizeHeight.rawValue)
        suite.expect(directAction.windowLayoutAction == .maximizeHeight,
                     "MacSuiteInputAction.windowLayout maps directly to .maximizeHeight independent of keyboard shortcuts")
    }
}
