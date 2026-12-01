// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import SwiftUI

/// Settings page for universal Bluetooth Earphone Quick Connect & Microphone Lock.
struct BluetoothAudioSettings: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = BluetoothAudioService.shared

    @AppStorage(DefaultsKey.bluetoothAudioMicLock) private var micLock = true
    @AppStorage(DefaultsKey.bluetoothAudioSwitchOutput) private var switchOutput = true
    @AppStorage(DefaultsKey.bluetoothAudioPreferredMicUID) private var preferredMicUID = ""

    private var strings: BluetoothAudioStrings { FeatureStrings.bluetoothAudio(l10n.language) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(strings.pageTitle).font(.title2.bold())
                        Text(strings.hubDescription)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button(strings.refreshButton) { service.refresh() }
                }

                if let msg = service.statusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                SettingsCard(title: strings.pairedDevicesSection) {
                    if service.devices.isEmpty {
                        Text(strings.noPairedDevices)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(service.devices.enumerated()), id: \.element.id) { idx, dev in
                                if idx > 0 { Divider() }
                                HStack(spacing: 10) {
                                    Image(systemName: dev.kind.sfSymbolName)
                                        .font(.title3)
                                        .foregroundStyle(dev.isConnected ? Color.accentColor : .secondary)
                                        .frame(width: 24)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(dev.name).font(.callout.weight(.semibold))
                                            if let pct = dev.batteryPercent {
                                                Text("\(pct)%")
                                                    .font(.caption2.monospacedDigit())
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(Color.green.opacity(0.15), in: Capsule())
                                            }
                                        }
                                        Text(dev.isConnected ? strings.connectedBadge : strings.disconnectedBadge)
                                            .font(.caption)
                                            .foregroundStyle(dev.isConnected ? .green : .secondary)
                                    }
                                    Spacer()
                                    Button {
                                        service.toggleFavorite(dev)
                                    } label: {
                                        Image(systemName: service.isFavorite(dev) ? "star.fill" : "star")
                                            .foregroundStyle(service.isFavorite(dev) ? .yellow : .secondary)
                                    }
                                    .buttonStyle(.plain)

                                    if service.busyAddresses.contains(dev.id) {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Button(dev.isConnected ? strings.disconnectButton : strings.connectButton) {
                                            service.toggleConnection(for: dev)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }
                                }
                            }
                            Text(strings.favoriteHint)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.top, 4)
                        }
                    }
                }

                SettingsCard(title: strings.micLockSection) {
                    SettingsRow(symbol: "mic.badge.xmark", title: strings.micLockToggle, caption: strings.micLockCaption) {
                        Toggle(strings.micLockToggle, isOn: $micLock)
                            .labelsHidden()
                            .onChange(of: micLock) { _, on in
                                if on { service.enforceMicLockIfNeeded() }
                            }
                    }

                    if micLock {
                        Divider()
                        SettingsRow(symbol: "mic", title: strings.preferredMicLabel) {
                            Picker(strings.preferredMicLabel, selection: $preferredMicUID) {
                                Text(strings.builtInMicAuto).tag("")
                                ForEach(service.nonBluetoothMics) { mic in
                                    Text(mic.name).tag(mic.uid)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .frame(maxWidth: 240)
                            .onChange(of: preferredMicUID) { _, _ in
                                service.enforceMicLockIfNeeded()
                            }
                        }
                    }

                    Divider()
                    SettingsRow(symbol: "speaker.wave.2", title: strings.setOutputOnConnect,
                                caption: strings.setOutputOnConnectCaption) {
                        Toggle(strings.setOutputOnConnect, isOn: $switchOutput)
                            .labelsHidden()
                    }
                }
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .toggleStyle(.macSuiteSwitch)
        .onAppear { service.refresh() }
    }
}
