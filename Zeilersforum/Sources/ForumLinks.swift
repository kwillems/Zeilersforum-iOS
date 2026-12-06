import Foundation

/// Pagina's en het adres van de vereniging Zeilersforum.nl, die de app aanbiedt. Dezelfde pagina's staan in
/// App Store Connect (privacybeleid) en in de Play Console.
enum ForumLinks {
    static let contactEmail = "info@zeilersforum.nl"
    static let rules = URL(string: "https://zeilersforum.nl/index.php/informatie-hoofdmenu-38/forumregels")!
    static let childSafety = URL(string: "https://zeilersforum.nl/index.php/informatie-hoofdmenu-38/kindveiligheid")!
    static let privacy = URL(string: "https://zeilersforum.nl/index.php/informatie-hoofdmenu-38/privacy")!

    /// Een e-mail aan de beheerders, met onderwerp en eventueel al een tekst.
    static func mail(subject: String, body: String = "") -> URL {
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = contactEmail
        c.queryItems = [URLQueryItem(name: "subject", value: subject)]
            + (body.isEmpty ? [] : [URLQueryItem(name: "body", value: body)])
        return c.url!
    }
}
