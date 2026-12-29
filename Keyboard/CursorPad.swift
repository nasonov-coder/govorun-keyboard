import Foundation

/// Turns finger movement into cursor offsets. A keyboard can only shift the cursor by a number of
/// characters and does not know where lines wrap, so lines are estimated from the text and the screen width.
struct CursorPad {
    /// Finger travel per character and per line. Vertical travel is short because the keyboard is low.
    static let pointsPerCharacter: CGFloat = 8
    static let pointsPerLine: CGFloat = 13

    private let text: [Character]
    private(set) var position: Int
    private let lineStarts: [Int]
    /// The column to return to when passing through shorter lines.
    private var column: Int?

    init(before: String, after: String, charactersPerLine: Int) {
        text = Array(before + after)
        position = before.count
        lineStarts = Self.wrap(text, width: max(charactersPerLine, 8))
    }

    /// Moves by characters and lines. Returns the offset for `adjustTextPosition`, in UTF-16 units.
    mutating func move(characters: Int, lines: Int) -> Int {
        let start = position
        if characters != 0 {
            position = min(max(position + characters, 0), text.count)
            column = nil
        }
        if lines != 0 {
            let line = (lineStarts.lastIndex { $0 <= position }) ?? 0
            let column = self.column ?? position - lineStarts[line]
            self.column = column
            let target = line + lines
            if target < 0 {
                position = 0
            } else if target >= lineStarts.count {
                position = text.count
            } else {
                let end = target + 1 < lineStarts.count ? lineStarts[target + 1] - 1 : text.count
                position = min(lineStarts[target] + column, max(end, lineStarts[target]))
            }
        }
        let passed = String(text[min(start, position)..<max(start, position)]).utf16.count
        return position < start ? -passed : passed
    }

    /// Start of each line when words wrap at `width` characters.
    static func wrap(_ text: [Character], width: Int) -> [Int] {
        var starts = [0]
        var lastBreak: Int?
        for (index, character) in text.enumerated() {
            if character.isNewline {
                starts.append(index + 1)
                lastBreak = nil
                continue
            }
            if index - starts[starts.count - 1] >= width, !character.isWhitespace {
                starts.append(lastBreak ?? index)
                lastBreak = nil
            }
            if character.isWhitespace { lastBreak = index + 1 }
        }
        return starts
    }
}
