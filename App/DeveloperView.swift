import SwiftUI
import UIKit

/// The keyboard's sizes as an editable and shareable text.
struct DeveloperView: View {
    @EnvironmentObject private var model: AppModel
    @State private var scratch = ""

    private var problem: String? {
        do {
            _ = try KeyLayout(json: model.settings.layoutJSON)
            return nil
        } catch { return error.localizedDescription }
    }

    var body: some View {
        Form {
            Section {
                TextField(text: $model.settings.layoutJSON, axis: .vertical) {
                    Text(verbatim: "{ \"all\": { \"height\": 50 } }")
                }
                .lineLimit(1...14)
                .font(.system(.footnote, design: .monospaced))
                .keyboardType(.asciiCapable)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                } else if model.settings.layoutJSON.isEmpty {
                    Text("Сейчас стандартные размеры.").foregroundStyle(.secondary)
                } else {
                    Label("Размеры применены", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
            } header: {
                Text("Размеры клавиатуры")
            } footer: {
                Text("Размеры в JSON, в пунктах. Впишите только то, что хотите изменить. Пока в тексте ошибка, действуют стандартные размеры.")
            }

            Section {
                Button("Показать все размеры") {
                    model.settings.layoutJSON = ((try? KeyLayout(json: model.settings.layoutJSON)) ?? .standard).json
                }
                Button("Скопировать") { UIPasteboard.general.string = model.settings.layoutJSON }
                    .disabled(model.settings.layoutJSON.isEmpty)
                // The system's button pastes without asking for permission.
                PasteButton(payloadType: String.self) { texts in
                    Task { @MainActor in model.settings.layoutJSON = texts.first ?? "" }
                }
                Button("Вернуть стандартные размеры", role: .destructive) { model.settings.layoutJSON = "" }
                    .disabled(model.settings.layoutJSON.isEmpty)
            } footer: {
                Text("В тексте только размеры: ключей и личных данных в нём нет, им можно делиться.")
            }

            Section {
                TextField("Переключитесь на Говорун и посмотрите на размеры", text: $scratch, axis: .vertical)
            } header: {
                Text("Проверка")
            } footer: {
                Text("Клавиатура берёт новые размеры, когда открывается. Скройте её и откройте снова.")
            }

            Section {
                position("all", "Все положения сразу")
                position("folded", "iPhone вертикально, сложенный iPhone Duo")
                position("foldedSideways", "iPhone горизонтально")
                position("upright", "Раскрытый iPhone Duo вертикально, узкое окно на iPad")
                position("laptop", "iPhone Duo, согнутый как ноутбук")
                position("sideways", "Раскрытый iPhone Duo горизонтально, iPad")
            } header: {
                Text("Положения")
            }
        }
        .navigationTitle("Для разработчика")
    }

    private func position(_ name: String, _ meaning: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: name).font(.system(.body, design: .monospaced))
            Text(meaning).font(.footnote).foregroundStyle(.secondary)
        }
    }
}
