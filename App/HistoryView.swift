import SwiftUI
import UIKit

/// The last dictations: copy a text, or recognize a recording again.
struct HistoryView: View {
    @EnvironmentObject private var model: AppModel
    @State private var entries: [HistoryEntry] = []
    @State private var copiedID: UUID?

    var body: some View {
        List {
            if entries.isEmpty {
                Text("Здесь появятся последние диктовки.").foregroundStyle(.secondary)
            }
            Section {
                ForEach(entries) { entry in
                    row(for: entry)
                }
                .onDelete { offsets in
                    for index in offsets { HistoryStore.delete(entries[index].id) }
                    entries = HistoryStore.all()
                }
            } footer: {
                Text("Хранятся последние распознанные диктовки, не больше \(HistoryStore.limit). Нераспознанные записи не удаляются, пока вы не распознаете их или не удалите сами. Текст и голос лежат только на этом iPhone.")
            }
        }
        .navigationTitle("История")
        .task {
            // The keyboard changes these files from its own process, so keep looking while visible.
            while !Task.isCancelled {
                entries = HistoryStore.all()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    @ViewBuilder
    private func row(for entry: HistoryEntry) -> some View {
        let isBusy = entry.text == nil && !HistoryStore.isWaiting(entry)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                Spacer()
                Text(Duration.seconds(entry.duration).formatted(.time(pattern: .minuteSecond)))
            }
            .font(.footnote).foregroundStyle(.secondary)

            if let text = entry.text {
                if text.isEmpty {
                    Text("Ничего не распознано").foregroundStyle(.secondary)
                } else {
                    Text(text).textSelection(.enabled)
                }
            } else if isBusy {
                ProgressView("Распознаю…")
            } else {
                Label("Ещё не распознано", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if let note = entry.note, entry.text?.isEmpty == false {
                Text(note).font(.footnote).foregroundStyle(.secondary)
            }
            if let raw = entry.rawText, raw != entry.text {
                DisclosureGroup("До клинапа") { Text(raw).textSelection(.enabled) }.font(.footnote)
            }
            if let error = entry.error { Text(error).font(.footnote).foregroundStyle(.red) }

            HStack(spacing: 20) {
                if let text = entry.text, !text.isEmpty {
                    Button {
                        UIPasteboard.general.string = text
                        copiedID = entry.id
                    } label: {
                        if copiedID == entry.id {
                            Label("Скопировано", systemImage: "checkmark")
                        } else {
                            Label("Скопировать", systemImage: "doc.on.doc")
                        }
                    }
                }
                Button {
                    let settings = model.settings
                    Task {
                        _ = await HistoryStore.recognize(entry.id, settings: settings)
                        entries = HistoryStore.all()
                    }
                } label: {
                    Label("Распознать ещё раз", systemImage: "arrow.clockwise")
                }
                .disabled(isBusy || entry.claimedAt != nil)
            }
            .buttonStyle(.borderless)
            .font(.subheadline)
        }
        .padding(.vertical, 4)
    }
}
