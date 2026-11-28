import Foundation
import SwiftSoup

// Kleine hulpjes zodat de parser niet vol `try?` staat. Een fout in een selector betekent "niets gevonden".

extension Element {
    func all(_ query: String) -> [Element] { (try? select(query).array()) ?? [] }
    public func one(_ query: String) -> Element? { try? select(query).first() }
    var txt: String { (try? text()) ?? "" }
    func at(_ name: String) -> String { (try? attr(name)) ?? "" }
    func abs(_ name: String) -> String { (try? absUrl(name)) ?? "" }
    var classes: String { (try? className()) ?? "" }
    var innerHtml: String { (try? html()) ?? "" }
    var outer: String { (try? outerHtml()) ?? "" }
    var nextSibling: Element? { try? nextElementSibling() }
    var clone: Element { copy() as! Element }

    /// Alle tekst inclusief witruimte en regeleinden (zoals jsoup wholeText()).
    var wholeTextContent: String {
        getChildNodes().map { node -> String in
            if let t = node as? TextNode { return t.getWholeText() }
            if let e = node as? Element { return e.wholeTextContent }
            return ""
        }.joined()
    }
}

public func parseDoc(_ html: String, _ url: String = ForumParser.base) -> Document {
    (try? SwiftSoup.parse(html, url)) ?? Document(url)
}

// MARK: - Reguliere expressies

func regex(_ pattern: String, caseInsensitive: Bool = false) -> NSRegularExpression {
    try! NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
}

extension NSRegularExpression {
    /// Groepen van de eerste treffer (index 0 = hele treffer), of nil.
    func groups(in s: String) -> [String]? {
        guard let m = firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            Range(m.range(at: i), in: s).map { String(s[$0]) } ?? ""
        }
    }

    func group(_ i: Int, in s: String) -> String? { groups(in: s)?[i] }

    func lastGroup(_ i: Int, in s: String) -> String? {
        guard let m = matches(in: s, range: NSRange(s.startIndex..., in: s)).last,
              let r = Range(m.range(at: i), in: s) else { return nil }
        return String(s[r])
    }

    func matches(_ s: String) -> Bool { firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }

    func replace(in s: String, with template: String) -> String {
        stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }

    /// Vervangt elke treffer door wat [transform] van de groepen maakt.
    func replace(in s: String, _ transform: ([String]) -> String) -> String {
        var out = ""
        var last = s.startIndex
        for m in matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let r = Range(m.range, in: s) else { continue }
            out += s[last..<r.lowerBound]
            let groups = (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
            out += transform(groups)
            last = r.upperBound
        }
        return out + s[last...]
    }
}

public extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilIfBlank: String? { trimmed.isEmpty ? nil : self }

    func removingPrefix(_ p: String) -> String { hasPrefix(p) ? String(dropFirst(p.count)) : self }
    func removingSuffix(_ p: String) -> String { hasSuffix(p) ? String(dropLast(p.count)) : self }

    /// Deel vóór het eerste [c] (of alles).
    func before(_ c: Character) -> String { firstIndex(of: c).map { String(self[..<$0]) } ?? self }
    /// Deel na het eerste [sep], of [fallback] als het er niet in staat.
    func after(_ sep: String, fallback: String? = nil) -> String {
        guard let r = range(of: sep) else { return fallback ?? self }
        return String(self[r.upperBound...])
    }
    func afterLast(_ c: Character) -> String { lastIndex(of: c).map { String(self[index(after: $0)...]) } ?? self }
    func beforeLast(_ c: Character) -> String { lastIndex(of: c).map { String(self[..<$0]) } ?? self }

    /// Minimale HTML-escape voor tekst die als HTML wordt doorgegeven.
    var htmlEscaped: String {
        replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
