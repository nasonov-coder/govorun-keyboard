import UIKit

/// Shows the dictation draft in the text field and corrects it in place, like the system dictation.
///
/// A correction deletes back to the first changed character and types the rest. Marked text would be the
/// obvious tool, but a host can drop the marking (SwiftUI's TextField does when its view updates) without
/// the keyboard noticing, and the next draft is then added instead of replacing the previous one.
///
/// If the text before the cursor stops matching the draft (the user moved the cursor, edited or sent the
/// message), the draft stays as it is and only the words that follow it are inserted at the end.
@MainActor
final class LiveTextWriter {
    private let proxy: UITextDocumentProxy
    /// Space put before the draft when the preceding text needs one.
    private let lead: String
    private var shown = ""
    private var waiting: String?
    private var timer: Timer?
    /// Since when the host has been reporting something other than the draft.
    private var mismatchSince: Date?
    /// Hosts report text back late, some by more than half a second.
    private static let patience: TimeInterval = 1.5

    /// The draft is no longer ours to replace.
    private(set) var isDetached = false
    var hasDraft: Bool { !shown.isEmpty }

    init(proxy: UITextDocumentProxy, lead: String) {
        self.proxy = proxy
        self.lead = lead
    }

    /// Replaces the draft. Bursts are merged so the host app has time to report its text back.
    func show(_ text: String) {
        guard !isDetached else { return }
        waiting = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard timer == nil else { return }
        flush()
    }

    private func flush() {
        guard let text = waiting, !isDetached else { return }
        if isDraftInPlace {
            mismatchSince = nil
            waiting = nil
            if !text.isEmpty, text != shown { replace(with: text) }
        } else {
            // The host app may only not have caught up yet.
            let since = mismatchSince ?? Date()
            mismatchSince = since
            if Date().timeIntervalSince(since) > Self.patience { return detach() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.timer = nil
                self?.flush()
            }
        }
    }

    /// Leaves the draft in the field as it is.
    func detach() {
        stop()
        isDetached = true
    }

    /// Puts the final text in place of the draft. Returns how many characters were inserted last.
    /// When the draft can no longer be replaced, only the words of `raw` that are missing are added.
    func commit(_ text: String, raw: String) async -> Int {
        stop()
        let deadline = Date().addingTimeInterval(Self.patience)
        while !isDetached, !isDraftInPlace {
            if Date() > deadline { detach() } else { try? await Task.sleep(for: .milliseconds(100)) }
        }
        if isDetached {
            let rest = Self.remainder(of: raw, after: shown)
            guard !rest.isEmpty else { return 0 }
            let output = Self.lead(for: rest, after: proxy.documentContextBeforeInput) + rest
            proxy.insertText(output)
            shown = raw
            return output.count
        }
        replace(with: text)
        return (lead + text).count
    }

    private func replace(with text: String) {
        let old = hasDraft ? lead + shown : ""
        let new = lead + text
        let kept = new.commonPrefix(with: old, options: .literal).count
        for _ in 0..<(old.count - kept) { proxy.deleteBackward() }
        if new.count > kept { proxy.insertText(String(new.dropFirst(kept))) }
        shown = text
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        waiting = nil
    }

    private var isDraftInPlace: Bool {
        guard hasDraft else { return true }
        let context = proxy.documentContextBeforeInput ?? ""
        // Hosts may report only the last sentence, so a shorter context has to match just its own length.
        return !context.isEmpty && (context.hasSuffix(String(shown.suffix(12))) || shown.hasSuffix(context))
    }

    /// Words of the final text that come after the ones already in the field.
    static func remainder(of final: String, after draft: String) -> String {
        let count = draft.split(whereSeparator: \.isWhitespace).count
        return final.split(whereSeparator: \.isWhitespace).dropFirst(count).joined(separator: " ")
    }

    static func lead(for text: String, after context: String?) -> String {
        guard let last = context?.last, !last.isWhitespace, !"([{«\"'".contains(last) else { return "" }
        return " "
    }
}
