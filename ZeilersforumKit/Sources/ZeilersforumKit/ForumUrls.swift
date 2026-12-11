import Foundation

/// Eén vaste grens voor alles wat met het forum praat (veiligheidsreview 3.1.0, H-01/M-01):
/// verzoeken met cookies of een wachtwoord gaan alleen via https naar zeilersforum.nl, ook na een doorverwijzing.
/// Gelijk aan ForumUrls.kt in de Android-app.
public enum ForumUrls {
    public static let host = "zeilersforum.nl"

    public static func isForumHost(_ h: String?) -> Bool {
        guard let h = h?.lowercased() else { return false }
        return h == host || h == "www.\(host)"
    }

    /// https, zeilersforum.nl (of www.), standaardpoort en geen gebruikersnaam of wachtwoord in het adres.
    public static func isForum(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", isForumHost(url.host) else { return false }
        return url.user == nil && url.password == nil && (url.port == nil || url.port == 443)
    }

    public static func isForum(_ url: String) -> Bool { isForum(URL(string: url)) }

    /// Cookie van het forum zelf: precies zeilersforum.nl of een subdomein ervan, niet een naam die er alleen op
    /// lijkt, zoals "xzeilersforum.nl" (broncodereview iOS, 04).
    public static func isForumCookieDomain(_ domain: String) -> Bool {
        let d = domain.lowercased().hasPrefix(".") ? String(domain.lowercased().dropFirst()) : domain.lowercased()
        return d == host || d.hasSuffix("." + host)
    }
    public static func isForumCookie(_ c: HTTPCookie) -> Bool { isForumCookieDomain(c.domain) }

    /// Het adres van een formulier (zoals inloggen) uit de pagina, maar alleen als het naar het forum gaat.
    public static func formAction(_ action: String, fallback: String) -> String {
        isForum(action) ? action : fallback
    }

    /// Foto's en andere media: http wordt https (iOS laat onversleuteld verkeer toch niet toe).
    public static func secureMedia(_ url: URL) -> URL {
        guard url.scheme?.lowercased() == "http", var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        c.scheme = "https"
        if c.port == 80 { c.port = nil }
        return c.url ?? url
    }
}

extension ForumUrls {
    /// Een forumlink (uit een bericht) die in de app mag openen: alleen een **onderwerp** om te lezen
    /// (/index.php/forum-…/…/123-titel, eventueel /unread). Van het adres blijven alleen ?start= (de pagina) en een
    /// berichtnummer als #anker over; andere parameters gaan weg. Zo kan een link de app niet met jouw inlog een
    /// actie laten uitvoeren (hertoets 3). Gelijk aan ForumUrls.deepLink in de Android-app. Anders nil.
    public static func readLink(_ raw: String) -> String? {
        guard let c = URLComponents(string: raw), let scheme = c.scheme?.lowercased(), scheme == "http" || scheme == "https",
              isForumHost(c.host), c.user == nil, c.password == nil,
              c.port == nil || c.port == (scheme == "https" ? 443 : 80) else { return nil }
        let segs = c.path.split(separator: "/").map(String.init)
        guard segs.count >= 3, segs[0] == "index.php", segs[1].hasPrefix("forum-") else { return nil }
        let topic = segs.last == "unread" ? Array(segs.dropLast()) : segs
        guard topic.count >= 4, let last = topic.last, last.range(of: #"^\d+-[^/]*$"#, options: .regularExpression) != nil else { return nil }
        var out = URLComponents()
        out.scheme = "https"; out.host = host; out.percentEncodedPath = c.percentEncodedPath
        if let start = c.queryItems?.first(where: { $0.name == "start" })?.value, !start.isEmpty, start.allSatisfy(\.isNumber) {
            out.queryItems = [URLQueryItem(name: "start", value: start)]
        }
        if let f = c.fragment, !f.isEmpty, f.allSatisfy(\.isNumber) { out.fragment = f }
        return out.string
    }
}

/// Soorten links die de app mag openen (veiligheidsreview, N-01). Een link in een bericht kan ook tel:, sms:,
/// itms-services: of de eigen link van een andere app zijn; die opent de app niet. Gelijk aan ForumLinks.isSafe
/// in de Android-app.
public enum SafeLinks {
    public static let schemes: Set<String> = ["https", "http", "mailto"]
    public static func isSafe(_ url: URL) -> Bool { schemes.contains(url.scheme?.lowercased() ?? "") }
}

/// Volgt een doorverwijzing alleen als die weer via https naar het forum gaat; anders stopt het verzoek
/// bij de doorverwijzing. Zo kan een inlog of formulier nooit bij een andere site uitkomen.
final class ForumOnlyRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        ForumUrls.isForum(request.url) ? request : nil
    }
}

/// Adressen in het eigen netwerk van de lezer (router, NAS, printer) en het toestel zelf. Foto's daarvan haalt
/// de app niet op: een bericht kan anders via de telefoon van een lezer apparaten in diens thuisnetwerk
/// aanspreken (veiligheidsreview, M-03). Gelijk aan PrivateAddresses in de Android-app.
public enum PrivateAddresses {
    /// Een IPv4- of IPv6-adres als tekst.
    public static func isPrivate(_ ip: String) -> Bool {
        var v4 = in_addr()
        if inet_pton(AF_INET, ip, &v4) == 1 {
            let b = withUnsafeBytes(of: v4.s_addr) { Array($0) }
            let (x, y) = (Int(b[0]), Int(b[1]))
            return x == 0 || x == 10 || x == 127 || (x == 100 && (64...127).contains(y)) || (x == 169 && y == 254)
                || (x == 172 && (16...31).contains(y)) || (x == 192 && y == 168) || x >= 224
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, ip, &v6) == 1 {
            let b = withUnsafeBytes(of: v6) { Array($0) }
            if b.allSatisfy({ $0 == 0 }) || (b[0..<15].allSatisfy { $0 == 0 } && b[15] == 1) { return true } // :: en ::1
            if b[0] & 0xFE == 0xFC { return true }                       // fc00::/7
            if b[0] == 0xFE && b[1] & 0xC0 == 0x80 { return true }        // fe80::/10
            if b[0] == 0xFF { return true }                               // multicast
            if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xFF && b[11] == 0xFF {  // ::ffff:a.b.c.d
                return isPrivate("\(b[12]).\(b[13]).\(b[14]).\(b[15])")
            }
            return false
        }
        return false
    }

    /// Wijst deze naam (of dit adres) naar het eigen netwerk? Ook "localhost" en namen op .local.
    /// Lukt het opzoeken niet, dan true: bij twijfel niet ophalen (broncodereview iOS, 02).
    public static func hostIsPrivate(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h == "localhost" || h.hasSuffix(".localhost") || h.hasSuffix(".local") { return true }
        var hints = addrinfo(); hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(h, nil, &hints, &res) == 0, let first = res else { return true }
        defer { freeaddrinfo(first) }
        var p: UnsafeMutablePointer<addrinfo>? = first
        while let ai = p {
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(ai.pointee.ai_addr, ai.pointee.ai_addrlen, &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0,
               isPrivate(String(cString: buf)) { return true }
            p = ai.pointee.ai_next
        }
        return false
    }
}

/// Leest hooguit [max] bytes uit een stroom (bijvoorbeeld een foto van een andere site). Meer dan [max]: nil,
/// en er wordt niet verder gelezen. Ook als de server vooraf geen grootte opgeeft (hertoets, R-01).
public func collectAtMost<S: AsyncSequence>(_ bytes: S, max: Int) async throws -> Data? where S.Element == UInt8 {
    // In blokken van 64 kB naar Data: byte voor byte toevoegen is merkbaar trager bij forumpagina's.
    var data = Data()
    var block = [UInt8]()
    block.reserveCapacity(65_536)
    for try await b in bytes {
        block.append(b)
        if block.count == 65_536 {
            if data.count + block.count > max { return nil }
            data.append(contentsOf: block)
            block.removeAll(keepingCapacity: true)
        }
    }
    if data.count + block.count > max { return nil }
    data.append(contentsOf: block)
    return data
}
