import SwiftUI

struct CleanupView: View {
    @EnvironmentObject private var model: AppModel
    @State private var sample = String(localized: "ну короче мы завтра едем на море ура возьми купальник и крем")
    @State private var output = ""
    @State private var problem: String?
    @State private var isTrying = false

    var body: some View {
        Form {
            Section {
                Toggle("Чистить текст после распознавания", isOn: $model.settings.cleanupEnabled)
            } footer: {
                Text(
                    "Распознанный текст отправляется чат-модели провайдера: она правит пунктуацию и убирает оговорки. Добавляет секунду-две и работает только с сетью. Если клинап не сработал, вставится исходный текст."
                )
            }

            Section("Провайдер") {
                Picker("Провайдер", selection: $model.settings.cleanupProviderID) {
                    Text("Тот же, что для распознавания").tag(UUID?.none)
                    ForEach(model.settings.providers) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                if let provider = model.settings.cleanupProvider {
                    ModelRow(provider: model.binding(for: provider), role: .chat, title: String(localized: "Модель"))
                    if provider.credential == nil {
                        Label("У этого провайдера нет API-ключа.", systemImage: "key.slash")
                            .foregroundStyle(.orange)
                    }
                } else {
                    Text("Провайдер не выбран.").foregroundStyle(.secondary)
                }
            }

            if let provider = model.settings.cleanupProvider {
                PermissionSection(data: .text, provider: provider)
            }

            Section {
                Toggle("Текст до курсора", isOn: $model.settings.cleanupSendsBefore)
                Toggle("Текст после курсора", isOn: $model.settings.cleanupSendsAfter)
                Toggle("Выделенный текст", isOn: $model.settings.cleanupSendsSelection)
            } header: {
                Text("Что ещё передавать модели")
            } footer: {
                Text("С этим текстом модель точнее пишет имена и встраивает диктовку в предложение. Он отправляется провайдеру клинапа вместе с диктовкой. Если текст выделен, диктовка встаёт вместо него.")
            }

            Section {
                // Grows with the text, so the user's own rules at the end stay visible.
                TextField("Инструкция для модели", text: $model.settings.cleanupPrompt, axis: .vertical)
                Button("Вернуть стандартную инструкцию") {
                    model.settings.cleanupPrompt = DictationSettings.defaultCleanupPrompt
                }
            } header: {
                Text("Инструкция для модели")
            }

            Section {
                TextField("Текст для проверки", text: $sample, axis: .vertical)
                Button("Проверить инструкцию") { tryPrompt() }
                    .disabled(isTrying || sample.isEmpty)
                if isTrying { ProgressView() }
                if !output.isEmpty { Text(output).textSelection(.enabled) }
                if let problem { Text(problem).font(.footnote).foregroundStyle(.red) }
            } header: {
                Text("Проверка")
            } footer: {
                Text("Отправляет этот текст модели с вашей инструкцией, как после диктовки. Работает и при выключенном клинапе.")
            }
        }
        .navigationTitle("Клинап")
    }

    private func tryPrompt() {
        var settings = model.settings
        settings.cleanupEnabled = true
        isTrying = true
        output = ""
        problem = nil
        Task {
            do {
                let result = try await DictationPipeline.cleanUp(sample, settings: settings)
                problem = result.warning
                if result.warning == nil { output = result.text }
            } catch { problem = error.localizedDescription }
            isTrying = false
        }
    }
}
