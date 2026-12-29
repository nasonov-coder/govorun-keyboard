import SpeechModels
import Foundation

/// An on-device speech model that the app can download.
struct LocalModel: Identifiable, Hashable {
    enum Family: Hashable {
        case parakeetV3, parakeetUltra, parakeetRedux, nemotronMultilingual
    }

    let id: String
    let family: Family
    let title: String
    let detail: String
    let approxSize: String

    /// Reads audio as it comes; the others only transcribe finished clips.
    var isStreaming: Bool { family == .nemotronMultilingual }
}

enum LocalModelCatalog {
    static let all: [LocalModel] = [
        LocalModel(
            id: "parakeet-ultra", family: .parakeetUltra, title: "Parakeet Ultra",
            detail: String(localized: "25 европейских языков, включая русский. Самая точная из Parakeet."),
            approxSize: String(localized: "≈ 630 МБ")),
        LocalModel(
            id: "parakeet-v3", family: .parakeetV3, title: "Parakeet TDT v3",
            detail: String(localized: "25 европейских языков, включая русский. Базовая модель NVIDIA."),
            approxSize: String(localized: "≈ 480 МБ")),
        LocalModel(
            id: "parakeet-redux", family: .parakeetRedux, title: "Parakeet Redux",
            detail: String(localized: "Сжатая версия v3. Самая лёгкая — пробуйте её, если клавиатуре не хватает памяти."),
            approxSize: String(localized: "≈ 220 МБ")),
        LocalModel(
            id: "nemotron-multilingual", family: .nemotronMultilingual, title: "Nemotron Streaming Multilingual",
            detail: String(localized: "Потоковая модель NVIDIA, около 40 языков с автоопределением. Тяжёлая, в клавиатуре экспериментально."),
            approxSize: String(localized: "≈ 700 МБ")),
    ]

    static func model(id: String) -> LocalModel? { all.first { $0.id == id } }
}

enum LocalEngineError: LocalizedError {
    case noSharedContainer
    case notDownloaded(String)
    case notLoaded

    var errorDescription: String? {
        switch self {
        case .noSharedContainer: return String(localized: "Нет доступа к общей папке приложения (App Group или «Полный доступ»)")
        case .notDownloaded(let title): return String(localized: "Модель «\(title)» не скачана. Откройте Говорун → Модели")
        case .notLoaded: return String(localized: "Модель не загружена")
        }
    }
}

/// Loads and runs the on-device models through FluidAudio. One model is kept in memory at a time.
actor LocalEngine {
    static let shared = LocalEngine()

    /// How often the draft grows. 560 is available too, but loses punctuation on long recordings.
    private static let nemotronChunkMs = 1120

    private var loadedID: String?
    private var loadingID: String?
    private var loadingTask: Task<Void, Error>?
    private var parakeet: AsrManager?
    private var nemotron: StreamingNemotronMultilingualAsrManager?

    // MARK: - Files

    /// Folder of a downloaded model, or nil when it is not on disk.
    static func directory(for model: LocalModel, settings: DictationSettings) -> URL? {
        guard let base = AppGroup.modelsDirectory, let relative = settings.downloadedModels[model.id] else { return nil }
        let url = base.appendingPathComponent(relative, isDirectory: true)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Downloads a model into the App Group container (call from the app, not the keyboard).
    /// Returns the folder path relative to `AppGroup.modelsDirectory`, to be saved in settings.
    static func download(_ model: LocalModel, progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        guard let base = AppGroup.modelsDirectory else { throw LocalEngineError.noSharedContainer }
        let handler: ProgressHandler = { update in progress(update.fractionCompleted) }
        let folder: URL

        if let version = parakeetVersion(model.family) {
            // FluidAudio derives the repo folder from the parent of `to:`, so mirror its default layout.
            let name = AsrModels.defaultCacheDirectory(for: version).lastPathComponent
            folder = try await AsrModels.download(
                to: base.appendingPathComponent(name, isDirectory: true), version: version, progressHandler: handler)
        } else {
            // "auto" selects the full-vocabulary multilingual build, which covers Russian.
            folder = try await StreamingNemotronMultilingualAsrManager.downloadVariant(
                languageCode: "auto", chunkMs: nemotronChunkMs, to: base, progressHandler: handler)
        }

        let basePath = base.resolvingSymlinksInPath().path
        let folderPath = folder.resolvingSymlinksInPath().path
        guard folderPath.hasPrefix(basePath + "/") else { return folder.lastPathComponent }
        return String(folderPath.dropFirst(basePath.count + 1))
    }

    static func delete(_ model: LocalModel, settings: DictationSettings) {
        guard let url = directory(for: model, settings: settings) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private static func parakeetVersion(_ family: LocalModel.Family) -> AsrModelVersion? {
        switch family {
        case .parakeetV3: return .v3
        case .parakeetUltra: return .ultra
        case .parakeetRedux: return .redux
        case .nemotronMultilingual: return nil
        }
    }

    // MARK: - Loading

    /// Loads the model if it is not in memory yet. Safe to call while one is already loading.
    func prepare(_ model: LocalModel, directory: URL) async throws {
        if loadedID == model.id { return }
        if loadingID == model.id, let task = loadingTask {
            try await task.value
            return
        }
        let task = Task { try await self.load(model, directory: directory) }
        loadingID = model.id
        loadingTask = task
        defer {
            if loadingID == model.id {
                loadingID = nil
                loadingTask = nil
            }
        }
        try await task.value
    }

    private func load(_ model: LocalModel, directory: URL) async throws {
        unload()
        if let version = Self.parakeetVersion(model.family) {
            let models = try await AsrModels.load(from: directory, version: version)
            let manager = AsrManager(config: .default)
            try await manager.loadModels(models)
            parakeet = manager
        } else {
            let manager = StreamingNemotronMultilingualAsrManager()
            try await manager.loadModels(from: directory)
            nemotron = manager
        }
        loadedID = model.id
    }

    /// Frees the model, e.g. on a memory warning in the keyboard.
    func unload() {
        parakeet = nil
        nemotron = nil
        loadedID = nil
    }

    // MARK: - Live transcription (Nemotron)

    func beginStream(_ model: LocalModel, directory: URL, language: DictationLanguage) async throws {
        try await prepare(model, directory: directory)
        guard let nemotron else { throw LocalEngineError.notLoaded }
        await nemotron.reset()
        await nemotron.setLanguage(language.localeCode)
    }

    /// Adds 16 kHz mono samples and returns the text so far.
    func feedStream(_ samples: [Float]) async throws -> String {
        guard let nemotron else { throw LocalEngineError.notLoaded }
        _ = try await nemotron.process(samples: samples)
        return await nemotron.getPartialTranscript()
    }

    func endStream() async throws -> String {
        guard let nemotron else { throw LocalEngineError.notLoaded }
        _ = try await nemotron.process(samples: [Float](repeating: 0, count: PCM.sampleRate * 3 / 10))
        return try await nemotron.finish()
    }

    // MARK: - Transcription

    /// Transcribes 16 kHz mono samples in -1...1.
    func transcribe(
        samples: [Float], model: LocalModel, directory: URL, language: DictationLanguage
    ) async throws -> String {
        try await prepare(model, directory: directory)

        // Parakeet rejects clips under a second; a short silent tail also helps the last word.
        var audio = samples
        let minimum = PCM.sampleRate
        if audio.count < minimum { audio.append(contentsOf: [Float](repeating: 0, count: minimum - audio.count)) }
        audio.append(contentsOf: [Float](repeating: 0, count: PCM.sampleRate * 3 / 10))

        if let manager = nemotron {
            await manager.reset()
            await manager.setLanguage(language.localeCode)
            _ = try await manager.process(samples: audio)
            return try await manager.finish()
        }
        guard let manager = parakeet else { throw LocalEngineError.notLoaded }
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result: ASRResult
        switch language {
        case .ru: result = try await manager.transcribe(audio, decoderState: &state, language: .russian)
        case .en: result = try await manager.transcribe(audio, decoderState: &state, language: .english)
        case .auto: result = try await manager.transcribe(audio, decoderState: &state)
        }
        return result.text
    }
}
