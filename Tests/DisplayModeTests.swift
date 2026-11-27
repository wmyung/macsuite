// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum DisplayModeTests {
    static func run(_ suite: TestSuite) {
        let modes: [DisplayModeDescriptor] = [
            DisplayModeDescriptor(logicalWidth: 2560, logicalHeight: 1440, pixelWidth: 5120, pixelHeight: 2880, refreshRateHz: 60, isNative: true, ioModeID: 1),
            DisplayModeDescriptor(logicalWidth: 2560, logicalHeight: 1440, pixelWidth: 5120, pixelHeight: 2880, refreshRateHz: 120, isNative: false, ioModeID: 2),
            DisplayModeDescriptor(logicalWidth: 2560, logicalHeight: 1440, pixelWidth: 5120, pixelHeight: 2880, refreshRateHz: 60.02, isNative: false, ioModeID: 3), // duplicate 60Hz
            DisplayModeDescriptor(logicalWidth: 1920, logicalHeight: 1080, pixelWidth: 3840, pixelHeight: 2160, refreshRateHz: 120, isNative: false, ioModeID: 4),
            DisplayModeDescriptor(logicalWidth: 3840, logicalHeight: 2160, pixelWidth: 3840, pixelHeight: 2160, refreshRateHz: 60, isNative: false, ioModeID: 5), // standard 1x
            DisplayModeDescriptor(logicalWidth: 640, logicalHeight: 480, pixelWidth: 640, pixelHeight: 480, refreshRateHz: 60, isNative: false, ioModeID: 6), // too small
        ]

        let hiDPIOnly = DisplayModeCatalog.deduplicateAndSort(modes, includeStandard: false)
        suite.expect(hiDPIOnly.count == 3, "deduplicates 60Hz and excludes standard and tiny modes (got \(hiDPIOnly.count))")
        suite.expect(hiDPIOnly.allSatisfy(\.isHiDPI), "HiDPI-only filter keeps only Retina modes")
        suite.expect(hiDPIOnly.first?.logicalWidth == 2560 && hiDPIOnly.first?.roundedHz == 120,
                     "sorts largest HiDPI resolution and highest Hz first")
        let dedup60 = hiDPIOnly.first(where: { $0.logicalWidth == 2560 && $0.roundedHz == 60 })
        suite.expect(dedup60?.ioModeID == 1, "prefers native mode when deduplicating same resolution/Hz")

        let all = DisplayModeCatalog.deduplicateAndSort(modes, includeStandard: true)
        suite.expect(all.count == 4, "includeStandard adds 3840x2160 1x while still dropping 640x480")
        suite.expect(all.last?.isHiDPI == false && all.last?.logicalWidth == 3840,
                     "standard 1x modes sort after HiDPI modes")

        let choices120 = DisplayModeCatalog.distinctResolutionChoices(from: all, preferredHz: 120)
        suite.expect(choices120.count == 3, "distinct resolution choices collapse multi-Hz duplicates")
        suite.expect(choices120.first?.roundedHz == 120, "preferredHz 120 picks 120Hz variant")

        let rates = DisplayModeCatalog.refreshRates(for: "2560x1440:hidpi", in: all)
        suite.expect(rates.map(\.roundedHz) == [120, 60], "refreshRates returns descending Hz options for chosen resolution")
    }
}
