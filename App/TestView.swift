import AVFoundation
import SwiftUI

/// Runs the same pipeline as the keyboard, inside the app: a quick way to check a key,
/// a model or the cleanup prompt without the keyboard's memory limits in the way.
struct TestView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var recorder = AppRecorder()
    @State private var output = ""
    @State private var status = ""
    @State private var isBusy = false
    @State private var scratch = ""
    @State private var live: LiveSession?

    var body: some View {
        Form {
            Section {
                Button(action: toggle) {
                    Label(
                        recorder.isRecording ? String(localized: "Остановить и распознать") : String(localized: "Записать в приложении"),
                        systemImage: recorder.isRecording ? "stop.circle.fill" : "mic.circle.fill")
                }
                .disabled(isBusy)
                if isBusy { ProgressView() }
                if !status.isEmpty { Text(status).font(.footnote).foregroundStyle(.secondary) }
                if !output.isEmpty { Text(output).textSelection(.enabled) }
            } header: {
                Text("Движок")
            } footer: {
                Text("Проверяет выбранный движок и клинап без клавиатуры.")
            }

            Section {
                TextField("Переключитесь на Говорун и диктуйте сюда", text: $scratch, axis: .vertical)
                    .lineLimit(3...10)
                if !scratch.isEmpty {
                    Button("Очистить") { scratch = "" }
                }
            } header: {
                Text("Клавиатура")
            } footer: {
                Text("Удерживайте глобус на системной клавиатуре и выберите Говорун.")
            }
        }
        .navigationTitle("Проверка")
    }

    private func toggle() {
        if recorder.isRecording {
            run(recorder.stop())
            return
        }
        guard model.micGranted else {
            status = String(localized: "Сначала разрешите микрофон в разделе «Установка».")
            return
        }
        if let problem = DictationPipeline.preflight(model.settings) {
            status = problem
            return
        }
        let session = DictationPipeline.makeLiveSession(model.settings)
        do {
            try recorder.start { session?.append($0) }
            session?.onText = { output = $0 }
            live = session
            output = ""
            status = String(localized: "Говорите…")
        } catch {
            session?.cancel()
            status = String(localized: "Не удалось начать запись: \(error.localizedDescription)")
        }
    }

    private func run(_ pcm: Data) {
        isBusy = true
        status = String(localized: "Распознаю…")
        let settings = model.settings
        let session = live
        live = nil
        let started = Date()
        Task {
            do {
                var result = try await DictationPipeline.transcript(pcm16: pcm, live: session, settings: settings)
                output = result.text
                let warning = result.warning
                result = try await DictationPipeline.cleanUp(result.text, settings: settings)
                output = result.text.isEmpty ? String(localized: "(пусто)") : result.text
                let seconds = String(format: "%.1f", Date().timeIntervalSince(started))
                status = String(localized: "Готово за \(seconds) с.")
                if let warning = result.warning ?? warning { status += " " + warning }
            } catch {
                status = String(localized: "Ошибка: \(error.localizedDescription)")
            }
            isBusy = false
        }
    }
}

/// Records 16 kHz mono PCM with the app's own audio session (the keyboard uses WebAudioCapture instead).
@MainActor
final class AppRecorder: ObservableObject {
    @Published private(set) var isRecording = false

    private var engine: AVAudioEngine?
    private var pcm = Data()

    func start(onAudio: @escaping (Data) -> Void) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)

        let engine = AVAudioEngine()
        let source = engine.inputNode.outputFormat(forBus: 0)
        guard source.sampleRate > 0,
            let target = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: Double(PCM.sampleRate), channels: 1, interleaved: true),
            let converter = AVAudioConverter(from: source, to: target)
        else { throw RemoteError(message: String(localized: "Микрофон занят или недоступен")) }

        pcm = Data()
        engine.inputNode.installTap(onBus: 0, bufferSize: 4_096, format: source) { @Sendable buffer, _ in
            guard let data = Self.convert(buffer, with: converter, to: target) else { return }
            Task { @MainActor [weak self] in
                guard let self, self.isRecording else { return }
                self.pcm.append(data)
                onAudio(data)
            }
        }
        try engine.start()
        self.engine = engine
        isRecording = true
    }

    /// Stops and returns the whole recording as Int16 PCM.
    func stop() -> Data {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return pcm
    }

    nonisolated private static func convert(
        _ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter, to format: AVAudioFormat
    ) -> Data? {
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var isConsumed = false
        converter.convert(to: output, error: nil) { _, status in
            status.pointee = isConsumed ? .noDataNow : .haveData
            defer { isConsumed = true }
            return isConsumed ? nil : buffer
        }
        guard output.frameLength > 0, let samples = output.int16ChannelData else { return nil }
        return Data(bytes: samples[0], count: Int(output.frameLength) * 2)
    }
}
