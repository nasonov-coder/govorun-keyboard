import AVFoundation
import SwiftUI

@main
struct GovorunApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .modifier(PermissionAlert())
                .environmentObject(model)
                .task(id: scenePhase) {
                    // Recognize what a lost connection or a killed keyboard left behind.
                    if scenePhase == .active { _ = await HistoryStore.recover(settings: model.settings) }
                }
        }
    }
}

/// App-side state: the shared settings plus model downloads and the microphone permission.
@MainActor
final class AppModel: ObservableObject {
    @Published var settings: DictationSettings {
        didSet { if settings != oldValue { SettingsStore.save(settings) } }
    }
    /// Running downloads: model id → fraction complete.
    @Published var downloads: [String: Double] = [:]
    @Published var downloadErrors: [String: String] = [:]
    @Published var micGranted = false

    init() {
        var loaded = SettingsStore.load()
        if loaded.providers.isEmpty {
            // First launch: start with the common presets so only a key has to be pasted.
            loaded.providers = [.openAI, .openRouter, .groq]
            loaded.providerID = loaded.providers.first?.id
            // Apple's recognizer, the one used at first, takes one language at a time.
            loaded.language = Locale.preferredLanguages.first?.hasPrefix("ru") == true ? .ru : .en
            SettingsStore.save(loaded)
        }
        settings = loaded
        refreshMicPermission()
    }

    // MARK: - Microphone

    func refreshMicPermission() {
        micGranted = AVAudioApplication.shared.recordPermission == .granted
    }

    func requestMic() async {
        micGranted = await AVAudioApplication.requestRecordPermission()
    }

    // MARK: - Providers

    func binding(for provider: Provider) -> Binding<Provider> {
        Binding(
            get: { self.settings.provider(provider.id) ?? provider },
            set: { new in
                guard let index = self.settings.providers.firstIndex(where: { $0.id == provider.id }) else { return }
                self.settings.providers[index] = new
            })
    }

    func addProvider(_ provider: Provider) {
        var provider = provider
        // Several servers of one kind need to be told apart.
        let names = Set(settings.providers.map(\.name))
        let name = provider.name
        var number = 2
        while names.contains(provider.name) {
            provider.name = "\(name) \(number)"
            number += 1
        }
        settings.providers.append(provider)
        if settings.providerID == nil { settings.providerID = provider.id }
    }

    func removeProviders(at offsets: IndexSet) {
        for index in offsets { SecretStore.setAPIKey(nil, for: settings.providers[index].id) }
        settings.providers.remove(atOffsets: offsets)
        if settings.transcriptionProvider == nil { settings.providerID = settings.providers.first?.id }
        if settings.provider(settings.cleanupProviderID) == nil { settings.cleanupProviderID = nil }
    }

    // MARK: - Local models

    var downloadedModels: [LocalModel] {
        LocalModelCatalog.all.filter { isDownloaded($0) }
    }

    func isDownloaded(_ model: LocalModel) -> Bool {
        LocalEngine.directory(for: model, settings: settings) != nil
    }

    func download(_ model: LocalModel) {
        guard downloads[model.id] == nil else { return }
        downloads[model.id] = 0
        downloadErrors[model.id] = nil
        UIApplication.shared.isIdleTimerDisabled = true

        Task {
            do {
                let relativePath = try await LocalEngine.download(model) { [weak self] fraction in
                    Task { @MainActor in
                        // Ignore progress that arrives after the download has finished.
                        guard let self, self.downloads[model.id] != nil else { return }
                        self.downloads[model.id] = fraction
                    }
                }
                settings.downloadedModels[model.id] = relativePath
                if LocalModelCatalog.model(id: settings.localModelID).map(isDownloaded) != true {
                    settings.localModelID = model.id
                }
            } catch {
                downloadErrors[model.id] = error.localizedDescription
            }
            downloads[model.id] = nil
            UIApplication.shared.isIdleTimerDisabled = !downloads.isEmpty
        }
    }

    func delete(_ model: LocalModel) {
        LocalEngine.delete(model, settings: settings)
        settings.downloadedModels[model.id] = nil
        if settings.localModelID == model.id { settings.localModelID = downloadedModels.first?.id ?? "" }
        Task { await LocalEngine.shared.unload() }
    }
}
