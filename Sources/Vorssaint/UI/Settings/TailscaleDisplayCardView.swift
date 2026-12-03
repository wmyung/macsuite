// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

/// Settings card for the Tailscale Extended Secondary Monitor:
/// turns any Tailscale-connected iPad, iPhone, MacBook, Windows PC, or Android device
/// into a real macOS extended monitor with zero client app install (browser/PWA + QR code).
struct TailscaleDisplayCardView: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var service = TailscaleDisplayService.shared

    let strings: DisplayModeStrings

    private var isKo: Bool { l10n.language == .ko }

    var body: some View {
        SettingsCard(title: strings.tailscaleDisplaySectionTitle) {
            VStack(alignment: .leading, spacing: 12) {
                headerBar

                if !service.hasScreenRecordingPermission {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(isKo
                             ? "확장 화면을 전송하려면 macOS 화면 기록(Screen Recording) 권한이 필요합니다."
                             : "Screen Recording permission is required to stream the extended display.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button(isKo ? "권한 요청" : "Grant Access") {
                            service.requestScreenRecordingPermission()
                        }
                        .controlSize(.small)
                    }
                    .padding(8)
                    .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }

                if let err = service.lastError {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let note = service.statusNote {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if service.isRunning {
                    activeSessionPanel
                }

                Divider()

                SettingsRow(
                    symbol: "ipad.landscape",
                    title: strings.tailscaleDisplayPresetLabel,
                    caption: isKo
                        ? "연결할 기기 비율에 맞는 해상도를 선택하세요. 연결 후 '화면에 맞추기'도 가능합니다."
                        : "Pick a resolution tailored to your iPad, iPhone, Mac, or Windows display."
                ) {
                    Picker("", selection: Binding(
                        get: { service.selectedPreset },
                        set: { service.setPreset($0) }
                    )) {
                        ForEach(TailscaleDisplayPreset.allCases) { preset in
                            Text(preset.label(korean: isKo)).tag(preset)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 230)
                }

                SettingsRow(
                    symbol: "rectangle.split.2x1",
                    title: strings.tailscaleDisplayPlacementLabel,
                    caption: isKo
                        ? "현재 메인 화면 기준으로 보조 모니터를 배치할 방향입니다. 마우스가 해당 모서리로 넘어갑니다."
                        : "Choose which side of your primary screen the extended monitor attaches to."
                ) {
                    HStack(spacing: 4) {
                        ForEach(TailscaleDisplayPlacement.allCases) { pos in
                            let selected = service.placement == pos
                            Button {
                                service.setPlacement(pos)
                            } label: {
                                Text(pos.label(korean: isKo))
                                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? Color.white : Color.primary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(selected ? Color.accentColor : Color.secondary.opacity(0.10))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                SettingsRow(
                    symbol: "waveform.path.ecg",
                    title: strings.tailscaleDisplayQualityLabel,
                    caption: isKo
                        ? "Tailscale 직결 환경에서는 균형/선명하게/60fps, 외부 릴레이 환경에서는 저대역을 권장합니다."
                        : "Use Balanced/Sharp/60fps on direct Tailscale links, or Low Bandwidth over relays."
                ) {
                    Picker("", selection: Binding(
                        get: { service.quality },
                        set: { service.setQuality($0) }
                    )) {
                        ForEach(TailscaleDisplayQuality.allCases) { q in
                            Text(q.label(korean: isKo)).tag(q)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 200)
                }

                SettingsRow(
                    symbol: "hand.tap",
                    title: strings.tailscaleDisplayRemoteInputLabel,
                    caption: isKo
                        ? "기본값 꺼짐(보기 전용). 켜면 iPad/iPhone 터치나 원격 마우스로 이 보조 모니터 영역만 조작할 수 있습니다."
                        : "Off by default (view-only). When enabled, touch or mouse input is strictly clamped to this secondary monitor."
                ) {
                    Toggle("", isOn: Binding(
                        get: { service.allowRemoteInput },
                        set: { service.setAllowRemoteInput($0) }
                    ))
                    .labelsHidden()
                }
            }
        }
        .onAppear {
            service.refreshEnvironment()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(service.isRunning ? Color.green : (service.tailscaleIPv4 != nil ? Color.secondary.opacity(0.45) : Color.orange))
                .frame(width: 9, height: 9)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(service.isRunning
                         ? (isKo ? "보조 모니터 활성화됨 (\(service.activeWidth)×\(service.activeHeight))" : "Secondary Monitor Active (\(service.activeWidth)×\(service.activeHeight))")
                         : (isKo ? "다른 기기를 무선 보조 모니터로 확장" : "Extend onto any Tailscale device"))
                        .font(.callout.weight(.semibold))
                    if let client = service.connectedClientInfo {
                        Text("\(client) · \(service.liveFPS)fps")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.12), in: Capsule())
                    }
                }

                if let ip = service.tailscaleIPv4 {
                    Text(isKo
                         ? "Tailscale 전용 바인딩 (\(ip)) · 별도 앱 설치 없이 Safari/Chrome/Edge로 즉시 연결"
                         : "Bound strictly to Tailscale (\(ip)) · Zero client app install (Safari/Chrome/Edge)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(isKo
                         ? "Tailscale(100.x.x.x) 인터페이스가 감지되지 않았습니다."
                         : "Tailscale (100.64.0.0/10) interface not detected.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Spacer()

            if service.isRunning {
                Button(isKo ? "중지" : "Stop") {
                    service.stop()
                }
                .controlSize(.regular)
            } else {
                Button(service.isStarting ? (isKo ? "시작 중…" : "Starting…") : (isKo ? "보조 모니터 시작" : "Start Monitor")) {
                    service.start()
                }
                .buttonStyle(.borderedProminent)
                .disabled(service.isStarting || !service.isSupported)
            }
        }
    }

    private var activeSessionPanel: some View {
        HStack(alignment: .center, spacing: 14) {
            if let qr = service.qrCodeImage {
                Image(nsImage: qr)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 124, height: 124)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                    )
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(isKo
                     ? "1. iPad·iPhone 카메라로 QR 스캔 (또는 다른 Mac·Windows 브라우저에서 아래 주소 열기)"
                     : "1. Scan QR with iPad/iPhone camera, or open the URL below on any Tailscale Mac/Windows browser")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let url = service.connectionURL {
                    Text(url)
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                        .textSelection(.enabled)
                }

                HStack(spacing: 8) {
                    Button(isKo ? "연결 주소 복사" : "Copy URL") {
                        service.copyConnectionURL()
                    }
                    .controlSize(.small)

                    if let vp = service.clientViewportSize {
                        Button(isKo
                               ? "기기 화면에 맞추기 (\(Int(vp.width))×\(Int(vp.height)))"
                               : "Auto-Fit Client (\(Int(vp.width))×\(Int(vp.height)))") {
                            service.applyClientAutoFit()
                        }
                        .controlSize(.small)
                    }
                }

                Text(isKo
                     ? "팁: iPad/iPhone Safari에서 ‘공유 → 홈 화면에 추가’하면 주소창 없는 진짜 풀스크린 보조 모니터로 쓸 수 있습니다."
                     : "Tip: On iPad/iPhone Safari, use Share → Add to Home Screen for true distraction-free fullscreen.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color.accentColor.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }
}
