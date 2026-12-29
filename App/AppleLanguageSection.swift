import SwiftUI

/// Downloads the language that Apple's recognizer needs. With a title it also lets the user choose one.
struct AppleLanguageSection: View {
    @EnvironmentObject private var model: AppModel
    var title: LocalizedStringKey?
    /// Whether the system has the language; nil while checking.
    @State private var isReady: Bool?
    @State private var isInstalling = false
    @State private var error: String?

    var body: some View {
        Section {
            if title != nil {
                Picker("Язык диктовки", selection: $model.settings.language) {
                    ForEach(DictationLanguage.allCases) { Text($0.title).tag($0) }
                }
            }
            if isInstalling {
                ProgressView("Скачиваю язык…")
            } else if isReady == true {
                Label("Язык скачан", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else if isReady == false {
                Button("Скачать язык") { install() }
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
        } header: {
            if let title { Text(title) }
        } footer: {
            Text("Движок Apple работает с одним языком за раз. При языке «Авто» он распознаёт русский.")
        }
        .task(id: model.settings.language) { isReady = await AppleSession.isInstalled(model.settings.language) }
    }

    private func install() {
        let language = model.settings.language
        isInstalling = true
        error = nil
        Task {
            do { try await AppleSession.install(language) } catch { self.error = error.localizedDescription }
            isReady = await AppleSession.isInstalled(language)
            isInstalling = false
        }
    }
}
