// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import CryptoKit
import Foundation

public enum FeedHealthStatus: String, Sendable, Codable {
    case live       // Fetched cleanly within freshness window
    case cached     // Loaded from disk cache within tolerance
    case stale      // Older than target refresh cadence; shown honestly with timestamp
    case offline    // Network unavailable; using built-in physical ephemeris / bundled assets

    public var labelEn: String {
        switch self {
        case .live: return "LIVE"
        case .cached: return "CACHED"
        case .stale: return "STALE"
        case .offline: return "OFFLINE SIM"
        }
    }

    public var labelKo: String {
        switch self {
        case .live: return "실시간"
        case .cached: return "캐시됨"
        case .stale: return "지연됨"
        case .offline: return "오프라인 계산"
        }
    }
}

public enum NetworkFetchError: Error, Sendable {
    case disallowedHost(String)
    case nonHTTPS
    case httpError(Int)
    case exceedsSizeCap(Int)
    case emptyResponse
}

/// Strict allowlisted HTTPS fetcher with redirect host re-validation, 25 MB byte cap,
/// request coalescing, polite User-Agent, and bounded 180 MB LRU disk cache.
public actor AllowlistedHTTPSClient {
    public static let shared = AllowlistedHTTPSClient()

    public static let allowedHosts: Set<String> = [
        "services.swpc.noaa.gov",
        "cdn.star.nesdis.noaa.gov",
        "sdo.gsfc.nasa.gov",
        "epic.gsfc.nasa.gov",
        "ssd-api.jpl.nasa.gov",
        "nasa-public-data.s3.amazonaws.com",
        "copernicus-dem-90m.s3.amazonaws.com",
        "cdn.esawebb.org",
        "science.nasa.gov",
        "images-assets.nasa.gov",
        "earthquake.usgs.gov",
        "eonet.gsfc.nasa.gov",
        "gibs.earthdata.nasa.gov",
        "api.adsb.lol",
        "opensky-network.org",
        "meri.digitraffic.fi",
        "www.gdacs.org",
        "www.nhc.noaa.gov",
        "feeds.bbci.co.uk",
        "www.aljazeera.com",
        "celestrak.org",
    ]

    public static let maxPayloadBytes = 25 * 1024 * 1024
    public static let maxDiskCacheBytes = 180 * 1024 * 1024

    public enum RawFetchOutcome: Sendable {
        case ok(Data)
        case notFound
        case failed
    }

    private let cacheDir: URL
    private let session: URLSession
    private var inFlight: [URL: Task<(data: Data, status: FeedHealthStatus, timestamp: Date), Error>] = [:]

    private final class RedirectGuardDelegate: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? {
            guard let url = request.url,
                  url.scheme?.lowercased() == "https",
                  let host = url.host?.lowercased(),
                  AllowlistedHTTPSClient.allowedHosts.contains(host) else {
                return nil
            }
            return request
        }
    }

    private let delegate = RedirectGuardDelegate()

    public init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        cacheDir = base.appendingPathComponent("com.meridiansky.app/NetCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 30
        cfg.waitsForConnectivity = false
        cfg.httpAdditionalHeaders = [
            "User-Agent": "MeridianSky/1.0 (macOS; +https://meridiansky.app)"
        ]
        session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
    }

    public static func validateURL(_ url: URL) throws {
        guard url.scheme?.lowercased() == "https" else {
            throw NetworkFetchError.nonHTTPS
        }
        guard let host = url.host?.lowercased(), allowedHosts.contains(host) else {
            throw NetworkFetchError.disallowedHost(url.host ?? "unknown")
        }
    }

    private func cacheFileURL(for url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return cacheDir.appendingPathComponent(hex)
    }

    public func cachedData(for url: URL, maxAge: TimeInterval? = nil) -> (data: Data, modifiedAt: Date)? {
        let file = cacheFileURL(for: url)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
              let mod = attrs[.modificationDate] as? Date,
              let data = try? Data(contentsOf: file),
              !data.isEmpty else {
            return nil
        }
        if let maxAge, Date().timeIntervalSince(mod) > maxAge {
            return nil
        }
        return (data, mod)
    }

    public func fetch(url: URL, cacheTTL: TimeInterval = 300) async throws -> (data: Data, status: FeedHealthStatus, timestamp: Date) {
        try Self.validateURL(url)

        // Coalesce identical in-flight requests BEFORE checking disk cache so concurrent callers get identical status
        if let existing = inFlight[url] {
            return try await existing.value
        }

        if let fresh = cachedData(for: url, maxAge: cacheTTL) {
            return (fresh.data, .cached, fresh.modifiedAt)
        }

        let sessionRef = self.session
        let cacheURL = cacheFileURL(for: url)
        let staleFallback = cachedData(for: url, maxAge: nil)
        let task = Task<(data: Data, status: FeedHealthStatus, timestamp: Date), Error> {
            do {
                let data = try await Self.streamAllowlistedBytes(
                    url: url,
                    session: sessionRef,
                    maxBytes: Self.maxPayloadBytes
                )
                try? data.write(to: cacheURL, options: .atomic)
                return (data, .live, Date())
            } catch {
                if let stale = staleFallback {
                    return (stale.data, .stale, stale.modifiedAt)
                }
                throw error
            }
        }

        inFlight[url] = task
        defer { inFlight[url] = nil }

        let result = try await task.value
        if result.status == .live {
            pruneCacheIfNeeded()
        }
        return result
    }

    /// Unified streaming allowlisted fetch for binary tiles (e.g. Copernicus DEM COG) with explicit 404 distinction,
    /// redirect host re-validation, and strict streaming byte cap before completion.
    public func fetchRaw(url: URL, maxBytes: Int = 12 * 1024 * 1024) async -> RawFetchOutcome {
        guard (try? Self.validateURL(url)) != nil else { return .failed }
        do {
            let data = try await Self.streamAllowlistedBytes(url: url, session: session, maxBytes: min(maxBytes, Self.maxPayloadBytes))
            return .ok(data)
        } catch NetworkFetchError.httpError(404) {
            return .notFound
        } catch {
            return .failed
        }
    }

    private static func streamAllowlistedBytes(url: URL, session: URLSession, maxBytes: Int) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("MeridianSky/2.0 (macOS)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json, application/xml, text/xml, */*;q=0.8", forHTTPHeaderField: "Accept")

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw NetworkFetchError.emptyResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw NetworkFetchError.httpError(http.statusCode)
        }
        if let finalURL = http.url {
            try Self.validateURL(finalURL)
        }
        if http.expectedContentLength > Int64(maxBytes) {
            throw NetworkFetchError.exceedsSizeCap(Int(http.expectedContentLength))
        }

        var buffer = Data()
        if http.expectedContentLength > 0 {
            buffer.reserveCapacity(min(Int(http.expectedContentLength), 2 * 1024 * 1024))
        }
        for try await byte in bytes {
            buffer.append(byte)
            if buffer.count > maxBytes {
                throw NetworkFetchError.exceedsSizeCap(buffer.count)
            }
        }
        guard !buffer.isEmpty else {
            throw NetworkFetchError.emptyResponse
        }
        return buffer
    }

    private func pruneCacheIfNeeded() {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: cacheDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        ) else { return }
        var total = 0
        var records: [(URL, Int, Date)] = []
        for f in files {
            let rv = try? f.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let sz = rv?.fileSize ?? 0
            let dt = rv?.contentModificationDate ?? .distantPast
            total += sz
            records.append((f, sz, dt))
        }
        guard total > Self.maxDiskCacheBytes else { return }
        for (url, sz, _) in records.sorted(by: { $0.2 < $1.2 }) {
            try? FileManager.default.removeItem(at: url)
            total -= sz
            if total <= Self.maxDiskCacheBytes * 8 / 10 { break }
        }
    }
}
