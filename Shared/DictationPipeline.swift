import Foundation

struct DictationResult {
    var text: String
    /// Non-fatal problem to show the user, e.g. cleanup failed and the raw transcript was used.
    var warning: String?
}

/// Speech → text → optional cleanup. Shared by the keyboard and the app's test screen.
enum DictationPipeline {
    /// A human-readable reason dictation cannot start with these settings, or nil when ready.
    static func preflight(_ settings: DictationSettings) -> String? {
        switch settings.engine {
        case .apple:
            break  // The language check is asynchronous; the session reports it.
        case .local:
            guard let model = LocalModelCatalog.model(id: settings.localModelID) else {
                return String(localized: "Выберите модель в Говоруне")
            }
            guard LocalEngine.directory(for: model, settings: settings) != nil else {
                return String(localized: "Модель не скачана")
            }
        case .cloud:
            guard let provider = settings.transcriptionProvider else { return String(localized: "Выберите провайдера в Говоруне") }
            guard provider.credential != nil else {
                return String(localized: "Нет API-ключа")
            }
            guard settings.maySend(.audio, to: provider) else { return audioNotAllowed }
        }
        return nil
    }

    /// Short enough for the keyboard's button.
    private static var audioNotAllowed: String { String(localized: "Разрешите отправку голоса в Говоруне") }

    /// Starts loading the local model in the background so it is ready when recording stops.
    static func warmUp(_ settings: DictationSettings) {
        guard settings.engine == .local, let model = LocalModelCatalog.model(id: settings.localModelID),
            let directory = LocalEngine.directory(for: model, settings: settings)
        else { return }
        Task.detached(priority: .userInitiated) {
            try? await LocalEngine.shared.prepare(model, directory: directory)
        }
    }

    /// A session that recognizes speech while it is being recorded, or nil when the engine
    /// or the settings call for transcribing the finished recording.
    @MainActor
    static func makeLiveSession(_ settings: DictationSettings) -> LiveSession? {
        guard settings.liveText else { return nil }
        switch settings.engine {
        case .apple:
            return AppleSession(language: settings.language)
        case .local:
            guard let model = LocalModelCatalog.model(id: settings.localModelID),
                let directory = LocalEngine.directory(for: model, settings: settings)
            else { return nil }
            return LocalLiveSession(model: model, directory: directory, language: settings.language)
        case .cloud:
            guard let provider = settings.transcriptionProvider, !provider.liveModel.isEmpty,
                settings.maySend(.audio, to: provider),
                let key = provider.credential
            else { return nil }
            return try? RealtimeSession(provider: provider, apiKey: key, language: settings.language)
        }
    }

    /// The transcript before cleanup: from the live session, or from the whole recording
    /// when there is no session or it failed.
    @MainActor
    static func transcript(
        pcm16: Data, live: LiveSession?, settings: DictationSettings
    ) async throws -> DictationResult {
        var warning: String?
        if let live {
            do {
                let text = try await live.finish(pcm16).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { return DictationResult(text: text) }
            } catch {
                try Task.checkCancellation()
                warning = String(localized: "Живое распознавание не сработало: \(error.localizedDescription)")
            }
        }
        let text = try await transcribe(pcm16: pcm16, settings: settings)
        return DictationResult(text: text.trimmingCharacters(in: .whitespacesAndNewlines), warning: warning)
    }

    /// What happened to the text after recognition, for the history.
    static func cleanupNote(_ settings: DictationSettings) -> String {
        guard settings.cleanupEnabled else { return String(localized: "Клинап выключен") }
        return String(localized: "Клинап: \(settings.cleanupProvider?.chatModel ?? "")")
    }

    /// Runs the cleanup model over a transcript when it is turned on. `field` is the text around the
    /// dictation; only the parts allowed in the settings are sent.
    static func cleanUp(
        _ raw: String, settings: DictationSettings, field: FieldContext = FieldContext()
    ) async throws -> DictationResult {
        guard settings.cleanupEnabled, !raw.isEmpty else { return DictationResult(text: raw) }

        guard let provider = settings.cleanupProvider, let key = provider.credential else {
            return DictationResult(text: raw, warning: String(localized: "Клинап пропущен: нет провайдера с ключом"))
        }
        guard settings.maySend(.text, to: provider) else {
            return DictationResult(
                text: raw, warning: String(localized: "Клинап пропущен: разрешите отправку текста в разделе «Клинап»"))
        }
        do {
            let context = field.allowed(by: settings)
            let reply = try await OpenAICompatible.chat(
                system: context.isEmpty
                    ? settings.cleanupPrompt : settings.cleanupPrompt + "\n\n" + FieldContext.instruction(for: raw),
                user: context.isEmpty ? raw : context.message(for: raw), provider: provider, apiKey: key)
            let cleaned =
                context.isEmpty
                ? reply.trimmingCharacters(in: .whitespacesAndNewlines) : context.strip(reply, dictation: raw)
            return DictationResult(text: cleaned.isEmpty ? raw : cleaned)
        } catch {
            if Task.isCancelled { throw error }
            // Never lose the dictation because the cleanup call failed.
            return DictationResult(text: raw, warning: String(localized: "Клинап не сработал: \(error.localizedDescription)"))
        }
    }

    private static func transcribe(pcm16: Data, settings: DictationSettings) async throws -> String {
        switch settings.engine {
        case .apple:
            let session = await AppleSession(language: settings.language)
            await session.append(pcm16)
            return try await session.finish(pcm16)

        case .local:
            guard let model = LocalModelCatalog.model(id: settings.localModelID) else {
                throw RemoteError(message: String(localized: "Локальная модель не выбрана"))
            }
            guard let directory = LocalEngine.directory(for: model, settings: settings) else {
                throw LocalEngineError.notDownloaded(model.title)
            }
            return try await LocalEngine.shared.transcribe(
                samples: PCM.floats(fromInt16: pcm16), model: model, directory: directory,
                language: settings.language)

        case .cloud:
            guard let provider = settings.transcriptionProvider else {
                throw RemoteError(message: String(localized: "Провайдер не выбран"))
            }
            guard let key = provider.credential else {
                throw RemoteError(message: String(localized: "Нет API-ключа для «\(provider.name)»"))
            }
            guard settings.maySend(.audio, to: provider) else { throw RemoteError(message: audioNotAllowed) }
            return try await OpenAICompatible.transcribe(
                pcm16: pcm16, provider: provider, apiKey: key, language: settings.language)
        }
    }
}
