import Foundation

/// One dictation: its audio, and its text once recognized.
struct HistoryEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var date = Date()
    var duration: TimeInterval = 0
    /// Nil until recognized; empty when there was no speech.
    var text: String?
    var error: String?
    /// The transcript before cleanup, and how the cleanup went.
    var rawText: String?
    var note: String?
    /// The recording has ended. When false, the keyboard is recording or was killed while doing so.
    var isClosed = false
    /// Worth trying again without being asked, e.g. after a lost connection.
    var retriesAutomatically = true
    /// Set while the app or the keyboard is recognizing this entry, so that the other one leaves it alone.
    var claimedAt: Date?
}

/// Recordings and their texts in the App Group, one pair of files per dictation. Audio is written as it
/// arrives, so it survives a lost connection and a killed keyboard.
enum HistoryStore {
    /// Recognized dictations to keep. Unrecognized ones stay until they are recognized or deleted.
    static let limit = 3

    private static var directory: URL? {
        guard let container = AppGroup.containerURL else { return nil }
        var url = container.appendingPathComponent("History", isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
        return url
    }

    private static func file(_ id: UUID, _ type: String) -> URL? {
        directory?.appendingPathComponent("\(id.uuidString).\(type)")
    }

    // MARK: - Reading

    /// Newest first.
    static func all() -> [HistoryEntry] {
        guard let directory,
            let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return [] }
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(HistoryEntry.self, from: Data(contentsOf: $0)) }
            .sorted { $0.date > $1.date }
    }

    static func entry(_ id: UUID) -> HistoryEntry? {
        guard let url = file(id, "json"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(HistoryEntry.self, from: data)
    }

    static func audio(_ id: UUID) -> Data {
        guard let url = file(id, "pcm") else { return Data() }
        return (try? Data(contentsOf: url)) ?? Data()
    }

    /// Whether the entry is waiting for recognition and nobody is working on it.
    static func isWaiting(_ entry: HistoryEntry) -> Bool {
        guard entry.text == nil else { return false }
        if let claimed = entry.claimedAt, Date().timeIntervalSince(claimed) < 120 { return false }
        if entry.isClosed { return true }
        // Not closed: either being recorded right now or abandoned by a killed keyboard.
        guard let url = file(entry.id, "pcm"),
            let changed = try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        else { return true }
        return Date().timeIntervalSince(changed) > 15
    }

    // MARK: - Writing

    static func update(_ id: UUID, _ change: (inout HistoryEntry) -> Void) {
        guard var entry = entry(id) else { return }
        change(&entry)
        save(entry)
    }

    static func setText(_ text: String, raw: String? = nil, note: String? = nil, for id: UUID) {
        update(id) {
            $0.text = text
            $0.rawText = raw
            $0.note = note
            $0.error = nil
            $0.isClosed = true
            $0.claimedAt = nil
        }
        for old in all().filter({ $0.text != nil }).dropFirst(limit) { delete(old.id) }
    }

    static func setFailure(_ error: String, retry: Bool, for id: UUID) {
        update(id) {
            $0.error = error
            $0.retriesAutomatically = retry
            $0.isClosed = true
            $0.claimedAt = nil
        }
    }

    static func delete(_ id: UUID) {
        for type in ["json", "pcm"] {
            if let url = file(id, type) { try? FileManager.default.removeItem(at: url) }
        }
    }

    private static func save(_ entry: HistoryEntry) {
        guard let url = file(entry.id, "json"), let data = try? JSONEncoder().encode(entry) else { return }
        try? data.write(to: url, options: .atomic)
    }

    // MARK: - Recording

    /// The audio file of a dictation in progress.
    final class Recording {
        let id: UUID
        private let handle: FileHandle
        private var byteCount = 0

        fileprivate init?(_ entry: HistoryEntry) {
            guard let url = HistoryStore.file(entry.id, "pcm"),
                FileManager.default.createFile(atPath: url.path, contents: nil),
                let handle = try? FileHandle(forWritingTo: url)
            else { return nil }
            id = entry.id
            self.handle = handle
            HistoryStore.save(entry)
        }

        func append(_ pcm16: Data) {
            try? handle.write(contentsOf: pcm16)
            byteCount += pcm16.count
        }

        func close() {
            try? handle.close()
            let duration = Double(byteCount / 2) / Double(PCM.sampleRate)
            HistoryStore.update(id) {
                $0.duration = duration
                $0.isClosed = true
            }
        }
    }

    static func startRecording() -> Recording? { Recording(HistoryEntry()) }

    // MARK: - Recovery

    /// Recognizes recordings that are still waiting, oldest first. Results go to the history only:
    /// by now the text field may belong to another conversation.
    /// Returns how many texts were recovered.
    static func recover(settings: DictationSettings) async -> Int {
        guard DictationPipeline.preflight(settings) == nil else { return 0 }
        var recovered = 0
        for listed in all().reversed() {
            // Read it again: the app or the keyboard may have taken it since the list was made.
            guard let entry = entry(listed.id), entry.retriesAutomatically, isWaiting(entry) else { continue }
            switch await recognize(entry.id, settings: settings) {
            case .done: recovered += 1
            case .failed(let isTransient): if isTransient { return recovered }
            }
        }
        return recovered
    }

    enum Outcome { case done, failed(isTransient: Bool) }

    static func recognize(_ id: UUID, settings: DictationSettings) async -> Outcome {
        update(id) { $0.claimedAt = Date() }
        let audio = audio(id)
        guard PCM.duration(ofInt16: audio) >= 0.3 else {
            delete(id)
            return .failed(isTransient: false)
        }
        do {
            let raw = try await DictationPipeline.transcript(pcm16: audio, live: nil, settings: settings)
            let result = try await DictationPipeline.cleanUp(raw.text, settings: settings)
            update(id) { $0.duration = PCM.duration(ofInt16: audio) }
            setText(
                result.text, raw: raw.text, note: result.warning ?? DictationPipeline.cleanupNote(settings), for: id)
            return .done
        } catch {
            let isTransient = RemoteError.isTransient(error)
            setFailure(error.localizedDescription, retry: isTransient, for: id)
            return .failed(isTransient: isTransient)
        }
    }
}
