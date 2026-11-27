// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import SwiftUI

/// Compact unified quick-control strip embedded directly inside MacSuite's Menu Panel.
/// Keeps TailIME, Bluetooth Earphone Quick Connect, Display HiDPI/Hz, and Tailscale
/// natively accessible from MacSuite's single menu bar icon (no separate app needed).
struct MacSuiteQuickStrip: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var features = FeatureRuntime.shared
    @ObservedObject private var tailIME = TailIMEService.shared
    @ObservedObject private var btAudio = BluetoothAudioService.shared
    @ObservedObject private var displayMode = DisplayModeService.shared
    @ObservedObject private var tailscale = TailscaleQuickService.shared

    private var hasAnyItem: Bool {
        AppFeature.tailIME.isAvailable
            || AppFeature.bluetoothAudio.isAvailable
            || AppFeature.displayMode.isAvailable
            || AppFeature.tailscaleQuick.isAvailable
    }

    var body: some View {
        if hasAnyItem {
            VStack(alignment: .leading, spacing: 6) {
                if let pending = displayMode.pendingRevert {
                    HStack(spacing: 6) {
                        Image(systemName: "clock.badge.exclamationmark")
                            .font(.system(size: 10))
                            .foregroundStyle(.orange)
                        Text("\(pending.displayName) (\(pending.secondsRemaining)s)")
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                        Spacer()
                        Button(l10n.language == .ko ? "복구" : "Revert") {
                            displayMode.revertPendingModeNow()
                        }
                        .controlSize(.mini)
                        Button(l10n.language == .ko ? "유지" : "Keep") {
                            displayMode.keepPendingMode()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                if AppFeature.tailIME.isAvailable && tailIME.legacyIdentityMismatch && !tailIME.standaloneTailIMEConflict {
                    HStack(spacing: 6) {
                        Image(systemName: "key.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.orange)
                        Text(l10n.language == .ko ? "기존 TailIME 키 가져오기 필요" : "Import legacy TailIME key")
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                        Spacer()
                        Button(l10n.language == .ko ? "가져오기" : "Import") {
                            tailIME.importLegacyTailIMEIdentity()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                        .disabled(tailIME.keychainLoading)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                HStack(spacing: 6) {
                    if AppFeature.tailIME.isAvailable {
                        tailIMEChip
                    }
                    if AppFeature.bluetoothAudio.isAvailable {
                        bluetoothChip
                    }
                }

                if AppFeature.displayMode.isAvailable || AppFeature.tailscaleQuick.isAvailable {
                    HStack(spacing: 6) {
                        if AppFeature.displayMode.isAvailable {
                            displayChip
                        }
                        if AppFeature.tailscaleQuick.isAvailable {
                            tailscaleChip
                        }
                    }
                }
            }
        }
    }

    private var tailIMEChip: some View {
        let isKo = l10n.language == .ko
        return HStack(spacing: 6) {
            Button {
                if tailIME.standaloneTailIMEConflict {
                    tailIME.adoptFromStandaloneTailIME()
                } else {
                    tailIME.toggleLocalLanguage()
                }
            } label: {
                HStack(spacing: 5) {
                    Text(tailIME.standaloneTailIMEConflict ? "!" : tailIME.currentLanguage.shortBadge)
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 18)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(tailIME.standaloneTailIMEConflict
                                      ? Color.orange
                                      : (tailIME.currentLanguage == .korean ? Color.accentColor : Color.secondary))
                        )
                    VStack(alignment: .leading, spacing: 0) {
                        Text("TailIME")
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                        Text(tailIME.standaloneTailIMEConflict
                             ? (isKo ? "클릭해 내장 전환" : "Switch built-in")
                             : (tailIME.isPaused ? (isKo ? "일시정지" : "Paused") : tailIME.currentLanguage.displayName))
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            Button {
                appDelegate()?.openSettings(to: FeatureSettingsDestination(.tailIME))
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var bluetoothChip: some View {
        let isKo = l10n.language == .ko
        let topDev = btAudio.devices.first
        return HStack(spacing: 6) {
            Button {
                if let topDev {
                    btAudio.toggleConnection(for: topDev)
                } else {
                    appDelegate()?.openSettings(to: FeatureSettingsDestination(.bluetoothAudio))
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: topDev?.kind.sfSymbolName ?? "airpodspro")
                        .font(.system(size: 12))
                        .foregroundStyle(topDev?.isConnected == true ? Color.accentColor : .secondary)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(topDev?.name ?? (isKo ? "BT 이어폰" : "BT Audio"))
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                        Text(topDev == nil
                             ? (isKo ? "페어링 기기 없음" : "No device")
                             : (topDev!.isConnected
                                ? (btAudio.micLockEnabled ? (isKo ? "연결 · 마이크 고정" : "Connected · Mic Lock") : (isKo ? "연결됨" : "Connected"))
                                : (isKo ? "클릭해 연결" : "Tap to connect")))
                            .font(.system(size: 9))
                            .foregroundStyle(topDev?.isConnected == true ? .green : .secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            Button {
                appDelegate()?.openSettings(to: FeatureSettingsDestination(.bluetoothAudio))
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var displayChip: some View {
        let top = displayMode.displays.first
        return Button {
            appDelegate()?.openSettings(to: FeatureSettingsDestination(.displayMode))
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "sparkles.tv")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 0) {
                    Text(top?.name ?? "Display")
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                    Text(top?.currentMode?.shortSummary ?? "HiDPI / Hz")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var tailscaleChip: some View {
        let selfIP = tailscale.snapshot.selfNode?.preferredIP
        let onlineCount = tailscale.snapshot.peers.filter(\.online).count
        return HStack(spacing: 6) {
            Button {
                if let selfIP {
                    tailscale.copyIP(selfIP)
                } else {
                    appDelegate()?.openSettings(to: FeatureSettingsDestination(.tailscaleQuick))
                }
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(selfIP != nil ? Color.green : Color.secondary.opacity(0.45))
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Tailscale")
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                        Text(selfIP.map { "\($0) · \(onlineCount)" } ?? "Offline")
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            Button {
                appDelegate()?.openSettings(to: FeatureSettingsDestination(.tailscaleQuick))
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}
