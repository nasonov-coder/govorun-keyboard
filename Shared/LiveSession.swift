import AVFoundation
import Foundation
import Speech

/// A recognizer that receives audio while the user speaks and reports the text so far.
@MainActor
protocol LiveSession: AnyObject {
    /// The whole draft each time, not an increment. Later drafts may correct earlier words.
    var onText: ((String) -> Void)? { get set }
    /// Adds 16 kHz mono Int16 PCM.
    func append(_ pcm16: Data)
    /// Ends the audio and returns the final transcript. `audio` is the complete recording.
    func finish(_ audio: Data) async throws -> String
    func cancel()
}

// MARK: - OpenAI Realtime

/// Live transcription over the Realtime WebSocket (`gpt-live-transcribe`).
@MainActor
final class RealtimeSession: LiveSession {
    var onText: ((String) -> Void)?

    private let socket: URLSessionWebSocketTask
    private let model: String
    private let language: DictationLanguage
    private var resampler = Upsampler()
    /// 24 kHz audio not sent yet: collected into ~100 ms messages, or held until the session is ready.
    private var outgoing = Data()
    private var isReady = false
    private var isFinishing = false
    private var didCommit = false
    private var itemOrder: [String] = []
    private var itemText: [String: String] = [:]
    private var outcome: Result<String, Error>?
    private var waiter: CheckedContinuation<String, Error>?

    init(provider: Provider, apiKey: String, language: DictationLanguage) throws {
        var request = try OpenAICompatible.makeRequest(
            provider: provider, path: "realtime?intent=transcription", apiKey: apiKey)
        request.httpMethod = "GET"
        guard var parts = request.url.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) }) else {
            throw RemoteError(message: String(localized: "Неверный адрес провайдера «\(provider.name)»"))
        }
        parts.scheme = parts.scheme == "http" ? "ws" : "wss"
        request.url = parts.url
        self.model = provider.liveModel
        self.language = language
        socket = URLSession.shared.webSocketTask(with: request)
        socket.resume()
        receive()
    }

    func append(_ pcm16: Data) {
        guard outcome == nil else { return }
        outgoing.append(resampler.process(pcm16))
        flush(all: false)
    }

    func finish(_ audio: Data) async throws -> String {
        isFinishing = true
        flush(all: true)
        let timeout = Task { [weak self] in
            try await Task.sleep(for: .seconds(12))
            self?.complete(.failure(RemoteError(message: String(localized: "Живое распознавание не ответило вовремя"))))
        }
        defer { timeout.cancel() }
        if let outcome { return try outcome.get() }
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }

    func cancel() { complete(.failure(CancellationError())) }

    private func complete(_ result: Result<String, Error>) {
        guard outcome == nil else { return }
        outcome = result
        onText = nil
        outgoing.removeAll()
        socket.cancel(with: .normalClosure, reason: nil)
        waiter?.resume(with: result)
        waiter = nil
    }

    private func flush(all: Bool) {
        guard isReady, !didCommit else { return }
        let messageSize = 4_800  // 100 ms at 24 kHz
        while outgoing.count >= messageSize || (all && !outgoing.isEmpty) {
            let chunk = Data(outgoing.prefix(messageSize))
            outgoing = Data(outgoing.dropFirst(messageSize))
            send(["type": "input_audio_buffer.append", "audio": chunk.base64EncodedString()])
        }
        if all {
            didCommit = true
            send(["type": "input_audio_buffer.commit"])
        }
    }

    private func send(_ event: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: event) else { return }
        // The completion-handler form keeps messages in order.
        socket.send(.string(String(decoding: data, as: UTF8.self))) { [weak self] error in
            if let error { Task { @MainActor in self?.complete(.failure(error)) } }
        }
    }

    private func receive() {
        Task { [weak self, socket] in
            do {
                while true {
                    let message = try await socket.receive()
                    guard let self, self.outcome == nil else { return }
                    if case .string(let text) = message { self.handle(text) }
                }
            } catch {
                self?.complete(.failure(error))
            }
        }
    }

    private func handle(_ text: String) {
        guard let event = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
            let type = event["type"] as? String
        else { return }
        let item = event["item_id"] as? String ?? ""

        switch type {
        case "session.created":
            let input: [String: Any] = [
                "format": ["type": "audio/pcm", "rate": 24_000],
                "transcription": ["model": model, "languages": language.isoCodes, "delay": "low"],
                "turn_detection": NSNull(),
            ]
            send(["type": "session.update", "session": ["type": "transcription", "audio": ["input": input]]])
        case "session.updated":
            guard !isReady else { return }
            isReady = true
            flush(all: isFinishing)
        case "conversation.item.input_audio_transcription.delta":
            if itemText[item] == nil { itemOrder.append(item) }
            itemText[item, default: ""] += event["delta"] as? String ?? ""
            onText?(fullText)
        case "conversation.item.input_audio_transcription.completed":
            if itemText[item] == nil { itemOrder.append(item) }
            itemText[item] = event["transcript"] as? String ?? itemText[item]
            // One dictation is one committed turn, so its transcript is the last thing to wait for.
            if didCommit { complete(.success(fullText)) } else { onText?(fullText) }
        case "error", "conversation.item.input_audio_transcription.failed":
            let message = (event["error"] as? [String: Any])?["message"] as? String
            complete(.failure(RemoteError(message: message ?? String(localized: "Ошибка живого распознавания"))))
        default:
            break
        }
    }

    private var fullText: String { itemOrder.compactMap { itemText[$0] }.joined(separator: " ") }
}

/// Streaming 16 kHz → 24 kHz conversion (three samples out for every two in).
struct Upsampler {
    private var carry: [Int16] = []

    mutating func process(_ pcm16: Data) -> Data {
        var input = carry
        input.reserveCapacity(carry.count + pcm16.count / 2)
        pcm16.withUnsafeBytes { raw in
            for index in 0..<(pcm16.count / 2) {
                input.append(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: index * 2, as: Int16.self)))
            }
        }
        var output: [Int16] = []
        output.reserveCapacity(input.count * 3 / 2 + 3)
        var index = 0
        while index + 2 < input.count {
            let (a, b, c) = (Int32(input[index]), Int32(input[index + 1]), Int32(input[index + 2]))
            output.append(Int16(a))
            output.append(Int16(a + (b - a) * 2 / 3))
            output.append(Int16(b + (c - b) / 3))
            index += 2
        }
        carry = Array(input[index...])
        return output.withUnsafeBufferPointer { Data(buffer: $0) }
    }
}

// MARK: - Apple

/// The recognizer behind the system dictation. It runs outside this process, which suits
/// the keyboard's memory limit, and refines its own draft while the user speaks.
@MainActor
final class AppleSession: LiveSession {
    var onText: ((String) -> Void)?

    private static let captureFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: Double(PCM.sampleRate), channels: 1, interleaved: true)!

    private let input: AsyncStream<Data>.Continuation
    private var worker: Task<String, Error>?

    init(language: DictationLanguage) {
        let (stream, continuation) = AsyncStream<Data>.makeStream()
        input = continuation
        worker = Task { [weak self] in
            try await Self.recognize(stream, language: language) { text in self?.onText?(text) }
        }
    }

    func append(_ pcm16: Data) { input.yield(pcm16) }

    func finish(_ audio: Data) async throws -> String {
        input.finish()
        return try await worker?.value ?? ""
    }

    func cancel() {
        onText = nil
        worker?.cancel()
        input.finish()
    }

    static func transcriber(_ language: DictationLanguage) async throws -> DictationTranscriber {
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: language.appleLocale) else {
            throw RemoteError(message: String(localized: "Движок Apple не поддерживает этот язык на этом устройстве"))
        }
        return DictationTranscriber(locale: locale, preset: .progressiveLongDictation)
    }

    static func isInstalled(_ language: DictationLanguage) async -> Bool {
        guard let module = try? await transcriber(language) else { return false }
        return await AssetInventory.status(forModules: [module]) == .installed
    }

    /// Downloads the language for the system recognizer. Call from the app.
    static func install(_ language: DictationLanguage) async throws {
        let module = try await transcriber(language)
        try await AssetInventory.assetInstallationRequest(supporting: [module])?.downloadAndInstall()
    }

    private static func recognize(
        _ audio: AsyncStream<Data>, language: DictationLanguage, onText: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        let module = try await transcriber(language)
        guard await AssetInventory.status(forModules: [module]) == .installed else {
            throw RemoteError(message: String(localized: "Язык для движка Apple не скачан. Откройте Говорун → Распознавание"))
        }
        guard
            let format = await SpeechAnalyzer.bestAvailableAudioFormat(
                compatibleWith: [module], considering: captureFormat)
        else { throw RemoteError(message: String(localized: "Движок Apple не принял формат звука")) }
        let converter = format == captureFormat ? nil : AVAudioConverter(from: captureFormat, to: format)
        let analyzer = SpeechAnalyzer(modules: [module])

        let reader = Task { @MainActor in
            var settled = ""
            var latest = ""
            for try await result in module.results {
                let text = String(result.text.characters)
                if result.isFinal {
                    settled += text
                    latest = settled
                } else {
                    latest = settled + text
                }
                onText(latest)
            }
            return latest
        }

        let (inputs, feed) = AsyncStream<AnalyzerInput>.makeStream()
        do {
            try await analyzer.start(inputSequence: inputs)
            for await chunk in audio {
                if let buffer = buffer(chunk, converter: converter, format: format) {
                    feed.yield(AnalyzerInput(buffer: buffer))
                }
            }
            feed.finish()
            try Task.checkCancellation()
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            return try await reader.value
        } catch {
            feed.finish()
            reader.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }

    private static func buffer(_ pcm16: Data, converter: AVAudioConverter?, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(pcm16.count / 2)
        guard frames > 0, let source = AVAudioPCMBuffer(pcmFormat: captureFormat, frameCapacity: frames),
            let samples = source.int16ChannelData
        else { return nil }
        source.frameLength = frames
        pcm16.withUnsafeBytes { raw in
            UnsafeMutableRawPointer(samples[0]).copyMemory(from: raw.baseAddress!, byteCount: Int(frames) * 2)
        }
        guard let converter else { return source }
        let capacity = AVAudioFrameCount(Double(frames) * format.sampleRate / captureFormat.sampleRate) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var isConsumed = false
        converter.convert(to: output, error: nil) { _, status in
            status.pointee = isConsumed ? .noDataNow : .haveData
            defer { isConsumed = true }
            return isConsumed ? nil : source
        }
        return output.frameLength > 0 ? output : nil
    }
}

// MARK: - Downloaded models

/// Live text from the FluidAudio models. Nemotron is a streaming model; Parakeet is not, so its
/// draft comes from re-reading the last few seconds, and the final text from the whole recording.
@MainActor
final class LocalLiveSession: LiveSession {
    var onText: ((String) -> Void)?

    /// Sessions share one engine: the next waits until the previous has stopped using it.
    private static var lastWorker: Task<Void, Never>?

    private let model: LocalModel
    private let directory: URL
    private let language: DictationLanguage
    private var pending = Data()
    private var isFinishing = false
    private var worker: Task<Void, Never>?
    private var failure: Error?
    private var streamedText: String?

    init(model: LocalModel, directory: URL, language: DictationLanguage) {
        self.model = model
        self.directory = directory
        self.language = language
        let previous = Self.lastWorker
        let worker = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            do {
                if self.model.isStreaming { try await self.runStreaming() } else { try await self.runWindowed() }
            } catch {
                self.failure = error
                self.pending.removeAll()
            }
        }
        self.worker = worker
        Self.lastWorker = worker
    }

    func append(_ pcm16: Data) {
        if failure == nil { pending.append(pcm16) }
    }

    func finish(_ audio: Data) async throws -> String {
        isFinishing = true
        await worker?.value
        try Task.checkCancellation()
        if let failure { throw failure }
        if let streamedText { return streamedText }
        return try await LocalEngine.shared.transcribe(
            samples: PCM.floats(fromInt16: audio), model: model, directory: directory, language: language)
    }

    func cancel() {
        onText = nil
        worker?.cancel()
    }

    private func runStreaming() async throws {
        try await LocalEngine.shared.beginStream(model, directory: directory, language: language)
        while true {
            try Task.checkCancellation()
            let last = isFinishing
            let chunk = pending
            pending = Data()
            if !chunk.isEmpty {
                let text = try await LocalEngine.shared.feedStream(PCM.floats(fromInt16: chunk))
                if !text.isEmpty { onText?(text) }
            }
            if last { break }
            if pending.isEmpty { try await Task.sleep(for: .milliseconds(150)) }
        }
        streamedText = try await LocalEngine.shared.endStream()
    }

    private func runWindowed() async throws {
        let second = PCM.sampleRate * 2  // bytes
        var settled = ""
        var readCount = 0
        try await LocalEngine.shared.prepare(model, directory: directory)
        while !isFinishing {
            try await Task.sleep(for: .milliseconds(250))
            guard !isFinishing, pending.count - readCount >= second / 2, pending.count >= second else { continue }

            // Keep the window short: past 12 s, settle everything up to a pause.
            if pending.count > 12 * second {
                let cut = PCM.quietestOffset(in: pending, from: 6 * second, to: pending.count - second)
                let text = try await read(Data(pending.prefix(cut)))
                settled = [settled, text].filter { !$0.isEmpty }.joined(separator: " ")
                pending = Data(pending.dropFirst(cut))
            }
            readCount = pending.count
            let text = try await read(pending)
            if !isFinishing { onText?([settled, text].filter { !$0.isEmpty }.joined(separator: " ")) }
        }
    }

    private func read(_ pcm16: Data) async throws -> String {
        try await LocalEngine.shared.transcribe(
            samples: PCM.floats(fromInt16: pcm16), model: model, directory: directory, language: language)
    }
}
