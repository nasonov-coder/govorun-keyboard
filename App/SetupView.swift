import SwiftUI

struct SetupView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var keyboardLastSeen: Date?
    @State private var keyboardHasFullAccess = false

    var body: some View {
        Form {
            if AppGroup.containerURL == nil {
                Section {
                    Label(
                        "App Group не настроен. Проверьте подпись и группу в Signing & Capabilities у обоих таргетов.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(.orange)
                }
            }

            Section("1. Микрофон") {
                if model.micGranted {
                    Label("Доступ разрешён", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("Разрешить микрофон") { Task { await model.requestMic() } }
                    Text("Если запрос не появляется, включите микрофон для Говоруна в Настройках.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }

            Section {
                Text("Настройки → Основные → Клавиатура → Клавиатуры → Новые клавиатуры → Говорун.")
                Text("Затем нажмите «Говорун» в списке клавиатур и включите «Разрешить полный доступ».")
                Button("Открыть настройки Говоруна") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            } header: {
                Text("2. Клавиатура")
            } footer: {
                Text("Полный доступ нужен клавиатуре для микрофона, сети и общих настроек с приложением. Без него она печатает цифры и знаки, но не диктует.")
            }

            if model.settings.engine == .apple {
                AppleLanguageSection(title: "3. Язык распознавания")
            }

            Section("Состояние клавиатуры") {
                if let keyboardLastSeen {
                    LabeledContent("Открывалась", value: keyboardLastSeen.formatted(date: .abbreviated, time: .shortened))
                    Label(
                        keyboardHasFullAccess ? String(localized: "Полный доступ включён") : String(localized: "Полный доступ выключен"),
                        systemImage: keyboardHasFullAccess ? "checkmark.circle.fill" : "xmark.circle.fill"
                    )
                    .foregroundStyle(keyboardHasFullAccess ? Color.green : Color.red)
                } else {
                    Text("Клавиатура ещё не открывалась с полным доступом.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Установка")
        .onAppear(perform: refresh)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() }
        }
    }

    private func refresh() {
        model.refreshMicPermission()
        // Written by the keyboard each time it appears (only possible with Full Access).
        let stamp = AppGroup.defaults.double(forKey: "kb.lastSeen")
        keyboardLastSeen = stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
        keyboardHasFullAccess = AppGroup.defaults.bool(forKey: "kb.fullAccess")
    }
}
