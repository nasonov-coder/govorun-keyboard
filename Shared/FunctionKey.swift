import Foundation

/// One button of the customizable row under the dictation bar.
struct FunctionKey: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case text, space, backspace, deleteWord, returnKey
        case cursorLeft, cursorRight, paste, undoDictation, globe, dismiss

        var id: String { rawValue }

        var title: String {
            switch self {
            case .text: return String(localized: "Свой текст")
            case .space: return String(localized: "Пробел")
            case .backspace: return String(localized: "Удалить символ")
            case .deleteWord: return String(localized: "Удалить слово")
            case .returnKey: return String(localized: "Ввод")
            case .cursorLeft: return String(localized: "Курсор влево")
            case .cursorRight: return String(localized: "Курсор вправо")
            case .paste: return String(localized: "Вставить из буфера")
            case .undoDictation: return String(localized: "Отменить последнюю диктовку")
            case .globe: return String(localized: "Следующая клавиатура")
            case .dismiss: return String(localized: "Скрыть клавиатуру")
            }
        }

        /// SF Symbol shown on the key; nil for text keys, which show their own text.
        var symbol: String? {
            switch self {
            case .text: return nil
            case .space: return "space"
            case .backspace: return "delete.left"
            case .deleteWord: return "delete.left.fill"
            case .returnKey: return "return"
            case .cursorLeft: return "arrow.left"
            case .cursorRight: return "arrow.right"
            case .paste: return "doc.on.clipboard"
            case .undoDictation: return "arrow.uturn.backward"
            case .globe: return "globe"
            case .dismiss: return "keyboard.chevron.compact.down"
            }
        }
    }

    var id: UUID
    var kind: Kind
    /// Text inserted by a `.text` key. Unused for other kinds.
    var text: String

    init(_ kind: Kind, text: String = "") {
        self.id = UUID()
        self.kind = kind
        self.text = text
    }

    /// Relative width of the key in the row.
    var weight: Double { kind == .space ? 1.7 : 1 }

    /// What a `.text` key shows: the text itself, shortened, with line breaks made visible.
    var label: String {
        let shown = text.replacingOccurrences(of: "\n", with: "⏎")
        return shown.count > 4 ? String(shown.prefix(3)) + "…" : shown
    }

    static let maxRowLength = 10

    /// The keys that fit into `width` in the one-line layout, in their usual order.
    /// Editing keys stay longest; text keys go first.
    static func fitting(_ keys: [FunctionKey], width: CGFloat, keyWidth: CGFloat, spacing: CGFloat) -> [FunctionKey] {
        let count = max(0, Int((width + spacing) / (keyWidth + spacing)))
        guard keys.count > count else { return keys }
        let priority: [Kind] = [.backspace, .returnKey, .space, .undoDictation, .deleteWord]
        let ranked = keys.enumerated().sorted { a, b in
            let rankA = priority.firstIndex(of: a.element.kind) ?? priority.count
            let rankB = priority.firstIndex(of: b.element.kind) ?? priority.count
            return (rankA, a.offset) < (rankB, b.offset)
        }
        let kept = Set(ranked.prefix(count).map(\.offset))
        return keys.enumerated().filter { kept.contains($0.offset) }.map(\.element)
    }

    static var defaultRow: [FunctionKey] {
        [
            FunctionKey(.text, text: "."),
            FunctionKey(.text, text: ","),
            FunctionKey(.text, text: "?"),
            FunctionKey(.text, text: "!"),
            FunctionKey(.space),
            FunctionKey(.returnKey),
            FunctionKey(.backspace),
        ]
    }
}

/// The keys of the keyboard without Full Access.
enum PadKeys {
    static let rows = ["1234567890", "-/:;()$&@\"", "?!'+=%#*_€"].map { row in
        row.map { FunctionKey(.text, text: String($0)) }
    }
    static let bottomRow = [
        FunctionKey(.text, text: "."), FunctionKey(.text, text: ","), FunctionKey(.space),
        FunctionKey(.returnKey), FunctionKey(.backspace),
    ]
}
