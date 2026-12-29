import SwiftUI

/// What a provider's model is used for.
enum ModelRole {
    case transcription, live, chat

    var title: String {
        switch self {
        case .transcription: return String(localized: "Модель распознавания")
        case .live: return String(localized: "Модель живого распознавания")
        case .chat: return String(localized: "Модель для клинапа")
        }
    }

    var keyPath: WritableKeyPath<Provider, String> {
        switch self {
        case .transcription: return \.transcriptionModel
        case .live: return \.liveModel
        case .chat: return \.chatModel
        }
    }

    /// Tried first: quick, inexpensive models that suit dictation (December 2026).
    func suggestions(for provider: Provider) -> [String] {
        let host = URL(string: provider.baseURL)?.host ?? ""
        switch (self, host) {
        case (.transcription, "api.openai.com"): return ["gpt-transcribe"]
        case (.live, "api.openai.com"): return ["gpt-live-transcribe"]
        case (.chat, "api.openai.com"): return ["gpt-6-luna"]
        case (.transcription, "openrouter.ai"): return ["openai/gpt-transcribe", "openai/whisper-large-v3-turbo"]
        case (.chat, "openrouter.ai"):
            return ["openai/gpt-6-luna", "anthropic/claude-haiku-5.5", "google/gemini-3.5-flash-lite"]
        case (.transcription, "api.groq.com"): return ["whisper-large-v3-turbo", "whisper-large-v3"]
        case (.chat, "api.groq.com"): return ["openai/gpt-oss-120b", "openai/gpt-oss-20b"]
        default: return []
        }
    }

    func accepts(_ model: RemoteModel) -> Bool {
        let id = model.id.lowercased()
        func has(_ words: [String]) -> Bool { words.contains { id.contains($0) } }
        // Batch variants answer hours later.
        if id.hasSuffix(":batch") { return false }
        let isLive = id.contains("live-transcribe")
        let isSpeech =
            model.outputs.map { $0.contains("transcription") } ?? has(["transcribe", "whisper", "-asr", "-stt"])
        switch self {
        case .live: return isLive
        case .transcription: return isSpeech && !isLive && !has(["realtime"])
        case .chat:
            if let outputs = model.outputs { return outputs == ["text"] }
            return !isSpeech
                && !has([
                    "tts", "audio", "realtime", "live", "image", "embedding", "moderation", "sora", "dall-e", "guard",
                    "orpheus", "davinci", "babbage",
                ])
        }
    }
}

/// A row that shows the chosen model and opens the list.
struct ModelRow: View {
    @Binding var provider: Provider
    let role: ModelRole
    var title: String?

    var body: some View {
        NavigationLink {
            ModelPicker(provider: $provider, role: role)
        } label: {
            let id = provider[keyPath: role.keyPath]
            LabeledContent(title ?? role.title, value: id.isEmpty ? String(localized: "не задана") : id)
        }
    }
}

/// Chooses a model from the provider's own list, or by typing its name.
struct ModelPicker: View {
    @Binding var provider: Provider
    let role: ModelRole
    @State private var models: [String] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var search = ""

    private var selection: Binding<String> {
        Binding(get: { provider[keyPath: role.keyPath] }, set: { provider[keyPath: role.keyPath] = $0 })
    }

    var body: some View {
        let suggestions = role.suggestions(for: provider).filter(matches)
        let others = models.filter { !role.suggestions(for: provider).contains($0) && matches($0) }
        List {
            Section {
                TextField("Название модели", text: selection)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Вписать вручную")
            } footer: {
                if role == .live { Text("Оставьте поле пустым, если сервис не умеет распознавать вживую.") }
            }
            if !suggestions.isEmpty {
                Section("Подходят для диктовки") { ForEach(suggestions, id: \.self, content: row) }
            }
            Section {
                ForEach(others, id: \.self, content: row)
                if isLoading { ProgressView() }
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                if !isLoading, error == nil, others.isEmpty { Text("Других моделей нет").foregroundStyle(.secondary) }
            } header: {
                Text("Все модели сервиса")
            }
        }
        .searchable(text: $search, prompt: Text("Поиск"))
        .navigationTitle(role.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func matches(_ id: String) -> Bool { search.isEmpty || id.localizedCaseInsensitiveContains(search) }

    private func row(_ id: String) -> some View {
        Button {
            selection.wrappedValue = id
        } label: {
            HStack {
                Text(id).foregroundStyle(Color.primary)
                Spacer()
                if selection.wrappedValue == id { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
        }
        .accessibilityAddTraits(selection.wrappedValue == id ? .isSelected : [])
    }

    private func load() async {
        guard let key = provider.credential else {
            error = String(localized: "Чтобы загрузить список, добавьте API-ключ.")
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let all = try await OpenAICompatible.models(provider: provider, apiKey: key)
            models = all.filter(role.accepts).map(\.id).sorted()
            error = nil
        } catch is CancellationError {
        } catch {
            if (error as? URLError)?.code != .cancelled { self.error = error.localizedDescription }
        }
    }
}
