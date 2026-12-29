import SwiftUI

struct KeyRowEditorView: View {
    @EnvironmentObject private var model: AppModel

    private var isFull: Bool { model.settings.keyRow.count >= FunctionKey.maxRowLength }

    var body: some View {
        List {
            Section {
                Picker("Вид клавиатуры", selection: $model.settings.layout) {
                    ForEach(KeyboardLayout.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Вид клавиатуры")
            } footer: {
                Text("В одну строку помещаются не все кнопки: первыми исчезают текстовые, последними — «Удалить», «Ввод» и «Пробел».")
            }

            Section {
                Picker("Кнопка смены клавиатуры", selection: $model.settings.globePosition) {
                    ForEach(GlobePosition.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("На втором месте глобус стоит там же, где у клавиатуры Apple: можно листать клавиатуры, не двигая палец. Если iOS показывает свой глобус под клавиатурой, в Говоруне его не будет.")
            }

            Section {
                Toggle("Показывать ряд кнопок", isOn: $model.settings.showKeyRow)
            } footer: {
                Text("Без ряда клавиатура состоит из одной кнопки диктовки.")
            }

            if !model.settings.keyRow.isEmpty {
                Section("Как выглядит") {
                    preview
                }
            }

            Section {
                ForEach($model.settings.keyRow) { $key in
                    if key.kind == .text {
                        HStack {
                            Image(systemName: "textformat").foregroundStyle(.secondary)
                            TextField("Что вставлять", text: $key.text)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                    } else {
                        Label(key.kind.title, systemImage: key.kind.symbol ?? "textformat")
                    }
                }
                .onMove { model.settings.keyRow.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { model.settings.keyRow.remove(atOffsets: $0) }
            } header: {
                Text("Кнопки: \(model.settings.keyRow.count) из \(FunctionKey.maxRowLength)")
            } footer: {
                Text("Текстовая кнопка вставляет любой текст: знак, слово, подпись или эмодзи.")
            }

            Section {
                Menu {
                    ForEach(FunctionKey.Kind.allCases) { kind in
                        Button {
                            model.settings.keyRow.append(FunctionKey(kind, text: kind == .text ? "…" : ""))
                        } label: {
                            Label(kind.title, systemImage: kind.symbol ?? "textformat")
                        }
                    }
                } label: {
                    Label("Добавить кнопку", systemImage: "plus")
                }
                .disabled(isFull)

                Button("Вернуть стандартный ряд", role: .destructive) {
                    model.settings.keyRow = FunctionKey.defaultRow
                }
            }
        }
        .navigationTitle("Ряд кнопок")
        .toolbar { EditButton() }
    }

    private var preview: some View {
        HStack(spacing: 5) {
            ForEach(model.settings.keyRow) { key in
                Group {
                    if let symbol = key.kind.symbol {
                        Image(systemName: symbol)
                    } else {
                        Text(key.label).lineLimit(1).minimumScaleFactor(0.6)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
        .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
    }
}
