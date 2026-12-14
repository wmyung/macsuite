// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import Foundation

enum DevCacheCategory: String, CaseIterable, Codable, Identifiable {
    case xcode
    case nodeJS
    case pythonML
    case buildTools
    case aiModels
    case docker

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .xcode: return "hammer.fill"
        case .nodeJS: return "shippingbox.fill"
        case .pythonML: return "brain.head.profile"
        case .buildTools: return "wrench.and.screwdriver.fill"
        case .aiModels: return "cpu.fill"
        case .docker: return "cube.box.fill"
        }
    }

    var isCautionByDefault: Bool {
        switch self {
        case .aiModels, .docker:
            return true
        case .xcode, .nodeJS, .pythonML, .buildTools:
            return false
        }
    }
}

enum DevCacheSortOrder: String, CaseIterable, Identifiable {
    case largestFirst
    case oldestFirst
    case byCategory

    var id: String { rawValue }
}

enum DevCacheAgeFilter: Int, CaseIterable, Identifiable {
    case all = 0
    case olderThan14Days = 14
    case olderThan30Days = 30
    case olderThan90Days = 90

    var id: Int { rawValue }
}

struct DevCacheGlobalSpec: Equatable {
    let relativePath: String
    let category: DevCacheCategory
    let title: String
    let precheck: Bool
    let isCaution: Bool
    /// Informational entries (like Docker.raw VM image) are shown for visibility
    /// and never moved to Trash blindly.
    let readOnlyAdvisory: Bool
}

struct DevCacheEntry: Identifiable, Equatable {
    let id: String
    let url: URL
    let category: DevCacheCategory
    let title: String
    let projectName: String?
    let sizeBytes: Int64
    let lastModified: Date
    let ageDays: Int
    let isProjectLocal: Bool
    let isCaution: Bool
    let readOnlyAdvisory: Bool
    var isSelected: Bool

    init(
        url: URL,
        category: DevCacheCategory,
        title: String,
        projectName: String? = nil,
        sizeBytes: Int64,
        lastModified: Date,
        now: Date = Date(),
        isProjectLocal: Bool = false,
        isCaution: Bool = false,
        readOnlyAdvisory: Bool = false,
        recommended: Bool = false
    ) {
        self.id = url.standardizedFileURL.path
        self.url = url
        self.category = category
        self.title = title
        self.projectName = projectName
        self.sizeBytes = max(0, sizeBytes)
        self.lastModified = lastModified
        let elapsed = max(0, now.timeIntervalSince(lastModified))
        self.ageDays = Int(elapsed / 86_400.0)
        self.isProjectLocal = isProjectLocal
        self.isCaution = isCaution
        self.readOnlyAdvisory = readOnlyAdvisory
        self.isSelected = !readOnlyAdvisory && recommended
    }
}

enum DevCacheSupport {
    /// Known global developer, package manager, and AI/ML caches relative to $HOME.
    static let globalCacheSpecs: [DevCacheGlobalSpec] = [
        // Xcode & Apple SDKs
        DevCacheGlobalSpec(relativePath: "/Library/Developer/Xcode/DerivedData", category: .xcode, title: "Xcode DerivedData", precheck: true, isCaution: false, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/Library/Developer/Xcode/Archives", category: .xcode, title: "Xcode Archives", precheck: false, isCaution: true, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/Library/Developer/Xcode/iOS DeviceSupport", category: .xcode, title: "Xcode iOS DeviceSupport", precheck: true, isCaution: false, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/Library/Developer/Xcode/watchOS DeviceSupport", category: .xcode, title: "Xcode watchOS DeviceSupport", precheck: true, isCaution: false, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/Library/Developer/Xcode/tvOS DeviceSupport", category: .xcode, title: "Xcode tvOS DeviceSupport", precheck: true, isCaution: false, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/Library/Developer/CoreSimulator/Caches", category: .xcode, title: "CoreSimulator Caches", precheck: true, isCaution: false, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/Library/Developer/Xcode/UserData/Previews/Simulator Devices", category: .xcode, title: "Xcode SwiftUI Previews", precheck: true, isCaution: false, readOnlyAdvisory: false),

        // JavaScript / Node / Bun / pnpm / Yarn
        DevCacheGlobalSpec(relativePath: "/.npm", category: .nodeJS, title: "npm Cache (~/.npm)", precheck: true, isCaution: false, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/Library/Caches/pnpm", category: .nodeJS, title: "pnpm Cache", precheck: true, isCaution: false, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/Library/Caches/Yarn", category: .nodeJS, title: "Yarn Cache", precheck: true, isCaution: false, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/.bun/install/cache", category: .nodeJS, title: "Bun Install Cache", precheck: true, isCaution: false, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/Library/Caches/node-gyp", category: .nodeJS, title: "node-gyp Cache", precheck: true, isCaution: false, readOnlyAdvisory: false),

        // Python / Conda / Research / ML Caches
        DevCacheGlobalSpec(relativePath: "/Library/Caches/pip", category: .pythonML, title: "pip Cache (Library)", precheck: true, isCaution: false, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/.cache/pip", category: .pythonML, title: "pip Cache (~/.cache/pip)", precheck: true, isCaution: false, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/.cache/uv", category: .pythonML, title: "uv Package Cache", precheck: true, isCaution: false, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/.cache/torch", category: .pythonML, title: "PyTorch Hub Cache", precheck: false, isCaution: true, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/.conda/pkgs", category: .pythonML, title: "Conda Package Cache", precheck: false, isCaution: false, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/miniconda3/pkgs", category: .pythonML, title: "Miniconda Package Cache", precheck: false, isCaution: false, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/anaconda3/pkgs", category: .pythonML, title: "Anaconda Package Cache", precheck: false, isCaution: false, readOnlyAdvisory: false),

        // Build Tools (Homebrew, Cargo, Go, Gradle, CocoaPods, SwiftPM)
        DevCacheGlobalSpec(relativePath: "/Library/Caches/Homebrew", category: .buildTools, title: "Homebrew Download Cache", precheck: true, isCaution: false, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/.cargo/registry/cache", category: .buildTools, title: "Cargo Registry Cache", precheck: true, isCaution: false, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/.cargo/git", category: .buildTools, title: "Cargo Git Checkouts", precheck: false, isCaution: false, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/go/pkg/mod/cache", category: .buildTools, title: "Go Module Cache", precheck: true, isCaution: false, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/.gradle/caches", category: .buildTools, title: "Gradle Caches", precheck: true, isCaution: false, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/Library/Caches/CocoaPods", category: .buildTools, title: "CocoaPods Cache", precheck: true, isCaution: false, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/Library/Caches/org.swift.swiftpm", category: .buildTools, title: "SwiftPM Cache", precheck: true, isCaution: false, readOnlyAdvisory: false),

        // Local AI Model Caches (always unchecked / opt-in caution!)
        DevCacheGlobalSpec(relativePath: "/.cache/huggingface", category: .aiModels, title: "HuggingFace Model Cache", precheck: false, isCaution: true, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/.ollama/models", category: .aiModels, title: "Ollama Local Models", precheck: false, isCaution: true, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/.cache/lm-studio/models", category: .aiModels, title: "LM Studio Models", precheck: false, isCaution: true, readOnlyAdvisory: false),
        DevCacheGlobalSpec(relativePath: "/.cache/whisper", category: .aiModels, title: "Whisper Models Cache", precheck: false, isCaution: true, readOnlyAdvisory: false),

        // Docker VM Disk (advisory only — never auto-trashed; use Docker Desktop / docker system prune)
        DevCacheGlobalSpec(relativePath: "/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw", category: .docker, title: "Docker Desktop Disk Image (Docker.raw)", precheck: false, isCaution: true, readOnlyAdvisory: true),
    ]

    /// Project-local artifact directories matched during bounded project-tree scans.
    struct ProjectArtifactRule: Equatable {
        let directoryName: String
        let category: DevCacheCategory
        /// Companion manifest files confirming this is a real rebuildable project artifact.
        let expectedManifests: [String]
    }

    static let projectArtifactRules: [ProjectArtifactRule] = [
        ProjectArtifactRule(directoryName: "node_modules", category: .nodeJS, expectedManifests: ["package.json"]),
        ProjectArtifactRule(directoryName: ".venv", category: .pythonML, expectedManifests: ["pyproject.toml", "requirements.txt", "setup.py", "Pipfile"]),
        ProjectArtifactRule(directoryName: "venv", category: .pythonML, expectedManifests: ["pyproject.toml", "requirements.txt", "setup.py", "Pipfile"]),
        ProjectArtifactRule(directoryName: "target", category: .buildTools, expectedManifests: ["Cargo.toml", "pom.xml"]),
        ProjectArtifactRule(directoryName: ".build", category: .buildTools, expectedManifests: ["Package.swift"]),
    ]

    /// Default project roots relative to $HOME inspected when the user has not customized scan roots.
    static let defaultProjectRootRelatives: [String] = [
        "/Projects",
        "/Developer",
        "/Code",
        "/Workspace",
        "/src",
        "/Documents",
        "/Desktop",
    ]

    /// Minimum size (1 MB) for project-local artifacts so tiny folders don't clutter the list.
    static let minimumProjectArtifactBytes: Int64 = 1_048_576

    /// Age threshold (in days) highlighted in UI and used by the explicit "Select Safe Caches" helper.
    static let projectArtifactPrecheckAgeDays: Int = 30

    /// Strict safety gate verifying a path is eligible to be moved to Trash.
    /// Resolves symlinks so links pointing outside the user's home directory are always refused.
    static func isSafeToTrash(_ url: URL, homeDirectory: String = NSHomeDirectory(), readOnlyAdvisory: Bool = false) -> Bool {
        guard !readOnlyAdvisory else { return false }
        let standardized = url.standardizedFileURL.path
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
        let home = URL(fileURLWithPath: homeDirectory).standardizedFileURL.path
        let resolvedHome = URL(fileURLWithPath: homeDirectory).resolvingSymlinksInPath().standardizedFileURL.path
        guard !standardized.isEmpty, standardized != "/", standardized != home, resolved != "/", resolved != resolvedHome else {
            return false
        }
        // Both lexical path and symlink-resolved real path must reside inside the user's home directory.
        guard standardized.hasPrefix(home + "/"), resolved.hasPrefix(resolvedHome + "/") else { return false }
        let protectedExact: Set<String> = [
            home + "/Desktop",
            home + "/Documents",
            home + "/Downloads",
            home + "/Library",
            home + "/Library/Caches",
            home + "/Library/Developer",
            home + "/Library/Application Support",
            home + "/.cache",
            home + "/.ssh",
            home + "/.gnupg",
            home + "/.config",
            resolvedHome + "/Desktop",
            resolvedHome + "/Documents",
            resolvedHome + "/Downloads",
            resolvedHome + "/Library",
            resolvedHome + "/Library/Caches",
            resolvedHome + "/Library/Developer",
            resolvedHome + "/Library/Application Support",
            resolvedHome + "/.cache",
            resolvedHome + "/.ssh",
            resolvedHome + "/.gnupg",
            resolvedHome + "/.config",
        ]
        if protectedExact.contains(standardized) || protectedExact.contains(resolved) { return false }
        for candidate in [standardized.lowercased(), resolved.lowercased()] {
            if candidate.contains("/.git/") || candidate.hasSuffix("/.git") { return false }
            if candidate.contains("com.wmyung.macsuite") || candidate.contains("com.vorssaint") { return false }
            // Independently protect Docker VM disk images and container root regardless of readOnlyAdvisory flag.
            if candidate.hasSuffix("/docker.raw") || candidate.contains("/com.docker.docker/") || candidate.hasSuffix("/com.docker.docker") { return false }
        }
        return true
    }

    /// Filters and sorts discovered entries according to UI selections.
    static func filterAndSort(
        _ entries: [DevCacheEntry],
        category: DevCacheCategory?,
        ageFilter: DevCacheAgeFilter,
        sortOrder: DevCacheSortOrder
    ) -> [DevCacheEntry] {
        let filtered = entries.filter { entry in
            if let category, entry.category != category { return false }
            if ageFilter.rawValue > 0 && entry.ageDays < ageFilter.rawValue { return false }
            return true
        }
        switch sortOrder {
        case .largestFirst:
            return filtered.sorted { lhs, rhs in
                if lhs.sizeBytes != rhs.sizeBytes { return lhs.sizeBytes > rhs.sizeBytes }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        case .oldestFirst:
            return filtered.sorted { lhs, rhs in
                if lhs.lastModified != rhs.lastModified { return lhs.lastModified < rhs.lastModified }
                return lhs.sizeBytes > rhs.sizeBytes
            }
        case .byCategory:
            let order = Dictionary(uniqueKeysWithValues: DevCacheCategory.allCases.enumerated().map { ($1, $0) })
            return filtered.sorted { lhs, rhs in
                let lo = order[lhs.category] ?? 99
                let ro = order[rhs.category] ?? 99
                if lo != ro { return lo < ro }
                return lhs.sizeBytes > rhs.sizeBytes
            }
        }
    }

    /// Aggregates total bytes per category for the visual disk usage bar.
    static func categoryTotals(from entries: [DevCacheEntry]) -> [(category: DevCacheCategory, bytes: Int64)] {
        var totals: [DevCacheCategory: Int64] = [:]
        for entry in entries where entry.sizeBytes > 0 {
            totals[entry.category, default: 0] += entry.sizeBytes
        }
        return DevCacheCategory.allCases.compactMap { cat in
            guard let bytes = totals[cat], bytes > 0 else { return nil }
            return (cat, bytes)
        }
    }

    static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }
}
