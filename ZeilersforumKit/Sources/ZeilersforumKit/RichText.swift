#if canImport(SwiftUI)
import Foundation
import SwiftSoup
import SwiftUI

/// Zet de (vereenvoudigde) HTML van een tekstblok om in een AttributedString voor SwiftUI:
/// vet, cursief, onderstreept, doorgehaald, links, kleur, lijsten, koppen en code.
public enum RichText {

    public static func attributed(_ html: String) -> AttributedString {
        guard let doc = try? SwiftSoup.parseBodyFragment(html, ForumParser.base), let body = doc.body() else {
            return AttributedString(html)
        }
        var out = AttributedString()
        var ctx = Context()
        walk(body, &out, &ctx, Style())
        // Witregels aan begin en eind weghalen, en meer dan één lege regel samenvoegen.
        return trimNewlines(out)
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

    private struct Context {
        var listStack: [(ordered: Bool, n: Int)] = []
    }

    private static let blockTags: Set<String> = ["p", "div", "ul", "ol", "li", "h1", "h2", "h3", "h4", "h5", "h6", "pre", "table", "tr", "center", "hr", "dl", "dd", "dt"]

    private static func newline(_ out: inout AttributedString) {
        if let last = out.characters.last, last != "\n" { out.append(AttributedString("\n")) }
    }

    private static func append(_ text: String, _ out: inout AttributedString, _ s: Style) {
        var a = AttributedString(text)
        if !s.intent.isEmpty { a.inlinePresentationIntent = s.intent }
        if s.underline { a.underlineStyle = .single }
        if s.strike { a.strikethroughStyle = .single }
        if let l = s.link { a.link = l }
        if let c = s.color { a.foregroundColor = c }
        if s.scale != 1 { a.font = .system(size: 17 * s.scale) }
        out.append(a)
    }

    private static func walk(_ el: Element, _ out: inout AttributedString, _ ctx: inout Context, _ style: Style) {
        for node in el.getChildNodes() {
            if let t = node as? TextNode {
                // Witruimte samenvoegen zoals een browser, behalve in <pre>.
                var text = t.getWholeText()
                if !inPre(t) {
                    text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                    if out.characters.last == "\n" || out.characters.isEmpty { text = String(text.drop { $0 == " " }) }
                }
                if !text.isEmpty { append(text, &out, style) }
                continue
            }
            guard let e = node as? Element else { continue }
            let tag = e.tagName()
            var s = style
            switch tag {
            case "br": out.append(AttributedString("\n")); continue
            case "script", "style", "img", "iframe": continue
            case "hr": newline(&out); append("────────", &out, Style(color: .secondary)); out.append(AttributedString("\n")); continue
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

            let isBlock = blockTags.contains(tag) || e.classes.contains("kmsgtext-code")
            if isBlock { newline(&out) }
            switch tag {
            case "ul", "ol":
                ctx.listStack.append((tag == "ol", 0))
                walk(e, &out, &ctx, s)
                ctx.listStack.removeLast()
            case "li":
                let depth = max(0, ctx.listStack.count - 1)
                var bullet = "•"
                if var top = ctx.listStack.popLast() {
                    top.n += 1
                    if top.ordered { bullet = "\(top.n)." }
                    ctx.listStack.append(top)
                }
                append(String(repeating: "    ", count: depth) + bullet + " ", &out, style)
                walk(e, &out, &ctx, s)
            default:
                walk(e, &out, &ctx, s)
            }
            if isBlock { newline(&out) }
            if tag == "p" { out.append(AttributedString("\n")) }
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

    private static func trimNewlines(_ s: AttributedString) -> AttributedString {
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
