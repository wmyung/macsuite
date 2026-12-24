// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// The Energy page: Keep Awake with its live status and options, the
/// displays' brightness and power, extra brightness on XDR panels, and
/// Bluetooth on sleep. One card per feature, opened by a row that names it,
/// says what it is doing right now and switches it.
struct EnergySettings: View {
    var focus: SettingsSectionAnchor?
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var awake = KeepAwakeManager.shared
    @ObservedObject private var permissions = Permissions.shared
    @ObservedObject private var extraBrightness = ExtraBrightnessService.shared
    @ObservedObject private var brightness = BrightnessService.shared
    @ObservedObject private var lockDimming = ScreenLockDimmingService.shared
    @ObservedObject private var batteryLimiter = BatteryLimitService.shared
    @AppStorage(DefaultsKey.batteryLimitEnabled) private var batteryLimitEnabled = false
    @AppStorage(DefaultsKey.batteryLimitPercent) private var batteryLimitPercent = BatteryLimitPolicy.defaultLimit
    @AppStorage(DefaultsKey.batteryLimitHysteresis) private var batteryLimitHysteresis = BatteryLimitPolicy.defaultHysteresis
    @AppStorage(DefaultsKey.batteryLimitMagSafeLED) private var batteryLimitMagSafeLED = true
    @AppStorage(DefaultsKey.batteryLimitMode) private var batteryLimitModeRaw = BatteryLimitMode.maintain.rawValue
    @AppStorage(DefaultsKey.batteryLimitHeatProtection) private var batteryLimitHeatProtection = true
    @AppStorage(DefaultsKey.batteryLimitHeatMaxCelsius) private var batteryLimitHeatMaxCelsius = BatteryLimitPolicy.defaultHeatMaxCelsius
    @AppStorage(DefaultsKey.batteryLimitScheduledTopUp) private var batteryLimitScheduledTopUp = false
    @AppStorage(DefaultsKey.batteryLimitScheduledTopUpMinutes) private var batteryLimitScheduledTopUpMinutes = BatteryLimitPolicy.defaultScheduledTopUpMinutes
    @AppStorage(DefaultsKey.batteryLimitPreventSleepWhileCharging) private var batteryLimitPreventSleepWhileCharging = true
    @AppStorage(DefaultsKey.brightnessControlEnabled) private var brightnessEnabled = false
    @AppStorage(DefaultsKey.brightnessKeysEnabled) private var brightnessKeysEnabled = false
    @AppStorage(DefaultsKey.brightnessOSDEnabled) private var brightnessOSDEnabled = false
    @AppStorage(DefaultsKey.displayVolumeEnabled) private var displayVolume = false
    @AppStorage(DefaultsKey.displayVolumeKeysEnabled) private var displayVolumeKeys = false
    @AppStorage(DefaultsKey.brightnessKeyStep)
    private var brightnessKeyStep = BrightnessSupport.KeyStep.standard.rawValue
    @AppStorage(DefaultsKey.autoScreenLockEnabled) private var autoScreenLockEnabled = false
    @AppStorage(DefaultsKey.autoScreenLockIdleSeconds)
    private var autoScreenLockIdleSeconds = AutoScreenLockTimeout.defaultValue.rawValue
    @AppStorage(DefaultsKey.lockScreenDimEnabled) private var lockScreenDimEnabled = false
    @AppStorage(DefaultsKey.lockScreenDimDelaySeconds)
    private var lockScreenDimDelaySeconds = LockScreenDimDelay.defaultValue.rawValue
    @AppStorage(DefaultsKey.lockScreenDimRestoreMode)
    private var lockScreenDimRestoreModeRaw = LockScreenDimRestoreMode.defaultValue.rawValue
    @AppStorage(DefaultsKey.extraBrightnessEnabled) private var extraBrightnessEnabled = false
    @AppStorage(DefaultsKey.extraBrightnessLevel) private var extraBrightnessLevel = 100
    @AppStorage(DefaultsKey.bluetoothSleepEnabled) private var bluetoothSleepEnabled = false
    @AppStorage(DefaultsKey.bluetoothSleepRestoreOnWake) private var bluetoothSleepRestoreOnWake = true
    @AppStorage(DefaultsKey.defaultDuration) private var defaultDuration = 0
    @AppStorage(DefaultsKey.batteryLimit) private var batteryLimit = 10
    @AppStorage(DefaultsKey.keepAwakeAutoStart) private var keepAwakeAutoStart = false
    @AppStorage(DefaultsKey.keepAwakeRightClickToggle) private var keepAwakeRightClickToggle = false
    @AppStorage(DefaultsKey.keepAwakeAllowDisplaySleep) private var keepAwakeAllowDisplaySleep = false
    @AppStorage(DefaultsKey.keepAwakePauseWhenLocked) private var keepAwakePauseWhenLocked = false
    @AppStorage(DefaultsKey.keepAwakeAutomationRequireAll) private var keepAwakeAutomationRequireAll = false
    @AppStorage(DefaultsKey.showCountdown) private var showCountdown = false
    @AppStorage(DefaultsKey.keepAwakeIconTint) private var keepAwakeIconTint = KeepAwakeIconTint.orange.rawValue
    @AppStorage(DefaultsKey.keepAwakeActiveIcon) private var keepAwakeActiveIcon = KeepAwakeActiveIcon.vorssaint.rawValue
    @AppStorage(DefaultsKey.keepAwakeMouseJiggleEnabled) private var keepAwakeMouseJiggle = false
    @AppStorage(DefaultsKey.keepAwakeMouseJiggleInterval) private var keepAwakeMouseJiggleInterval = 5
    @State private var brightnessOptionsExpanded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(pageTitle).font(.title2.bold())
                    Text(pageDescription)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if (focus == nil || focus == .keepAwake), AppFeature.keepAwake.isAvailable {
                    keepAwakeCard
                        .settingsSectionAnchor(.keepAwake, cornerRadius: 16)
                    keepAwakeOptionsCard
                }
                if (focus == nil || focus == .batteryLimit), AppFeature.batteryLimit.isAvailable {
                    batteryLimitCard
                        .settingsSectionAnchor(.batteryLimit, cornerRadius: 16)
                }
                if (focus == nil || focus == .brightness), AppFeature.brightness.isAvailable {
                    displaysCard
                        .settingsSectionAnchor(.brightness, cornerRadius: 16)
                    screenLockDimmingCard
                }
                if (focus == nil || focus == .extraBrightness), AppFeature.extraBrightness.isAvailable {
                    extraBrightnessCard
                        .settingsSectionAnchor(.extraBrightness, cornerRadius: 16)
                }
                if (focus == nil || focus == .bluetoothSleep), AppFeature.bluetoothSleep.isAvailable {
                    bluetoothCard
                        .settingsSectionAnchor(.bluetoothSleep, cornerRadius: 16)
                }
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        // Shared subviews draw plain toggles; outside a Form those would be
        // checkboxes, so the whole page asks for switches.
        .toggleStyle(.macSuiteSwitch)
        .onAppear {
            defaultDuration = Defaults.sanitizedDefaultDuration(defaultDuration)
            batteryLimit = Defaults.sanitizedBatteryLimit(batteryLimit)
            keepAwakeIconTint = Defaults.sanitizedKeepAwakeIconTint(keepAwakeIconTint).rawValue
            keepAwakeActiveIcon = Defaults.sanitizedKeepAwakeActiveIcon(keepAwakeActiveIcon).rawValue
            keepAwakeMouseJiggleInterval = Defaults.sanitizedKeepAwakeMouseJiggleInterval(keepAwakeMouseJiggleInterval)
            autoScreenLockIdleSeconds = AutoScreenLockTimeout.sanitized(autoScreenLockIdleSeconds).rawValue
            lockScreenDimDelaySeconds = LockScreenDimDelay.sanitized(lockScreenDimDelaySeconds).rawValue
            lockScreenDimRestoreModeRaw = LockScreenDimRestoreMode.sanitized(lockScreenDimRestoreModeRaw).rawValue
            refreshVisibleServices()
        }
        .onChange(of: focus) { _, _ in refreshVisibleServices() }
    }

    private func refreshVisibleServices() {
        if focus == nil || focus == .keepAwake {
            awake.refreshPasswordlessStatus()
        }
        if focus == nil || focus == .batteryLimit {
            BatteryLimitService.shared.refresh()
        }
        if focus == nil || focus == .extraBrightness {
            ExtraBrightnessService.shared.syncWithPreferences()
        }
        if focus == nil || focus == .brightness {
            // Displays may have changed since launch (docked, clamshell).
            BrightnessService.shared.refresh()
        }
    }

    private var pageTitle: String {
        switch focus {
        case .keepAwake: return l10n.s.keepAwakeTitle
        case .batteryLimit: return FeatureStrings.batteryLimit(l10n.language).pageTitle
        case .brightness: return FeatureStrings.brightness(l10n.language).pageTitle
        case .extraBrightness: return l10n.s.extraBrightnessName
        case .bluetoothSleep: return FeatureStrings.bluetoothSleep(l10n.language).pageTitle
        default: return l10n.s.tabEnergy
        }
    }

    private var pageDescription: String {
        switch focus {
        case .keepAwake: return FeatureStrings.hub(l10n.language).descKeepAwake
        case .batteryLimit: return FeatureStrings.batteryLimit(l10n.language).hubDescription
        case .brightness: return FeatureStrings.brightness(l10n.language).hubDescription
        case .extraBrightness: return FeatureStrings.hub(l10n.language).descExtraBrightness
        case .bluetoothSleep: return FeatureStrings.bluetoothSleep(l10n.language).hubDescription
        default: return FeatureStrings.settingsPages(l10n.language).energyDescription
        }
    }

    // MARK: - Keep awake

    /// The feature itself: what it is doing now, the switch, the default
    /// duration and the conditions that start it by themselves.
    private var keepAwakeCard: some View {
        SettingsCard {
            // A running countdown only while there is one to run down; an
            // automatic session names its condition instead, as in the panel.
            if awake.isActive, awake.sessionTrigger != .automation, let end = awake.endDate {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    sessionRow(status: "\(l10n.s.keepAwakeEndsIn) \(KeepAwakeCard.remainingText(until: end))")
                }
            } else {
                sessionRow(status: sessionStatus)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(l10n.s.defaultDurationLabel)
                    .font(.subheadline.weight(.medium))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
                    ForEach(DurationPicker.choices, id: \.self) { minutes in
                        durationChip(minutes)
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text(automationStrings.automationSection)
                    .font(.subheadline.weight(.medium))
                Text(automationStrings.caption(requireAll: keepAwakeAutomationRequireAll))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                KeepAwakeAutomationEditor()
            }
            SettingsRow(symbol: "lock.fill", title: automationStrings.pauseWhenLockedToggle,
                        caption: automationStrings.pauseWhenLockedCaption) {
                Toggle(automationStrings.pauseWhenLockedToggle, isOn: $keepAwakePauseWhenLocked)
                    .labelsHidden()
            }
        }
    }

    /// The feature's name, what it is doing right now and its switch.
    private func sessionRow(status: String) -> some View {
        SettingsRow(symbol: "moon.zzz.fill", title: l10n.s.keepAwakeTitle, caption: status) {
            Toggle(l10n.s.keepAwakeTitle, isOn: sessionBinding)
                .labelsHidden()
        }
    }

    private var sessionStatus: String {
        guard awake.isActive else { return l10n.s.keepAwakeNormalRules }
        if awake.sessionTrigger == .automation {
            return automationStrings.activeStatus(for: awake.activeAutomationConditions,
                                                  waitingForPower: awake.waitingForPower)
        }
        return l10n.s.keepAwakeUntilDisabled
    }

    private var sessionBinding: Binding<Bool> {
        Binding(
            get: { awake.isActive },
            set: { on in
                if on {
                    awake.startLastPick()
                } else if awake.isActive {
                    awake.toggle()
                }
            }
        )
    }

    private func durationChip(_ minutes: Int) -> some View {
        let selected = defaultDuration == minutes
        return Button {
            defaultDuration = minutes
            // A chosen default is the newest pick, so the switch starts it.
            UserDefaults.standard.set(false, forKey: DefaultsKey.keepAwakeSwitchUsesUntil)
        } label: {
            Text(DurationPicker.title(for: minutes, l10n.s))
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(selected ? Color.accentColor : .primary)
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background(selected ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(selected ? Color.accentColor.opacity(0.7) : .clear, lineWidth: 1)
                }
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Everything else Keep Awake can do, one row each.
    private var keepAwakeOptionsCard: some View {
        SettingsCard(title: l10n.s.keepAwakeOptions) {
            SettingsRow(symbol: "play.circle", title: l10n.s.keepAwakeAutoStart,
                        caption: l10n.s.keepAwakeAutoStartCaption) {
                Toggle(l10n.s.keepAwakeAutoStart, isOn: $keepAwakeAutoStart).labelsHidden()
            }
            SettingsRow(symbol: "cursorarrow.click.2", title: l10n.s.keepAwakeRightClickToggle,
                        caption: l10n.s.keepAwakeRightClickToggleCaption) {
                Toggle(l10n.s.keepAwakeRightClickToggle, isOn: $keepAwakeRightClickToggle).labelsHidden()
            }
            SettingsRow(symbol: "timer", title: l10n.s.showCountdown) {
                Toggle(l10n.s.showCountdown, isOn: $showCountdown).labelsHidden()
            }
            SettingsRow(symbol: "display", title: displaySleepStrings.allowDisplaySleep,
                        caption: displaySleepStrings.allowDisplaySleepCaption) {
                Toggle(displaySleepStrings.allowDisplaySleep, isOn: $keepAwakeAllowDisplaySleep).labelsHidden()
            }
            SettingsRow(symbol: "cursorarrow.motionlines", title: l10n.s.keepAwakeMouseJiggle,
                        caption: l10n.s.keepAwakeMouseJiggleCaption) {
                Toggle(l10n.s.keepAwakeMouseJiggle, isOn: $keepAwakeMouseJiggle).labelsHidden()
            }
            if keepAwakeMouseJiggle {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(l10n.s.keepAwakeMouseJiggleInterval)
                        Spacer()
                        KeepAwakeMouseJiggleIntervalPicker(selection: $keepAwakeMouseJiggleInterval)
                    }
                    if !permissions.accessibility {
                        PermissionRow(kind: .accessibility)
                    }
                }
                .padding(.leading, settingsRowTextInset)
            }
            Divider()
            KeepAwakeIconPicker(iconValue: $keepAwakeActiveIcon, tintValue: $keepAwakeIconTint)
            if PowerSampler.hasInternalBattery {
                Divider()
                SettingsRow(symbol: "battery.25percent", title: l10n.s.batteryDisableBelow,
                            caption: l10n.s.batteryProtectionCaption) {
                    Picker(l10n.s.batteryDisableBelow, selection: $batteryLimit) {
                        Text(l10n.s.batteryNever).tag(0)
                        Text("5%").tag(5)
                        Text("10%").tag(10)
                        Text("15%").tag(15)
                        Text("20%").tag(20)
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }
            }
            Divider()
            SettingsRow(symbol: "laptopcomputer", title: l10n.s.clamshellTitle, caption: clamshellCaption) {
                Toggle(l10n.s.clamshellTitle, isOn: $awake.clamshellPreferred)
                    .labelsHidden()
                    .disabled(awake.clamshellSetupInProgress)
            }
            if awake.clamshellSetupFailed {
                Text(l10n.s.sudoersFailed)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.leading, settingsRowTextInset)
            }
            if awake.clamshellPreferred {
                SettingsRow(symbol: "sun.min", title: l10n.s.dimScreenOnLidCloseTitle,
                            caption: l10n.s.dimScreenOnLidCloseCaption) {
                    Toggle(l10n.s.dimScreenOnLidCloseTitle, isOn: $awake.dimScreenOnLidClose)
                        .labelsHidden()
                }
                .padding(.leading, settingsRowTextInset)
            }
        }
    }

    private var clamshellCaption: String {
        awake.clamshellSetupInProgress ? l10n.s.configuring : l10n.s.clamshellExplanation
    }

    // MARK: - Battery charge limit

    private var batteryLimitCard: some View {
        let strings = FeatureStrings.batteryLimit(l10n.language)
        let mode = BatteryLimitMode(rawValue: batteryLimitModeRaw) ?? .maintain
        return SettingsCard {
            if !PowerSampler.hasInternalBattery {
                SettingsRow(symbol: "battery.75percent", title: strings.pageTitle,
                            caption: strings.statusNoBattery) {
                    EmptyView()
                }
            } else {
                if !batteryLimiter.detectedConflicts.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(String(format: strings.conflictWarningFormat,
                                    batteryLimiter.detectedConflicts.joined(separator: ", ")))
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if batteryLimiter.accessState != .enabled || batteryLimiter.lastError == .helperUnavailable {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Text(batteryLimiter.accessState == .requiresApproval
                                 ? strings.helperRequiresApproval
                                 : (batteryLimiter.accessState == .enabled
                                    ? strings.helperAdminFallbackFailedMessage
                                    : strings.helperNotInstalled))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Button(batteryLimiter.accessState == .requiresApproval
                                   ? strings.helperOpenLoginItems
                                   : strings.helperInstallButton) {
                                if batteryLimiter.accessState == .enabled {
                                    batteryLimiter.installWithAdminFallback()
                                } else {
                                    batteryLimiter.authorize()
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(batteryLimiter.isWorking)
                        }

                        if batteryLimiter.accessState == .requiresApproval
                            || batteryLimiter.lastRegistrationMessage != nil
                            || batteryLimiter.accessState == .notRegistered {
                            HStack(spacing: 8) {
                                if let msg = batteryLimiter.lastRegistrationMessage, !msg.isEmpty {
                                    Text(msg)
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                        .fixedSize(horizontal: false, vertical: true)
                                } else {
                                    Text(l10n.language == .ko
                                         ? "로그인 항목에 표시되지 않거나 등록이 막히면 관리자 암호로 직접 등록할 수 있습니다."
                                         : "If the helper does not appear in Login Items, you can register it directly with your administrator password.")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 8)
                                Button(strings.helperAdminInstallButton) {
                                    batteryLimiter.installWithAdminFallback()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(batteryLimiter.isWorking)
                            }
                        }
                    }
                    .padding(10)
                    .background(Color.accentColor.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if batteryLimiter.accessState == .enabled && batteryLimiter.helperUpdateRequired {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                            .foregroundStyle(Color.accentColor)
                        Text(strings.helperUpdateAvailableMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button(strings.helperUpdateButton) {
                            batteryLimiter.installWithAdminFallback()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(batteryLimiter.isWorking)
                    }
                    .padding(10)
                    .background(Color.accentColor.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                SettingsRow(symbol: "battery.75percent", title: strings.enable,
                            caption: batteryLimitStatusText(strings: strings, mode: mode)) {
                    Toggle(strings.enable, isOn: Binding(
                        get: { batteryLimitEnabled },
                        set: { batteryLimiter.setEnabled($0) }
                    ))
                    .labelsHidden()
                    .disabled(batteryLimiter.isWorking)
                }

                if batteryLimitEnabled {
                    Divider()
                    SettingsRow(symbol: "slider.horizontal.3", title: strings.targetLimit,
                                caption: strings.targetLimitCaption) {
                        HStack(spacing: 8) {
                            Slider(value: Binding(
                                get: { Double(batteryLimitPercent) },
                                set: { batteryLimiter.setLimitPercent(Int($0.rounded())) }
                            ), in: Double(BatteryLimitPolicy.minLimit)...Double(BatteryLimitPolicy.maxLimit), step: 5)
                            .frame(width: 140)
                            Text("\(batteryLimitPercent)%")
                                .font(.system(.body, design: .monospaced))
                                .frame(width: 44, alignment: .trailing)
                        }
                    }

                    SettingsRow(symbol: "arrow.down.circle", title: strings.hysteresis,
                                caption: strings.hysteresisCaption) {
                        Picker(strings.hysteresis, selection: Binding(
                            get: { batteryLimitHysteresis },
                            set: { batteryLimiter.setHysteresisPercent($0) }
                        )) {
                            Text("0%").tag(0)
                            Text("3%").tag(3)
                            Text("5%").tag(5)
                            Text("10%").tag(10)
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                    }

                    SettingsRow(symbol: "powerplug.fill", title: strings.magsafeLED,
                                caption: strings.magsafeLEDCaption) {
                        Toggle(strings.magsafeLED, isOn: Binding(
                            get: { batteryLimitMagSafeLED },
                            set: { batteryLimiter.setMagSafeLED($0) }
                        ))
                        .labelsHidden()
                    }

                    SettingsRow(symbol: "moon.zzz",
                                title: strings.preventSleepWhileChargingTitle,
                                caption: strings.preventSleepWhileChargingCaption) {
                        Toggle(strings.preventSleepWhileChargingTitle, isOn: Binding(
                            get: { batteryLimitPreventSleepWhileCharging },
                            set: { batteryLimiter.setPreventSleepWhileCharging($0) }
                        ))
                        .labelsHidden()
                    }

                    SettingsRow(symbol: "thermometer.high",
                                title: strings.heatProtectionTitle,
                                caption: strings.heatProtectionCaption) {
                        HStack(spacing: 8) {
                            if batteryLimitHeatProtection {
                                Stepper("\(batteryLimitHeatMaxCelsius)°C", value: Binding(
                                    get: { batteryLimitHeatMaxCelsius },
                                    set: { batteryLimiter.setHeatMaxCelsius($0) }
                                ), in: BatteryLimitPolicy.minHeatCelsius...BatteryLimitPolicy.maxHeatCelsius)
                                .fixedSize()
                            }
                            Toggle(strings.heatProtectionTitle, isOn: Binding(
                                get: { batteryLimitHeatProtection },
                                set: { batteryLimiter.setHeatProtection(enabled: $0) }
                            ))
                            .labelsHidden()
                        }
                    }

                    SettingsRow(symbol: "clock.badge.checkmark",
                                title: strings.scheduledTopUpTitle,
                                caption: strings.scheduledTopUpCaption) {
                        HStack(spacing: 8) {
                            if batteryLimitScheduledTopUp {
                                let hour = batteryLimitScheduledTopUpMinutes / 60
                                let minute = batteryLimitScheduledTopUpMinutes % 60
                                Picker("", selection: Binding(
                                    get: { hour },
                                    set: { batteryLimiter.setScheduledTopUpMinutes($0 * 60 + minute) }
                                )) {
                                    ForEach(0..<24, id: \.self) { h in
                                        Text(String(format: "%02d시", h)).tag(h)
                                    }
                                }
                                .frame(width: 72)
                                .labelsHidden()
                                Picker("", selection: Binding(
                                    get: { (minute / 15) * 15 },
                                    set: { batteryLimiter.setScheduledTopUpMinutes(hour * 60 + $0) }
                                )) {
                                    ForEach([0, 15, 30, 45], id: \.self) { m in
                                        Text(String(format: "%02d분", m)).tag(m)
                                    }
                                }
                                .frame(width: 72)
                                .labelsHidden()
                            }
                            Toggle("Scheduled top-up", isOn: Binding(
                                get: { batteryLimitScheduledTopUp },
                                set: { batteryLimiter.setScheduledTopUp(enabled: $0) }
                            ))
                            .labelsHidden()
                        }
                    }

                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            Button(mode == .topUpToFull ? strings.topUpCancelButton : strings.topUpButton) {
                                batteryLimiter.toggleTopUpToFull()
                            }
                            .disabled(batteryLimiter.isWorking || batteryLimiter.accessState != .enabled)

                            Button(mode == .forceDischarge ? strings.forceDischargeCancelButton : strings.forceDischargeButton) {
                                batteryLimiter.toggleForceDischarge()
                            }
                            .disabled(batteryLimiter.isWorking || batteryLimiter.accessState != .enabled)

                            Button(mode.isCalibration
                                   ? (l10n.language == .ko ? "캘리브레이션 중지" : "Stop Calibration")
                                   : (l10n.language == .ko ? "배터리 캘리브레이션" : "Calibrate Battery")) {
                                batteryLimiter.toggleCalibration()
                            }
                            .disabled(batteryLimiter.isWorking || batteryLimiter.accessState != .enabled)
                        }
                        if batteryLimiter.snapshot.isHeatProtectionActive {
                            Text(l10n.language == .ko
                                 ? "열 보호 작동 중: 배터리 온도가 낮아질 때까지 충전을 일시정지했습니다."
                                 : "Heat protection active: charging paused until the battery cools down.")
                                .font(.caption)
                                .foregroundStyle(.red)
                        } else if mode.isCalibration {
                            Text(calibrationDetailText(mode: mode))
                                .font(.caption)
                                .foregroundStyle(.orange)
                        } else if mode == .topUpToFull {
                            Text(strings.topUpActive)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if mode == .forceDischarge {
                            Text(strings.forceDischargeActive)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        Text(batteryLimitHardwareDiagnosticText())
                            .font(.caption)
                            .foregroundStyle(batteryLimiter.lastError != nil ? .orange : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(strings.forceDischargeSafetyNote)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, settingsRowTextInset)
                }
            }
        }
    }

    private func batteryLimitHardwareDiagnosticText() -> String {
        let isKo = l10n.language == .ko
        let snap = batteryLimiter.snapshot
        let backendLabel: String = {
            switch snap.chargingKeyFamily {
            case .firmwareBF:
                return isKo ? "bfF0 펌웨어 상한" : "bfF0 firmware limit"
            case .legacyCH0B:
                return "CH0B+CH0C"
            case .tahoeCHTE:
                return "CHTE"
            case .unsupported:
                return isKo ? "SMC 키 미감지" : "No SMC key"
            }
        }()
        var parts: [String] = [
            isKo ? "제어 방식: \(backendLabel)" : "SMC backend: \(backendLabel)",
        ]
        if let pct = snap.chargePercent {
            parts.append(isKo ? "현재 \(pct)%" : "Now \(pct)%")
        }
        if snap.isChargingInhibited {
            parts.append(isKo ? "충전 차단 활성" : "Charge inhibit active")
        } else if snap.isCharging {
            parts.append(isKo ? "충전 진행 중" : "Charging")
        }
        if let err = batteryLimiter.lastError {
            parts.append(isKo ? "오류: \(err.rawValue)" : "Error: \(err.rawValue)")
        }
        return parts.joined(separator: " · ")
    }

    private func calibrationDetailText(mode: BatteryLimitMode) -> String {
        let isKo = l10n.language == .ko
        switch mode {
        case .calibrationChargeFirst:
            return isKo ? "캘리브레이션 1/4단계: 100% 완충 중…" : "Calibration 1/4: Charging to 100%…"
        case .calibrationDischarge:
            return isKo ? "캘리브레이션 2/4단계: 안전 하한(15%)까지 방전 중…" : "Calibration 2/4: Discharging safely to 15%…"
        case .calibrationChargeFinal:
            return isKo ? "캘리브레이션 3/4단계: 100% 재충전 중…" : "Calibration 3/4: Recharging to 100%…"
        case .calibrationHoldFull:
            return isKo ? "캘리브레이션 4/4단계: 100% 1시간 유지 후 자동 복귀…" : "Calibration 4/4: Holding 100% for 1 hour before returning to limit…"
        default:
            return ""
        }
    }

    private func batteryLimitStatusText(strings: BatteryLimitStrings, mode: BatteryLimitMode) -> String {
        guard batteryLimitEnabled else { return strings.enableCaption }
        let tempSuffix: String = {
            guard let t = batteryLimiter.snapshot.batteryTemperatureC else { return "" }
            return String(format: " · %.1f°C", locale: MetricFormat.locale, t)
        }()
        if batteryLimiter.snapshot.isHeatProtectionActive {
            let base = l10n.language == .ko ? "열 보호 일시정지" : "Heat protection paused"
            return base + tempSuffix
        }
        switch mode {
        case .topUpToFull:
            return strings.statusTopUp + tempSuffix
        case .forceDischarge:
            return String(format: strings.statusDischargingFormat, batteryLimitPercent) + tempSuffix
        case .calibrationChargeFirst, .calibrationDischarge, .calibrationChargeFinal, .calibrationHoldFull:
            return calibrationDetailText(mode: mode) + tempSuffix
        case .maintain:
            if batteryLimiter.snapshot.isChargingInhibited {
                return String(format: strings.statusLimitingFormat, batteryLimitPercent) + tempSuffix
            }
            if batteryLimiter.snapshot.isCharging {
                return String(format: strings.statusChargingToLimitFormat, batteryLimitPercent) + tempSuffix
            }
            return strings.statusNormal + tempSuffix
        }
    }

    // MARK: - Displays

    private var displaysCard: some View {
        let strings = FeatureStrings.brightness(l10n.language)
        return SettingsCard {
            SettingsRow(symbol: "display.2", title: strings.enable, caption: strings.enableCaption) {
                Toggle(strings.enable, isOn: $brightnessEnabled)
                    .labelsHidden()
                    .onChange(of: brightnessEnabled) { _, _ in
                        BrightnessService.shared.syncWithPreferences()
                    }
            }
            if brightnessEnabled {
                Divider()
                if brightness.displays.isEmpty {
                    Text(strings.noDisplays)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(brightness.displays) { display in
                        VStack(alignment: .leading, spacing: 6) {
                            displayRow(display)
                            if display.isActive, let audio = display.audio {
                                MonitorSpeakerVolumeRow(displayName: display.name, audio: audio,
                                                        strings: strings, compact: false)
                                    .padding(.leading, 38)
                            }
                        }
                    }
                }
                if let failure = brightness.displayControlFailure {
                    Text(displayControlFailureText(failure, strings: strings))
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                DisclosureGroup(isExpanded: $brightnessOptionsExpanded) {
                    VStack(alignment: .leading, spacing: 13) {
                        SettingsRow(symbol: "cursorarrow.rays", title: strings.keysToggle,
                                    caption: strings.keysCaption) {
                            Toggle(strings.keysToggle, isOn: $brightnessKeysEnabled)
                                .labelsHidden()
                                .onChange(of: brightnessKeysEnabled) { _, isOn in
                                    if isOn { Permissions.shared.requestAccessibility() }
                                    BrightnessService.shared.syncWithPreferences()
                                }
                        }
                        SettingsRow(symbol: "sun.min", title: strings.keyStep, caption: strings.keyStepCaption) {
                            Picker(strings.keyStep, selection: brightnessKeyStepBinding) {
                                Text(strings.keyStepStandard).tag(BrightnessSupport.KeyStep.standard)
                                Text(strings.keyStepHalf).tag(BrightnessSupport.KeyStep.half)
                                Text(strings.keyStepQuarter).tag(BrightnessSupport.KeyStep.quarter)
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                        }
                        DisplayBrightnessShortcutControls(showsSettingsRow: true)
                        if brightness.brightnessOSDSupported {
                            SettingsRow(symbol: "sun.max", title: strings.osdToggle, caption: strings.osdCaption) {
                                Toggle(strings.osdToggle, isOn: $brightnessOSDEnabled)
                                    .labelsHidden()
                                    .onChange(of: brightnessOSDEnabled) { _, isOn in
                                        if isOn { Permissions.shared.requestAccessibility() }
                                        BrightnessService.shared.syncWithPreferences()
                                    }
                            }
                        }
                        SettingsRow(symbol: "speaker.wave.2", title: strings.volumeToggle,
                                    caption: strings.volumeCaption) {
                            Toggle(strings.volumeToggle, isOn: $displayVolume)
                                .labelsHidden()
                                .onChange(of: displayVolume) { _, _ in
                                    BrightnessService.shared.syncWithPreferences()
                                }
                        }
                        if displayVolume {
                            SettingsRow(symbol: "keyboard", title: strings.volumeKeysToggle,
                                        caption: strings.volumeKeysCaption) {
                                Toggle(strings.volumeKeysToggle, isOn: $displayVolumeKeys)
                                    .labelsHidden()
                                    .onChange(of: displayVolumeKeys) { _, isOn in
                                        if isOn { Permissions.shared.requestAccessibility() }
                                        BrightnessService.shared.syncWithPreferences()
                                    }
                            }
                            if displayVolumeKeys {
                                MonitorVolumeKeyControls(strings: strings)
                            }
                        }
                        if brightnessKeysEnabled || brightnessOSDEnabled || (displayVolume && displayVolumeKeys)
                            || BrightnessSupport.KeyStep.sanitized(brightnessKeyStep) != .standard,
                           !permissions.accessibility {
                            PermissionRow(kind: .accessibility)
                        }
                        Text(strings.externalCaption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 10)
                } label: {
                    Text(FeatureStrings.recorder(l10n.language).moreOptions)
                        .font(.subheadline.weight(.medium))
                }
            }
        }
    }

    /// A finer step answers the keys in place of the system, which takes the
    /// same permission as the other key options.
    private var brightnessKeyStepBinding: Binding<BrightnessSupport.KeyStep> {
        Binding {
            BrightnessSupport.KeyStep.sanitized(brightnessKeyStep)
        } set: { step in
            brightnessKeyStep = step.rawValue
            if step != .standard { Permissions.shared.requestAccessibility() }
            BrightnessService.shared.syncWithPreferences()
        }
    }

    private func displayRow(_ display: BrightnessDisplay) -> some View {
        HStack(spacing: 12) {
            Image(systemName: display.isBuiltIn ? "laptopcomputer" : "display")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(display.isActive ? Color.accentColor : Color.secondary)
                .frame(width: 26, height: 26)
                .background((display.isActive ? Color.accentColor : Color.secondary).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(display.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(minWidth: 80, alignment: .leading)
            if display.isActive, display.method != nil {
                Slider(value: Binding(get: { display.brightness },
                                      set: { BrightnessService.shared.setBrightness(
                                          $0, for: display.id,
                                          showOSD: brightnessOSDEnabled) }),
                       in: 0...1)
                    .disabled(brightness.isDisplayPending(display.id))
                    .accessibilityLabel(display.name)
                Text("\(Int((display.brightness * 100).rounded()))%")
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .trailing)
            } else {
                Spacer()
                if !display.isActive {
                    Text(FeatureStrings.brightness(l10n.language).displayOff)
                        .foregroundStyle(.secondary)
                        .frame(width: 52, alignment: .trailing)
                }
            }
            SoftwareDimmingButton(display: display)
            DisplayPowerButton(display: display)
        }
    }

    // MARK: - Auto Screen Lock & Lock-Screen Dimming

    private var screenLockDimmingCard: some View {
        let strings = FeatureStrings.screenLockDimming(l10n.language)
        let restoreMode = LockScreenDimRestoreMode.sanitized(lockScreenDimRestoreModeRaw)
        return SettingsCard(title: strings.cardTitle) {
            SettingsRow(symbol: "lock.badge.clock", title: strings.autoLockToggle,
                        caption: strings.autoLockCaption) {
                Toggle(strings.autoLockToggle, isOn: $autoScreenLockEnabled)
                    .labelsHidden()
                    .onChange(of: autoScreenLockEnabled) { _, _ in
                        ScreenLockDimmingService.shared.syncWithPreferences()
                    }
            }
            if autoScreenLockEnabled {
                SettingsRow(symbol: "timer", title: strings.autoLockTimeoutLabel) {
                    Picker(strings.autoLockTimeoutLabel, selection: autoScreenLockTimeoutBinding) {
                        ForEach(AutoScreenLockTimeout.allCases) { timeout in
                            Text(strings.autoLockTimeoutTitle(timeout, language: l10n.language))
                                .tag(timeout)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }
                .padding(.leading, settingsRowTextInset)
            }
            Divider()
            SettingsRow(symbol: "sun.min.fill", title: strings.lockDimToggle,
                        caption: strings.lockDimCaption) {
                Toggle(strings.lockDimToggle, isOn: $lockScreenDimEnabled)
                    .labelsHidden()
                    .onChange(of: lockScreenDimEnabled) { _, _ in
                        ScreenLockDimmingService.shared.syncWithPreferences()
                    }
            }
            if lockScreenDimEnabled {
                SettingsRow(symbol: "clock.arrow.circlepath", title: strings.lockDimDelayLabel) {
                    Picker(strings.lockDimDelayLabel, selection: lockScreenDimDelayBinding) {
                        ForEach(LockScreenDimDelay.allCases) { delay in
                            Text(strings.lockDimDelayTitle(delay, language: l10n.language))
                                .tag(delay)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }
                .padding(.leading, settingsRowTextInset)
                SettingsRow(symbol: "sun.max.circle", title: strings.restoreModeLabel,
                            caption: restoreMode == .autoOnWake
                                ? strings.restoreModeAutoCaption
                                : strings.restoreModeManualCaption) {
                    Picker(strings.restoreModeLabel, selection: lockScreenDimRestoreModeBinding) {
                        Text(strings.restoreModeAuto).tag(LockScreenDimRestoreMode.autoOnWake)
                        Text(strings.restoreModeManual).tag(LockScreenDimRestoreMode.manual)
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }
                .padding(.leading, settingsRowTextInset)
            }
            if lockDimming.hasSavedLevelsToRestore {
                HStack(spacing: 10) {
                    Image(systemName: "moon.stars.fill")
                        .foregroundStyle(.secondary)
                    Text(strings.statusDimmed)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(strings.restoreNowButton) {
                        ScreenLockDimmingService.shared.restoreBrightnessNow()
                    }
                    .controlSize(.small)
                }
                .padding(.top, 2)
            }
        }
    }

    private var autoScreenLockTimeoutBinding: Binding<AutoScreenLockTimeout> {
        Binding {
            AutoScreenLockTimeout.sanitized(autoScreenLockIdleSeconds)
        } set: { value in
            autoScreenLockIdleSeconds = value.rawValue
            ScreenLockDimmingService.shared.syncWithPreferences()
        }
    }

    private var lockScreenDimDelayBinding: Binding<LockScreenDimDelay> {
        Binding {
            LockScreenDimDelay.sanitized(lockScreenDimDelaySeconds)
        } set: { value in
            lockScreenDimDelaySeconds = value.rawValue
            ScreenLockDimmingService.shared.syncWithPreferences()
        }
    }

    private var lockScreenDimRestoreModeBinding: Binding<LockScreenDimRestoreMode> {
        Binding {
            LockScreenDimRestoreMode.sanitized(lockScreenDimRestoreModeRaw)
        } set: { value in
            lockScreenDimRestoreModeRaw = value.rawValue
            ScreenLockDimmingService.shared.syncWithPreferences()
        }
    }

    // MARK: - Extra brightness

    private var extraBrightnessCard: some View {
        SettingsCard {
            if extraBrightness.supported {
                SettingsRow(symbol: "sun.max.fill", title: l10n.s.extraBrightnessName,
                            caption: l10n.s.extraBrightnessCaption) {
                    Toggle(l10n.s.extraBrightnessName, isOn: $extraBrightnessEnabled)
                        .labelsHidden()
                        .onChange(of: extraBrightnessEnabled) { _, _ in
                            ExtraBrightnessService.shared.syncWithPreferences()
                        }
                }
                if extraBrightnessEnabled {
                    HStack(spacing: 12) {
                        Text(l10n.s.extraBrightnessLevelLabel)
                        Slider(value: extraBrightnessLevelBinding, in: 10...100, step: 5)
                        Text("\(extraBrightnessLevel)%")
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 52, alignment: .trailing)
                    }
                    .padding(.leading, settingsRowTextInset)
                }
            } else {
                SettingsRow(symbol: "sun.max.fill", title: l10n.s.extraBrightnessName,
                            caption: l10n.s.extraBrightnessUnsupported) {
                    EmptyView()
                }
            }
        }
    }

    private var extraBrightnessLevelBinding: Binding<Double> {
        Binding(get: { Double(extraBrightnessLevel) },
                set: { newValue in
                    extraBrightnessLevel = Int(newValue)
                    ExtraBrightnessService.shared.levelDidChange()
                })
    }

    // MARK: - Bluetooth on sleep

    private var bluetoothCard: some View {
        let strings = FeatureStrings.bluetoothSleep(l10n.language)
        return SettingsCard {
            if BluetoothSleepService.isSupported {
                SettingsRow(symbol: "dot.radiowaves.left.and.right", title: strings.enable,
                            caption: strings.enableCaption) {
                    Toggle(strings.enable, isOn: $bluetoothSleepEnabled)
                        .labelsHidden()
                        .onChange(of: bluetoothSleepEnabled) { _, _ in
                            BluetoothSleepService.shared.syncWithPreferences()
                        }
                }
                if bluetoothSleepEnabled {
                    SettingsRow(symbol: "arrow.counterclockwise", title: strings.restoreToggle,
                                caption: strings.restoreCaption) {
                        Toggle(strings.restoreToggle, isOn: $bluetoothSleepRestoreOnWake).labelsHidden()
                    }
                }
            } else {
                SettingsRow(symbol: "dot.radiowaves.left.and.right", title: strings.pageTitle,
                            caption: strings.unsupported) {
                    EmptyView()
                }
            }
        }
    }

    private var automationStrings: KeepAwakeAutomationStrings {
        FeatureStrings.keepAwakeAutomation(l10n.language)
    }

    private var displaySleepStrings: KeepAwakeDisplaySleepStrings {
        FeatureStrings.keepAwakeDisplaySleep(l10n.language)
    }
}
