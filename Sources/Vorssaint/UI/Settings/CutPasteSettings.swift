// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct CutPasteSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var service = FinderCutPaste.shared
    @ObservedObject private var contextMenu = FinderContextMenuService.shared
    @AppStorage(DefaultsKey.finderCutPasteEnabled) private var enabled = false
    @AppStorage(DefaultsKey.finderCutPasteShowHUD) private var showHUD = true
    @AppStorage(DefaultsKey.finderRenameEnabled) private var renameEnabled = false
    @AppStorage(DefaultsKey.finderRenameShortcut) private var renameShortcutRaw =
        GlobalShortcut.finderRenameDefault.storageValue
    @AppStorage(DefaultsKey.finderContextMenuEnabled) private var contextMenuEnabled = true
    @AppStorage(DefaultsKey.finderContextMenuShowCopyPath) private var showCopyPath = true
    @AppStorage(DefaultsKey.finderContextMenuTopLevelCopyPath) private var topLevelCopyPath = true
    @AppStorage(DefaultsKey.finderContextMenuFlattenSubmenu) private var flattenSubmenu = false
    @AppStorage(DefaultsKey.finderContextMenuShowArchiveTools) private var showArchiveTools = true
    @AppStorage(DefaultsKey.finderContextMenuShowShelf) private var showShelf = true
    @AppStorage(DefaultsKey.finderContextMenuShowFileShare) private var showFileShare = true
    @AppStorage(DefaultsKey.finderContextMenuShowQuickConvert) private var showQuickConvert = true
    @AppStorage(DefaultsKey.finderContextMenuShowFileConverter) private var showFileConverter = true
    @AppStorage(DefaultsKey.finderContextMenuShowPDFTools) private var showPDFTools = true
    @AppStorage(DefaultsKey.finderContextMenuShowMediaTools) private var showMediaTools = true
    @AppStorage(DefaultsKey.finderContextMenuShowImageOCR) private var showImageOCR = true
    @AppStorage(DefaultsKey.finderContextMenuShowAppUninstaller) private var showAppUninstaller = true
    @State private var renameError: String?
    @State private var recordingRename = false
    @State private var pendingRenameTakeOver: GlobalShortcut?

    private var renameText: FinderRenameFeatureStrings {
        FeatureStrings.finderRename(l10n.language)
    }

    private var contextMenuText: FinderContextMenuStrings {
        FeatureStrings.finderContextMenu(l10n.language)
    }

    private var renameShortcut: GlobalShortcut {
        GlobalShortcut(storageValue: renameShortcutRaw) ?? .finderRenameDefault
    }

    private var needsAccessibility: Bool {
        (AppFeature.finderCutPaste.isAvailable && enabled)
            || (AppFeature.finderRename.isAvailable && renameEnabled)
    }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(renameText.pageTitle)
                        .font(.headline)
                    Text(AppFeature.finderCutPaste.isAvailable
                         ? contextMenuText.pageIntro
                         : renameText.hubDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        if AppFeature.finderCutPaste.isAvailable {
                            overviewChip(contextMenuText.sidebarTitle, systemImage: "filemenu.and.selection")
                            overviewChip("⌘X / ⌘V", systemImage: "scissors")
                        }
                        if AppFeature.finderRename.isAvailable {
                            overviewChip(renameShortcut.displayString, systemImage: "pencil")
                        }
                    }
                    .padding(.top, 2)
                }
                .padding(.vertical, 2)
            }

            if AppFeature.finderCutPaste.isAvailable {
                Section {
                Toggle(contextMenuText.enableLabel, isOn: $contextMenuEnabled)
                    .onChange(of: contextMenuEnabled) { _, newValue in
                        contextMenu.setEnabled(newValue)
                    }
                Text(contextMenuText.caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    contextMenuStatusBadge
                    Spacer()
                    Button(contextMenuText.registerButton) {
                        contextMenu.registerAndEnableExtension()
                    }
                    .controlSize(.small)
                    .disabled(contextMenu.isUpdatingRegistration || contextMenu.extensionStatus == .bundleMissing)
                    Button(contextMenuText.openSystemSettingsButton) {
                        contextMenu.openSystemSettings()
                    }
                    .controlSize(.small)
                }

                if contextMenuEnabled {
                    contextMenuItemToggle(contextMenuText.flattenSubmenuLabel,
                                          caption: contextMenuText.flattenSubmenuCaption,
                                          isOn: $flattenSubmenu)

                    HStack(spacing: 8) {
                        Text(contextMenuText.itemsSectionTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(contextMenuText.presetAllButton) {
                            contextMenu.applyPreset(all: true)
                        }
                        .controlSize(.mini)
                        Button(contextMenuText.presetMinimalButton) {
                            contextMenu.applyPreset(all: false)
                        }
                        .controlSize(.mini)
                    }
                    .padding(.top, 4)

                    contextMenuItemToggle(contextMenuText.showCopyPathLabel,
                                          caption: contextMenuText.showCopyPathCaption,
                                          isOn: $showCopyPath)
                    if showCopyPath && !flattenSubmenu {
                        contextMenuItemToggle(contextMenuText.topLevelCopyPathLabel,
                                              caption: contextMenuText.topLevelCopyPathCaption,
                                              isOn: $topLevelCopyPath)
                            .padding(.leading, 16)
                    }
                    contextMenuItemToggle(contextMenuText.showArchiveToolsLabel,
                                          caption: contextMenuText.showArchiveToolsCaption,
                                          isOn: $showArchiveTools)
                    contextMenuItemToggle(contextMenuText.showShelfLabel,
                                          caption: contextMenuText.showShelfCaption,
                                          isOn: $showShelf)
                    contextMenuItemToggle(contextMenuText.showFileShareLabel,
                                          caption: contextMenuText.showFileShareCaption,
                                          isOn: $showFileShare)
                    contextMenuItemToggle(contextMenuText.showQuickConvertLabel,
                                          caption: contextMenuText.showQuickConvertCaption,
                                          isOn: $showQuickConvert)
                    contextMenuItemToggle(contextMenuText.showFileConverterLabel,
                                          caption: contextMenuText.showFileConverterCaption,
                                          isOn: $showFileConverter)
                    contextMenuItemToggle(contextMenuText.showPDFToolsLabel,
                                          caption: contextMenuText.showPDFToolsCaption,
                                          isOn: $showPDFTools)
                    contextMenuItemToggle(contextMenuText.showMediaToolsLabel,
                                          caption: contextMenuText.showMediaToolsCaption,
                                          isOn: $showMediaTools)
                    contextMenuItemToggle(contextMenuText.showImageOCRLabel,
                                          caption: contextMenuText.showImageOCRCaption,
                                          isOn: $showImageOCR)
                    contextMenuItemToggle(contextMenuText.showAppUninstallerLabel,
                                          caption: contextMenuText.showAppUninstallerCaption,
                                          isOn: $showAppUninstaller)
                }

                Text(contextMenuText.systemSettingsHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                } header: {
                    Text(contextMenuText.sectionTitle)
                }
                .settingsFormSectionAnchor(.finderContextMenu)
            }

            if AppFeature.finderCutPaste.isAvailable {
                Section {
                    Toggle(l10n.s.cutPasteEnable, isOn: $enabled)
                        .onChange(of: enabled) { _, _ in
                            FinderCutPaste.shared.syncWithPreferences()
                        }
                    Text(l10n.s.cutPasteEnableCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if enabled {
                        Toggle(l10n.s.cutPasteShowHUD, isOn: $showHUD)
                            .onChange(of: showHUD) { _, _ in
                                FinderCutPaste.shared.syncWithPreferences()
                            }
                        Text(l10n.s.cutPasteShowHUDCaption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if enabled, service.isRunning {
                        Label(l10n.s.cutPasteActiveNow, systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                } header: {
                    Text(l10n.s.cutPasteName)
                }
                .settingsFormSectionAnchor(.finderCutPaste)

                Section(l10n.s.cutPasteHowTitle) {
                    howRow(keys: ["⌘", "X"], text: l10n.s.cutPasteStep1)
                    howRow(keys: ["⌘", "V"], text: l10n.s.cutPasteStep2)
                    Text(l10n.s.cutPasteTextNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if AppFeature.finderRename.isAvailable {
                Section {
                    Toggle(renameText.enableLabel, isOn: $renameEnabled)
                        .onChange(of: renameEnabled) { _, _ in
                            FinderRenameService.shared.syncWithPreferences()
                        }
                    Text(renameText.caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Text(renameText.shortcutLabel)
                        Spacer()
                        ShortcutRecorderButton(
                            shortcut: pendingRenameTakeOver ?? renameShortcut,
                            isEnabled: renameEnabled,
                            waitingTitle: l10n.s.shortcutPressKeys,
                            notCapturedAction: { renameError = l10n.s.shortcutNotCaptured },
                            recordingChanged: { recording in
                                recordingRename = recording
                                if recording {
                                    renameError = nil
                                    pendingRenameTakeOver = nil
                                }
                            },
                            invalidAction: { renameError = l10n.s.shortcutInvalid },
                            captureAction: saveRenameShortcut
                        )
                        .frame(width: 108)
                        .disabled(!renameEnabled)
                        Button(l10n.s.shortcutReset) {
                            renameShortcutRaw = GlobalShortcut.finderRenameDefault.storageValue
                            renameError = nil
                            pendingRenameTakeOver = nil
                            SystemShortcutTakeover.setTakeOver(DefaultsKey.finderRenameShortcut, false)
                            FinderRenameService.shared.syncWithPreferences()
                        }
                        .disabled(!renameEnabled || renameShortcut == .finderRenameDefault)
                    }
                    if let renameError {
                        Text(renameError)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else if recordingRename {
                        Text(ShortcutRecordingCaption.text(l10n.s, canClear: false))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let pendingRenameTakeOver {
                        SystemShortcutTakeOverOffer(
                            shortcut: pendingRenameTakeOver,
                            onAccept: {
                                renameShortcutRaw = pendingRenameTakeOver.storageValue
                                SystemShortcutTakeover.setTakeOver(DefaultsKey.finderRenameShortcut, true)
                                self.pendingRenameTakeOver = nil
                                FinderRenameService.shared.syncWithPreferences()
                            },
                            onDismiss: {
                                self.pendingRenameTakeOver = nil
                                renameError = String(format: l10n.s.shortcutConflictFormat, "macOS")
                            }
                        )
                    }
                } header: {
                    Text(renameText.hubTitle)
                }
                .settingsFormSectionAnchor(.finderRename)
            }

            if needsAccessibility, !permissions.accessibility {
                Section(l10n.s.permissionRequired) {
                    PermissionRow(kind: .accessibility)
                    if AppFeature.finderCutPaste.isAvailable, enabled {
                        Text(l10n.s.cutPasteAutomationNote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.macSuiteSwitch)
        .onAppear { contextMenu.refreshExtensionStatus() }
        .onChange(of: l10n.language) { _, _ in renameError = nil }
    }

    @ViewBuilder
    private var contextMenuStatusBadge: some View {
        switch contextMenu.extensionStatus {
        case .active:
            Label(contextMenuText.statusActive, systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .disabledBySystem:
            Label(contextMenuText.statusDisabledBySystem, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
        case .notRegistered:
            Label(contextMenuText.statusNotRegistered, systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .bundleMissing:
            Label(contextMenuText.statusUnavailable, systemImage: "xmark.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func contextMenuItemToggle(_ title: String, caption: String, isOn: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(title, isOn: isOn)
                .onChange(of: isOn.wrappedValue) { _, _ in
                    contextMenu.syncConfig()
                }
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func overviewChip(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(0.06), in: Capsule())
    }

    private func howRow(keys: [String], text: String) -> some View {
        HStack(spacing: 10) {
            ShortcutCaps(keys: keys)
                .frame(width: 56, alignment: .leading)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func saveRenameShortcut(_ shortcut: GlobalShortcut) {
        if let conflict = GlobalShortcutRole.conflict(for: shortcut, excluding: .finderRename) {
            renameError = String(format: l10n.s.shortcutConflictFormat, conflict.title(l10n.s))
            return
        }
        if let conflict = WindowLayoutService.shared.shortcutConflictTitle(shortcut) {
            renameError = String(format: l10n.s.shortcutConflictFormat, conflict)
            return
        }
        // The offer is the last word on a combination: every other check has
        // already passed, so accepting it writes exactly what a save writes.
        switch SystemShortcutTakeoverSupport.recorderDecision(
            shortcut: shortcut,
            conflictsWithMacOS: SystemShortcutTakeover.conflictsWithMacOS(shortcut, for: .finderRename),
            takenOver: SystemShortcutTakeover.isTakenOver(DefaultsKey.finderRenameShortcut),
            current: GlobalShortcut(storageValue: renameShortcutRaw)) {
        case .offer:
            pendingRenameTakeOver = shortcut
            renameError = nil
            return
        case .save(let clearTakeOver):
            renameShortcutRaw = shortcut.storageValue
            renameError = nil
            if clearTakeOver { SystemShortcutTakeover.setTakeOver(DefaultsKey.finderRenameShortcut, false) }
        }
        FinderRenameService.shared.syncWithPreferences()
    }
}
