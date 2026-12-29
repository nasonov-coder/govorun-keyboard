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

/// Asks for a missing permission as soon as the app opens: the keyboard can only tell the user to come here.
struct PermissionAlert: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var request: (data: SentData, provider: Provider)?
    /// Cleanup is optional, so a refusal is respected until the next launch.
    @State private var isTextRefused = false

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active { request = missing }
            }
            .alert(
                title, isPresented: Binding(get: { request != nil }, set: { if !$0 { request = nil } })
            ) {
                Button("Разрешить") { answer(true) }
                Button("Не сейчас", role: .cancel) { answer(false) }
            } message: {
                if request?.data == .text {
                    Text("Клинап отправит этому сервису распознанный текст и те части поля, которые вы включили. Сервис обрабатывает их ИИ-моделью по своим правилам. Отозвать разрешение можно в разделе «Клинап».")
                } else {
                    Text("Чтобы распознавать речь, Говорун отправит этому сервису записи ваших диктовок. Сервис обрабатывает их ИИ-моделью по своим правилам. Без этого облачная диктовка не работает. Отозвать разрешение можно в разделе «Распознавание».")
                }
            }
    }

    private var title: String {
        guard let request else { return "" }
        return request.data == .audio
            ? String(localized: "Отправлять голос на \(request.provider.host)?")
            : String(localized: "Отправлять текст на \(request.provider.host)?")
    }

    /// What the chosen settings need but may not do yet.
    private var missing: (data: SentData, provider: Provider)? {
        let settings = model.settings
        if settings.engine == .cloud, let provider = settings.transcriptionProvider, provider.credential != nil,
            !settings.maySend(.audio, to: provider)
        {
            return (.audio, provider)
        }
        if settings.cleanupEnabled, !isTextRefused, let provider = settings.cleanupProvider,
            provider.credential != nil, !settings.maySend(.text, to: provider)
        {
            return (.text, provider)
        }
        return nil
    }

    private func answer(_ isAllowed: Bool) {
        guard let answered = request else { return }
        request = nil
        if isAllowed {
            model.settings.setMaySend(answered.data, to: answered.provider, true)
        } else if answered.data == .text {
            isTextRefused = true
        }
        // The other permission may be missing too. An alert cannot replace itself while it closes.
        guard isAllowed, answered.data == .audio else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            request = missing
        }
    }
}
