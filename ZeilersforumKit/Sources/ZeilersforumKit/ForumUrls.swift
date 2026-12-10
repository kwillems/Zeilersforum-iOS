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

/// Volgt een doorverwijzing alleen als die weer via https naar het forum gaat; anders stopt het verzoek
/// bij de doorverwijzing. Zo kan een inlog of formulier nooit bij een andere site uitkomen.
final class ForumOnlyRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        ForumUrls.isForum(request.url) ? request : nil
    }
}
