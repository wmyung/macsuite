import Foundation
import SystemConfiguration
import Darwin

public struct TailscaleStatusSnapshot: Equatable, Sendable {
    public let selfNode: TailscalePeer?
    public let peers: [TailscalePeer]
    public let fetchedAt: Date
    public let fromCLI: Bool

    public init(
        selfNode: TailscalePeer?,
        peers: [TailscalePeer],
        fetchedAt: Date = Date(),
        fromCLI: Bool = false
    ) {
        self.selfNode = selfNode
        self.peers = peers
        self.fetchedAt = fetchedAt
        self.fromCLI = fromCLI
    }

    public var macPeers: [TailscalePeer] {
        peers.filter(\.isMacOS)
    }

    public var desktopPeers: [TailscalePeer] {
        peers.filter(\.isTailIMESupportedOS)
    }

    public func peer(matchingIP ip: String) -> TailscalePeer? {
        let lower = ip.lowercased()
        return peers.first {
            $0.ipv4?.lowercased() == lower || $0.ipv6?.lowercased() == lower
        }
    }

    public func isKnownPeerIP(_ ip: String) -> Bool {
        if TailscaleIPValidator.isLoopback(ip) { return true }
        return peer(matchingIP: ip) != nil
    }
}

public enum TailscaleIPValidator {
    /// Returns true if `ip` is in CGNAT `100.64.0.0/10` (100.64.0.0 – 100.127.255.255).
    public static func isTailscaleIPv4(_ ip: String) -> Bool {
        var addr = in_addr()
        guard inet_pton(AF_INET, ip, &addr) == 1 else { return false }
        let hostOrder = UInt32(bigEndian: addr.s_addr)
        let firstOctet = (hostOrder >> 24) & 0xFF
        let secondOctet = (hostOrder >> 16) & 0xFF
        return firstOctet == 100 && (secondOctet >= 64 && secondOctet <= 127)
    }

    /// Returns true if `ip` is in Tailscale's ULA IPv6 prefix `fd7a:115c:a1e0::/48`.
    public static func isTailscaleIPv6(_ ip: String) -> Bool {
        var addr = in6_addr()
        guard inet_pton(AF_INET6, ip, &addr) == 1 else { return false }
        return withUnsafeBytes(of: &addr) { raw -> Bool in
            raw.count >= 6
                && raw[0] == 0xFD && raw[1] == 0x7A
                && raw[2] == 0x11 && raw[3] == 0x5C
                && raw[4] == 0xA1 && raw[5] == 0xE0
        }
    }

    public static func isTailscaleIP(_ ip: String) -> Bool {
        isTailscaleIPv4(ip) || isTailscaleIPv6(ip)
    }

    public static func isLoopback(_ ip: String) -> Bool {
        ip == "127.0.0.1" || ip == "::1"
    }

    /// Validates an incoming interface name (`utun*` for Tailscale WireGuard tunnel, or `lo0` for loopback self-test).
    public static func isAllowedInterfaceName(_ ifname: String, sourceIP: String) -> Bool {
        if isLoopback(sourceIP) {
            return ifname.hasPrefix("lo")
        }
        return ifname.hasPrefix("utun")
    }
}

public enum TailscaleDiscovery {
    public static var candidateBinaries: [String] {
        var list = [
            "/opt/homebrew/bin/tailscale",
            "/usr/local/bin/tailscale",
            "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
            NSHomeDirectory() + "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
        ]
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") where dir.hasPrefix("/") {
                let candidate = "\(dir)/tailscale"
                if !list.contains(candidate) {
                    list.append(candidate)
                }
            }
        }
        return list
    }

    public static func availableBinaries() -> [String] {
        candidateBinaries.filter { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static func findBinary() -> String? {
        availableBinaries().first
    }

    /// Discovers this Mac's local Tailscale IPv4 (`100.64.0.0/10`) and IPv6 (`fd7a:115c:a1e0::/48`)
    /// directly from kernel `utun*` interfaces via `getifaddrs()` — works even with Mac App Store
    /// Tailscale when the `tailscale` CLI is unavailable or sandboxed!
    public static func discoverLocalTailscaleIPs() -> (ipv4: String?, ipv6: String?) {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else {
            return (nil, nil)
        }
        defer { freeifaddrs(ifaddrPtr) }

        var foundV4: String?
        var foundV6: String?
        var cur: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cur {
            defer { cur = entry.pointee.ifa_next }
            let flags = Int32(entry.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  let namePtr = entry.pointee.ifa_name,
                  let sa = entry.pointee.ifa_addr else {
                continue
            }
            let ifName = String(cString: namePtr)
            guard ifName.hasPrefix("utun") else { continue }

            let family = Int32(sa.pointee.sa_family)
            if family == AF_INET && foundV4 == nil {
                var sin = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                if inet_ntop(AF_INET, &sin, &buf, socklen_t(buf.count)) != nil {
                    let ip = String(cString: buf)
                    if TailscaleIPValidator.isTailscaleIPv4(ip) {
                        foundV4 = ip
                    }
                }
            } else if family == AF_INET6 && foundV6 == nil {
                var sin6 = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
                var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                if inet_ntop(AF_INET6, &sin6, &buf, socklen_t(buf.count)) != nil {
                    let ip = String(cString: buf)
                    if TailscaleIPValidator.isTailscaleIPv6(ip) {
                        foundV6 = ip
                    }
                }
            }
        }
        return (foundV4, foundV6)
    }

    /// Merges CLI-discovered peers with locally stored `trustedPeers` and local `utun*` self IPs
    /// so pairing, pinging, and remote target resolution work seamlessly even without the `tailscale` CLI.
    /// Non-blocking local computer name lookup (replaces deprecated `Host.current().localizedName`).
    public static func localComputerName() -> String {
        if let name = SCDynamicStoreCopyComputerName(nil, nil) as String?, !name.isEmpty {
            return name
        }
        let host = ProcessInfo.processInfo.hostName
        return host.isEmpty ? "Mac" : host
    }

    public static func enrichSnapshot(
        _ cliSnapshot: TailscaleStatusSnapshot?,
        localIPs: (ipv4: String?, ipv6: String?) = discoverLocalTailscaleIPs(),
        hostName: String = TailscaleDiscovery.localComputerName(),
        trustedPeers: [TrustedPeerRecord] = []
    ) -> TailscaleStatusSnapshot {
        let selfNode: TailscalePeer?
        if let existing = cliSnapshot?.selfNode {
            selfNode = TailscalePeer(
                hostName: existing.hostName,
                dnsName: existing.dnsName,
                os: existing.os,
                ipv4: existing.ipv4 ?? localIPs.ipv4,
                ipv6: existing.ipv6 ?? localIPs.ipv6,
                online: existing.online || localIPs.ipv4 != nil || localIPs.ipv6 != nil,
                active: existing.active,
                directAddr: existing.directAddr,
                relay: existing.relay
            )
        } else if localIPs.ipv4 != nil || localIPs.ipv6 != nil {
            selfNode = TailscalePeer(
                hostName: hostName,
                dnsName: "",
                os: "macOS",
                ipv4: localIPs.ipv4,
                ipv6: localIPs.ipv6,
                online: true,
                active: true,
                directAddr: "",
                relay: ""
            )
        } else {
            selfNode = nil
        }

        var peers = cliSnapshot?.peers ?? []
        for rec in trustedPeers {
            guard let rawIP = rec.lastKnownIP, !rawIP.isEmpty else { continue }
            let ip = rawIP.trimmingCharacters(in: .whitespacesAndNewlines)
            guard TailscaleIPValidator.isTailscaleIP(ip) else { continue }
            let alreadyListed = peers.contains {
                $0.ipv4?.caseInsensitiveCompare(ip) == .orderedSame
                    || $0.ipv6?.caseInsensitiveCompare(ip) == .orderedSame
            }
            if !alreadyListed {
                let isV6 = ip.contains(":")
                let peerOS = (rec.os?.isEmpty == false) ? rec.os! : "unknown"
                peers.append(TailscalePeer(
                    hostName: rec.name,
                    dnsName: "",
                    os: peerOS,
                    ipv4: isV6 ? nil : ip,
                    ipv6: isV6 ? ip : nil,
                    online: true,
                    active: false,
                    directAddr: "",
                    relay: ""
                ))
            }
        }

        peers.sort { lhs, rhs in
            if lhs.isTailIMESupportedOS != rhs.isTailIMESupportedOS { return lhs.isTailIMESupportedOS }
            if lhs.online != rhs.online { return lhs.online }
            if lhs.isMacOS != rhs.isMacOS { return lhs.isMacOS }
            return lhs.hostName.localizedCaseInsensitiveCompare(rhs.hostName) == .orderedAscending
        }

        return TailscaleStatusSnapshot(
            selfNode: selfNode,
            peers: peers,
            fetchedAt: cliSnapshot?.fetchedAt ?? Date(),
            fromCLI: cliSnapshot?.fromCLI ?? false
        )
    }

    /// Parses ONLY non-sensitive node/peer fields from `tailscale status --json`.
    public static func parseStatusJSON(_ data: Data, fetchedAt: Date = Date()) -> TailscaleStatusSnapshot? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let selfNode = (root["Self"] as? [String: Any]).flatMap { parseNode($0) }
        var peers: [TailscalePeer] = []

        if let peerMap = root["Peer"] as? [String: [String: Any]] {
            for (_, dict) in peerMap {
                if let peer = parseNode(dict) {
                    peers.append(peer)
                }
            }
        }

        peers.sort { lhs, rhs in
            if lhs.isTailIMESupportedOS != rhs.isTailIMESupportedOS { return lhs.isTailIMESupportedOS }
            if lhs.online != rhs.online { return lhs.online }
            if lhs.isMacOS != rhs.isMacOS { return lhs.isMacOS }
            return lhs.hostName.localizedCaseInsensitiveCompare(rhs.hostName) == .orderedAscending
        }

        return TailscaleStatusSnapshot(selfNode: selfNode, peers: peers, fetchedAt: fetchedAt, fromCLI: true)
    }

    private static func parseNode(_ dict: [String: Any]) -> TailscalePeer? {
        let hostName = (dict["HostName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let dnsName = (dict["DNSName"] as? String) ?? ""
        let os = (dict["OS"] as? String) ?? ""
        let ips = (dict["TailscaleIPs"] as? [String]) ?? []
        let ipv4 = ips.first(where: { !$0.contains(":") })
        let ipv6 = ips.first(where: { $0.contains(":") })
        guard ipv4 != nil || ipv6 != nil else { return nil }

        let online = (dict["Online"] as? Bool) ?? false
        let active = (dict["Active"] as? Bool) ?? false
        let directAddr = (dict["CurAddr"] as? String) ?? ""
        let relay = (dict["Relay"] as? String) ?? ""

        let label = hostName.isEmpty
            ? (dnsName.split(separator: ".").first.map(String.init) ?? ipv4 ?? ipv6 ?? "Peer")
            : hostName

        return TailscalePeer(
            hostName: label,
            dnsName: dnsName,
            os: os,
            ipv4: ipv4,
            ipv6: ipv6,
            online: online,
            active: active,
            directAddr: directAddr,
            relay: relay
        )
    }

    /// Runs `tailscale status --json` across all candidate CLI binaries (call off the main thread / tap thread).
    public static func fetchStatusSync(timeout: TimeInterval = 4.0) -> TailscaleStatusSnapshot? {
        for bin in availableBinaries() {
            if let data = runCLI(bin: bin, args: ["status", "--json"], timeout: timeout),
               let snap = parseStatusJSON(data) {
                return snap
            }
        }
        return nil
    }

    /// Verifies that an IP address belongs to the current Tailnet via `tailscale whois --json <ip>`.
    /// Returns the verified node display name / login identity if valid, else nil.
    public static func verifyPeerWhoisSync(ip: String, timeout: TimeInterval = 3.0) -> String? {
        if TailscaleIPValidator.isLoopback(ip) { return "localhost" }
        guard TailscaleIPValidator.isTailscaleIP(ip) else { return nil }
        for bin in availableBinaries() {
            guard let data = runCLI(bin: bin, args: ["whois", "--json", ip], timeout: timeout),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let node = root["Node"] as? [String: Any] else {
                continue
            }
            let name = (node["ComputedName"] as? String) ?? (node["Name"] as? String) ?? ip
            return name.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        }
        return nil
    }

    private static let cliReapQueue = DispatchQueue(label: "com.wmyung.macsuite.tailime.cli-reap")

    /// Thread-free, PID-reuse-safe bounded subprocess runner built on `posix_spawn` +
    /// `DispatchSource.makeProcessSource` + non-blocking pipe `readabilityHandler`.
    /// - Never parks a `Process.waitUntilExit()` thread on `DispatchQueue.global(qos: .utility)`.
    /// - Serializes `waitpid` and `kill` behind a single lock so the child PID remains unreaped
    ///   (and unrecyclable by the kernel) whenever `SIGTERM`/`SIGKILL` is delivered.
    /// - Explicitly surfaces `truncated == true` if stdout exceeds `maxOutputBytes` so callers
    ///   never parse silently truncated JSON.
    public static func runCLISync(
        executable: String,
        arguments: [String],
        timeout: TimeInterval,
        captureOutput: Bool = true,
        maxOutputBytes: Int = 16 * 1024 * 1024
    ) -> (exitCode: Int32, output: Data, timedOut: Bool, truncated: Bool)? {
        final class CaptureState: @unchecked Sendable {
            private let lock = NSLock()
            private var data = Data()
            private var eofSignalled = false
            private var didTruncate = false
            let maxBytes: Int

            init(maxBytes: Int) { self.maxBytes = max(0, maxBytes) }

            func append(_ chunk: Data) {
                lock.lock()
                defer { lock.unlock() }
                let room = max(0, maxBytes - data.count)
                if chunk.count > room {
                    didTruncate = true
                }
                if room > 0 {
                    data.append(chunk.prefix(room))
                }
            }

            func markEOFIfNeeded() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                if eofSignalled { return false }
                eofSignalled = true
                return true
            }

            func snapshot() -> (data: Data, truncated: Bool) {
                lock.lock()
                defer { lock.unlock() }
                return (data, didTruncate)
            }
        }

        final class ChildState: @unchecked Sendable {
            private let lock = NSLock()
            private let pid: pid_t
            private var reaped = false
            private var rawStatus: Int32 = 0

            init(pid: pid_t) { self.pid = pid }

            func reapIfNeeded() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                guard !reaped else { return false }
                var raw: Int32 = 0
                while true {
                    let rc = waitpid(pid, &raw, 0)
                    if rc == -1 && errno == EINTR { continue }
                    break
                }
                rawStatus = raw
                reaped = true
                return true
            }

            func sendSignalIfUnreaped(_ sig: Int32) -> Bool {
                lock.lock()
                defer { lock.unlock() }
                guard !reaped else { return false }
                _ = kill(-pid, sig)
                _ = kill(pid, sig)
                return true
            }

            func exitCode() -> Int32 {
                lock.lock()
                defer { lock.unlock() }
                guard reaped else { return -1 }
                let sig = rawStatus & 0x7F
                return sig == 0 ? ((rawStatus >> 8) & 0xFF) : -sig
            }
        }

        let outPipe: Pipe? = captureOutput ? Pipe() : nil
        let capture = CaptureState(maxBytes: maxOutputBytes)
        let eofSem = DispatchSemaphore(value: 0)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(
            &attributes,
            Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF)
        )
        posix_spawnattr_setpgroup(&attributes, 0)
        var noSignals = sigset_t()
        sigemptyset(&noSignals)
        posix_spawnattr_setsigmask(&attributes, &noSignals)
        var defaultSignals = sigset_t()
        sigfillset(&defaultSignals)
        sigdelset(&defaultSignals, SIGKILL)
        sigdelset(&defaultSignals, SIGSTOP)
        posix_spawnattr_setsigdefault(&attributes, &defaultSignals)

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        if let outPipe {
            posix_spawn_file_actions_adddup2(&actions, outPipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        } else {
            posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
        }

        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        let envp = ProcessInfo.processInfo.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { envp.forEach { free($0) } }

        if let outPipe {
            outPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    if capture.markEOFIfNeeded() {
                        eofSem.signal()
                    }
                } else {
                    capture.append(chunk)
                }
            }
        }

        var pid: pid_t = 0
        let spawnErr = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
        guard spawnErr == 0, pid > 0 else {
            if let outPipe {
                outPipe.fileHandleForReading.readabilityHandler = nil
                try? outPipe.fileHandleForReading.close()
                try? outPipe.fileHandleForWriting.close()
            }
            return nil
        }

        // Close the parent's copy of the write end immediately so EOF reaches the reader
        // as soon as the child exits.
        if let outPipe {
            try? outPipe.fileHandleForWriting.close()
        }

        let child = ChildState(pid: pid)
        let exitSem = DispatchSemaphore(value: 0)
        let procSource = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: cliReapQueue)
        procSource.setEventHandler {
            if child.reapIfNeeded() {
                exitSem.signal()
            }
            procSource.cancel()
        }
        procSource.resume()

        var timedOut = false
        if exitSem.wait(timeout: .now() + max(0.05, timeout)) == .timedOut {
            // Only treat as timed out and signal if the child has NOT already been reaped!
            if child.sendSignalIfUnreaped(SIGTERM) {
                timedOut = true
                if exitSem.wait(timeout: .now() + 0.25) == .timedOut {
                    if child.sendSignalIfUnreaped(SIGKILL) {
                        _ = exitSem.wait(timeout: .now() + 0.5)
                    }
                }
            } else {
                // Child reaped naturally right at the deadline boundary.
                _ = exitSem.wait(timeout: .now() + 0.05)
            }
        }

        var incompleteEOF = false
        if let outPipe {
            if !timedOut {
                incompleteEOF = (eofSem.wait(timeout: .now() + 0.5) == .timedOut)
            }
            outPipe.fileHandleForReading.readabilityHandler = nil
            try? outPipe.fileHandleForReading.close()
        }

        if timedOut {
            return (-1, Data(), true, false)
        }
        let snap = capture.snapshot()
        return (child.exitCode(), snap.data, false, snap.truncated || incompleteEOF)
    }

    private static func runCLI(bin: String, args: [String], timeout: TimeInterval) -> Data? {
        guard let result = runCLISync(executable: bin, arguments: args, timeout: timeout, captureOutput: true),
              !result.timedOut,
              !result.truncated,
              result.exitCode == 0 else {
            return nil
        }
        return result.output
    }
}
