import Foundation

/// Tekst klaarmaken voor het forum (zoals ForumText.kt in de Android-app). De database van zeilersforum.nl
/// (utf8mb3) kan geen tekens van 4 bytes opslaan, en daar vallen de meeste emoji onder (👍, 😀, 🌊); de site
/// geeft dan de fout "Illegal mix of collations". Een code als &#128077; helpt niet: die toont het forum letterlijk.
/// Daarom:
///  - emoji met een eigen smiley van het forum worden die smiley (🙂 → :) ), die de app weer als 🙂 toont;
///  - de rest wordt weggelaten (met de bijbehorende tekens zoals huidskleur, ZWJ en U+FE0F).
/// Tekens van 3 bytes (☺ ❤ ⛵ ✔) kan het forum wel aan en blijven staan.
public enum ForumText {

    public struct Result: Equatable, Sendable {
        public var text: String
        public var dropped: [String]
        public init(text: String, dropped: [String]) { self.text = text; self.dropped = dropped }
    }

    /// Emoji naar de codes van de smileys van het forum (codes nagegaan met het voorbeeld van de site,
    /// december 2026). Waar geen precieze smiley is, de dichtstbijzijnde.
    private static let toSmiley: [String: String] = [
        "🙂": ":)", "😀": ":D", "😃": ":D", "😆": ":D", "😄": ":cheer:", "😁": ":lol:",
        "😂": ":lol:", "🤣": ":lol:", "😊": ":blush:", "😉": ";)", "😛": ":P", "😝": ":P",
        "😋": ":P", "😜": ":silly:", "🤪": ":silly:", "🙁": ":(", "😞": ":(", "😟": ":(",
        "😢": ":(", "😭": ":(", "😠": ":angry:", "😡": ":angry:", "😳": ":blink:", "🙄": ":blink:",
        "😎": "B)", "😕": ":dry:", "😐": ":dry:", "😑": ":dry:", "😈": ":evil:", "👿": ":evil:",
        "😘": ":kiss:", "😙": ":kiss:", "😚": ":kiss:", "😗": ":whistle:", "😲": ":ohmy:",
        "😱": ":ohmy:", "😮": ":huh:", "😯": ":huh:", "🤏": ":pinch:", "😵": ":S", "🤢": ":sick:",
        "🤮": ":sick:", "🙃": ":side:", "🤔": ":unsure:", "🤩": ":woohoo:", "🥳": ":woohoo:",
    ]

    private static let zwj: UInt32 = 0x200D
    private static let vs16: UInt32 = 0xFE0F

    /// Kan het forum dit teken opslaan? (Alles buiten het basisvlak van Unicode niet.)
    private static func fits(_ s: Unicode.Scalar) -> Bool { s.value <= 0xFFFF }

    /// [smileys]: emoji omzetten naar smileycodes (berichttekst). Uit voor een titel: daar toont het forum
    /// geen smileys, dus dan wordt ook zo'n emoji weggelaten.
    public static func forForum(_ text: String, smileys: Bool = true) -> Result {
        let cps = Array(text.unicodeScalars)
        if cps.allSatisfy(fits) { return Result(text: text, dropped: []) }
        var out = String.UnicodeScalarView()
        var dropped: [String] = []
        func lastIsWhitespace() -> Bool { out.last?.properties.isWhitespace ?? true }
        var i = 0
        while i < cps.count {
            let cp = cps[i]
            if fits(cp) { out.append(cp); i += 1; continue }
            // Een hele emoji: dit teken plus wat erbij hoort (huidskleur, U+FE0F, met ZWJ verbonden delen,
            // het tweede deel van een vlag).
            let start = i
            i += 1
            while i < cps.count {
                let c = cps[i].value
                if c == vs16 || (0x1F3FB...0x1F3FF).contains(c) {
                    i += 1
                } else if c == zwj && i + 1 < cps.count {
                    i += 2
                } else if (0x1F1E6...0x1F1FF).contains(cp.value) && (0x1F1E6...0x1F1FF).contains(c) && i == start + 1 {
                    i += 1
                } else {
                    break
                }
            }
            var emojiScalars = String.UnicodeScalarView()
            emojiScalars.append(contentsOf: cps[start..<i])
            let emoji = String(emojiScalars)
            let code = smileys ? toSmiley[emoji.replacingOccurrences(of: "\u{FE0F}", with: "")] : nil
            if let code {
                // Een smileycode werkt alleen los van de woorden eromheen.
                if !out.isEmpty && !lastIsWhitespace() { out.append(" ") }
                out.append(contentsOf: code.unicodeScalars)
                if i < cps.count && !cps[i].properties.isWhitespace { out.append(" ") }
            } else {
                if !dropped.contains(emoji) { dropped.append(emoji) }
                // Geen dubbele spatie achterlaten waar de emoji tussen twee woorden stond.
                if out.last == " " && i < cps.count && cps[i] == " " { i += 1 }
            }
        }
        return Result(text: String(out), dropped: dropped)
    }

    /// Emoji die het forum niet kan opslaan en waar geen smiley voor is (voor een waarschuwing vooraf).
    /// Per tekst: de tekst en of daar smileys mogen (niet in titels).
    public static func unsupported(_ texts: [(String, Bool)]) -> [String] {
        var out: [String] = []
        for (t, s) in texts { for e in forForum(t, smileys: s).dropped where !out.contains(e) { out.append(e) } }
        return out
    }
}
