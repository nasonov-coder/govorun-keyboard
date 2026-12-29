import SwiftUI

/// Asks for permission to send voice or text to a server. Nothing is sent before it is given.
struct PermissionSection: View {
    @EnvironmentObject private var model: AppModel
    let data: SentData
    let provider: Provider

    var body: some View {
        Section {
            Toggle(isOn: Binding(
                get: { model.settings.maySend(data, to: provider) },
                set: { model.settings.setMaySend(data, to: provider, $0) })
            ) {
                switch data {
                case .audio: Text("Отправлять голос на \(provider.host)")
                case .text: Text("Отправлять текст на \(provider.host)")
                }
            }
        } header: {
            Text("Разрешение")
        } footer: {
            switch data {
            case .audio:
                Text("Говорун отправит этому сервису записи ваших диктовок, чтобы получить текст. Сервис обрабатывает их ИИ-моделью по своим правилам. Без разрешения облачное распознавание не работает. Отозвать его можно здесь же.")
            case .text:
                Text("Говорун отправит этому сервису распознанный текст и те части поля, которые вы включили ниже: в них может быть и чужая переписка. Сервис обрабатывает их ИИ-моделью по своим правилам. Без разрешения клинап не работает. Отозвать его можно здесь же.")
            }
        }
    }
}
