// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

struct DevCacheCleanerView: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = DevCacheCleanerService.shared

    @State private var selectedCategory: DevCacheCategory? = nil
    @State private var sortOrder: DevCacheSortOrder = .largestFirst
    @State private var ageFilter: DevCacheAgeFilter = .all
    @State private var showConfirmTrash = false
    @State private var showScanRootsSheet = false

    private var strings: DevCacheStrings {
        FeatureStrings.devCache(l10n.language)
    }

    private var visibleEntries: [DevCacheEntry] {
        DevCacheSupport.filterAndSort(
            service.entries,
            category: selectedCategory,
            ageFilter: ageFilter,
            sortOrder: sortOrder
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            switch service.phase {
            case .idle:
                idleView
            case .scanning:
                scanningView
            case .results:
                resultsView
            case .cleaning:
                cleaningView
            case let .done(freed, failed):
                doneView(freed: freed, failed: failed)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .alert(strings.confirmTrashTitle, isPresented: $showConfirmTrash) {
            Button(strings.cancelButton, role: .cancel) {}
            Button(strings.confirmTrashButton, role: .destructive) {
                service.trashSelected()
            }
        } message: {
            Text(String(
                format: strings.confirmTrashBodyFormat,
                service.selectedEntries.count,
                DevCacheSupport.formatBytes(service.selectedBytes)
            ))
        }
    }

    private var idleView: some View {
        ScrollView {
            VStack(spacing: 18) {
                Spacer(minLength: 24)
                Image(systemName: "externaldrive.badge.timemachine")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(.secondary)
                Text(strings.introTitle)
                    .font(.system(size: 17, weight: .semibold))
                Text(strings.introCaption)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 460)

                Button {
                    service.startScan()
                } label: {
                    Label(strings.scanButton, systemImage: "magnifyingglass")
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                scanRootsCard
                    .frame(maxWidth: 520)
                    .padding(.top, 8)
                Spacer(minLength: 24)
            }
            .frame(maxWidth: .infinity)
            .padding(24)
        }
    }

    private var scanningView: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text(strings.scanningLabel)
                .font(.headline)
            if !service.scanProgressLabel.isEmpty {
                Text(service.scanProgressLabel)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 420)
            }
            Button(strings.cancelScanButton) {
                service.cancelScan()
            }
            .buttonStyle(.bordered)
        }
        .padding(32)
    }

    private var cleaningView: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text(strings.cleaningLabel)
                .font(.headline)
        }
        .padding(32)
    }

    private func doneView(freed: Int64, failed: Int) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 42))
                .foregroundStyle(.green)
            Text(String(format: strings.doneSummaryFormat, DevCacheSupport.formatBytes(freed)))
                .font(.headline)
            if failed > 0 {
                Text(String(format: strings.doneFailedFormat, failed))
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Button(strings.rescanButton) {
                service.startScan()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(32)
    }

    private var resultsView: some View {
        VStack(spacing: 0) {
            // Summary & Category Usage Bar
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(DevCacheSupport.formatBytes(service.totalDiscoveredBytes))
                        .font(.title2.bold().monospacedDigit())
                    Text("(\(service.entries.count))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(strings.rescanButton) {
                        service.startScan()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                categoryUsageBar

                // Category filter pills
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        categoryPill(title: strings.allCategories, category: nil)
                        ForEach(DevCacheCategory.allCases) { cat in
                            let count = service.entries.filter { $0.category == cat }.count
                            if count > 0 {
                                categoryPill(
                                    title: "\(strings.categoryName(cat, uiLanguage: l10n.language)) (\(count))",
                                    category: cat
                                )
                            }
                        }
                    }
                }

                // Controls row: Age filter, Sort, Selection shortcuts
                HStack(spacing: 10) {
                    Picker("", selection: $ageFilter) {
                        ForEach(DevCacheAgeFilter.allCases) { f in
                            Text(strings.ageFilterLabel(f)).tag(f)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 145)

                    Picker("", selection: $sortOrder) {
                        ForEach(DevCacheSortOrder.allCases) { order in
                            Text(strings.sortOrderLabel(order)).tag(order)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 135)

                    Spacer()

                    Button(strings.selectSafeButton) {
                        service.selectSafeDefaults()
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)

                    Button(strings.clearSelectionButton) {
                        service.clearSelection()
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            if visibleEntries.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Text(strings.emptyResults)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            } else {
                List {
                    ForEach(visibleEntries) { entry in
                        entryRow(entry)
                    }
                }
                .listStyle(.inset)
            }

            Divider()

            // Footer Action Bar
            HStack(spacing: 12) {
                DisclosureGroup(strings.scanRootsTitle, isExpanded: $showScanRootsSheet) {
                    scanRootsCard.padding(.top, 6)
                }
                .frame(maxWidth: 320, alignment: .leading)
                .font(.caption)

                Spacer()

                Button {
                    showConfirmTrash = true
                } label: {
                    Text(String(
                        format: strings.moveSelectedToTrashFormat,
                        DevCacheSupport.formatBytes(service.selectedBytes)
                    ))
                }
                .buttonStyle(.borderedProminent)
                .disabled(service.selectedEntries.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    private var categoryUsageBar: some View {
        let totals = DevCacheSupport.categoryTotals(from: service.entries)
        let grandTotal = max(1, totals.reduce(Int64(0)) { $0 + $1.bytes })
        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(totals, id: \.category) { slice in
                        let frac = max(0.015, Double(slice.bytes) / Double(grandTotal))
                        RoundedRectangle(cornerRadius: 3)
                            .fill(color(for: slice.category))
                            .frame(width: max(4, geo.size.width * frac - 2))
                    }
                }
            }
            .frame(height: 10)

            HStack(spacing: 12) {
                ForEach(totals, id: \.category) { slice in
                    HStack(spacing: 4) {
                        Circle()
                            .fill(color(for: slice.category))
                            .frame(width: 7, height: 7)
                        Text("\(strings.categoryName(slice.category, uiLanguage: l10n.language)) \(DevCacheSupport.formatBytes(slice.bytes))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .lineLimit(1)
        }
    }

    private func categoryPill(title: String, category: DevCacheCategory?) -> some View {
        let active = selectedCategory == category
        return Button {
            selectedCategory = category
        } label: {
            Text(title)
                .font(.caption.weight(active ? .semibold : .regular))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    active ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.06),
                    in: Capsule()
                )
                .foregroundStyle(active ? Color.accentColor : .primary)
        }
        .buttonStyle(.plain)
    }

    private func entryRow(_ entry: DevCacheEntry) -> some View {
        HStack(spacing: 10) {
            if entry.readOnlyAdvisory {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
            } else {
                Toggle("", isOn: Binding(
                    get: { entry.isSelected },
                    set: { _ in service.toggleSelection(id: entry.id) }
                ))
                .labelsHidden()
                .toggleStyle(.checkbox)
            }

            Image(systemName: entry.category.symbolName)
                .foregroundStyle(color(for: entry.category))
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    if entry.readOnlyAdvisory {
                        badge(strings.advisoryBadge, color: .secondary)
                    } else if entry.isCaution {
                        badge(strings.cautionBadge, color: .orange)
                    }
                }

                Text(entry.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if entry.readOnlyAdvisory {
                    Text(strings.dockerAdvisoryNote)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer(minLength: 8)

            Text(entry.ageDays == 0 ? strings.todayLabel : String(format: strings.daysAgoFormat, entry.ageDays))
                .font(.caption2)
                .foregroundStyle(entry.ageDays >= 30 ? .orange : .secondary)
                .frame(width: 56, alignment: .trailing)

            Text(DevCacheSupport.formatBytes(entry.sizeBytes))
                .font(.callout.weight(.semibold).monospacedDigit())
                .frame(width: 78, alignment: .trailing)

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([entry.url])
            } label: {
                Image(systemName: "folder")
                    .font(.system(size: 12))
            }
            .buttonStyle(.borderless)
            .help(strings.revealInFinderHelp)
        }
        .padding(.vertical, 3)
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    private var scanRootsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(strings.scanRootsTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(strings.addFolderButton) {
                    pickScanRootFolder()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button(strings.resetFoldersButton) {
                    service.resetDefaultScanRoots()
                }
                .buttonStyle(.borderless)
                .controlSize(.mini)
            }

            VStack(alignment: .leading, spacing: 4) {
                ForEach(service.scanRoots, id: \.self) { root in
                    HStack {
                        Text(root.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button {
                            service.removeScanRoot(root)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    private func pickScanRootFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            for url in panel.urls {
                service.addScanRoot(url)
            }
        }
    }

    private func color(for category: DevCacheCategory) -> Color {
        switch category {
        case .xcode: return .blue
        case .nodeJS: return .green
        case .pythonML: return .purple
        case .buildTools: return .orange
        case .aiModels: return .pink
        case .docker: return .cyan
        }
    }
}
