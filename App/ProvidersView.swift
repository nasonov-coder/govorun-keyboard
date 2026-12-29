import SwiftUI

struct ProvidersView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            Section {
                ForEach($model.settings.providers) { $provider in
                    NavigationLink {
                        ProviderEditor(provider: $provider)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(provider.name.isEmpty ? String(localized: "Без названия") : provider.name)
                            Text(provider.baseURL).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { model.removeProviders(at: $0) }
            } footer: {
                Text(
                    "Подходит любой сервис с OpenAI-совместимым API: OpenAI, OpenRouter, Groq, свой сервер. Смахните строку влево, чтобы удалить."
                )
            }
        }
        .navigationTitle("Провайдеры")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("OpenAI") { model.addProvider(.openAI) }
                    Button("OpenRouter") { model.addProvider(.openRouter) }
                    Button("Groq") { model.addProvider(.groq) }
                    Button("Свой сервер") { model.addProvider(.custom) }
                } label: {
                    Label("Добавить", systemImage: "plus")
                }
            }
        }
    }
}

struct ProviderEditor: View {
    @Binding var provider: Provider
    @State private var apiKey = ""
    @State private var keyLoaded = false
    @State private var isKeySaved = true

    var body: some View {
        Form {
            Section("Сервис") {
                TextField("Название", text: $provider.name)
                TextField("Базовый адрес", text: $provider.baseURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Picker("Формат распознавания", selection: $provider.api) {
                    ForEach(TranscriptionAPI.allCases) { Text($0.title).tag($0) }
                }
            }

            Section {
                if provider.keyPlacement != .none {
                    SecureField("API-ключ", text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Picker("Как передавать ключ", selection: $provider.keyPlacement) {
                    ForEach(KeyPlacement.allCases) { Text($0.title).tag($0) }
                }
                if !provider.keyPlacement.defaultName.isEmpty {
                    LabeledContent(
                        provider.keyPlacement == .header
                            ? String(localized: "Имя заголовка") : String(localized: "Имя параметра")
                    ) {
                        TextField(provider.keyPlacement.defaultName, text: $provider.keyName)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
                if !isKeySaved {
                    Label("Связка ключей не приняла ключ. Он не сохранён.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Ключ")
            } footer: {
                switch provider.keyPlacement {
                case .bearer: Text("Ключ хранится в связке ключей, общей для приложения и клавиатуры.")
                case .header: Text("Ключ уходит в этом заголовке как есть, без «Bearer». Он хранится в связке ключей.")
                case .query: Text("Ключ добавляется к адресу каждого запроса. Он хранится в связке ключей.")
                case .none: Text("Для серверов, которым ключ не нужен.")
                }
            }

            Section {
                ModelRow(provider: $provider, role: .transcription)
                ModelRow(provider: $provider, role: .live)
                ModelRow(provider: $provider, role: .chat)
            } header: {
                Text("Модели")
            } footer: {
                Text(
                    "Живое распознавание работает через Realtime API. Базовый адрес указывается вместе с версией, например https://api.openai.com/v1."
                )
            }
        }
        .navigationTitle(provider.name.isEmpty ? String(localized: "Провайдер") : provider.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !keyLoaded else { return }
            apiKey = SecretStore.apiKey(for: provider.id) ?? ""
            keyLoaded = true
        }
        .onChange(of: apiKey) { _, newValue in
            if keyLoaded { isKeySaved = SecretStore.setAPIKey(newValue, for: provider.id) }
        }
        .onChange(of: provider.keyPlacement) { old, new in
            if provider.keyName.isEmpty || provider.keyName == old.defaultName { provider.keyName = new.defaultName }
        }
    }
}
