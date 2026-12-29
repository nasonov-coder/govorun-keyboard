import SwiftUI

struct ModelsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            Section {
                ForEach(LocalModelCatalog.all) { item in
                    row(for: item)
                }
            } footer: {
                Text(
                    "Модели скачиваются с Hugging Face в общую папку приложения и клавиатуры. Не закрывайте Говорун, пока идёт загрузка: первая подготовка модели может занять несколько минут."
                )
            }
        }
        .navigationTitle("Локальные модели")
    }

    @ViewBuilder
    private func row(for item: LocalModel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.title).font(.headline)
                Spacer()
                Text(item.approxSize).font(.subheadline).foregroundStyle(.secondary)
            }
            Text(item.detail).font(.footnote).foregroundStyle(.secondary)

            if let fraction = model.downloads[item.id] {
                ProgressView(value: fraction) {
                    Text(fraction >= 1 ? String(localized: "Подготовка…") : String(localized: "Загрузка \(Int(fraction * 100)) %")).font(.footnote)
                }
            } else if model.isDownloaded(item) {
                HStack {
                    Label(
                        model.settings.localModelID == item.id ? String(localized: "Скачана, выбрана") : String(localized: "Скачана"),
                        systemImage: "checkmark.circle.fill"
                    )
                    .foregroundStyle(.green)
                    Spacer()
                    if model.settings.localModelID != item.id {
                        Button("Выбрать") { model.settings.localModelID = item.id }
                    }
                    Button("Удалить", role: .destructive) { model.delete(item) }
                }
                .buttonStyle(.borderless)
                .font(.subheadline)
            } else {
                Button("Скачать") { model.download(item) }
                    .buttonStyle(.borderless)
            }

            if let error = model.downloadErrors[item.id] {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
        .padding(.vertical, 4)
    }
}
