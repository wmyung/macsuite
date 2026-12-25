// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacSuite Contributors

import AppKit
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

struct AIPlaylistEngineAvailability: Equatable {
    let appleOnDeviceAvailable: Bool
    let ollamaModels: [String]

    var ollamaRunning: Bool { !ollamaModels.isEmpty }
}

struct AIPlaylistCurationResult: Equatable {
    let plan: AIPlaylistCurationPlan
    let engineUsed: AIPlaylistEngineChoice
    let engineDetail: String
}

/// Strictly on-device / loopback playlist curation engine supporting weak-linked macOS 26
/// Apple On-Device `FoundationModels`, local Ollama (`127.0.0.1:11434`, non-cloud models only),
/// and zero-LLM YouTube direct fallback. Never invokes consumer OAuth CLIs or reads credentials.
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
            let hasApple = isAppleOnDeviceAvailable()
            let ollamaModels = fetchOllamaModelsSync(timeout: 1.5)
            let snap = AIPlaylistEngineAvailability(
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
        let minimumSeeds = (choice == .auto)
            ? AIPlaylistSupport.minimumAcceptableSeedCount(requestedCount: trackCount)
            : 1

        guard let response = try runPrompt(
            promptForEngine: { engine in
                AIPlaylistSupport.buildCurationPrompt(
                    keyword: keyword,
                    count: trackCount,
                    korean: korean,
                    avoid: avoid,
                    continuationNote: continuationNote,
                    djToneHint: djToneHint,
                    djHostingPrompt: djHostingPrompt,
                    includeDJ: includeDJ,
                    referenceTracks: referenceTracks,
                    anchorTracks: anchorTracks,
                    compactForOnDevice: (engine == .appleOnDevice)
                )
            },
            systemInstructions: "You are an expert music curator. Respond strictly with valid raw JSON only and include all requested distinct tracks.",
            choice: choice,
            preferredOllamaModel: preferredOllamaModel,
            isCancelled: isCancelled,
            validator: { rawOutput in
                AIPlaylistSupport.parseCurationJSON(
                    rawOutput,
                    fallbackTitle: keyword,
                    minimumSeeds: minimumSeeds
                )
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
            promptForEngine: { _ in prompt },
            systemInstructions: "You are a warm radio DJ. Respond strictly with valid raw JSON only.",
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
        promptForEngine: (AIPlaylistEngineChoice) -> String,
        systemInstructions: String,
        choice: AIPlaylistEngineChoice,
        preferredOllamaModel: String?,
        isCancelled: () -> Bool,
        validator: (String) -> T?
    ) throws -> PromptRunResult<T>? {
        if choice == .youtubeDirect {
            return nil
        }

        // Probe local Ollama once up front so `.auto` prefers a capable (>= 2B) local Ollama
        // model over Apple's 3B/4K-context on-device model, while avoiding tiny (< 2B) models
        // ahead of Apple On-Device AI — even if a stale tiny model was previously saved as preferred.
        let ollamaProbed = (choice == .auto || choice == .ollama)
        let ollamaRunning = ollamaProbed
            ? fetchLocalOllamaModelInfoSync(path: "/api/ps", isLoaded: true, timeout: 0.8)
            : []
        let ollamaInstalled = ollamaProbed
            ? fetchLocalOllamaModelInfoSync(path: "/api/tags", isLoaded: false, timeout: 1.5)
            : []
        let effectivePreferredOllama: String?
        if choice == .auto {
            // In `.auto`, honor a saved preferred model only if it is capable (>= 2B);
            // otherwise drop the stale tiny preference so capable >= 2B models or Apple AI run first.
            let prefCandidate = VoiceDictationLocalModelSelector.selectBest(
                running: ollamaRunning,
                installed: ollamaInstalled,
                preferred: preferredOllamaModel,
                allowTinyFallback: false
            )
            if let prefCandidate, (prefCandidate.estimatedBillions ?? 7.0) < 2.0 {
                effectivePreferredOllama = nil
            } else {
                effectivePreferredOllama = preferredOllamaModel
            }
        } else {
            effectivePreferredOllama = preferredOllamaModel
        }
        let hasCapableOllama = VoiceDictationLocalModelSelector.selectBest(
            running: ollamaRunning,
            installed: ollamaInstalled,
            preferred: effectivePreferredOllama,
            allowTinyFallback: false
        ).map { ($0.estimatedBillions ?? 7.0) >= 2.0 } ?? false

        let order: [AIPlaylistEngineChoice]
        switch choice {
        case .auto:
            order = hasCapableOllama ? [.ollama, .appleOnDevice] : [.appleOnDevice, .ollama]
        case .appleOnDevice, .ollama:
            order = [choice]
        case .youtubeDirect:
            return nil
        }

        var lastError: Error?
        for engine in order {
            if isCancelled() { return nil }
            let prompt = promptForEngine(engine)
            do {
                let (rawOutput, detail): (String, String)
                switch engine {
                case .appleOnDevice:
                    rawOutput = try runAppleOnDevice(
                        prompt: prompt,
                        instructions: systemInstructions,
                        isCancelled: isCancelled
                    )
                    detail = "Apple On-Device AI"
                case .ollama:
                    let (text, modelName) = try runOllama(
                        prompt: prompt,
                        instructions: systemInstructions,
                        preferredModel: effectivePreferredOllama,
                        runningModels: ollamaRunning,
                        installedModels: ollamaInstalled,
                        alreadyProbed: ollamaProbed,
                        allowTinyFallback: (choice != .auto || !isAppleOnDeviceAvailable()),
                        isCancelled: isCancelled
                    )
                    rawOutput = text
                    detail = "Ollama (\(modelName))"
                case .auto, .youtubeDirect:
                    continue
                }
                if isCancelled() { return nil }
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

    // MARK: - Apple On-Device FoundationModels (macOS 26+, Weak-Linked)

    private static func runAppleOnDevice(
        prompt: String,
        instructions: String,
        isCancelled: () -> Bool
    ) throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard SystemLanguageModel.default.isAvailable else {
                throw ClientError.engineUnavailable("Apple 온디바이스 AI(Apple Intelligence)가 활성화되어 있지 않습니다.")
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
            let deadline = DispatchTime.now() + .seconds(35)
            while sem.wait(timeout: .now() + .milliseconds(250)) == .timedOut {
                if isCancelled() {
                    task.cancel()
                    throw ClientError.generationFailed("요청이 취소되었습니다.")
                }
                if DispatchTime.now() >= deadline {
                    task.cancel()
                    throw ClientError.generationFailed("Apple 온디바이스 AI 응답 시간이 초과되었습니다.")
                }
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
        let running = fetchLocalOllamaModelInfoSync(path: "/api/ps", isLoaded: true, timeout: min(timeout, 0.9))
        let installed = fetchLocalOllamaModelInfoSync(path: "/api/tags", isLoaded: false, timeout: timeout)
        let ranked = VoiceDictationLocalModelSelector.ranked(running: running, installed: installed)
        return ranked.map(\.name)
    }

    private static func runOllama(
        prompt: String,
        instructions: String,
        preferredModel: String?,
        runningModels: [VoiceDictationLocalModelInfo],
        installedModels: [VoiceDictationLocalModelInfo],
        alreadyProbed: Bool,
        allowTinyFallback: Bool,
        isCancelled: () -> Bool
    ) throws -> (String, String) {
        let running = alreadyProbed
            ? runningModels
            : fetchLocalOllamaModelInfoSync(path: "/api/ps", isLoaded: true, timeout: 0.8)
        let installed = alreadyProbed
            ? installedModels
            : fetchLocalOllamaModelInfoSync(path: "/api/tags", isLoaded: false, timeout: 2.0)

        let trimmedPref = preferredModel?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let selected = VoiceDictationLocalModelSelector.selectBest(
            running: running,
            installed: installed,
            preferred: (trimmedPref?.isEmpty == false) ? trimmedPref : nil,
            allowTinyFallback: allowTinyFallback
        ) else {
            throw ClientError.engineUnavailable("로컬 Ollama 서버(127.0.0.1:11434)가 실행 중이지 않거나 사용 가능한 로컬 모델이 없습니다.")
        }
        let chosenModel = selected.name

        do {
            let text = try performOllamaStructuredChat(
                model: chosenModel,
                prompt: prompt,
                instructions: instructions,
                includeThinkFalse: true,
                timeout: 75,
                isCancelled: isCancelled
            )
            return (text, chosenModel)
        } catch OllamaStructuredHTTPError.badRequest {
            // Compatibility fallback for older Ollama builds that reject the `think` field.
            let text = try performOllamaStructuredChat(
                model: chosenModel,
                prompt: prompt,
                instructions: instructions,
                includeThinkFalse: false,
                timeout: 75,
                isCancelled: isCancelled
            )
            return (text, chosenModel)
        }
    }

    private enum OllamaStructuredHTTPError: Error {
        case badRequest
    }

    private static func performOllamaStructuredChat(
        model: String,
        prompt: String,
        instructions: String,
        includeThinkFalse: Bool,
        timeout: TimeInterval,
        isCancelled: () -> Bool
    ) throws -> String {
        guard let url = URL(string: "http://127.0.0.1:11434/api/chat") else {
            throw ClientError.engineUnavailable("잘못된 Ollama 엔드포인트입니다.")
        }
        var payload: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": instructions],
                ["role": "user", "content": prompt],
            ],
            "format": "json",
            "stream": false,
            "keep_alive": "10m",
            "options": [
                "temperature": 0.4,
                "num_predict": 2560,
                "num_ctx": 8192,
            ],
        ]
        if includeThinkFalse {
            payload["think"] = false
        }
        let body = try JSONSerialization.data(withJSONObject: payload)
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = body

        let sem = DispatchSemaphore(value: 0)
        let box = LockedResultBox<Result<String, Error>>()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 5
        let redirectBlocker = LocalOnlyRedirectDelegate()
        let session = URLSession(configuration: cfg, delegate: redirectBlocker, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        let task = session.dataTask(with: req) { data, resp, err in
            defer { sem.signal() }
            if let err {
                box.set(.failure(err))
                return
            }
            let statusCode = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if statusCode == 400 && includeThinkFalse {
                box.set(.failure(OllamaStructuredHTTPError.badRequest))
                return
            }
            guard let data,
                  statusCode == 200,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                box.set(.failure(ClientError.generationFailed("Ollama 응답을 파싱하지 못했습니다.")))
                return
            }
            if let message = root["message"] as? [String: Any],
               let content = message["content"] as? String,
               !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                box.set(.success(content))
                return
            }
            if let text = root["response"] as? String,
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                box.set(.success(text))
                return
            }
            box.set(.failure(ClientError.generationFailed("Ollama 응답 내용이 비어 있습니다.")))
        }
        task.resume()

        let deadline = DispatchTime.now() + .milliseconds(Int((timeout + 6) * 1000))
        while sem.wait(timeout: .now() + .milliseconds(250)) == .timedOut {
            if isCancelled() {
                task.cancel()
                throw ClientError.generationFailed("요청이 취소되었습니다.")
            }
            if DispatchTime.now() >= deadline {
                task.cancel()
                throw ClientError.generationFailed("Ollama 응답 시간이 초과되었습니다.")
            }
        }
        switch box.get() {
        case .success(let text): return text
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

    static func probeLocalTextEngine(
        preferredOllamaModel: String? = nil,
        customOpenAIEndpoint: URL? = nil,
        completion: @escaping (String?) -> Void
    ) {
        DispatchQueue.global(qos: .utility).async {
            if let preferred = preferredOllamaModel?.trimmingCharacters(in: .whitespacesAndNewlines),
               !preferred.isEmpty {
                let running = fetchLocalOllamaModelInfoSync(path: "/api/ps", isLoaded: true, timeout: 0.8)
                let installed = fetchLocalOllamaModelInfoSync(path: "/api/tags", isLoaded: false, timeout: 1.0)
                if let match = VoiceDictationLocalModelSelector.selectBest(
                    running: running,
                    installed: installed,
                    preferred: preferred,
                    allowTinyFallback: true
                ) {
                    let suffix = match.isLoadedInMemory ? " · VRAM" : ""
                    DispatchQueue.main.async { completion("Ollama (\(match.name)\(suffix))") }
                    return
                }
            }

            if let customEndpoint = customOpenAIEndpoint,
               let validated = VoiceDictationConfig.validatedLoopbackEndpointURL(customEndpoint.absoluteString),
               let model = probeLoopbackOpenAIModelSync(baseURL: validated, timeout: 0.7) {
                DispatchQueue.main.async { completion("Local API (\(model))") }
                return
            }

            let running = fetchLocalOllamaModelInfoSync(path: "/api/ps", isLoaded: true, timeout: 0.7)
            let installed = fetchLocalOllamaModelInfoSync(path: "/api/tags", isLoaded: false, timeout: 1.0)
            if let bestOllama = VoiceDictationLocalModelSelector.selectBest(
                running: running,
                installed: installed,
                preferred: nil,
                allowTinyFallback: false
            ) {
                let suffix = bestOllama.isLoadedInMemory ? " · VRAM" : ""
                DispatchQueue.main.async { completion("Ollama (\(bestOllama.name)\(suffix))") }
                return
            }

            if isAppleOnDeviceAvailable() {
                DispatchQueue.main.async { completion("Apple Intelligence") }
                return
            }

            for candidate in wellKnownLoopbackOpenAIEndpoints {
                if let model = probeLoopbackOpenAIModelSync(baseURL: candidate, timeout: 0.5) {
                    DispatchQueue.main.async { completion("Local API (\(model))") }
                    return
                }
            }

            if let fallbackOllama = VoiceDictationLocalModelSelector.selectBest(
                running: running,
                installed: installed,
                preferred: nil,
                allowTinyFallback: true
            ) {
                DispatchQueue.main.async { completion("Ollama (\(fallbackOllama.name))") }
                return
            }

            DispatchQueue.main.async { completion(nil) }
        }
    }

    private static let wellKnownLoopbackOpenAIEndpoints: [URL] = [
        URL(string: "http://127.0.0.1:1234/v1")!,
        URL(string: "http://127.0.0.1:8080/v1")!,
        URL(string: "http://127.0.0.1:18089/v1")!,
    ]

    private static func fetchLocalOllamaModelInfoSync(
        path: String,
        isLoaded: Bool,
        timeout: TimeInterval
    ) -> [VoiceDictationLocalModelInfo] {
        guard let url = URL(string: "http://127.0.0.1:11434\(path)") else { return [] }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "GET"

        let sem = DispatchSemaphore(value: 0)
        let box = LockedResultBox<[VoiceDictationLocalModelInfo]>()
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
            let infos = models.compactMap { entry -> VoiceDictationLocalModelInfo? in
                guard let name = entry["name"] as? String else { return nil }
                if let remoteHost = entry["remote_host"] as? String, !remoteHost.isEmpty { return nil }
                guard isStrictlyLocalOllamaModel(name),
                      VoiceDictationLocalModelSelector.isEligibleDictationModel(name) else {
                    return nil
                }
                let details = entry["details"] as? [String: Any]
                let paramStr = details?["parameter_size"] as? String
                let paramBillions = VoiceDictationLocalModelInfo.parseParameterBillions(paramStr)
                let sizeBytes = (entry["size"] as? NSNumber)?.int64Value
                return VoiceDictationLocalModelInfo(
                    name: name,
                    parameterBillions: paramBillions,
                    sizeBytes: sizeBytes,
                    isLoadedInMemory: isLoaded
                )
            }
            box.set(infos)
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 0.4)
        return box.get() ?? []
    }

    private static func openAIChatEndpoint(from baseURL: URL) -> URL? {
        guard let validated = VoiceDictationConfig.validatedLoopbackEndpointURL(baseURL.absoluteString) else {
            return nil
        }
        let path = validated.path.lowercased()
        if path.hasSuffix("/chat/completions") {
            return validated
        }
        if path.hasSuffix("/v1") || path.hasSuffix("/v1/") {
            return validated.appendingPathComponent("chat/completions")
        }
        return validated.appendingPathComponent("v1/chat/completions")
    }

    private static func openAIModelsEndpoint(from baseURL: URL) -> URL? {
        guard let validated = VoiceDictationConfig.validatedLoopbackEndpointURL(baseURL.absoluteString) else {
            return nil
        }
        let path = validated.path.lowercased()
        if path.hasSuffix("/chat/completions") {
            let trimmed = validated.deletingLastPathComponent().deletingLastPathComponent()
            return trimmed.appendingPathComponent("models")
        }
        if path.hasSuffix("/v1") || path.hasSuffix("/v1/") {
            return validated.appendingPathComponent("models")
        }
        return validated.appendingPathComponent("v1/models")
    }

    private static func probeLoopbackOpenAIModelSync(baseURL: URL, timeout: TimeInterval) -> String? {
        guard let url = openAIModelsEndpoint(from: baseURL) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "GET"

        let sem = DispatchSemaphore(value: 0)
        let box = LockedResultBox<String>()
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
                  let list = root["data"] as? [[String: Any]],
                  let firstID = list.compactMap({ $0["id"] as? String }).first(where: { !$0.isEmpty }) else {
                return
            }
            box.set(firstID)
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 0.3)
        return box.get()
    }

    /// Runs plain-text polishing strictly on-device / loopback:
    /// 1. User-specified preferred Ollama model or custom loopback OpenAI-compatible server
    /// 2. Hot-loaded Ollama model (>=2B in `/api/ps`) or best installed local Ollama model (`/api/tags`)
    /// 3. Apple Intelligence (`FoundationModels` on macOS 26+)
    /// 4. Well-known local loopback OpenAI-compatible servers (LM Studio / llama.cpp / local MLX)
    static func polishTextLocally(
        prompt: String,
        instructions: String,
        preferredOllamaModel: String? = nil,
        customOpenAIEndpoint: URL? = nil,
        timeoutSeconds: TimeInterval = 18,
        completion: @escaping (Result<(text: String, engineLabel: String), Error>) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            var lastError: Error = ClientError.engineUnavailable("No local AI engine available.")

            let trimmedPref = preferredOllamaModel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if trimmedPref.isEmpty,
               let customEndpoint = customOpenAIEndpoint,
               let validated = VoiceDictationConfig.validatedLoopbackEndpointURL(customEndpoint.absoluteString) {
                do {
                    let (text, model) = try runLoopbackOpenAIChat(
                        baseURL: validated,
                        prompt: prompt,
                        instructions: instructions,
                        timeout: timeoutSeconds
                    )
                    DispatchQueue.main.async { completion(.success((text, "Local API (\(model))"))) }
                    return
                } catch {
                    lastError = error
                }
            }

            let running = fetchLocalOllamaModelInfoSync(path: "/api/ps", isLoaded: true, timeout: 0.7)
            let installed = fetchLocalOllamaModelInfoSync(path: "/api/tags", isLoaded: false, timeout: 1.0)
            if let chosen = VoiceDictationLocalModelSelector.selectBest(
                running: running,
                installed: installed,
                preferred: trimmedPref.isEmpty ? nil : trimmedPref,
                allowTinyFallback: !isAppleOnDeviceAvailable()
            ) {
                do {
                    let text = try runOllamaChat(
                        model: chosen.name,
                        prompt: prompt,
                        instructions: instructions,
                        timeout: timeoutSeconds
                    )
                    DispatchQueue.main.async { completion(.success((text, "Ollama (\(chosen.name))"))) }
                    return
                } catch {
                    lastError = error
                }
            }

            if isAppleOnDeviceAvailable() {
                do {
                    let text = try runAppleOnDeviceText(prompt: prompt, instructions: instructions, timeout: timeoutSeconds)
                    DispatchQueue.main.async { completion(.success((text, "Apple Intelligence"))) }
                    return
                } catch {
                    lastError = error
                }
            }

            for candidate in wellKnownLoopbackOpenAIEndpoints {
                if probeLoopbackOpenAIModelSync(baseURL: candidate, timeout: 0.4) != nil {
                    do {
                        let (text, model) = try runLoopbackOpenAIChat(
                            baseURL: candidate,
                            prompt: prompt,
                            instructions: instructions,
                            timeout: min(timeoutSeconds, 12)
                        )
                        DispatchQueue.main.async { completion(.success((text, "Local API (\(model))"))) }
                        return
                    } catch {
                        lastError = error
                    }
                }
            }

            DispatchQueue.main.async { completion(.failure(lastError)) }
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

    private static func runOllamaChat(
        model: String,
        prompt: String,
        instructions: String,
        timeout: TimeInterval
    ) throws -> String {
        guard let url = URL(string: "http://127.0.0.1:11434/api/chat") else {
            throw ClientError.engineUnavailable("Invalid local Ollama URL.")
        }
        let payload: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": instructions],
                ["role": "user", "content": prompt],
            ],
            "stream": false,
            "think": false,
            "keep_alive": "10m",
            "options": [
                "temperature": 0.1,
                "num_predict": 1024,
            ],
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
                  let message = root["message"] as? [String: Any],
                  let text = message["content"] as? String else {
                box.set(.failure(ClientError.generationFailed("Could not parse Ollama chat response.")))
                return
            }
            box.set(.success(text))
        }.resume()

        if sem.wait(timeout: .now() + timeout + 4) == .timedOut {
            throw ClientError.generationFailed("Ollama timed out.")
        }
        switch box.get() {
        case .success(let text): return text
        case .failure(let err): throw err
        case nil: throw ClientError.generationFailed("Empty Ollama response.")
        }
    }

    private static func runLoopbackOpenAIChat(
        baseURL: URL,
        prompt: String,
        instructions: String,
        timeout: TimeInterval
    ) throws -> (String, String) {
        guard let chatURL = openAIChatEndpoint(from: baseURL) else {
            throw ClientError.engineUnavailable("Invalid loopback OpenAI endpoint URL.")
        }
        let modelID = probeLoopbackOpenAIModelSync(baseURL: baseURL, timeout: 0.7) ?? "local-model"
        let payload: [String: Any] = [
            "model": modelID,
            "messages": [
                ["role": "system", "content": instructions],
                ["role": "user", "content": prompt],
            ],
            "temperature": 0.1,
            "max_tokens": 1024,
            "stream": false,
            "chat_template_kwargs": [
                "enable_thinking": false,
            ],
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        var req = URLRequest(url: chatURL, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = body

        let sem = DispatchSemaphore(value: 0)
        let box = LockedResultBox<Result<String, Error>>()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 2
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
                  let choices = root["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any],
                  let text = message["content"] as? String else {
                box.set(.failure(ClientError.generationFailed("Could not parse local OpenAI API response.")))
                return
            }
            box.set(.success(text))
        }.resume()

        if sem.wait(timeout: .now() + timeout + 3) == .timedOut {
            throw ClientError.generationFailed("Local OpenAI API timed out.")
        }
        switch box.get() {
        case .success(let text): return (text, modelID)
        case .failure(let err): throw err
        case nil: throw ClientError.generationFailed("Empty local OpenAI API response.")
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
