// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum DevCacheTests {
    static func run(_ suite: TestSuite) {
        let home = "/Users/tester"

        // 1. Safety guardrails
        suite.expect(!DevCacheSupport.isSafeToTrash(URL(fileURLWithPath: "/"), homeDirectory: home)
                     && !DevCacheSupport.isSafeToTrash(URL(fileURLWithPath: home), homeDirectory: home)
                     && !DevCacheSupport.isSafeToTrash(URL(fileURLWithPath: home + "/Documents"), homeDirectory: home)
                     && !DevCacheSupport.isSafeToTrash(URL(fileURLWithPath: home + "/Library"), homeDirectory: home)
                     && !DevCacheSupport.isSafeToTrash(URL(fileURLWithPath: home + "/.ssh"), homeDirectory: home)
                     && !DevCacheSupport.isSafeToTrash(URL(fileURLWithPath: home + "/Projects/app/.git"), homeDirectory: home)
                     && !DevCacheSupport.isSafeToTrash(URL(fileURLWithPath: home + "/Library/Caches/com.wmyung.macsuite"), homeDirectory: home)
                     && !DevCacheSupport.isSafeToTrash(URL(fileURLWithPath: "/System/Library/Caches"), homeDirectory: home)
                     && !DevCacheSupport.isSafeToTrash(URL(fileURLWithPath: home + "/Library/Containers/com.docker.docker"), homeDirectory: home, readOnlyAdvisory: false)
                     && !DevCacheSupport.isSafeToTrash(URL(fileURLWithPath: home + "/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw"), homeDirectory: home, readOnlyAdvisory: false)
                     && !DevCacheSupport.isSafeToTrash(URL(fileURLWithPath: home + "/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw"), homeDirectory: home, readOnlyAdvisory: true),
                     "DevCacheSupport.isSafeToTrash blocks root, home, protected Library/Documents/.ssh/.git, MacSuite, Docker.raw, and advisory paths")

        suite.expect(DevCacheSupport.isSafeToTrash(URL(fileURLWithPath: home + "/Projects/webapp/node_modules"), homeDirectory: home)
                     && DevCacheSupport.isSafeToTrash(URL(fileURLWithPath: home + "/Library/Developer/Xcode/DerivedData"), homeDirectory: home)
                     && DevCacheSupport.isSafeToTrash(URL(fileURLWithPath: home + "/.cache/huggingface"), homeDirectory: home),
                     "DevCacheSupport.isSafeToTrash permits genuine developer & AI caches inside home")

        // 2. Policy invariants: AI models & Docker advisory must never start pre-checked
        let badPrecheck = DevCacheSupport.globalCacheSpecs.first { spec in
            (spec.category == .aiModels || spec.category == .docker || spec.readOnlyAdvisory) && spec.precheck
        }
        suite.expect(badPrecheck == nil,
                     "AI model caches and Docker advisory entries are never pre-checked by default")

        // 3. Filtering, sorting, and category totals
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let e1 = DevCacheEntry(
            url: URL(fileURLWithPath: home + "/Projects/a/node_modules"),
            category: .nodeJS,
            title: "a · node_modules",
            projectName: "a",
            sizeBytes: 500_000_000,
            lastModified: now.addingTimeInterval(-45 * 86_400),
            now: now,
            isProjectLocal: true,
            recommended: true
        )
        let e2 = DevCacheEntry(
            url: URL(fileURLWithPath: home + "/.cache/huggingface"),
            category: .aiModels,
            title: "HuggingFace",
            sizeBytes: 4_000_000_000,
            lastModified: now.addingTimeInterval(-3 * 86_400),
            now: now,
            isCaution: true,
            recommended: false
        )
        let e3 = DevCacheEntry(
            url: URL(fileURLWithPath: home + "/Library/Developer/Xcode/DerivedData"),
            category: .xcode,
            title: "Xcode DerivedData",
            sizeBytes: 2_000_000_000,
            lastModified: now.addingTimeInterval(-100 * 86_400),
            now: now,
            recommended: true
        )

        let bySize = DevCacheSupport.filterAndSort([e1, e2, e3], category: nil, ageFilter: .all, sortOrder: .largestFirst)
        suite.expect(bySize.map(\.title) == ["HuggingFace", "Xcode DerivedData", "a · node_modules"],
                     "filterAndSort sorts by largest size first")

        let oldOnly = DevCacheSupport.filterAndSort([e1, e2, e3], category: nil, ageFilter: .olderThan30Days, sortOrder: .oldestFirst)
        suite.expect(oldOnly.map(\.title) == ["Xcode DerivedData", "a · node_modules"],
                     "filterAndSort filters by unused age threshold and sorts oldest first")

        let totals = DevCacheSupport.categoryTotals(from: [e1, e2, e3])
        suite.expect(totals.count == 3
                     && totals.first(where: { $0.category == .aiModels })?.bytes == 4_000_000_000,
                     "categoryTotals aggregates discovered bytes per category accurately")

        // 4. Localization coverage
        for lang in [AppLanguage.ko, .enUS] {
            let s = FeatureStrings.devCache(lang)
            suite.expect(!s.tabTitle.isEmpty && !s.introTitle.isEmpty && !s.dockerAdvisoryNote.isEmpty,
                         "DevCacheStrings provides non-empty strings for \(lang)")
            for cat in DevCacheCategory.allCases {
                suite.expect(!s.categoryName(cat, uiLanguage: lang).isEmpty,
                             "DevCacheStrings names category \(cat)")
            }
        }
    }
}
