import Foundation

/// When a page that was just opened counts as loaded, and how to go straight to a site's search results.
/// Pure, so it is unit-tested; the waiting itself is in the orchestrator.
public enum PageLoadPolicy {
    /// Longest wait for a page after a navigation before the planner looks at it anyway.
    public static let maxWaitMs = 4000

    /// Load state from the browser's accessibility web area (`AXLoaded`, `AXLoadingProgress`).
    /// nil when the browser does not say.
    public static func isLoaded(loaded: Bool?, progress: Double?) -> Bool? {
        if loaded == true { return true }
        if let progress, progress >= 0.999 { return true }
        if loaded == false { return false }
        if progress != nil { return false }
        return nil
    }

    /// A nearly blank screenshot: a page that has not painted yet compresses to very little. A real page at
    /// 1024 px wide is 60 KB or more; the blank YouTube page in the owner's test was 21 KB (0.03 bytes per pixel).
    public static let blankBytesPerPixel = 0.045

    public static func looksBlank(jpegBytes: Int, width: Int, height: Int) -> Bool {
        guard width > 0, height > 0, jpegBytes > 0 else { return false }
        return Double(jpegBytes) / Double(width * height) < blankBytesPerPixel
    }

}
/// A play, pause, on, off, mute or unmute request, and whether a control already shows that state.
/// So that "press play" on a video that is already playing does not pause it, in any app.
public enum ToggleStatePolicy {
    public enum Desired: String, Sendable, Equatable {
        case playing, paused, on, off, muted, unmuted
    }

    public struct Intent: Sendable, Equatable {
        public let desired: Desired
        /// What the request is about ("bluetooth"); empty when it names nothing ("switch it off").
        public let subject: Set<String>

        public init(desired: Desired, subject: Set<String>) {
            self.desired = desired
            self.subject = subject
        }
    }

    /// Longest phrases first, so "press play" wins over "play" and "unmute" over "mute".
    private static let phrases: [(String, Desired)] = [
        ("start playing", .playing), ("press play", .playing), ("hit play", .playing), ("click play", .playing),
        ("unpause", .playing), ("resume", .playing), ("play", .playing),
        ("stop playing", .paused), ("stop the video", .paused), ("stop the music", .paused), ("pause", .paused),
        ("unmute", .unmuted), ("mute", .muted),
        ("turn on", .on), ("switch on", .on), ("enable", .on), ("activate", .on),
        ("turn off", .off), ("switch off", .off), ("disable", .off), ("deactivate", .off)
    ]

    private static let notSubject: Set<String> = [
        "the", "a", "an", "it", "this", "that", "them", "my", "please", "and", "then", "now", "again", "back",
        "press", "hit", "click", "tap", "turn", "switch", "on", "off", "button", "toggle", "video", "music", "song",
        "play", "playing", "pause", "resume", "unpause", "mute", "unmute", "enable", "disable", "activate",
        "deactivate", "stop", "start", "can", "you", "benson"
    ]

    private static func words(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
    }

    /// The toggle requests in one instruction. "Play" inside other words ("playlist", "display") is not one.
    public static func intents(in line: String) -> [Intent] {
        let ws = words(line)
        let padded = " " + ws.joined(separator: " ") + " "
        var found: [(desired: Desired, range: Range<String.Index>?)] = []
        for (phrase, desired) in phrases {
            var from = padded.startIndex
            while let r = padded.range(of: " \(phrase) ", range: from..<padded.endIndex) {
                if !found.contains(where: { $0.range.map { $0.overlaps(r) } ?? false }) {
                    found.append((desired, r))
                }
                from = padded.index(before: r.upperBound)
            }
        }
        // "turn Bluetooth on", "switch it off": the state word comes after the subject.
        for (verb, word, desired) in [("turn", "on", Desired.on), ("switch", "on", .on), ("turn", "off", .off), ("switch", "off", .off)] {
            if let v = ws.firstIndex(of: verb), let w = ws[(v + 1)...].firstIndex(of: word), w - v <= 4,
               !found.contains(where: { $0.desired == desired }) {
                found.append((desired, nil))
            }
        }
        let subject = Set(ws.filter { !notSubject.contains($0) })
        return found.map { Intent(desired: $0.desired, subject: subject) }
    }

    private static let opposite: [Desired: Desired] = [
        .playing: .paused, .paused: .playing, .on: .off, .off: .on, .muted: .unmuted, .unmuted: .muted
    ]

    /// The request that applies now: the latest line (command or steering) with a toggle request. A vague
    /// latest line ("switch it off") keeps the subject of an earlier one. Nil when there is none, or when
    /// that line asks for opposite states ("pause it, then play the next one").
    public static func currentIntent(from conversation: String) -> Intent? {
        let lines = conversation
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        for (i, line) in lines.enumerated().reversed() {
            let found = intents(in: line)
            guard let first = found.first else { continue }
            if found.contains(where: { $0.desired == opposite[first.desired] }) { return nil }
            if first.subject.isEmpty {
                for earlier in lines[..<i].reversed() {
                    if let named = intents(in: earlier).first(where: { !$0.subject.isEmpty }) {
                        return Intent(desired: first.desired, subject: named.subject)
                    }
                }
            }
            return first
        }
        return nil
    }

    private static func related(_ subject: Set<String>, _ label: [String]) -> Bool {
        subject.contains { s in
            label.contains { h in h == s || (min(h.count, s.count) >= 4 && (h.hasPrefix(s) || s.hasPrefix(h))) }
        }
    }

    /// Why pressing the control is not needed, or nil to press it as normal. Only when the request and the
    /// control clearly match: a play, pause or mute button by the first word of its label, a switch or
    /// checkbox by its value (and by its name when the request names something).
    public static func alreadyDone(intent: Intent?, title: String, value: String?, role: String) -> String? {
        guard let intent else { return nil }
        let label = words(title)
        let first = label.first ?? ""
        switch intent.desired {
        case .playing:
            return first == "pause" ? "already playing (the button says Pause)" : nil
        case .paused:
            return first == "play" || first == "resume" ? "already paused (the button says \(first.capitalized))" : nil
        case .muted:
            return first == "unmute" ? "already muted (the button says Unmute)" : nil
        case .unmuted:
            return first == "mute" ? "sound is already on (the button says Mute)" : nil
        case .on, .off:
            guard ["switch", "checkbox", "toggle"].contains(TargetResolver.normalizedRole(role)),
                  let v = value?.lowercased(), v == "on" || v == "off" else { return nil }
            if !intent.subject.isEmpty && !related(intent.subject, label) { return nil }
            let name = title.isEmpty ? "it" : "\"\(title.prefix(40))\""
            if intent.desired == .on && v == "on" { return "\(name) is already on" }
            if intent.desired == .off && v == "off" { return "\(name) is already off" }
            return nil
        }
    }
}
