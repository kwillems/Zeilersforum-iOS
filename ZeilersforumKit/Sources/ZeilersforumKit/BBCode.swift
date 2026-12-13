import Foundation

/// Tekst met selectie (in UTF-16-eenheden, zoals UITextView die gebruikt).
public struct EditorText: Equatable, Sendable {
    public var text: String
    public var selection: NSRange
    public init(_ text: String, selection: NSRange? = nil) {
        self.text = text
        self.selection = selection ?? NSRange(location: (text as NSString).length, length: 0)
    }
}

/// Opmaak met de BBCode van het forum, zoals de opmaakknoppen op de site die invoegen.
/// Met geselecteerde tekst komt de code eromheen (de tekst blijft geselecteerd); zonder selectie
/// komen de codes op de plek van de cursor, met de cursor ertussen. Gelijk aan BbEditor.kt.
public enum BBCode {

    private static func parts(_ v: EditorText) -> (before: String, selected: String, after: String, start: Int) {
        let ns = v.text as NSString
        let start = min(max(0, v.selection.location), ns.length)
        let end = min(max(start, v.selection.location + v.selection.length), ns.length)
        return (ns.substring(to: start), ns.substring(with: NSRange(location: start, length: end - start)), ns.substring(from: end), start)
    }

    private static func len(_ s: String) -> Int { (s as NSString).length }

    /// [open] en [close] om de selectie, of op de cursor met de cursor ertussen.
    public static func wrap(_ v: EditorText, _ open: String, _ close: String) -> EditorText {
        let p = parts(v)
        return EditorText(p.before + open + p.selected + close + p.after,
                          selection: NSRange(location: p.start + len(open), length: len(p.selected)))
    }

    /// Vervangt de selectie door [insert] (of zet het op de cursor); de cursor komt erachter.
    public static func insert(_ v: EditorText, _ insert: String) -> EditorText {
        let p = parts(v)
        return EditorText(p.before + insert + p.after, selection: NSRange(location: p.start + len(insert), length: 0))
    }

    /// Smiley-code met een spatie ervoor en erna, zoals de site doet, maar zonder dubbele spaties.
    public static func smiley(_ v: EditorText, _ code: String) -> EditorText {
        let p = parts(v)
        let pre = p.before.isEmpty || p.before.last!.isWhitespace ? "" : " "
        let post = !p.after.isEmpty && p.after.first!.isWhitespace ? "" : " "
        return insert(v, pre + code.trimmed + post)
    }

    public static func bold(_ v: EditorText) -> EditorText { wrap(v, "[b]", "[/b]") }
    public static func italic(_ v: EditorText) -> EditorText { wrap(v, "[i]", "[/i]") }
    public static func underline(_ v: EditorText) -> EditorText { wrap(v, "[u]", "[/u]") }
    public static func strike(_ v: EditorText) -> EditorText { wrap(v, "[strike]", "[/strike]") }
    public static func quote(_ v: EditorText) -> EditorText { wrap(v, "[quote]", "[/quote]") }
    public static func code(_ v: EditorText) -> EditorText { wrap(v, "[code]", "[/code]") }
    public static func spoiler(_ v: EditorText) -> EditorText { wrap(v, "[spoiler]", "[/spoiler]") }
    public static func center(_ v: EditorText) -> EditorText { wrap(v, "[center]", "[/center]") }
    public static func color(_ v: EditorText, _ hex: String) -> EditorText { wrap(v, "[color=\(hex)]", "[/color]") }
    public static func size(_ v: EditorText, _ size: Int) -> EditorText { wrap(v, "[size=\(size)]", "[/size]") }

    /// Lijst ([ul] of [ol] met [li]). Geselecteerde regels worden elk een punt; zonder selectie
    /// komt er een lege lijst met de cursor in het eerste punt. Altijd op eigen regels.
    public static func list(_ v: EditorText, ordered: Bool) -> EditorText {
        let tag = ordered ? "ol" : "ul"
        let p = parts(v)
        let pre = p.before.isEmpty || p.before.hasSuffix("\n") ? "" : "\n"
        let post = p.after.isEmpty || p.after.hasPrefix("\n") ? "" : "\n"
        let lines = p.selected.components(separatedBy: "\n").map(\.trimmed).filter { !$0.isEmpty }
        if lines.isEmpty {
            let head = "\(pre)[\(tag)]\n  [li]"
            return EditorText(p.before + head + "[/li]\n[/\(tag)]" + post + p.after,
                              selection: NSRange(location: p.start + len(head), length: 0))
        }
        let block = pre + "[\(tag)]\n" + lines.map { "  [li]\($0)[/li]" }.joined(separator: "\n") + "\n[/\(tag)]" + post
        return EditorText(p.before + block + p.after, selection: NSRange(location: p.start + len(block), length: 0))
    }

    /// Link: de selectie (of [label]) wordt de linktekst; zonder tekst alleen het adres.
    public static func link(_ v: EditorText, url: String, label: String) -> EditorText {
        let p = parts(v)
        let text = p.selected.trimmed.isEmpty ? label.trimmed : p.selected
        let u = withScheme(url)
        return insert(v, text.isEmpty ? "[url]\(u)[/url]" : "[url=\(u)]\(text)[/url]")
    }

    public static func image(_ v: EditorText, url: String) -> EditorText { insert(v, "[img]\(withScheme(url))[/img]") }
    /// Afbeelding in een privébericht (uddeIM): alleen https. Het adres gaat zonder "https://" de tekst in, want uddeIM
    /// zet er zelf een schema voor en maakt van een https-adres "http://https://…" (stuk, ook op de site). Een
    /// http-adres wordt eerst https. De app haalt de afbeelding altijd via https op. Zelfde als Android.
    public static func pmImage(_ v: EditorText, url: String) -> EditorText {
        let u = withScheme(url).replacingOccurrences(of: "^https?://", with: "", options: [.regularExpression, .caseInsensitive])
        return insert(v, "[img]\(u)[/img]")
    }
    public static func video(_ v: EditorText, url: String) -> EditorText { insert(v, "[video]\(withScheme(url))[/video]") }

    /// Voegt https:// toe als een adres zonder begint (bijv. "www.zeilersforum.nl").
    public static func withScheme(_ url: String) -> String {
        let u = url.trimmed
        return regex("^[a-zA-Z][a-zA-Z0-9+.-]*://").matches(u) ? u : "https://\(u)"
    }

    /// Een foto in de tekst: [attachment:key]naam[/attachment] (bij versturen omgenummerd).
    public static func photoTag(key: Int, fileName: String) -> String { "[attachment:\(key)]\(fileName)[/attachment]" }

    /// Een bestaande bijlage van het bericht (bij bewerken): [attachment=id]naam[/attachment].
    public static func existingTag(id: String, name: String) -> String { "[attachment=\(id)]\(name)[/attachment]" }

    /// Haalt een foto en de verwijzing ernaar uit de tekst.
    public static func removePhoto(_ text: String, key: Int) -> String {
        regex(#"\[attachment:\#(key)\][^\[]*\[/attachment\]\n?"#).replace(in: text, with: "")
    }

    public static func removeExisting(_ text: String, id: String) -> String {
        regex(#"\[attachment=\#(NSRegularExpression.escapedPattern(for: id))\][^\[]*\[/attachment\]\n?"#).replace(in: text, with: "")
    }
}
