import Foundation

/// Eén regel in een lijst met onderwerpen (recent, categorie, mijn onderwerpen).
public struct TopicSummary: Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var url: String
    public var preview: String
    public var category: String
    public var author: String
    public var startedAt: String
    public var replies: Int
    public var views: Int
    public var lastPostBy: String
    public var lastPostAt: String
    public var lastPostAgo: String
    /// Link naar de pagina met het laatste bericht (bevat ?start=…).
    public var lastPostUrl: String
    public var hasAttachment: Bool
    /// Aantal nieuwe berichten sinds je laatste bezoek ("(2 Nieuw)" op de site); 0 = geen.
    public var newCount: Int
    /// Vastgezet onderwerp (lichtgeel op de site).
    public var sticky: Bool = false
    /// Aantallen zoals de site ze toont, ook afgekort ("10.1K"); bekeken in hoofdletters.
    public var repliesText: String = ""
    public var viewsText: String = ""
}

public struct TopicsPage: Sendable {
    public var topics: [TopicSummary]
    public var page: Int
    public var totalPages: Int
    public var perPage: Int
    /// Subcategorieën boven de onderwerpen (bij een categoriepagina).
    public var subcategories: [Category]
    /// Link "Nieuw onderwerp" (alleen als je bent ingelogd en het mag).
    public var createUrl: String?
    public var title: String
    public var loggedIn: Bool
    /// Knop "Markeer forum als gelezen" van een categorie (alleen ingelogd; met de beveiligingscode van de site).
    public var markReadUrl: String? = nil
    /// Sessie waarin de pagina is opgehaald; de knoppen erop (met de beveiligingscode van die sessie) worden alleen in
    /// die sessie gebruikt. nil = niet vers opgehaald (opgeslagen kopie): dan eerst verversen. Zelfde als Android.
    public var session: Int? = nil
}

public enum MemberRole: String, Sendable {
    case admin = "Websitebeheerder"
    case globalModerator = "Algemene moderator"
    case moderator = "Moderator"
    case user = "Gebruiker"
    case banned = "Geblokkeerd"
}

public struct OnlineMember: Hashable, Sendable {
    public var name: String
    public var profileUrl: String
    public var role: MemberRole
}

public struct Category: Hashable, Sendable, Identifiable {
    public var id: String { url }
    public var name: String
    public var url: String
    public var description: String
    public var topics: String
    public var replies: String
    public var lastTopic: String
    public var lastBy: String
    public var lastAgo: String
    public var lastUrl: String?
    public var children: [Link]
}

public struct Link: Hashable, Sendable, Identifiable {
    public var id: String { url }
    public var title: String
    public var url: String
    public init(title: String, url: String) { self.title = title; self.url = url }
}

public struct Section: Hashable, Sendable, Identifiable {
    public var id: String { url + name }
    public var name: String
    public var url: String
    public var categories: [Category]
}

public struct SearchResult: Hashable, Sendable, Identifiable {
    public var id: String { url }
    public var title: String
    public var url: String
    public var author: String
    public var avatar: String?
    public var date: String
    public var dateAgo: String
    public var snippetHtml: String
    public var category: String
}

public struct SearchPage: Sendable {
    public var results: [SearchResult]
    public var page: Int
    public var totalPages: Int
    public var total: Int
}

/// Een te verzenden forumformulier (reactie, nieuw onderwerp, bewerken, privébericht).
public struct PostForm: Sendable {
    public var postUrl: String
    /// Verborgen velden en gekozen waarden, in de volgorde van het formulier.
    public var fields: [(String, String)]
    public var subject: String
    /// Huidige tekst (BBCode) bij het bewerken van een bericht.
    public var message: String = ""
    /// false als de site het onderwerpveld grijs maakt (bewerken van een reactie).
    public var subjectEditable: Bool = true
    /// Bijlagen die al bij het bericht horen (bij bewerken).
    public var attachments: [FormAttachment] = []
    /// Sessie waarin het formulier is opgehaald. Versturen gebeurt alleen in diezelfde sessie: wie intussen
    /// uitlogt of van account wisselt, kan het niet meer namens het nieuwe account versturen (broncodereview, 01).
    public var session: Int?
    /// De smileys van het forum (uit de smileybalk van het formulier), met hun code.
    public var smileys: [Smiley] = []

    public func field(_ name: String) -> String? { fields.first { $0.0 == name }?.1 }
}

/// Smiley van het forum: code (bijv. ":laugh:") en het plaatje.
public struct Smiley: Hashable, Sendable {
    public var code: String
    public var image: String
}

/// Bestaande bijlage in het bewerkformulier. De site houdt hem alleen als het vakje
/// attachment[id] wordt meegestuurd; weglaten = verwijderen.
public struct FormAttachment: Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var url: String
    public var thumb: String?
    public var keepField: String { "attachment[\(id)]" }
}

/// Inhoud van een bericht, opgesplitst in blokken.
public indirect enum Block: Hashable, Sendable {
    /// Opgemaakte tekst als (vereenvoudigde) HTML.
    case text(String)
    case image(src: String, link: String?)
    /// Citaat; [author] uit de regel "X schreef :" erboven (nil als die er niet staat).
    case quote([Block], author: String? = nil)
    /// Spoiler ([spoiler=titel]…[/spoiler]): ingeklapt tot je hem opent. [title] nil = zonder eigen titel.
    case spoiler(title: String?, blocks: [Block])
    case video(String)
}

public struct Attachment: Hashable, Sendable {
    public var url: String
    public var thumb: String?
    public var name: String

    public var isImage: Bool {
        let ext: (String) -> String = { ($0 as NSString).pathExtension.lowercased() }
        let images: Set<String> = ["jpg", "jpeg", "png", "gif", "webp", "bmp"]
        return images.contains(ext(name)) || images.contains(ext(url))
    }
}

public struct Post: Hashable, Sendable, Identifiable {
    public var id: String
    public var author: String
    public var avatar: String?
    public var rank: String
    public var postCount: String
    public var online: Bool
    public var date: String
    public var dateAgo: String
    public var title: String
    public var blocks: [Block]
    public var attachments: [Attachment]
    /// Platte tekst van het bericht, voor citeren en delen.
    public var plainText: String
    /// Link "Bewerk" (alleen bij je eigen berichten, zolang de site het toestaat).
    public var editUrl: String?
    /// Link "Verwijder".
    public var deleteUrl: String?
    /// Link "Rapporteren aan moderator" (alleen als je bent ingelogd).
    public var reportUrl: String? = nil
    /// Verwijderd bericht: alleen moderators zien het nog, het forum markeert het met table.kmsg.kdeleted.
    public var deleted: Bool = false
}

public struct TopicPage: Sendable {
    public var title: String
    public var url: String
    public var posts: [Post]
    /// 1-gebaseerd.
    public var page: Int
    public var totalPages: Int
    public var perPage: Int
    public var replyUrl: String?
    public var loggedIn: Bool
    /// "Wie leest er mee?" (alleen als je bent ingelogd).
    public var readers: [OnlineMember]?
    /// Forum (categorie) waarin het onderwerp staat, uit het kruimelpad.
    public var forumName: String
    public var forumUrl: String?
    /// Favoriet en abonnement (alleen als je bent ingelogd; de knoppen van de site zelf).
    public var flags = TopicFlags()
    /// Sessie waarin de pagina is opgehaald (zie TopicsPage.session); voor favoriet, abonnement en verwijderen.
    public var session: Int? = nil
}

/// De knoppen "Favoriet" en "Abonneer" van een onderwerp, met de beveiligingscode van de site. Is het al gekozen,
/// dan wijst de link naar het terugdraaien (task-unfavorite, task-unsubscribe). Zelfde als in de Android-app.
public struct TopicFlags: Sendable, Equatable {
    public var favoriteUrl: String?
    public var isFavorite = false
    public var subscribeUrl: String?
    public var isSubscribed = false
    public var hasAny: Bool { favoriteUrl != nil || subscribeUrl != nil }
    public init(favoriteUrl: String? = nil, isFavorite: Bool = false, subscribeUrl: String? = nil, isSubscribed: Bool = false) {
        self.favoriteUrl = favoriteUrl; self.isFavorite = isFavorite; self.subscribeUrl = subscribeUrl; self.isSubscribed = isSubscribed
    }
}

// MARK: - Privéberichten (uddeIM)

/// Postvak in, verzonden, of de prullenbak (verwijderde berichten, 48 uur bewaard op de site).
public enum PmBox: Sendable { case inbox, outbox, trash }

public struct PmSummary: Hashable, Sendable, Identifiable {
    public var id: String
    /// Afzender (postvak in) of ontvanger (verzonden).
    public var partner: String
    public var partnerUrl: String?
    public var partnerOnline: Bool
    public var preview: String
    public var date: String
    /// Postvak in: nog niet gelezen. Verzonden: de ontvanger heeft het nog niet gelezen.
    public var unread: Bool
    /// Prullenbak: dit bericht heb ik zelf verstuurd (aan `partner`); anders ontvangen (van `partner`).
    public var sent: Bool = false
}

public struct PmPage: Sendable {
    public var items: [PmSummary]
    public var page: Int
    public var totalPages: Int
    public var total: Int
}

public struct PmMessage: Sendable {
    public var id: String
    public var partner: String
    public var partnerUrl: String?
    public var avatar: String?
    public var date: String
    public var blocks: [Block]
    /// Antwoordformulier onder het bericht (alleen bij ontvangen berichten).
    public var replyForm: PostForm?
    public var plainText: String
}

public enum PostOrder: String, Sendable, CaseIterable, Identifiable {
    case oldestFirst, newestFirst
    public var id: String { rawValue }
}

/// Hoe ver zoeken teruggaat. Alles doorzoeken kost het forum ~20 s, het afgelopen jaar ~1 s.
public enum SearchPeriod: String, Sendable, CaseIterable {
    case year = "365"
    case all = "all"
    public var label: String { self == .year ? "Afgelopen jaar" : "Alles" }
}

public struct NotLoggedInError: LocalizedError {
    public init() {}
    public var errorDescription: String? { "Niet ingelogd" }
}

public struct ForumError: LocalizedError {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Namen van leden die je negeert tellen zonder verschil tussen hoofd- en kleine letters
/// (zoals IgnoredUsers.key in de Android-app).
public enum IgnoredNames {
    public static func key(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
}
