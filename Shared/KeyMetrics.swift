import CoreGraphics
import Foundation

/// The system keyboard's sizes for the space we get, so that Govorun reads as its continuation.
/// Measured on iPhone Duo with iOS 27 in every position. The user can override them, see `KeyLayout`.
struct KeyMetrics: Equatable {
    /// From the edge of our view, which the system insets by about 7 pt, to the first key.
    var side: CGFloat
    var keyWidth: CGFloat
    var spacing: CGFloat
    var height: CGFloat
    var lineSpacing: CGFloat
    /// Puts the bottom row level with the system keyboard's. Below it the system adds an empty strip.
    var bottom: CGFloat
    var top: CGFloat = 8
    var cornerRadius: CGFloat
    /// How far to the left of the globe a tap still counts as one on it.
    var globeReach: CGFloat = 0
    var letterSize: CGFloat
    /// Punctuation on its own is larger than letters, as on the system's "123" page.
    var punctuationSize: CGFloat
    /// The dictation button in the one-line layout.
    var dictateWidth: CGFloat = 104
    /// Keeps the controls a comfortable size on wide screens such as an unfolded iPhone Duo or an iPad.
    var maxWidth: CGFloat = 781

    /// The height of a keyboard with this many rows of keys.
    func total(rows: Int) -> CGFloat {
        top + CGFloat(rows) * height + CGFloat(rows - 1) * lineSpacing + bottom
    }
}

/// How the keyboard is placed; each position has its own sizes.
enum KeyPosition: String, CaseIterable {
    /// An iPhone held upright, or a folded iPhone Duo.
    case folded
    /// An iPhone held sideways.
    case foldedSideways
    /// An unfolded iPhone Duo or a small iPad window: 600 to 800 pt wide.
    case upright
    /// Half-folded like a laptop: the system gives the keyboard the whole lower half and makes the keys taller.
    case laptop
    /// 800 pt and wider: an unfolded iPhone Duo held sideways, or an iPad.
    /// Half-folded in this position, the system keyboard splits along the fold and its globe moves to the left.
    /// Keyboards of other apps are not told about the fold, so the whole gap before the globe counts as the globe.
    case sideways

    var standard: KeyMetrics {
        switch self {
        case .folded:
            return KeyMetrics(
                side: 11.5, keyWidth: 37.5, spacing: 6, height: 45, lineSpacing: 11, bottom: 7, cornerRadius: 9.7,
                letterSize: 23.5, punctuationSize: 28)
        case .foldedSideways:
            return KeyMetrics(
                side: 5, keyWidth: 45.5, spacing: 7.17, height: 33.33, lineSpacing: 8.33, bottom: 4, cornerRadius: 9.4,
                letterSize: 21.7, punctuationSize: 26)
        case .upright:
            return KeyMetrics(
                side: 11, keyWidth: 51, spacing: 9, height: 49.67, lineSpacing: 14, bottom: 3, cornerRadius: 12,
                letterSize: 26, punctuationSize: 31)
        case .laptop:
            return KeyMetrics(
                side: 11, keyWidth: 51, spacing: 9, height: 67, lineSpacing: 14, bottom: 3, cornerRadius: 12,
                letterSize: 29.5, punctuationSize: 36)
        case .sideways:
            return KeyMetrics(
                side: 10, keyWidth: 64, spacing: 10, height: 42.33, lineSpacing: 13, bottom: 4, cornerRadius: 12,
                globeReach: 10, letterSize: 26, punctuationSize: 31)
        }
    }
}

/// The sizes for every position: the standard ones with the user's JSON on top.
///
///     { "all": { "cornerRadius": 14 }, "folded": { "height": 50 } }
///
/// `all` applies to every position, and a position's own values win over it. What is left out stays standard.
struct KeyLayout: Equatable {
    private var metrics: [KeyPosition: KeyMetrics] = Dictionary(
        uniqueKeysWithValues: KeyPosition.allCases.map { ($0, $0.standard) })

    static let standard = KeyLayout()

    subscript(position: KeyPosition) -> KeyMetrics { metrics[position] ?? position.standard }

    private struct Field {
        let name: String
        let path: WritableKeyPath<KeyMetrics, CGFloat>
        /// Outside of these limits the keyboard would be hard or impossible to use.
        let range: ClosedRange<Double>
    }

    private static let fields = [
        Field(name: "height", path: \.height, range: 28...90),
        Field(name: "spacing", path: \.spacing, range: 0...16),
        Field(name: "lineSpacing", path: \.lineSpacing, range: 0...30),
        Field(name: "side", path: \.side, range: 0...30),
        Field(name: "top", path: \.top, range: 0...30),
        Field(name: "bottom", path: \.bottom, range: 0...40),
        Field(name: "cornerRadius", path: \.cornerRadius, range: 0...45),
        Field(name: "keyWidth", path: \.keyWidth, range: 24...80),
        Field(name: "dictateWidth", path: \.dictateWidth, range: 60...200),
        Field(name: "maxWidth", path: \.maxWidth, range: 280...1400),
        Field(name: "letterSize", path: \.letterSize, range: 10...48),
        Field(name: "punctuationSize", path: \.punctuationSize, range: 10...60),
        Field(name: "globeReach", path: \.globeReach, range: 0...40),
    ]

    private static let everyPosition = "all"

    init() {}

    /// Throws an error with a text for the user when something in the JSON is wrong.
    init(json: String) throws {
        // Keyboards like to turn straight quotes into curly ones.
        let plain = String(json.map { "“”„«»".contains($0) ? "\"" : $0 })
        guard !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard let object = try? JSONSerialization.jsonObject(with: Data(plain.utf8)),
            let sections = object as? [String: Any]
        else { throw LayoutError(message: String(localized: "Это не JSON: проверьте скобки, кавычки и запятые")) }

        for name in sections.keys where name != Self.everyPosition && KeyPosition(rawValue: name) == nil {
            throw LayoutError(message: String(localized: "Нет такого положения: \(name)"))
        }
        if let values = sections[Self.everyPosition] {
            for position in KeyPosition.allCases { try apply(values, section: Self.everyPosition, to: position) }
        }
        for position in KeyPosition.allCases {
            if let values = sections[position.rawValue] { try apply(values, section: position.rawValue, to: position) }
        }
    }

    private mutating func apply(_ values: Any, section: String, to position: KeyPosition) throws {
        guard let values = values as? [String: Any] else {
            throw LayoutError(message: String(localized: "После «\(section)» нужны размеры в фигурных скобках"))
        }
        var result = self[position]
        for (name, value) in values.sorted(by: { $0.key < $1.key }) {
            guard let field = Self.fields.first(where: { $0.name == name }) else {
                throw LayoutError(message: String(localized: "Нет такого размера: \(name)"))
            }
            let number = value as? NSNumber
            guard let size = number?.doubleValue, field.range.contains(size),
                CFGetTypeID(number) != CFBooleanGetTypeID()
            else {
                let limits = "\(Int(field.range.lowerBound))–\(Int(field.range.upperBound))"
                throw LayoutError(message: String(localized: "\(section) → \(name): нужно число в пределах \(limits)"))
            }
            result[keyPath: field.path] = size
        }
        metrics[position] = result
    }

    /// All sizes as JSON, ready to be edited.
    var json: String {
        let sections = KeyPosition.allCases.map { position in
            let lines = Self.fields.map { field in
                let value = Double(self[position][keyPath: field.path])
                let number = value == value.rounded() ? String(Int(value)) : String(value)
                return "    \"\(field.name)\": \(number)"
            }
            return "  \"\(position.rawValue)\": {\n" + lines.joined(separator: ",\n") + "\n  }"
        }
        return "{\n" + sections.joined(separator: ",\n") + "\n}"
    }
}

struct LayoutError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
