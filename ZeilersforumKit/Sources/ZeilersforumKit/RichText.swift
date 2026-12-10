#if canImport(SwiftUI)
import Foundation
import SwiftSoup
import SwiftUI

/// Een stuk opgemaakte tekst: een gewone alinea, of een punt uit een lijst (met bolletje of nummer).
/// Lijstpunten worden apart getoond, zodat lange punten netjes inspringen onder de tekst.
public enum RichParagraph: Equatable {
    case text(AttributedString)
    /// [marker] is "•" of "1." (leeg voor een vervolgalinea binnen een punt); [depth] = nesting (0 = bovenste lijst).
    case item(marker: String, depth: Int, text: AttributedString)
    /// Een tabel: rijen met cellen. [header]: de eerste rij is een koprij (<th>).
    case table(rows: [[AttributedString]], header: Bool)
}

/// Zet de (vereenvoudigde) HTML van een tekstblok om in opgemaakte tekst voor SwiftUI:
/// vet, cursief, onderstreept, doorgehaald, links, kleur, lijsten, koppen en code.
public enum RichText {

    /// Al berekende tekst, zodat een bericht niet bij elke keer tekenen opnieuw wordt omgezet.
    private final class Box { let value: [RichParagraph]; init(_ v: [RichParagraph]) { value = v } }
    nonisolated(unsafe) private static let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 3000
        return c
    }()

    /// De tekst als alinea's en lijstpunten (onthouden; NSCache mag vanaf elke thread).
    public static func paragraphs(_ html: String) -> [RichParagraph] {
        let key = html as NSString
        if let hit = cache.object(forKey: key) { return hit.value }
        let value = makeParagraphs(html)
        cache.setObject(Box(value), forKey: key)
        return value
    }

    /// Alvast berekenen voor alle tekstblokken van een pagina (buiten het tekenen van het scherm).
    public static func prepare(_ blocks: [Block]) {
        for b in blocks {
            switch b {
            case .text(let h): _ = paragraphs(h)
            case .quote(let q, _), .spoiler(_, let q): prepare(q)
            default: break
            }
        }
    }

    private static func makeParagraphs(_ html: String) -> [RichParagraph] {
        guard let doc = try? SwiftSoup.parseBodyFragment(html, ForumParser.base), let body = doc.body() else {
            return [.text(AttributedString(html))]
        }
        let b = Builder()
        walk(body, b, Style())
        b.flush()
        return b.paragraphs
    }

    /// Alles als één AttributedString (lijstpunten op eigen regels, zonder inspringen; tabelcellen met " | ").
    public static func attributed(_ html: String) -> AttributedString {
        joined(paragraphs(html))
    }

    fileprivate static func joined(_ paragraphs: [RichParagraph]) -> AttributedString {
        var out = AttributedString()
        for (i, p) in paragraphs.enumerated() {
            if i > 0 { out.append(AttributedString("\n")) }
            switch p {
            case .text(let t): out.append(t)
            case .item(let marker, let depth, let t):
                out.append(AttributedString(String(repeating: "    ", count: depth) + (marker.isEmpty ? "" : marker + " ")))
                out.append(t)
            case .table(let rows, _):
                for (r, row) in rows.enumerated() {
                    if r > 0 { out.append(AttributedString("\n")) }
                    for (c, cell) in row.enumerated() {
                        if c > 0 { out.append(AttributedString(" | ")) }
                        out.append(cell)
                    }
                }
            }
        }
        return out
    }

    /// Alleen de platte tekst (voor zoekfragmenten e.d.).
    public static func plain(_ html: String) -> String {
        String(attributed(html).characters)
    }

    private struct Style {
        var intent: InlinePresentationIntent = []
        var underline = false
        var strike = false
        var link: URL?
        var color: Color?
        var scale: CGFloat = 1
    }

    /// Verzamelt alinea's; [current] is de tekst die nog niet is afgesloten.
    private final class Builder {
        var paragraphs: [RichParagraph] = []
        var current = AttributedString()
        /// Bij welk lijstpunt de huidige tekst hoort (nil = gewone alinea).
        var item: (marker: String, depth: Int)?
        var listStack: [(ordered: Bool, n: Int)] = []

        func flush() {
            let t = RichText.trimNewlines(current)
            current = AttributedString()
            guard !t.characters.isEmpty else { return }
            if let item { paragraphs.append(.item(marker: item.marker, depth: item.depth, text: t)) }
            else { paragraphs.append(.text(t)) }
        }

        var atLineStart: Bool { current.characters.isEmpty || current.characters.last == "\n" }

        func newline() {
            if let last = current.characters.last, last != "\n" { current.append(AttributedString("\n")) }
        }
    }

    private static let blockTags: Set<String> = ["p", "div", "ul", "ol", "li", "h1", "h2", "h3", "h4", "h5", "h6", "pre", "table", "tr", "center", "hr", "dl", "dd", "dt"]

    private static func append(_ text: String, _ b: Builder, _ s: Style) {
        var a = AttributedString(text)
        if !s.intent.isEmpty { a.inlinePresentationIntent = s.intent }
        if s.underline { a.underlineStyle = .single }
        if s.strike { a.strikethroughStyle = .single }
        // Links onderstreept, zoals in de Android-app: alleen met kleur zijn ze niet in elke stijl herkenbaar.
        if let l = s.link { a.link = l; a.underlineStyle = .single }
        if let c = s.color { a.foregroundColor = c }
        if s.scale != 1 { a.font = .system(size: 17 * s.scale) }
        b.current.append(a)
    }

    private static func walk(_ el: Element, _ b: Builder, _ style: Style) {
        for node in el.getChildNodes() {
            if let t = node as? TextNode {
                // Witruimte samenvoegen zoals een browser, behalve in <pre>.
                var text = t.getWholeText()
                if !inPre(t) {
                    text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                    if b.atLineStart { text = String(text.drop { $0 == " " }) }
                    // Witruimte tussen de punten van een lijst hoort nergens bij.
                    if (el.tagName() == "ul" || el.tagName() == "ol") && text.trimmingCharacters(in: .whitespaces).isEmpty { continue }
                }
                if !text.isEmpty { append(text, b, style) }
                continue
            }
            guard let e = node as? Element else { continue }
            let tag = e.tagName()
            var s = style
            switch tag {
            case "br":
                // Een <br> direct in een lijst (tussen de punten) geeft geen lege regel.
                if el.tagName() == "ul" || el.tagName() == "ol" { continue }
                b.current.append(AttributedString("\n")); continue
            case "script", "style", "img", "iframe": continue
            case "hr": b.newline(); append("────────", b, Style(color: .secondary)); b.current.append(AttributedString("\n")); continue
            case "b", "strong": s.intent.insert(.stronglyEmphasized)
            case "i", "em": s.intent.insert(.emphasized)
            case "u", "ins": s.underline = true
            case "s", "strike", "del": s.strike = true
            case "code", "pre", "tt": s.intent.insert(.code)
            case "a":
                let href = e.abs("href")
                if let u = URL(string: ForumParser.fixUrl(href)), !href.isEmpty { s.link = u }
            case "h1", "h2", "h3", "h4": s.intent.insert(.stronglyEmphasized); s.scale = tag == "h1" ? 1.3 : 1.15
            default: break
            }
            if let c = colorOf(e) { s.color = c }
            if let size = sizeOf(e) { s.scale = size }

            switch tag {
            case "table":
                // Een tabel wordt een eigen stuk, met de cellen apart opgemaakt.
                b.flush()
                let rows = tableRows(e, s)
                if !rows.isEmpty {
                    let header = e.all("tr").first.map { tr in
                        let cells = tr.children().array().filter { $0.tagName() == "td" || $0.tagName() == "th" }
                        return !cells.isEmpty && cells.allSatisfy { $0.tagName() == "th" }
                    } ?? false
                    b.paragraphs.append(.table(rows: rows, header: header))
                }
            case "ul", "ol":
                // De lijst begint een nieuw stuk; tekst ervoor (ook van een bovenliggend punt) eerst afsluiten.
                b.flush()
                let outer = b.item
                b.listStack.append((tag == "ol", 0))
                walk(e, b, s)
                b.flush()
                b.listStack.removeLast()
                // Tekst na een geneste lijst hoort nog bij het bovenliggende punt (zonder nieuw bolletje).
                b.item = outer.map { (marker: "", depth: $0.depth) }
            case "li":
                b.flush()
                let depth = max(0, b.listStack.count - 1)
                var marker = "•"
                if var top = b.listStack.popLast() {
                    top.n += 1
                    if top.ordered { marker = "\(top.n)." }
                    b.listStack.append(top)
                }
                let outer = b.item
                b.item = (marker, depth)
                walk(e, b, s)
                b.flush()
                b.item = outer
            default:
                let isBlock = blockTags.contains(tag) || e.classes.contains("kmsgtext-code")
                if isBlock { b.newline() }
                walk(e, b, s)
                if isBlock { b.newline() }
                if tag == "p" { b.current.append(AttributedString("\n")) }
            }
        }
    }

    /// De rijen van een tabel; elke cel (td/th) apart opgemaakt. Lege rijen vallen weg.
    private static func tableRows(_ table: Element, _ style: Style) -> [[AttributedString]] {
        table.all("tr").compactMap { tr in
            let cells = tr.children().array().filter { $0.tagName() == "td" || $0.tagName() == "th" }
            let row: [AttributedString] = cells.map { cell in
                let cb = Builder()
                var s = style
                if cell.tagName() == "th" { s.intent.insert(.stronglyEmphasized) }
                walk(cell, cb, s)
                cb.flush()
                return joined(cb.paragraphs)
            }
            return row.allSatisfy { $0.characters.isEmpty } ? nil : row
        }
    }

    private static func inPre(_ node: Node) -> Bool {
        var p = node.parent()
        while let e = p as? Element {
            if e.tagName() == "pre" { return true }
            p = e.parent()
        }
        return false
    }

    /// Kleur uit style="color: #ff0000" of style="color:red" (Kunena maakt [color=…] zo op).
    private static func colorOf(_ e: Element) -> Color? {
        let style = e.at("style").lowercased()
        guard let v = regex(#"(?:^|;)\s*color\s*:\s*([^;]+)"#).group(1, in: style)?.trimmed else { return nil }
        if v.hasPrefix("#") {
            var hex = String(v.dropFirst())
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            guard hex.count == 6, let n = UInt32(hex, radix: 16) else { return nil }
            let c = Color(red: Double((n >> 16) & 0xff) / 255, green: Double((n >> 8) & 0xff) / 255, blue: Double(n & 0xff) / 255)
            // Zwart en bijna-zwart niet afdwingen: dan blijft de tekst leesbaar in de donkere modus.
            return (n & 0xf0f0f0) == 0 ? nil : c
        }
        let named: [String: Color] = ["red": .red, "green": .green, "blue": .blue, "orange": .orange, "purple": .purple,
                                      "yellow": .yellow, "gray": .gray, "grey": .gray, "brown": .brown, "pink": .pink,
                                      "darkred": .red, "darkblue": .blue, "darkgreen": .green, "navy": .blue]
        return named[v]
    }

    /// Lettergrootte uit style="font-size: 150%" of de klassen van [size=…].
    private static func sizeOf(_ e: Element) -> CGFloat? {
        let style = e.at("style").lowercased()
        if let pct = regex(#"font-size\s*:\s*(\d+)%"#).group(1, in: style).flatMap(Double.init) {
            return CGFloat(min(2, max(0.7, pct / 100)))
        }
        if let em = regex(#"font-size\s*:\s*([\d.]+)em"#).group(1, in: style).flatMap(Double.init) {
            return CGFloat(min(2, max(0.7, em)))
        }
        return nil
    }

    fileprivate static func trimNewlines(_ s: AttributedString) -> AttributedString {
        var s = s
        while let f = s.characters.first, f == "\n" || f == " " { s.removeSubrange(s.startIndex..<s.index(afterCharacter: s.startIndex)) }
        while let l = s.characters.last, l == "\n" || l == " " {
            s.removeSubrange(s.index(beforeCharacter: s.endIndex)..<s.endIndex)
        }
        // Drie of meer regeleinden achter elkaar → twee.
        guard String(s.characters).contains("\n\n\n") else { return s }
        var result = AttributedString()
        var newlines = 0
        for run in s.runs {
            let sub = s[run.range]
            var piece = AttributedString()
            for ch in sub.characters {
                if ch == "\n" { newlines += 1; if newlines > 2 { continue } } else { newlines = 0 }
                var a = AttributedString(String(ch))
                a.mergeAttributes(run.attributes)
                piece.append(a)
            }
            result.append(piece)
        }
        return result
    }
}
#endif
