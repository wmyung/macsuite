// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import SwiftUI

/// Live Listen-Together card inside AI Playlist DJ: shares a one-click Cloudflare Quick Tunnel
/// (or local Wi-Fi) URL + QR code so friends can listen to the exact same song and AI DJ voice in sync.
struct AIDJListenTogetherCardView: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var live = AIDJListenTogetherService.shared

    let strings: AIPlaylistStrings

    private var isKo: Bool { l10n.language == .ko }

    var body: some View {
        SettingsCard(title: strings.listenTogetherSection) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(live.isHosting ? Color.red.opacity(0.14) : Color.accentColor.opacity(0.12))
                            .frame(width: 34, height: 34)
                        Image(systemName: live.isHosting ? "dot.radiowaves.left.and.right" : "person.2.wave.2.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(live.isHosting ? Color.red : Color.accentColor)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(live.isHosting
                                 ? (isKo ? "실시간 함께 듣기 방송 중" : "Live Listen Together ON AIR")
                                 : (isKo ? "친구에게 링크 공유해서 같이 듣기" : "Share a Live URL with Friends"))
                                .font(.subheadline.weight(.semibold))
                            if live.isHosting {
                                Text(isKo ? "청취자 \(live.listenerCount)명" : "\(live.listenerCount) live")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.red.opacity(0.14), in: Capsule())
                                    .foregroundStyle(Color.red)
                            }
                        }
                        Text(isKo
                             ? "별도 앱 설치나 로그인 없이, 생성된 URL을 친구에게 보내면 휴대폰·PC 브라우저에서 지금 나오는 노래와 AI DJ 목소리를 똑같은 타이밍에 같이 들을 수 있습니다."
                             : "Friends simply open the generated link in any phone or desktop browser to hear your current song and AI DJ commentary in real-time sync.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 8)

                    if live.isHosting {
                        Button(strings.listenTogetherStopButton) {
                            live.stopHosting()
                        }
                        .controlSize(.small)
                    } else if live.isStarting {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Button(isKo ? "취소" : "Cancel") {
                                live.stopHosting()
                            }
                            .controlSize(.small)
                        }
                    } else {
                        Button(strings.listenTogetherStartButton) {
                            live.startHosting()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }

                if let err = live.lastError {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.red)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let status = live.statusMessage {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let notice = live.recentFriendRequestNotice, live.isHosting {
                    Label(notice, systemImage: "envelope.badge.fill")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }

                if live.isHosting, let shareURL = live.shareURLString {
                    HStack(alignment: .center, spacing: 14) {
                        if let qr = live.qrCodeImage {
                            Image(nsImage: qr)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 112, height: 112)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                                )
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Text(shareURL)
                                .font(.system(size: 11, design: .monospaced))
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                                .textSelection(.enabled)

                            HStack(spacing: 8) {
                                Button(strings.listenTogetherCopyURLButton) {
                                    live.copyShareURLToPasteboard()
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                Button(strings.listenTogetherRotateButton) {
                                    live.rotateRoomURL()
                                }
                                .controlSize(.small)

                                if let url = URL(string: shareURL) {
                                    Button(isKo ? "브라우저로 미리보기" : "Preview") {
                                        NSWorkspace.shared.open(url)
                                    }
                                    .controlSize(.small)
                                }
                            }

                            if !live.recentReactions.isEmpty {
                                HStack(spacing: 5) {
                                    Text(isKo ? "최근 반응:" : "Reactions:")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    ForEach(live.recentReactions.suffix(8)) { r in
                                        Text(r.emoji)
                                            .font(.caption)
                                    }
                                }
                            }
                        }
                    }
                    .padding(10)
                    .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                }

                Divider()

                SettingsRow(
                    symbol: "network",
                    title: strings.listenTogetherTransportLabel,
                    caption: live.transport == .cloudflareQuickTunnel
                        ? (isKo
                           ? "Cloudflare Quick Tunnel로 임시 HTTPS 공개 주소를 즉시 발급합니다. 카카오톡·문자로 보내면 외부에 있는 친구도 바로 접속할 수 있습니다."
                           : "Creates an instant temporary HTTPS link via Cloudflare Quick Tunnel so friends anywhere can join.")
                        : (isKo
                           ? "같은 Wi-Fi에 연결된 친구들과 로컬 HTTP(비암호화)로 직접 공유합니다. 신뢰할 수 있는 집·사무실 Wi-Fi에서 사용하고, 외부·공용망에서는 Cloudflare HTTPS 모드를 권장합니다."
                           : "Streams directly over unencrypted local HTTP on your Wi-Fi LAN. Use only on trusted home/office Wi-Fi; prefer Cloudflare HTTPS elsewhere.")
                ) {
                    Picker("", selection: $live.transport) {
                        ForEach(AIDJListenTogetherTransport.allCases) { mode in
                            Text(mode.label(korean: isKo)).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                    .disabled(live.isHosting || live.isStarting)
                }

                SettingsRow(
                    symbol: "envelope.open.fill",
                    title: strings.listenTogetherAllowRequestsLabel,
                    caption: isKo
                        ? "링크로 들어온 친구가 웹 화면에서 사연·신청곡을 보내면 자동으로 AI DJ 사연함에 추가되어 함께 들을 수 있습니다."
                        : "Lets friends listening via your link submit postcards and song requests directly to the AI DJ queue."
                ) {
                    Toggle("", isOn: $live.allowFriendRequests)
                        .labelsHidden()
                }
            }
        }
    }
}
