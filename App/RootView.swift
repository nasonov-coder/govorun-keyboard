import SwiftUI

enum Screen: String, CaseIterable, Identifiable, Hashable {
    case setup, engine, models, providers, cleanup, keys, history, test, developer, about

    var id: Self { self }

    var title: String {
        switch self {
        case .setup: return String(localized: "Установка")
        case .engine: return String(localized: "Распознавание")
        case .models: return String(localized: "Локальные модели")
        case .providers: return String(localized: "Провайдеры")
        case .cleanup: return String(localized: "Клинап")
        case .keys: return String(localized: "Ряд кнопок")
        case .history: return String(localized: "История")
        case .test: return String(localized: "Проверка")
        case .developer: return String(localized: "Для разработчика")
        case .about: return String(localized: "О приложении")
        }
    }

    var icon: String {
        switch self {
        case .setup: return "checklist"
        case .engine: return "waveform"
        case .models: return "arrow.down.circle"
        case .providers: return "cloud"
        case .cleanup: return "wand.and.stars"
        case .keys: return "keyboard"
        case .history: return "clock.arrow.circlepath"
        case .test: return "mic"
        case .developer: return "hammer"
        case .about: return "info.circle"
        }
    }
}

/// Sidebar plus detail: two columns on wide screens (iPad, an unfolded iPhone Duo),
/// an ordinary push navigation on narrow ones.
struct RootView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var selection: Screen?

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(Screen.allCases) { screen in
                    NavigationLink(value: screen) {
                        Label(screen.title, systemImage: screen.icon)
                    }
                }
            }
            .navigationTitle("Говорун")
        } detail: {
            NavigationStack {
                detail(for: selection ?? .setup)
            }
        }
        .onAppear {
            // On a wide screen show the first section right away instead of an empty detail column.
            if sizeClass == .regular, selection == nil { selection = .setup }
        }
    }

    @ViewBuilder
    private func detail(for screen: Screen) -> some View {
        switch screen {
        case .setup: SetupView()
        case .engine: EngineView()
        case .models: ModelsView()
        case .providers: ProvidersView()
        case .cleanup: CleanupView()
        case .keys: KeyRowEditorView()
        case .history: HistoryView()
        case .test: TestView()
        case .developer: DeveloperView()
        case .about: AboutView()
        }
    }
}
