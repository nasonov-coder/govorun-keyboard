import SwiftUI

struct AboutView: View {
    private static let repository = "https://github.com/nasonov-coder/govorun-keyboard"

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] ?? "") (\(info?["CFBundleVersion"] ?? ""))"
    }

    var body: some View {
        Form {
            Section {
                Text("Разработчик Говоруна не получает ваш голос, тексты и ключи. Записи и история хранятся на устройстве.")
                Text("С движком Apple и скачанными моделями голос не покидает устройство.")
                Text("С облаком голос уходит на сервер, который вы выбрали и которому разрешили отправку. Клинап отправляет туда же или другому выбранному серверу распознанный текст и те части поля, которые вы включили.")
                Link("Политика конфиденциальности", destination: URL(string: Self.repository + "/blob/main/PRIVACY.md")!)
            } header: {
                Text("Конфиденциальность")
            }
            Section {
                LabeledContent("Версия", value: version)
                Link("Исходный код и вопросы", destination: URL(string: Self.repository)!)
                NavigationLink("Лицензии") { LicensesView() }
            }
        }
        .navigationTitle("О приложении")
    }
}

private struct LicensesView: View {
    /// Split into paragraphs: a single text this long would be slow to lay out.
    private let paragraphs: [String] = {
        guard let url = Bundle.main.url(forResource: "Licenses", withExtension: "txt"),
            let text = try? String(contentsOf: url, encoding: .utf8)
        else { return [] }
        return text.components(separatedBy: "\n\n")
    }()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { Text(verbatim: $0.element) }
            }
            .font(.footnote)
            .textSelection(.enabled)
            .padding()
        }
        .navigationTitle("Лицензии")
        .navigationBarTitleDisplayMode(.inline)
    }
}
