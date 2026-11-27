// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Foundation

/// Live Tailscale status, quick SSH / Screen Sharing launcher, Ping probe, and Exit Node switcher.
final class TailscaleQuickService: ObservableObject {
    static let shared = TailscaleQuickService()

    @Published private(set) var snapshot: TailscaleQuickSnapshot = .empty
    @Published private(set) var isRefreshing = false
    @Published private(set) var pingResults: [String: String] = [:]
    @Published private(set) var statusMessage: String?

    private let queue = DispatchQueue(label: "com.wmyung.macsuite.tailscale-quick", qos: .utility)
    private var timer: Timer?
    private var isStarted = false

    private init() {}

    func syncWithPreferences() {
        if AppFeature.tailscaleQuick.isAvailable {
            start()
        } else {
            stop()
        }
    }

    func start() {
        if !isStarted {
            isStarted = true
            let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
                self?.refresh()
            }
            t.tolerance = 5
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        refresh()
    }

    func stop() {
        isStarted = false
        timer?.invalidate()
        timer = nil
        snapshot = .empty
        pingResults = [:]
    }

    func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        queue.async { [weak self] in
            let snap = Self.fetchSnapshotSync()
            DispatchQueue.main.async {
                guard let self else { return }
                self.isRefreshing = false
                if self.isStarted || AppFeature.tailscaleQuick.isAvailable {
                    self.snapshot = snap
                }
            }
        }
    }

    func copyIP(_ ip: String) {
        guard TailscaleIPValidator.isTailscaleIP(ip) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ip, forType: .string)
        statusMessage = "Copied \(ip)"
    }

    func openSSH(to peer: TailscaleQuickPeer, user: String?) {
        guard let ip = peer.preferredIP,
              let url = TailscaleQuickSupport.buildSSHURL(user: user, ip: ip) else {
            statusMessage = "Invalid SSH target or username."
            return
        }
        NSWorkspace.shared.open(url)
    }

    func openScreenSharing(to peer: TailscaleQuickPeer) {
        guard let ip = peer.preferredIP,
              let url = TailscaleQuickSupport.buildVNCURL(ip: ip) else {
            statusMessage = "Invalid Tailscale IP for Screen Sharing."
            return
        }
        NSWorkspace.shared.open(url)
    }

    func pingPeer(_ peer: TailscaleQuickPeer) {
        guard let ip = peer.preferredIP, TailscaleIPValidator.isTailscaleIP(ip) else { return }
        guard let cli = Self.resolveCLIPath() else {
            pingResults[peer.id] = "CLI unavailable"
            return
        }
        pingResults[peer.id] = "…"
        queue.async { [weak self] in
            let output = Self.runProcess(executable: cli, arguments: ["ping", "-c", "1", "--timeout", "3s", ip], timeout: 5.0)
            let summary: String
            if let text = output?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                let firstLine = text.components(separatedBy: .newlines).first(where: { $0.contains("pong") })
                    ?? text.components(separatedBy: .newlines).last
                    ?? text
                summary = String(firstLine.prefix(64))
            } else {
                summary = "Timeout"
            }
            DispatchQueue.main.async {
                self?.pingResults[peer.id] = summary
            }
        }
    }

    func setExitNode(peerIP: String?) {
        guard let cli = Self.resolveCLIPath() else {
            statusMessage = "Tailscale CLI not found."
            return
        }
        let arg: String
        if let peerIP, !peerIP.isEmpty {
            guard TailscaleIPValidator.isTailscaleIP(peerIP),
                  snapshot.exitNodeCandidates.contains(where: { $0.preferredIP == peerIP }) else {
                statusMessage = "Selected device is not an authorized Exit Node."
                return
            }
            arg = "--exit-node=\(peerIP)"
        } else {
            arg = "--exit-node="
        }
        statusMessage = nil
        queue.async { [weak self] in
            let ok = Self.runProcessStatus(executable: cli, arguments: ["set", arg], timeout: 8.0)
            DispatchQueue.main.async {
                self?.statusMessage = ok ? nil : "Failed to update Exit Node."
                self?.refresh()
            }
        }
    }

    // MARK: - CLI Execution (allowlisted executable paths, zero shell invocation)

    private static func resolveCLIPath() -> String? {
        TailscaleQuickSupport.cliSearchPaths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func fetchSnapshotSync() -> TailscaleQuickSnapshot {
        if let cli = resolveCLIPath(),
           let data = runProcessData(executable: cli, arguments: ["status", "--json"], timeout: 4.0),
           let parsed = TailscaleQuickSupport.parseStatusJSON(data) {
            return parsed
        }
        let local = TailscaleDiscovery.discoverLocalTailscaleIPs()
        guard local.ipv4 != nil || local.ipv6 != nil else {
            return .empty
        }
        let host = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        let selfPeer = TailscaleQuickPeer(
            id: "self",
            hostName: host,
            dnsName: "",
            os: "macOS",
            ipv4: local.ipv4,
            ipv6: local.ipv6,
            online: true,
            isDirect: true,
            relay: "",
            exitNodeOption: false,
            exitNodeActive: false
        )
        return TailscaleQuickSnapshot(
            backendState: "Running (utun)",
            selfNode: selfPeer,
            peers: [],
            cliAvailable: false
        )
    }

    private static func runProcessData(executable: String, arguments: [String], timeout: TimeInterval) -> Data? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return nil
        }
        let done = DispatchSemaphore(value: 0)
        var captured = Data()
        DispatchQueue.global(qos: .utility).async {
            captured = outPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            proc.terminate()
            return nil
        }
        return proc.terminationStatus == 0 ? captured : nil
    }

    private static func runProcess(executable: String, arguments: [String], timeout: TimeInterval) -> String? {
        guard let data = runProcessData(executable: executable, arguments: arguments, timeout: timeout) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func runProcessStatus(executable: String, arguments: [String], timeout: TimeInterval) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return false
        }
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            proc.waitUntilExit()
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            proc.terminate()
            return false
        }
        return proc.terminationStatus == 0
    }
}
