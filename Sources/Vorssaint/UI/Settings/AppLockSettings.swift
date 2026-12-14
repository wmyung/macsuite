// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AppLockSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = AppLockService.shared
    @AppStorage(DefaultsKey.appLockEnabled) private var enabled = false
    @AppStorage(DefaultsKey.appLockNowShortcut)
    private var lockAllShortcutRaw = GlobalShortcut.appLockNowDefault.storageValue

    private var strings: AppLockStrings {
        FeatureStrings.appLock(l10n.language)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(strings.pageTitle).font(.title2.bold())
                    Text(strings.subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let banner = service.statusBanner {
                    noticeBanner(banner, symbol: "lock.shield.fill", tint: .accentColor)
                }
                if let err = service.lastError {
                    noticeBanner(err, symbol: "exclamationmark.triangle.fill", tint: .orange)
                }

                masterCard
                lockedAppsCard
                policyCard

                Text(strings.privacyNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.macSuiteSwitch)
        .onAppear {
            service.refreshAuthCapability()
        }
    }

    private func noticeBanner(_ text: String, symbol: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tint.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(tint.opacity(0.28), lineWidth: 1)
                )
        )
    }

    private var capabilityLabel: (text: String, symbol: String, color: Color) {
        switch service.authCapability {
        case .touchID:
            return (strings.authCapabilityTouchID, "touchid", .green)
        case .watchOrPassword:
            return (strings.authCapabilityWatchOrPassword, "applewatch", .green)
        case .passwordOnly:
            return (strings.authCapabilityPasswordOnly, "key.fill", .blue)
        case .unavailable:
            return (strings.authCapabilityUnavailable, "exclamationmark.shield.fill", .orange)
        }
    }

    private var masterCard: some View {
        SettingsCard(title: strings.masterSection) {
            Toggle(strings.enableToggle, isOn: Binding(
                get: { enabled },
                set: { desired in
                    service.requestSetMasterEnabled(desired)
                }
            ))
            Text(strings.enableCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                let cap = capabilityLabel
                Image(systemName: cap.symbol)
                    .foregroundStyle(cap.color)
                Text(cap.text)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    service.lockAllNow(showBanner: true)
                } label: {
                    Label(strings.lockAllNowButton, systemImage: "lock.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!enabled || service.config.lockedApps.isEmpty)
            }

            Divider()

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(strings.lockAllShortcutLabel)
                        .font(.callout.weight(.medium))
                    Text(strings.lockAllShortcutCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                let currentShortcut = GlobalShortcut(storageValue: lockAllShortcutRaw) ?? .appLockNowDefault
                ShortcutRecorderButton(
                    shortcut: currentShortcut,
                    isEnabled: enabled,
                    waitingTitle: l10n.s.shortcutPressKeys,
                    invalidAction: { NSSound.beep() },
                    captureAction: { captured in
                        lockAllShortcutRaw = captured.storageValue
                        service.syncWithPreferences()
                    }
                )
                .frame(width: 130)

                Button {
                    lockAllShortcutRaw = GlobalShortcut.appLockNowDefault.storageValue
                    service.syncWithPreferences()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .disabled(currentShortcut == .appLockNowDefault)
            }

            if enabled && service.shortcutRegistrationFailed {
                Text(strings.shortcutConflictNote)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var lockedAppsCard: some View {
        SettingsCard(title: strings.lockedAppsSection) {
            HStack {
                Spacer()
                Button {
                    pickApplication()
                } label: {
                    Label(strings.addAppButton, systemImage: "plus.app")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            if service.config.lockedApps.isEmpty {
                Text(strings.emptyAppsMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 8) {
                    ForEach(service.config.lockedApps) { entry in
                        lockedAppRow(entry)
                    }
                }
            }

            let suggestions = service.installedQuickSuggestions()
            if !suggestions.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text(strings.quickAddLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 8)], spacing: 8) {
                        ForEach(suggestions, id: \.suggestion.id) { item in
                            Button {
                                service.addApp(
                                    bundleID: item.suggestion.bundleID,
                                    displayName: item.displayName,
                                    appPath: item.path
                                )
                            } label: {
                                HStack(spacing: 6) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                                        .resizable()
                                        .frame(width: 18, height: 18)
                                    Text(item.displayName)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                    Image(systemName: "plus")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color.primary.opacity(0.05))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func lockedAppRow(_ entry: LockedAppEntry) -> some View {
        let isUnlocked = service.unlockedBundleIDs.contains(entry.bundleID)
        let resolvedPath = entry.appPath
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: entry.bundleID)?.path

        return HStack(spacing: 10) {
            if let path = resolvedPath {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                    .resizable()
                    .frame(width: 28, height: 28)
            } else {
                Image(systemName: "app.dashed")
                    .font(.title3)
                    .frame(width: 28, height: 28)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.displayName)
                        .font(.callout.weight(.medium))
                    if entry.enabled && enabled {
                        Text(isUnlocked ? strings.statusUnlockedBadge : strings.statusLockedBadge)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule()
                                    .fill((isUnlocked ? Color.green : Color.accentColor).opacity(0.15))
                            )
                            .foregroundStyle(isUnlocked ? Color.green : Color.accentColor)
                    }
                }
                Text(entry.bundleID)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if isUnlocked && entry.enabled && enabled {
                Button {
                    service.lockAppNow(bundleID: entry.bundleID)
                } label: {
                    Image(systemName: "lock.fill")
                }
                .buttonStyle(.borderless)
                .help(strings.lockSingleAppTooltip)
            }

            Toggle("", isOn: Binding(
                get: { entry.enabled },
                set: { newVal in
                    service.requestSetAppEnabled(bundleID: entry.bundleID, enabled: newVal)
                }
            ))
            .labelsHidden()

            Button(role: .destructive) {
                service.requestRemoveApp(bundleID: entry.bundleID)
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help(strings.removeAppTooltip)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
    }

    private var policyCard: some View {
        SettingsCard(title: strings.policySection) {
            Picker(strings.relockPolicyLabel, selection: Binding(
                get: { service.config.relockPolicy },
                set: { next in
                    service.requestUpdateConfig { $0.relockPolicy = next }
                }
            )) {
                Text(strings.policyOnQuit).tag(AppLockRelockPolicy.onQuit)
                Text(strings.policyImmediate).tag(AppLockRelockPolicy.immediatelyOnDeactivate)
                Text(strings.policyAfterMinutes).tag(AppLockRelockPolicy.afterMinutes)
            }
            .pickerStyle(.menu)

            if service.config.relockPolicy == .afterMinutes {
                Picker(strings.delayMinutesLabel, selection: Binding(
                    get: { service.config.relockDelayMinutes },
                    set: { next in
                        service.requestUpdateConfig { $0.relockDelayMinutes = next }
                    }
                )) {
                    ForEach(AppLockConfig.allowedDelayMinutes, id: \.self) { mins in
                        Text("\(mins)\(strings.minutesSuffix)").tag(mins)
                    }
                }
                .pickerStyle(.segmented)
            }

            Divider()

            Toggle(strings.relockOnSleepToggle, isOn: Binding(
                get: { service.config.relockOnSleepOrScreenLock },
                set: { next in
                    service.requestUpdateConfig { $0.relockOnSleepOrScreenLock = next }
                }
            ))
            Text(strings.relockOnSleepCaption)
                .font(.caption)
                .foregroundStyle(.secondary)

            Divider()

            Toggle(strings.hideAppWhileLockedToggle, isOn: Binding(
                get: { service.config.hideAppWhileLocked },
                set: { next in
                    service.requestUpdateConfig { $0.hideAppWhileLocked = next }
                }
            ))
            Text(strings.hideAppWhileLockedCaption)
                .font(.caption)
                .foregroundStyle(.secondary)

            Divider()

            Toggle(strings.autoPromptToggle, isOn: Binding(
                get: { service.config.autoPromptBiometrics },
                set: { next in
                    service.requestUpdateConfig { $0.autoPromptBiometrics = next }
                }
            ))
            Text(strings.autoPromptCaption)
                .font(.caption)
                .foregroundStyle(.secondary)

            Divider()

            Toggle(strings.protectSettingsToggle, isOn: Binding(
                get: { service.config.requireAuthToChangeSettings },
                set: { desired in
                    service.requestSetProtectSettings(desired)
                }
            ))
            Text(strings.protectSettingsCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func pickApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if panel.runModal() == .OK {
            for url in panel.urls {
                service.addAppFromURL(url)
            }
        }
    }
}
