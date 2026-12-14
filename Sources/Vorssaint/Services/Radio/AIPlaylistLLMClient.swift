// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

struct AIPlaylistEngineAvailability: Equatable {
    let codexInstalled: Bool
    let claudeInstalled: Bool
    let appleOnDeviceAvailable: Bool
    let ollamaModels: [String]

    var ollamaRunning: Bool { !ollamaModels.isEmpty }
}

struct AIPlaylistCurationResult: Equatable {
    let plan: AIPlaylistCurationPlan
    let engineUsed: AIPlaylistEngineChoice
    let engineDetail: String
}

/// Multi-tier playlist curation engine supporting Codex CLI, Claude Code CLI,
/// weak-linked macOS 26 Apple On-Device `FoundationModels`, local Ollama (`127.0.0.1:11434`),
/// and zero-LLM YouTube direct fallback. Never reads or stores credentials.
enum AIPlaylistLLMClient {
    enum ClientError: Error, LocalizedError {
        case engineUnavailable(String)
        case generationFailed(String)

        var errorDescription: String? {
            switch self {
            case .engineUnavailable(let msg): return msg
            case .generationFailed(let msg): return msg
            }
        }
    }

    static func probeAvailability(completion: @escaping (AIPlaylistEngineAvailability) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let apps = codexAppURLs()
            let hasCodex = AgentCodexServer.executable(apps: apps, home: home) != nil
            let hasClaude = AgentClaudeServer.executable(home: home) != nil
            let hasApple = isAppleOnDeviceAvailable()
            let ollamaModels = fetchOllamaModelsSync(timeout: 1.5)
            let snap = AIPlaylistEngineAvailability(
                codexInstalled: hasCodex,
                claudeInstalled: hasClaude,
                appleOnDeviceAvailable: hasApple,
                ollamaModels: ollamaModels
            )
            DispatchQueue.main.async {
                completion(snap)
            }
        }
    }

    static func isAppleOnDeviceAvailable() -> Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return SystemLanguageModel.default.isAvailable
        }
        #endif
        return false
    }

    /// Generates a structured tracklist plan synchronously on a background queue.
    /// Returns `nil` when `.youtubeDirect` is selected or chosen as final fallback in `.auto`.
    static func curate(
        keyword: String,
        trackCount: Int,
        choice: AIPlaylistEngineChoice,
        preferredOllamaModel: String?,
        korean: Bool = true,
        avoid: [String] = [],
        continuationNote: String? = nil,
        djToneHint: String? = nil,
        djHostingPrompt: String? = nil,
        includeDJ: Bool = true,
        referenceTracks: [String] = [],
        anchorTracks: [String] = [],
        isCancelled: () -> Bool
    ) throws -> AIPlaylistCurationResult? {
        let prompt = AIPlaylistSupport.buildCurationPrompt(
            keyword: keyword,
            count: trackCount,
            korean: korean,
            avoid: avoid,
            continuationNote: continuationNote,
            djToneHint: djToneHint,
            djHostingPrompt: djHostingPrompt,
            includeDJ: includeDJ,
            referenceTracks: referenceTracks,
            anchorTracks: anchorTracks
        )

        guard let response = try runPrompt(
            prompt: prompt,
            choice: choice,
            preferredOllamaModel: preferredOllamaModel,
            isCancelled: isCancelled,
            validator: { rawOutput in
                AIPlaylistSupport.parseCurationJSON(rawOutput, fallbackTitle: keyword)
            }
        ) else {
            return nil
        }
        return AIPlaylistCurationResult(
            plan: response.value,
            engineUsed: response.engineUsed,
            engineDetail: response.engineDetail
        )
    }

    /// Generates warm host reactions and optional song suggestion for a listener story postcard.
    /// Never called for crisis-flagged stories (caller must handle crisis bypass beforehand).
    static func generateLetterPlan(
        nickname: String?,
        story: String,
        requestedSong: String?,
        cast: AIDJVoiceCastConfig,
        korean: Bool,
        choice: AIPlaylistEngineChoice,
        preferredOllamaModel: String?,
        djToneHint: String? = nil,
        djHostingPrompt: String? = nil,
        useStyleFallback: Bool = true,
        isCancelled: () -> Bool
    ) -> AIDJLetterPlan? {
        let prompt = AIDJVoiceSupport.buildLetterPrompt(
            nickname: nickname,
            story: story,
            requestedSong: requestedSong,
            cast: cast,
            korean: korean,
            djToneHint: djToneHint,
            djHostingPrompt: djHostingPrompt,
            useStyleFallback: useStyleFallback
        )
        return (try? runPrompt(
            prompt: prompt,
            choice: choice == .youtubeDirect ? .auto : choice,
            preferredOllamaModel: preferredOllamaModel,
            isCancelled: isCancelled,
            validator: { rawOutput in
                AIDJVoiceSupport.parseLetterPlanJSON(rawOutput, cast: cast)
            }
        ))?.value
    }

    private struct PromptRunResult<T> {
        let value: T
        let engineUsed: AIPlaylistEngineChoice
        let engineDetail: String
    }

    private static func runPrompt<T>(
        prompt: String,
        choice: AIPlaylistEngineChoice,
        preferredOllamaModel: String?,
        isCancelled: () -> Bool,
        validator: (String) -> T?
    ) throws -> PromptRunResult<T>? {
        if choice == .youtubeDirect {
            return nil
        }

        let order: [AIPlaylistEngineChoice]
        switch choice {
        case .auto:
            order = [.codexCLI, .claudeCLI, .appleOnDevice, .ollama]
        case .codexCLI, .claudeCLI, .appleOnDevice, .ollama:
            order = [choice]
        case .youtubeDirect:
            return nil
        }

        var lastError: Error?
        for engine in order {
            if isCancelled() { return nil }
            do {
                let (rawOutput, detail): (String, String)
                switch engine {
                case .codexCLI:
                    rawOutput = try runCodexCLI(prompt: prompt)
                    detail = "Codex CLI"
                case .claudeCLI:
                    rawOutput = try runClaudeCLI(prompt: prompt)
                    detail = "Claude Code CLI"
                case .appleOnDevice:
                    rawOutput = try runAppleOnDevice(prompt: prompt)
                    detail = "Apple On-Device AI"
                case .ollama:
                    let (text, modelName) = try runOllama(prompt: prompt, preferredModel: preferredOllamaModel)
                    rawOutput = text
                    detail = "Ollama (\(modelName))"
                case .auto, .youtubeDirect:
                    continue
                }
                if let parsed = validator(rawOutput) {
                    return PromptRunResult(value: parsed, engineUsed: engine, engineDetail: detail)
                }
                lastError = ClientError.generationFailed("\(detail) 응답에서 유효한 JSON을 읽지 못했습니다.")
            } catch {
                lastError = error
                if choice != .auto {
                    throw error
                }
            }
        }

        // In `.auto` mode, seamlessly allow caller fallback.
        if choice == .auto {
            return nil
        }
        throw lastError ?? ClientError.generationFailed("AI 요청에 실패했습니다.")
    }

    // MARK: - Codex CLI

    private static func codexAppURLs() -> [URL] {
        AgentCodexServer.appIdentifiers.compactMap {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
        }
    }

    private static func runCodexCLI(prompt: String) throws -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let binary = AgentCodexServer.executable(apps: codexAppURLs(), home: home) else {
            throw ClientError.engineUnavailable("Codex CLI가 설치되어 있지 않습니다.")
        }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macsuite-aipl-codex-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let outFile = tempDir.appendingPathComponent("response.txt")
        let env = AgentCodexServer.environment(for: binary, searchPath: nil)
        let args = [
            "exec",
            "-c", "model_reasoning_effort=\"low\"",
            "-c", "project_doc_max_bytes=0",
            "-s", "read-only",
            "--ephemeral",
            "--skip-git-repo-check",
            "-C", tempDir.path,
            "-o", outFile.path,
            "--",
            prompt,
        ]
        let result = BoundedProcessRunner.runInNewSession(
            binary.path,
            args,
            timeout: 60,
            maxOutputBytes: 256 * 1024,
            environment: env
        )
        guard !result.timedOut else {
            throw ClientError.generationFailed("Codex CLI 응답 시간이 초과되었습니다.")
        }
        if let saved = try? String(contentsOf: outFile, encoding: .utf8),
           !saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return saved
        }
        let stdout = String(decoding: result.output, as: UTF8.self)
        guard result.status == 0, !stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ClientError.generationFailed("Codex CLI 실행에 실패했습니다 (로그인 상태를 확인해 주세요).")
        }
        return stdout
    }

    // MARK: - Claude Code CLI

    private static func runClaudeCLI(prompt: String) throws -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let binary = AgentClaudeServer.executable(home: home) else {
            throw ClientError.engineUnavailable("Claude Code CLI가 설치되어 있지 않습니다.")
        }
        let baseEnv = AgentClaudeServer.environment(ProcessInfo.processInfo.environment, home: home)
        let env = AgentCodexServer.environment(
            for: binary,
            searchPath: AgentClaudeServer.searchPath(after: "/opt/homebrew/bin:/usr/local/bin", home: home),
            base: baseEnv
        )
        let args = [
            "-p",
            "--no-session-persistence",
            "--tools", "",
            "--strict-mcp-config",
            "--mcp-config", "{\"mcpServers\":{}}",
            "--setting-sources", "",
            "--settings", "{\"disableAllHooks\":true}",
            "--",
            prompt,
        ]
        let result = BoundedProcessRunner.runInNewSession(
            binary.path,
            args,
            timeout: 60,
            maxOutputBytes: 256 * 1024,
            environment: env
        )
        guard !result.timedOut else {
            throw ClientError.generationFailed("Claude Code CLI 응답 시간이 초과되었습니다.")
        }
        let stdout = String(decoding: result.output, as: UTF8.self)
        guard result.status == 0, !stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ClientError.generationFailed("Claude Code CLI 실행에 실패했습니다 (로그인 상태를 확인해 주세요).")
        }
        return stdout
    }

    // MARK: - Apple On-Device FoundationModels (macOS 26+, Weak-Linked)

    private static func runAppleOnDevice(prompt: String) throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard SystemLanguageModel.default.isAvailable else {
                throw ClientError.engineUnavailable("Apple 온디바이스 AI(Apple Intelligence)가 활성화되어 있지 않습니다.")
            }
            let sem = DispatchSemaphore(value: 0)
            let box = LockedResultBox<Result<String, Error>>()
            let task = Task.detached(priority: .userInitiated) {
                do {
                    let session = LanguageModelSession(
                        instructions: "You are a music curator. Respond strictly with valid raw JSON only."
                    )
                    let response = try await session.respond(to: prompt)
                    box.set(.success(response.content))
                } catch {
                    box.set(.failure(error))
                }
                sem.signal()
            }
            if sem.wait(timeout: .now() + 35) == .timedOut {
                task.cancel()
                throw ClientError.generationFailed("Apple 온디바이스 AI 응답 시간이 초과되었습니다.")
            }
            switch box.get() {
            case .success(let text): return text
            case .failure(let err): throw ClientError.generationFailed("Apple 온디바이스 AI 오류: \(err.localizedDescription)")
            case nil: throw ClientError.generationFailed("Apple 온디바이스 AI 응답이 비어 있습니다.")
            }
        }
        #endif
        throw ClientError.engineUnavailable("Apple 온디바이스 AI는 macOS 26 이상 Apple Silicon에서 지원됩니다.")
    }

    // MARK: - Local Ollama (127.0.0.1:11434)

    static func fetchOllamaModelsSync(timeout: TimeInterval) -> [String] {
        guard let url = URL(string: "http://127.0.0.1:11434/api/tags") else { return [] }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "GET"

        let sem = DispatchSemaphore(value: 0)
        let box = LockedResultBox<[String]>()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }

        session.dataTask(with: req) { data, resp, _ in
            defer { sem.signal() }
            guard let data,
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let models = root["models"] as? [[String: Any]] else {
                return
            }
            let names = models.compactMap { $0["name"] as? String }
                .filter { !$0.lowercased().contains("embed") }
            box.set(names)
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 0.5)
        return box.get() ?? []
    }

    private static func runOllama(prompt: String, preferredModel: String?) throws -> (String, String) {
        let models = fetchOllamaModelsSync(timeout: 2.0)
        guard !models.isEmpty else {
            throw ClientError.engineUnavailable("로컬 Ollama 서버(127.0.0.1:11434)가 실행 중이지 않거나 설치된 모델이 없습니다.")
        }
        let chosenModel: String
        if let pref = preferredModel?.trimmingCharacters(in: .whitespacesAndNewlines),
           !pref.isEmpty,
           models.contains(pref) {
            chosenModel = pref
        } else {
            chosenModel = models.first!
        }

        guard let url = URL(string: "http://127.0.0.1:11434/api/generate") else {
            throw ClientError.engineUnavailable("잘못된 Ollama 엔드포인트입니다.")
        }
        let payload: [String: Any] = [
            "model": chosenModel,
            "prompt": prompt,
            "format": "json",
            "stream": false,
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        var req = URLRequest(url: url, timeoutInterval: 45)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = body

        let sem = DispatchSemaphore(value: 0)
        let box = LockedResultBox<Result<String, Error>>()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 45
        cfg.timeoutIntervalForResource = 50
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }

        session.dataTask(with: req) { data, resp, err in
            defer { sem.signal() }
            if let err {
                box.set(.failure(err))
                return
            }
            guard let data,
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let text = root["response"] as? String else {
                box.set(.failure(ClientError.generationFailed("Ollama 응답을 파싱하지 못했습니다.")))
                return
            }
            box.set(.success(text))
        }.resume()

        if sem.wait(timeout: .now() + 50) == .timedOut {
            throw ClientError.generationFailed("Ollama 응답 시간이 초과되었습니다.")
        }
        switch box.get() {
        case .success(let text): return (text, chosenModel)
        case .failure(let err): throw err
        case nil: throw ClientError.generationFailed("Ollama 응답이 비어 있습니다.")
        }
    }

    // MARK: - Strictly Local Plain-Text Polishing (Voice Dictation)

    static func isStrictlyLocalOllamaModel(_ name: String) -> Bool {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        if lower.contains("embed") { return false }
        // Exclude Ollama remote/cloud-proxied models (e.g., "deepseek-v3.1:671b-cloud", "qwen3-coder:cloud")
        if lower.hasSuffix(":cloud") || lower.hasSuffix("-cloud") || lower.contains(":cloud-") || lower.contains("-cloud:") || lower.contains("/cloud") {
            return false
        }
        return true
    }

    static func probeLocalTextEngine(completion: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            if isAppleOnDeviceAvailable() {
                DispatchQueue.main.async { completion("Apple Intelligence") }
                return
            }
            let models = fetchLocalOllamaModelsSync(timeout: 1.2)
            let label = models.first.map { "Ollama (\($0))" }
            DispatchQueue.main.async { completion(label) }
        }
    }

    private static func fetchLocalOllamaModelsSync(timeout: TimeInterval) -> [String] {
        guard let url = URL(string: "http://127.0.0.1:11434/api/tags") else { return [] }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "GET"

        let sem = DispatchSemaphore(value: 0)
        let box = LockedResultBox<[String]>()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout
        let redirectBlocker = LocalOnlyRedirectDelegate()
        let session = URLSession(configuration: cfg, delegate: redirectBlocker, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        session.dataTask(with: req) { data, resp, _ in
            defer { sem.signal() }
            guard let data,
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let models = root["models"] as? [[String: Any]] else {
                return
            }
            let names = models.compactMap { entry -> String? in
                guard let name = entry["name"] as? String else { return nil }
                // Skip entries declaring a remote_host or cloud tag.
                if let remoteHost = entry["remote_host"] as? String, !remoteHost.isEmpty { return nil }
                return isStrictlyLocalOllamaModel(name) ? name : nil
            }
            box.set(names)
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 0.5)
        return box.get() ?? []
    }

    /// Runs plain-text polishing strictly on-device (Apple FoundationModels -> Local Ollama).
    /// Never invokes external cloud APIs or external CLI tools.
    static func polishTextLocally(
        prompt: String,
        instructions: String,
        timeoutSeconds: TimeInterval = 20,
        completion: @escaping (Result<(text: String, engineLabel: String), Error>) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            if isAppleOnDeviceAvailable() {
                do {
                    let text = try runAppleOnDeviceText(prompt: prompt, instructions: instructions, timeout: timeoutSeconds)
                    DispatchQueue.main.async { completion(.success((text, "Apple Intelligence"))) }
                    return
                } catch {
                    // Fall through to local Ollama if available.
                }
            }
            do {
                let (text, model) = try runOllamaPlainText(prompt: prompt, timeout: timeoutSeconds)
                DispatchQueue.main.async { completion(.success((text, "Ollama (\(model))"))) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    private static func runAppleOnDeviceText(prompt: String, instructions: String, timeout: TimeInterval) throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard SystemLanguageModel.default.isAvailable else {
                throw ClientError.engineUnavailable("Apple On-Device AI is unavailable.")
            }
            let sem = DispatchSemaphore(value: 0)
            let box = LockedResultBox<Result<String, Error>>()
            let task = Task.detached(priority: .userInitiated) {
                do {
                    let session = LanguageModelSession(instructions: instructions)
                    let response = try await session.respond(to: prompt)
                    box.set(.success(response.content))
                } catch {
                    box.set(.failure(error))
                }
                sem.signal()
            }
            if sem.wait(timeout: .now() + timeout) == .timedOut {
                task.cancel()
                throw ClientError.generationFailed("Apple On-Device AI timed out.")
            }
            switch box.get() {
            case .success(let text): return text
            case .failure(let err): throw err
            case nil: throw ClientError.generationFailed("Empty response.")
            }
        }
        #endif
        throw ClientError.engineUnavailable("Apple On-Device AI requires macOS 26+.")
    }

    private static func runOllamaPlainText(prompt: String, timeout: TimeInterval) throws -> (String, String) {
        let models = fetchLocalOllamaModelsSync(timeout: 1.5)
        guard let chosenModel = models.first else {
            throw ClientError.engineUnavailable("No strictly local Ollama models running.")
        }
        guard let url = URL(string: "http://127.0.0.1:11434/api/generate") else {
            throw ClientError.engineUnavailable("Invalid local Ollama URL.")
        }
        let payload: [String: Any] = [
            "model": chosenModel,
            "prompt": prompt,
            "stream": false,
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = body

        let sem = DispatchSemaphore(value: 0)
        let box = LockedResultBox<Result<String, Error>>()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 3
        let redirectBlocker = LocalOnlyRedirectDelegate()
        let session = URLSession(configuration: cfg, delegate: redirectBlocker, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        session.dataTask(with: req) { data, resp, err in
            defer { sem.signal() }
            if let err {
                box.set(.failure(err))
                return
            }
            guard let data,
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let text = root["response"] as? String else {
                box.set(.failure(ClientError.generationFailed("Could not parse Ollama response.")))
                return
            }
            box.set(.success(text))
        }.resume()

        if sem.wait(timeout: .now() + timeout + 4) == .timedOut {
            throw ClientError.generationFailed("Ollama timed out.")
        }
        switch box.get() {
        case .success(let text): return (text, chosenModel)
        case .failure(let err): throw err
        case nil: throw ClientError.generationFailed("Empty Ollama response.")
        }
    }
}

private final class LocalOnlyRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Refuse all HTTP redirects so local loopback calls can never be redirected off-device.
        completionHandler(nil)
    }
}

private final class LockedResultBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T?

    func set(_ newValue: T) {
        lock.lock()
        value = newValue
        lock.unlock()
    }

    func get() -> T? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
