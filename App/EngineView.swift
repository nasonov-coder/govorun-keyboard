import SwiftUI

struct EngineView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section {
                Picker("Движок", selection: $model.settings.engine) {
                    ForEach(EngineKind.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } footer: {
                switch model.settings.engine {
                case .apple: Text("Распознаёт сам iPhone, как системная диктовка. Ключ не нужен.")
                case .local: Text("Звук не покидает телефон. Модель загружается в память клавиатуры при первой диктовке.")
                case .cloud: Text("Звук отправляется выбранному провайдеру по вашему ключу.")
                }
            }

            if model.settings.engine == .apple {
                AppleLanguageSection()
            } else if model.settings.engine == .local {
                Section("Модель") {
                    if model.downloadedModels.isEmpty {
                        Text("Нет скачанных моделей. Откройте раздел «Локальные модели».")
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("Модель", selection: $model.settings.localModelID) {
                            ForEach(model.downloadedModels) { Text($0.title).tag($0.id) }
                        }
                    }
                }
            } else {
                Section("Провайдер") {
                    Picker("Провайдер", selection: $model.settings.providerID) {
                        Text("Не выбран").tag(UUID?.none)
                        ForEach(model.settings.providers) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                    if let provider = model.settings.transcriptionProvider {
                        let binding = model.binding(for: provider)
                        ModelRow(provider: binding, role: .transcription)
                        if model.settings.liveText { ModelRow(provider: binding, role: .live) }
                        if provider.credential == nil {
                            Label("Нет API-ключа. Добавьте его в разделе «Провайдеры».", systemImage: "key.slash")
                                .foregroundStyle(.orange)
                        }
                    }
                }
                if let provider = model.settings.transcriptionProvider {
                    PermissionSection(data: .audio, provider: provider)
                }
            }

            Section("Язык") {
                Picker("Язык диктовки", selection: $model.settings.language) {
                    ForEach(DictationLanguage.allCases) { Text($0.title).tag($0) }
                }
            }

            Section {
                Toggle("Живой текст", isOn: $model.settings.liveText)
            } footer: {
                Text("Черновик появляется в поле, пока вы говорите, а после остановки заменяется чистовым текстом.")
            }

            Section("Вставка") {
                Toggle("Пробел перед текстом, когда нужен", isOn: $model.settings.smartSpacing)
                Toggle("Виброотклик", isOn: $model.settings.haptics)
            }
        }
        .navigationTitle("Распознавание")
        .onAppear {
            // Keep the selection pointing at a model that is actually on disk.
            let downloaded = model.downloadedModels
            if !downloaded.contains(where: { $0.id == model.settings.localModelID }) {
                model.settings.localModelID = downloaded.first?.id ?? ""
            }
        }
    }
}
