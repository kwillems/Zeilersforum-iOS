import Foundation
import SwiftSoup

/// Leest de HTML-pagina's van zeilersforum.nl (Joomla + Kunena, template "blue_eagle").
/// Alles wat van de opbouw van de site afhangt, staat in dit bestand.
/// Overgenomen van ForumParser.kt in de Android-app; houd ze gelijk als de site verandert.
public enum ForumParser {

    public static let base = "https://zeilersforum.nl"

    // MARK: - Recente discussies (en andere onderwerpenlijsten)

    private static let newCountRe = regex(#"\(\s*(\d+)\s+nieuw\s*\)"#, caseInsensitive: true)

    public static func parseTopics(_ html: String, url: String) -> TopicsPage {
        parseTopics(parseDoc(html, url), url: url)
    }

    static func parseTopics(_ doc: Document, url: String) -> TopicsPage {
        let rows = doc.all("table#kflattable tr").filter { $0.one("a.ktopic-title") != nil }
        let topics: [TopicSummary] = rows.compactMap { row in
            guard let titleLink = row.one("a.ktopic-title") else { return nil }
            let topicUrl = titleLink.abs("href")
            // De site zet "(2 Nieuw)" achter de titel (sup.knewchar); los uitlezen en uit de titel halen.
            let newCount = newCountRe.group(1, in: row.all("sup.knewchar").map(\.txt).joined(separator: " ")).flatMap(Int.init)
                ?? newCountRe.group(1, in: titleLink.txt).flatMap(Int.init) ?? 0
            let titleCopy = titleLink.clone
            titleCopy.all("sup.knewchar").forEach { try? $0.remove() }
            let title = newCountRe.replace(in: titleCopy.txt, with: "").trimmed
            let lastLink = row.one("span.ktopic-latest-post a[href]")
            let date = row.one("span.ktopic-date")
            return TopicSummary(
                id: topicId(topicUrl),
                title: title,
                url: topicUrl,
                preview: titleLink.at("title").trimmed,
                category: row.one("span.ktopic-category a")?.txt ?? "",
                author: row.one("span.ktopic-by a")?.txt ?? "",
                startedAt: (row.one("span.ktopic-posted-time")?.txt ?? "").removingPrefix("Onderwerp gestart op").trimmed,
                replies: count(row.one("td.kcol-ktopicreplies strong")?.txt),
                views: count(row.one("span.ktopic-views-number")?.txt),
                lastPostBy: row.one("span.ktopic-latest-post a.kwho-user, span.ktopic-latest-post a[class^=kwho]")?.txt ?? "",
                lastPostAt: date?.txt ?? "",
                lastPostAgo: date?.at("title") ?? "",
                lastPostUrl: lastLink?.abs("href").nilIfBlank ?? topicUrl,
                hasAttachment: row.one("span.ktopicattach") != nil,
                newCount: newCount,
                // Kunena geeft vastgezette onderwerpen de rij-klasse krow1-stickymsg / krow2-stickymsg.
                sticky: row.classes.contains("stickymsg"),
                repliesText: (row.one("td.kcol-ktopicreplies strong")?.txt ?? "").trimmed,
                viewsText: (row.one("span.ktopic-views-number")?.txt ?? "").trimmed.uppercased()
            )
        }
        let (page, total) = pagination(doc)
        return TopicsPage(
            topics: topics,
            page: page,
            totalPages: total,
            perPage: perPage(doc, default: 40),
            subcategories: categoryRows(doc.all("table.kblocktable[id^=kcat] tr[id^=kcat]")),
            createUrl: doc.all("a[href]").map { $0.abs("href") }.first { $0.contains("/topic/create") || $0.contains("layout=create") },
            title: (doc.one("div.kheader h1 span, div.kheader h2 span, div.kheader h3 span")?.txt ?? "")
                .removingPrefix("Onderwerpen in de categorie:").trimmed,
            loggedIn: isLoggedIn(doc),
            markReadUrl: toolbarButton(doc, "/task-markread").map { fixUrl($0.abs("href")) }
        )
    }

    // MARK: - Forumindex en categorieën

    public static func parseIndex(_ html: String, url: String) -> [Section] {
        parseIndex(parseDoc(html, url), url: url)
    }

    static func parseIndex(_ doc: Document, url: String) -> [Section] {
        return doc.all("div.kblock[class*=kcategories-]").compactMap { block in
            guard let head = block.one("div.kheader h1 a, div.kheader h2 a") else { return nil }
            let cats = categoryRows(block.all("table.kblocktable tr[id^=kcat]"))
            return cats.isEmpty ? nil : Section(name: head.txt, url: head.abs("href"), categories: cats)
        }
    }

    private static func categoryRows(_ rows: [Element]) -> [Category] {
        rows.compactMap { row in
            guard let link = row.one("div.kthead-title a") else { return nil }
            let last = row.one("div.klatest-subject a")
            var lastTopic = (last?.at("title") ?? "").after("onderwerp '", fallback: last?.at("title") ?? "").removingSuffix("'")
            if lastTopic.trimmed.isEmpty { lastTopic = last?.txt ?? "" }
            var seen = Set<String>()
            let children = row.all("div.kcc-subcat a, .kcc-table a[href]")
                .filter { !$0.txt.trimmed.isEmpty && !$0.at("href").contains("#") }
                .map { Link(title: $0.txt, url: $0.abs("href")) }
                .filter { seen.insert($0.url).inserted }
            return Category(
                name: link.txt,
                url: link.abs("href"),
                description: row.one("div.kthead-desc")?.txt ?? "",
                topics: row.one("span.kcat-topics-number")?.txt ?? "",
                replies: row.one("span.kcat-replies-number")?.txt ?? "",
                lastTopic: lastTopic,
                lastBy: row.one("div.klatest-subject-by a")?.txt ?? "",
                lastAgo: row.one("div.klatest-subject-by span[title]")?.at("title") ?? "",
                lastUrl: last?.abs("href"),
                children: children
            )
        }
    }

    // MARK: - Zoeken

    public static func parseSearch(_ html: String, url: String) -> SearchPage {
        parseSearch(parseDoc(html, url), url: url)
    }

    static func parseSearch(_ doc: Document, url: String) -> SearchPage {
        let block = doc.one("div.ksearchresult")
        // Elk resultaat is een tabel met een kop (thead tr.ksth).
        let tables = (block?.all("table") ?? []).filter { t in
            t.children().array().contains { $0.tagName() == "thead" && $0.one("tr.ksth") != nil }
        }
        let results: [SearchResult] = tables.compactMap { t in
            guard let title = t.one("div.kresult-title a, span.kmsgtitle a") else { return nil }
            let date = t.one("span.kdate")
            var snippet = ""
            if let el = t.one("div.kmsgtext")?.clone {
                for img in el.all("img") {
                    if isSmiley(img) { try? img.replaceWith(TextNode(smileyText(img), nil)) } else { try? img.remove() }
                }
                el.all("div.kmsgtext-quote").forEach { try? $0.remove() }
                el.all("div.kspoiler").forEach { try? $0.replaceWith(TextNode("[spoiler]", nil)) }
                snippet = el.innerHtml
            }
            return SearchResult(
                title: title.txt,
                url: title.abs("href"),
                author: t.one("li.kpost-username a, li.kpost-username")?.txt ?? "",
                avatar: t.one("img.kavatar").map { fixUrl($0.abs("src")) },
                date: date?.txt ?? "",
                dateAgo: date?.at("title") ?? "",
                snippetHtml: snippet,
                category: t.one("div.resultcat a")?.txt ?? ""
            )
        }
        let nav = block?.one("ul.kpagination")
        let current = Int(nav?.one("span.pagenav")?.txt ?? "") ?? 1
        let maxPage = nav?.all(".pagenav").compactMap { Int($0.txt) }.max() ?? current
        let total = regex(#"van (\d+) resultaten"#).group(1, in: block?.txt ?? "").flatMap(Int.init) ?? results.count
        return SearchPage(results: results, page: current, totalPages: max(current, maxPage), total: total)
    }

    // MARK: - Een onderwerp

    public static func parseTopic(_ html: String, url: String) throws -> TopicPage {
        try parseTopic(parseDoc(html, url), url: url)
    }

    static func parseTopic(_ doc: Document, url: String) throws -> TopicPage {
        let title = doc.one("div.kheader h1 span").map { $0.txt.removingPrefix("Onderwerp:").trimmed }
            ?? doc.one("span.kmsgtitle")?.txt ?? ""

        var posts: [Post] = []
        // Elk bericht = een kop (div.kmsg-header) gevolgd door een table.kmsg.
        for header in doc.all("div.kmsg-header") {
            var el = header.nextSibling
            while let e = el, !(e.tagName() == "table" && e.hasClass("kmsg")) { el = e.nextSibling }
            guard let table = el else { continue }
            posts.append(parsePost(header: header, table: table))
        }

        let (page, total) = pagination(doc)
        let forum = pathwayForum(doc)
        if posts.isEmpty && doc.txt.contains("Toegang geweigerd") {
            throw ForumError("Toegang geweigerd")
        }
        return TopicPage(
            title: title,
            url: url,
            posts: posts,
            page: page,
            totalPages: total,
            perPage: perPage(doc, default: 25),
            replyUrl: findReplyUrl(doc),
            loggedIn: isLoggedIn(doc),
            readers: parseReaders(doc),
            forumName: forum?.txt.trimmed ?? "",
            forumUrl: forum.map { fixUrl($0.abs("href")) },
            flags: topicFlags(doc)
        )
    }

    /// Het formulier "Markeer alles als gelezen" op de forumindex (alleen ingelogd): actie + verborgen velden, met de
    /// beveiligingscode van de site. Zoals gezien op 13 december 2026: POST naar /index.php/forum-125, task=markread.
    public static func markAllReadForm(_ html: String, url: String) -> PostForm? {
        let doc = parseDoc(html, url)
        guard let f = doc.one("form[name=markAllForumsRead]") else { return nil }
        let fields = f.all("input[type=hidden]").filter { !$0.at("name").isEmpty }.map { ($0.at("name"), $0.at("value")) }
        guard fields.contains(where: { $0.0 == "task" && $0.1 == "markread" }) else { return nil }
        return PostForm(postUrl: fixUrl(f.abs("action")), fields: fields, subject: "")
    }

    /// De knoppen Favoriet en Abonneer (zie TopicFlags). "task-unfavorite" en "task-unsubscribe" bevatten
    /// "task-favorite" en "task-subscribe" niet, dus de twee standen zijn niet te verwarren.
    public static func topicFlags(_ html: String, url: String) -> TopicFlags { topicFlags(parseDoc(html, url)) }

    /// De knoppen van Kunena (knoppenbalk boven en onder een onderwerp of categorie). Alleen daar zoeken: een link in
    /// een bericht kan hetzelfde adres hebben, maar niet deze klasse in deze balk (veiligheidscheck 13 december 2026,
    /// V-02). Zelfde als Android.
    static func toolbarButton(_ doc: Document, _ hrefPart: String) -> Element? {
        doc.all("td.klist-actions-forum a.kicon-button, div.kmessage-buttons-row a.kicon-button")
            .first { $0.at("href").contains(hrefPart) }
    }

    static func topicFlags(_ doc: Document) -> TopicFlags {
        func find(_ kind: String) -> (String, Bool)? {
            if let a = toolbarButton(doc, "/task-un\(kind)") { return (fixUrl(a.abs("href")), true) }
            if let a = toolbarButton(doc, "/task-\(kind)") { return (fixUrl(a.abs("href")), false) }
            return nil
        }
        let fav = find("favorite"), sub = find("subscribe")
        return TopicFlags(favoriteUrl: fav?.0, isFavorite: fav?.1 ?? false, subscribeUrl: sub?.0, isSubscribed: sub?.1 ?? false)
    }

    /// Laatste categorie in het kruimelpad (het element vóór het onderwerp zelf).
    private static func pathwayForum(_ doc: Document) -> Element? {
        let links = doc.one("div.kforum-pathway")?.all("div.path-element a[href], div.path-element-first a[href]") ?? []
        return links.count >= 2 ? links[links.count - 2] : nil
    }

    /// Het blok "Wie leest er mee?" boven een onderwerp: een kop met daarna de namen
    /// (links naar profielen). Alleen aanwezig als je bent ingelogd.
    static func parseReaders(_ doc: Document) -> [OnlineMember]? {
        guard let heading = (try? doc.getElementsContainingOwnText("Wie leest er mee"))?.first() else { return nil }
        var links: [Element] = []
        // De namen staan in de elementen direct na de kop (of na het blok waar de kop in staat).
        var anchor: Element? = heading
        while let a = anchor, a.nextSibling == nil { anchor = a.parent() }
        var el = anchor?.nextSibling
        while let e = el, links.count < 500 {
            if e.hasClass("klist-actions") || e.hasClass("kblock") || e.one("table.kmsg, div.kmsg-header") != nil { break }
            let found = isProfileLink(e) ? [e] : e.all("a[href]").filter(isProfileLink)
            if found.isEmpty { break }
            links += found
            el = e.nextSibling
        }
        // Soms staan de namen in hetzelfde element als de kop.
        if links.isEmpty { links += heading.parent()?.all("a[href]").filter(isProfileLink) ?? [] }
        var seen = Set<String>()
        return links.map { OnlineMember(name: $0.txt.trimmed, profileUrl: fixUrl($0.abs("href")), role: roleOf($0)) }
            .filter { !$0.name.isEmpty && seen.insert($0.name).inserted }
    }

    private static func isProfileLink(_ a: Element) -> Bool {
        guard a.tagName() == "a" else { return false }
        if a.classes.contains("kwho-") { return true }
        let h = a.at("href")
        return h.contains("mijn-profiel") || h.contains("mijn-gegevens") || h.contains("comprofiler") || h.contains("/profile")
    }

    private static func roleOf(_ a: Element) -> MemberRole {
        if a.hasClass("kwho-admin") { return .admin }
        if a.hasClass("kwho-globalmoderator") { return .globalModerator }
        if a.hasClass("kwho-moderator") { return .moderator }
        if a.hasClass("kwho-banned") { return .banned }
        return .user
    }

    private static func parsePost(header: Element, table: Element) -> Post {
        let id = header.one("span[class^=kmsg-id] a[id]")?.id().nilIfBlank
            ?? (header.one("span[class^=kmsg-id] a")?.txt ?? "").removingPrefix("#")
        let dateEl = header.one("span.kmsgdate")
        let textEl = table.one("div.kmsgtext")
        let attachments: [Attachment] = table.all("div.kmsgattach ul.kfile-attach li").compactMap { li in
            guard let a = li.one("a[href]") else { return nil }
            return Attachment(
                url: fixUrl(a.abs("href")),
                thumb: li.one("img").map { fixUrl($0.abs("src")) },
                name: (a.at("title").nilIfBlank ?? a.txt).trimmed
            )
        }
        return Post(
            id: id,
            author: table.one("li.kpost-username a, li.kpost-username")?.txt ?? "",
            avatar: table.one("li.kpost-avatar img")?.abs("src").nilIfBlank.map(fixUrl),
            rank: table.one("li.kpost-userrank")?.txt ?? "",
            postCount: (table.one("li.kpost-userposts")?.txt ?? "").after(":").trimmed,
            online: table.one("span.kbuttononline-yes") != nil,
            date: dateEl?.txt ?? "",
            dateAgo: dateEl?.at("title") ?? "",
            title: header.one("span.kmsgtitle")?.txt ?? "",
            blocks: textEl.map(contentBlocks) ?? [],
            attachments: attachments,
            plainText: textEl.map(plainText) ?? "",
            editUrl: actionLink(table, "edit"),
            deleteUrl: actionLink(table, "delete"),
            reportUrl: table.one("a[href*=/report/]")?.abs("href").nilIfBlank,
            deleted: table.hasClass("kdeleted")
        )
    }

    /// Knop onder een bericht (Bewerk, Verwijder), herkenbaar aan het span erin.
    private static func actionLink(_ table: Element, _ kind: String) -> String? {
        table.all("a[href]").first { $0.one("span.\(kind)") != nil }?.abs("href").nilIfBlank
    }

    /// Je eigen avatar uit het profielblok bovenaan forumpagina's (alleen als je bent ingelogd).
    public static func myAvatar(_ doc: Document) -> String? {
        doc.all("#kprofilebox img, table.kprofilebox img, td.kprofileboxcnt img")
            .map { $0.abs("src") }
            .first { !$0.isEmpty && !$0.contains("/media/kunena/") }
            .map(fixUrl)
    }

    public static func myAvatar(_ html: String) -> String? { myAvatar(parseDoc(html)) }

    /// Avatar van [username] bij een zoekresultaat (reserve als het profielblok er niet is).
    public static func avatarOf(_ html: String, username: String) -> String? {
        let doc = parseDoc(html)
        return doc.all("a.kwho-user, a[class^=kwho-]").first { a in
            let hasAvatar = a.one("img.kavatar") != nil
            let name = a.at("href").afterLast("/").after("-")
            return hasAvatar && (name.caseInsensitiveCompare(username) == .orderedSame
                || a.at("title").localizedCaseInsensitiveContains("\(username)'s"))
        }?.one("img.kavatar").map { fixUrl($0.abs("src")) }
    }

    /// Ingelogd? Op forumpagina's via het profielblok van het forum: een gast krijgt daar "Welkom, Gasten"
    /// (div.k_guest). Dat werkt ook als alleen het forumgedeelte is opgehaald, waar het inlogveld van de
    /// website niet in staat. Op andere pagina's: geen inlogformulier met wachtwoordveld meer.
    public static func isLoggedIn(_ doc: Document) -> Bool {
        if doc.one("#kprofilebox") != nil { return doc.one("div.k_guest") == nil }
        return doc.one("input[name=passwd]") == nil && doc.body() != nil &&
            !doc.all("div.kmsg-header, table#kflattable, form").isEmpty
    }

    public static func isLoggedIn(_ html: String) -> Bool { isLoggedIn(parseDoc(html)) }

    /// De knop "Reageer" bovenaan het onderwerp; die is er alleen als je bent ingelogd.
    private static func findReplyUrl(_ doc: Document) -> String? {
        func pick(_ els: [Element]) -> String? {
            els.map { $0.abs("href") }.first { $0.contains("/reply") && !$0.contains("quote") }
        }
        return pick(doc.all("table.klist-actions a[href]")) ?? pick(doc.all("a[href]"))
    }

    private static func pagination(_ doc: Document) -> (Int, Int) {
        guard let nav = doc.one("td.klist-pages-all ul.kpagination") else { return (1, 1) }
        let current = Int(nav.one("span.pagenav")?.txt ?? "") ?? 1
        let maxPage = nav.all(".pagenav").compactMap { Int($0.txt) }.max() ?? current
        return (current, max(current, maxPage))
    }

    private static let startRe = regex(#"[?&]start=(\d+)"#)

    /// Aantal berichten per pagina, afgeleid uit de ?start= van een volgende pagina.
    private static func perPage(_ doc: Document, default def: Int) -> Int {
        guard let nav = doc.one("td.klist-pages-all ul.kpagination") else { return def }
        for a in nav.all("a.pagenav") {
            guard let n = Int(a.txt), let start = startRe.group(1, in: a.at("href")).flatMap(Int.init) else { continue }
            if n > 1 && start > 0 { return start / (n - 1) }
        }
        return def
    }

    // MARK: - Inhoud van een bericht

    static let smileyEmoji: [String: String] = [
        "smile": "🙂", "grin": "😁", "laughing": "😆", "wink": "😉", "silly": "😜",
        "tongue": "😛", "sad": "🙁", "angry": "😠", "blink": "😳", "blush": "😊",
        "cheerful": "😄", "cool": "😎", "devil": "😈", "dizzy": "😵", "ermm": "😕",
        "kissing": "😘", "pinch": "🤏", "shocked": "😲", "sick": "🤢", "sideways": "🙃",
        "unsure": "🤔", "w00t": "🤩", "wassat": "😮", "whistling": "😗", "woohoo": "🥳",
        "alien": "👽", "angel": "😇", "pouty": "😤", "heart": "❤️", "unhappy": "😞",
        "crying": "😢", "kiss": "😘", "tongueout": "😛", "evil": "😈",
        // Privéberichten (uddeIM): emoticon_<naam>.gif
        "emoticon_smile": "🙂", "emoticon_sad": "🙁", "emoticon_tongue": "😛", "emoticon_crossed": "🤐",
        "emoticon_angry": "😠", "emoticon_blush": "😊", "emoticon_cool": "😎", "emoticon_heart": "❤️",
        "emoticon_kiss": "😘", "emoticon_laughing": "😄", "emoticon_shocked": "😮", "emoticon_wink": "😉",
        "emoticon_wondering": "🤔",
    ]

    private static func isSmiley(_ img: Element) -> Bool {
        let src = img.at("src")
        return img.hasClass("bbcode_smiley") || src.contains("/emoticons/")
            || (src.contains("/com_uddeim/") && src.afterLast("/").hasPrefix("emoticon_"))
    }

    /// De smileys van de privéberichten (uddeIM), zoals de smileybalk op de site ze invoegt (nagegaan december 2026).
    /// Het antwoordformulier onder een bericht heeft geen smileybalk, daarom een vaste lijst. Zelfde als Android.
    public static let pmSmileys: [Smiley] = [
        (":)", "smile"), (":(", "sad"), (":P", "tongue"), (":x", "crossed"), (":angry:", "angry"),
        (":blush:", "blush"), ("B)", "cool"), (":*", "heart"), (":kiss:", "kiss"), (":laugh:", "laughing"),
        (":ohmy:", "shocked"), (";)", "wink"), (":?", "wondering"),
    ].map { Smiley(code: $0.0, image: "https://zeilersforum.nl/components/com_uddeim/templates/default/images/emoticon_\($0.1).gif") }

    /// uddeIM schrijft opmaak anders dan het forum: vet/cursief/onderstreept als `span style`, grootte als `font size`
    /// (met een losse "), en voor een [img] met https zet het er nog eens http:// voor. Hier omgezet naar wat de
    /// weergave kent. Zelfde als Android (`normalizePmBody`).
    @discardableResult
    public static func normalizePmBody(_ body: Element) -> Element {
        for span in body.all("span[style]") {
            let style = span.at("style").lowercased().replacingOccurrences(of: " ", with: "")
            let tag: String? = style.contains("font-weight:bold") ? "b"
                : style.contains("font-style:italic") ? "i"
                : style.contains("text-decoration:underline") ? "u" : nil
            if let tag { _ = try? span.tagName(tag); _ = try? span.removeAttr("style") }
        }
        let scale = [1: 70, 2: 85, 4: 120, 5: 150, 6: 180]
        for font in body.all("font[size]") {
            let size = Int(font.at("size").filter(\.isNumber)) ?? 3
            if let pct = scale[size] {
                _ = try? font.tagName("span"); _ = try? font.removeAttr("size")
                _ = try? font.attr("style", "font-size: \(pct)%")
            } else {
                _ = try? font.unwrap()
            }
        }
        for img in body.all("img[src]") {
            let src = img.at("src")
            // Eerst "http://https://" herstellen, daarna http als https tonen (de app haalt niets via http, en zet
            // een afbeelding zonder schema in een privébericht, waar uddeIM "http://" voor zet).
            let fixed = src.replacingOccurrences(of: #"^http://(?=https?://)"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "^http:/{2,}", with: "https://", options: .regularExpression)
            if fixed != src { _ = try? img.attr("src", fixed) }
        }
        return body
    }

    private static func smileyText(_ img: Element) -> String {
        let name = img.at("src").afterLast("/").beforeLast(".").lowercased()
        return smileyEmoji[name] ?? img.at("alt").nilIfBlank ?? img.at("title")
    }

    /// De HTML uit het antwoord van het voorbeeld ({"preview": "…"}), of nil (bijv. niet ingelogd: "[]").
    public static func previewHtml(_ json: String) -> String? {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return obj["preview"] as? String
    }

    /// Opgemaakte tekst van het voorbeeld als blokken, zoals een bericht in een onderwerp.
    public static func previewBlocks(_ html: String) -> [Block] {
        guard let doc = try? SwiftSoup.parseBodyFragment(html, base), let body = doc.body() else { return [] }
        return contentBlocks(body)
    }

    private static let leadingBreaks = regex(#"^(\s|<br\s*/?>)+"#)
    private static let trailingBreaks = regex(#"(\s|<br\s*/?>)+$"#)
    private static let blockTags: Set<String> = [
        "div", "p", "ul", "ol", "li", "table", "tr", "td", "th", "tbody", "thead", "h1", "h2", "h3", "h4", "h5", "h6",
        "pre", "blockquote", "hr", "center", "dl", "dt", "dd",
    ]

    /// Eigen titel van een spoiler, of nil bij de standaardtitel van de site ("Waarschuwing: Spoiler!").
    static func spoilerTitle(_ sp: Element) -> String? {
        guard let t = sp.one("span.kspoiler-title")?.txt.trimmed, !t.isEmpty,
              t.range(of: "Spoiler!", options: .caseInsensitive) == nil else { return nil }
        return t
    }

    private static let quoteAuthorRe = regex(#"^(.+?)\s+(schreef|wrote)\s*:?\s*$"#)

    /// Naam uit "brambo schreef :" (de kop die Kunena boven een citaat zet), of nil.
    static func quoteAuthor(_ b: Element) -> String? {
        quoteAuthorRe.group(1, in: b.txt.trimmed)?.trimmed.nilIfBlank
    }

    public static func contentBlocks(_ root: Element) -> [Block] {
        var out: [Block] = []
        var buf = ""

        func flush() {
            var html = leadingBreaks.replace(in: buf, with: "")
            html = trailingBreaks.replace(in: html, with: "")
            if !parseDoc(html).txt.trimmed.isEmpty { out.append(.text(html)) }
            buf = ""
        }

        func containsBlock(_ el: Element) -> Bool {
            el.all("img").contains { !isSmiley($0) } ||
                el.one("iframe, div.kmsgtext-quote, div.uddeim-replyquote, blockquote, div.kspoiler") != nil
        }

        func walk(_ node: Node, _ link: String?) {
            if let t = node as? TextNode {
                buf += t.getWholeText().replacingOccurrences(of: #"[\t\r\n]+"#, with: " ", options: .regularExpression).htmlEscaped
                return
            }
            guard let el = node as? Element else { return }
            let tag = el.tagName()
            let isBlock = blockTags.contains(tag)
            if tag == "img" && isSmiley(el) {
                buf += smileyText(el)
            } else if tag == "img" {
                flush()
                let src = el.abs("src")
                if !src.isEmpty { out.append(.image(src: fixUrl(src), link: link.map(fixUrl))) }
            } else if tag == "iframe" {
                flush()
                out.append(.video(videoUrl(el.abs("src"))))
            } else if el.hasClass("kspoiler") {
                flush()
                out.append(.spoiler(title: spoilerTitle(el), blocks: contentBlocks(el.one("div.kspoiler-content") ?? el)))
            } else if tag == "b" && quoteAuthor(el) != nil && el.nextSibling?.hasClass("kmsgtext-quote") == true {
                // "X schreef :" vlak boven een citaat: wordt de kop van dat citaat (zie hieronder).
                return
            } else if el.hasClass("kmsgtext-quote") || el.hasClass("uddeim-replyquote") || tag == "blockquote" {
                flush()
                let prev = try? el.previousElementSibling()
                let author = prev.flatMap { $0.tagName() == "b" ? quoteAuthor($0) : nil }
                out.append(.quote(contentBlocks(el), author: author))
            } else if tag == "script" || tag == "style" {
                return
            } else if tag == "a" && containsBlock(el) {
                let href = el.abs("href")
                el.getChildNodes().forEach { walk($0, href.isEmpty ? link : href) }
            } else if containsBlock(el) {
                if isBlock { buf += "<br>" }
                el.getChildNodes().forEach { walk($0, link) }
                if isBlock { buf += "<br>" }
            } else {
                // Gewone inline/blokopmaak: links absoluut maken en als HTML doorgeven.
                let copy = el.clone
                copy.all("a[href]").forEach { _ = try? $0.attr("href", $0.abs("href")) }
                if tag == "a" { _ = try? copy.attr("href", el.abs("href")) }
                for img in copy.all("img") {
                    if isSmiley(img) { try? img.replaceWith(TextNode(smileyText(img), nil)) } else { try? img.remove() }
                }
                if isBlock && tag == "div" { buf += copy.innerHtml + "<br>" } else { buf += copy.outer }
            }
        }
        root.getChildNodes().forEach { walk($0, nil) }
        flush()
        return out
    }

    private static func videoUrl(_ src: String) -> String {
        if let id = regex(#"youtube(?:-nocookie)?\.com/embed/([\w-]+)"#).group(1, in: src) {
            return "https://www.youtube.com/watch?v=\(id)"
        }
        return src
    }

    public static func plainText(_ root: Element) -> String {
        let copy = root.clone
        copy.all("div.kmsgtext-quote, blockquote").forEach { try? $0.remove() }
        // Spoiler weer als BBCode, zodat hij in een citaat een spoiler blijft.
        for sp in copy.all("div.kspoiler") {
            let t = spoilerTitle(sp)
            let content = sp.one("div.kspoiler-content")?.txt ?? ""
            try? sp.replaceWith(TextNode("[spoiler" + (t.map { "=\($0)" } ?? "") + "]" + content + "[/spoiler]", nil))
        }
        for img in copy.all("img") {
            if isSmiley(img) { try? img.replaceWith(TextNode(smileyText(img), nil)) } else { try? img.remove() }
        }
        copy.all("br").forEach { _ = try? $0.after("\\n") }
        copy.all("div, p").forEach { _ = try? $0.prepend("\\n") }
        let lines = copy.txt.replacingOccurrences(of: "\\n", with: "\n")
            .components(separatedBy: "\n").map(\.trimmed).joined(separator: "\n")
        return lines.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression).trimmed
    }

    // MARK: - Privéberichten (uddeIM)

    private static let pmCountRe = regex(#"\((\d+)"#)

    /// Aantal ongelezen privéberichten, of nil als het niet op de pagina staat.
    public static func pmUnread(_ doc: Document) -> Int? {
        if let module = doc.one("#uddeim-modulenew, #uddeim-module") {
            let hasNew = module.one("img[src*=env_ani]") != nil
            return hasNew ? max(1, module.all(".uddeim-module-row").count) : 0
        }
        // Alleen het forumgedeelte: de link "Persoonlijke berichten" in het profielblok, met "(N nieuw)"
        // als er ongelezen berichten zijn. Zonder getal: onbekend (nil), zodat de teller niet ten onrechte
        // op 0 springt; de pagina's van Berichten zelf werken hem dan bij.
        guard let link = doc.one("#kprofilebox a[href*=uddeim]") else { return nil }
        return pmCountRe.group(1, in: link.txt).flatMap(Int.init)
    }

    public static func pmUnread(_ html: String) -> Int? { pmUnread(parseDoc(html)) }

    public static func parsePmList(_ html: String, url: String) throws -> PmPage {
        let doc = parseDoc(html, url)
        if doc.one("#uddeim") == nil {
            if doc.one("input[name=passwd]") != nil { throw NotLoggedInError() }
            throw ForumError(pageError(html) ?? "Privéberichten niet gevonden")
        }
        let digits = regex(#"^\d+$"#)
        let rows = doc.all("#uddeim-overview tr").filter { tr in
            digits.matches(tr.one("input[name=\"arcmes[]\"]")?.at("value") ?? "")
        }
        let items: [PmSummary] = rows.map { tr in
            let tds = tr.children().array().filter { $0.tagName() == "td" }
            let td: (Int) -> Element? = { $0 < tds.count ? tds[$0] : nil }
            let who = td(2)?.one("a")
            let msg = td(3)?.one("a")
            return PmSummary(
                id: tr.one("input[name=\"arcmes[]\"]")?.at("value") ?? "",
                partner: who?.txt ?? td(2)?.txt ?? "",
                partnerUrl: who.map { fixUrl($0.abs("href")) },
                partnerOnline: td(2)?.one("img[src*=icon_online]") != nil,
                preview: (msg?.txt ?? td(3)?.txt ?? "").trimmed,
                date: (td(4)?.txt ?? "").trimmed,
                unread: tr.one("img[src*='/new_im']") != nil
            )
        }
        let nav = doc.one("#uddeim-pagenav")
        let current = Int(nav?.one("span.pagenav")?.txt ?? "")
            ?? nav?.all("span.pagenav").compactMap { Int($0.txt) }.first ?? 1
        let pages = nav?.all(".pagenav").compactMap { Int($0.txt) }.max() ?? 1
        let total = nav?.one("a[href*=limit=]").flatMap { regex(#"limit=(\d+)"#).group(1, in: $0.at("href")) }.flatMap(Int.init) ?? items.count
        return PmPage(items: items, page: current, totalPages: max(current, pages), total: total)
    }

    /// De prullenbak van uddeIM: per rij "< naam" (ontvangen) of "> naam" (verstuurd), de eerste woorden,
    /// wanneer verwijderd, en een link "terug zetten" (task=restore&messageid=…). Lezen kan pas na terugzetten.
    /// Zelfde als ForumParser.parsePmTrash in de Android-app.
    public static func parsePmTrash(_ html: String, url: String) throws -> PmPage {
        let doc = parseDoc(html, url)
        if doc.one("#uddeim") == nil {
            if doc.one("input[name=passwd]") != nil { throw NotLoggedInError() }
            throw ForumError(pageError(html) ?? "Prullenbak niet gevonden")
        }
        let idRe = regex(#"messageid=(\d+)"#)
        let items: [PmSummary] = doc.all("#uddeim-overview tr").compactMap { tr in
            guard let restore = tr.one("a[href*=task=restore]"),
                  let id = idRe.group(1, in: restore.at("href")) else { return nil }
            let tds = tr.children().array().filter { $0.tagName() == "td" }
            let td: (Int) -> Element? = { $0 < tds.count ? tds[$0] : nil }
            let who = td(1)?.one("a")
            let raw = (who?.txt ?? td(1)?.txt ?? "").trimmed
            var partner = raw
            if partner.hasPrefix("<") || partner.hasPrefix(">") { partner = String(partner.dropFirst()).trimmed }
            return PmSummary(
                id: id,
                partner: partner,
                partnerUrl: who.map { fixUrl($0.abs("href")) },
                partnerOnline: td(1)?.one("img[src*=icon_online]") != nil,
                preview: (td(2)?.txt ?? "").trimmed,
                date: (td(3)?.txt ?? "").trimmed,
                unread: tr.one("img[src*='/new_im']") != nil,
                sent: raw.hasPrefix(">")
            )
        }
        let nav = doc.one("#uddeim-pagenav")
        let current = Int(nav?.one("span.pagenav")?.txt ?? "") ?? 1
        let pages = nav?.all(".pagenav").compactMap { Int($0.txt) }.max() ?? 1
        return PmPage(items: items, page: current, totalPages: max(current, pages), total: items.count)
    }

    public static func parsePm(_ html: String, url: String) throws -> PmMessage {
        let doc = parseDoc(html, url)
        guard let header = doc.one("div.uddeim-messageheader") else {
            if doc.one("input[name=passwd]") != nil { throw NotLoggedInError() }
            throw ForumError(pageError(html) ?? "Bericht niet gevonden")
        }
        let fromBox = header.one("div.uddeim-messagefrom")
        let who = fromBox?.one("a")
        let date = fromBox?.textNodes().map { $0.text().trimmed }.last { !$0.isEmpty } ?? ""
        let body = doc.one("div.uddeim-messagebody")
        let form = doc.one("form[name=sendeform]").map(hiddenForm)
        return PmMessage(
            id: regex(#"messageid=(\d+)"#).group(1, in: url) ?? "",
            partner: who?.txt ?? "",
            partnerUrl: who.map { fixUrl($0.abs("href")) },
            avatar: header.one("img.uddeim-tn").map { fixUrl($0.abs("src")) },
            date: date,
            blocks: body.map { contentBlocks(linkifyPlainUrls(normalizePmBody($0))) } ?? [],
            replyForm: form,
            plainText: body.map(plainText) ?? ""
        )
    }

    /// Losse adressen in platte tekst (www.… of http(s)://…), zonder het leesteken erachter.
    private static let plainUrl = regex(#"\b(?:https?://|www\.)[^\s<>"']+"#, caseInsensitive: true)

    /// uddeIM zet adressen in een privébericht niet om in links, ook niet op de site. Hier gebeurt dat alsnog, alleen
    /// in tekst die nog geen link is. Openen gaat daarna via de gewone regels (alleen https/http/mailto, forumlinks
    /// alleen naar onderwerpen). Zelfde als in de Android-app.
    @discardableResult
    public static func linkifyPlainUrls(_ root: Element) -> Element {
        var nodes: [TextNode] = []
        func walk(_ n: Node, insideLink: Bool) {
            if let t = n as? TextNode, !insideLink { nodes.append(t); return }
            let link = insideLink || (n as? Element)?.tagName().lowercased() == "a"
            for c in n.getChildNodes() { walk(c, insideLink: link) }
        }
        walk(root, insideLink: false)
        for tn in nodes {
            let text = tn.getWholeText()
            let ns = text as NSString
            let matches = plainUrl.matches(in: text, range: NSRange(location: 0, length: ns.length))
            if matches.isEmpty { continue }
            var parts: [Node] = []
            var pos = 0
            for m in matches {
                var url = ns.substring(with: m.range)
                while let last = url.last, ".,;:!?)]".contains(last) { url.removeLast() }
                if m.range.location > pos {
                    parts.append(TextNode(ns.substring(with: NSRange(location: pos, length: m.range.location - pos)), nil))
                }
                let href = url.lowercased().hasPrefix("www.") ? "https://" + url : url
                if let a = try? Element(Tag.valueOf("a"), "") {
                    _ = try? a.attr("href", href)
                    _ = try? a.appendChild(TextNode(url, nil))
                    parts.append(a)
                }
                pos = m.range.location + (url as NSString).length
            }
            if pos < ns.length { parts.append(TextNode(ns.substring(from: pos), nil)) }
            for p in parts.reversed() { _ = try? tn.after(p) }
            try? tn.remove()
        }
        return root
    }

    /// Melding als het forum het verzenden niet herkenbaar bevestigt: dan blijft de tekst staan (broncodereview, 05).
    public static let pmSendUnsure = "Niet zeker of het bericht is verzonden. Kijk bij Verzonden voordat je het opnieuw stuurt."

    /// Na verzenden toont het forum een melding van Joomla: "Bericht is verzonden" (gezien op 11 december 2026).
    /// Alleen dan geldt het bericht als verzonden; bij een onbekende pagina is het onzeker.
    public static func pmSendConfirmed(_ html: String) -> Bool {
        let doc = parseDoc(html)
        // Een foutmelding van Joomla telt nooit als bevestiging, ook niet als er "verzonden" in staat.
        if doc.one("#system-message .alert-error, #system-message .alert-danger, #system-message .alert-warning") != nil { return false }
        return doc.all("#system-message .alert-message, #system-message-container .alert-message").contains { el in
            let t = " " + el.txt.lowercased() + " "
            return (t.contains("verzonden") || t.contains(" sent")) && !t.contains(" niet ") && !t.contains(" not ")
        }
    }

    /// Fout bij verzenden, of [pmSendUnsure] als het forum het niet bevestigt; nil als het gelukt is.
    public static func pmSendResult(_ html: String, sentText: String) -> String? {
        pmSendError(html, sentText: sentText) ?? (pmSendConfirmed(html) ? nil : pmSendUnsure)
    }

    private static func hiddenForm(_ f: Element) -> PostForm {
        let fields = f.all("input[type=hidden]").filter { !$0.at("name").isEmpty }.map { ($0.at("name"), $0.at("value")) }
        var form = PostForm(postUrl: f.abs("action"), fields: fields, subject: "")
        form.smileys = pmSmileys
        return form
    }

    /// Het formulier voor een nieuw privébericht.
    public static func pmNewForm(_ html: String, url: String) throws -> PostForm {
        let doc = parseDoc(html, url)
        guard let f = doc.one("form[name=sendeform]") else {
            if doc.one("input[name=passwd]") != nil { throw NotLoggedInError() }
            throw ForumError(pageError(html) ?? "Formulier niet gevonden")
        }
        return hiddenForm(f)
    }

    /// Na verzenden: geslaagd als het schrijfformulier niet opnieuw met onze tekst wordt getoond.
    /// Geeft een foutmelding terug, of nil als het gelukt is.
    public static func pmSendError(_ html: String, sentText: String) -> String? {
        let doc = parseDoc(html)
        if let area = doc.one("form[name=sendeform] textarea[name=pmessage]") {
            let t = area.txt.trimmed
            if !t.isEmpty && sentText.trimmed.hasPrefix(String(t.prefix(20))) {
                let msg = doc.all("#uddeim-m .uddeim-error, #uddeim-m div[style*=color], #uddeim-m b, #uddeim-m strong")
                    .map { $0.txt.trimmed }.first { $0.count > 5 }
                return msg ?? "Bericht niet verzonden"
            }
        }
        if doc.one("input[name=passwd]") != nil && doc.one("#uddeim") == nil { return "Je bent niet (meer) ingelogd" }
        return nil
    }

    // MARK: - Alleen het forumgedeelte (tmpl=component)

    private static let tmplBeforeParam = regex(#"(\?|&amp;|&)tmpl=component(?:&amp;|&)"#)
    private static let tmplAtEnd = regex(#"(?:\?|&amp;|&)tmpl=component"#)

    /// Haalt "tmpl=component" uit de links van een pagina die als alleen het forumgedeelte is opgehaald
    /// (bijvoorbeeld de paginanummers), zodat links er net zo uitzien als normaal.
    public static func withoutComponent(_ html: String) -> String {
        tmplAtEnd.replace(in: tmplBeforeParam.replace(in: html, with: "$1"), with: "")
    }

    // MARK: - Formulieren

    /// Verborgen velden en actie van het inlogformulier (Community Builder).
    public static func loginForm(_ html: String) -> (action: String, fields: [(String, String)])? {
        let doc = parseDoc(html)
        guard let form = doc.one("form.cbLoginForm, form#login-form"),
              form.one("input[name=passwd]") != nil else { return nil }
        let fields = form.all("input[type=hidden]").map { ($0.at("name"), $0.at("value")) }
        return (form.abs("action").nilIfBlank ?? "\(base)/index.php/cb-login", fields)
    }

    /// Het uitlogformulier van Community Builder (of Joomla), zoals het voor een ingelogd lid op de pagina staat:
    /// actie en verborgen velden (met het beveiligingstoken). Nil als er geen is (bijvoorbeeld als gast).
    /// Gelijk aan ForumParser.logoutForm in de Android-app.
    public static func logoutForm(_ html: String) -> (action: String, fields: [(String, String)])? {
        let doc = parseDoc(html)
        let selector = "input[name=op2][value=logout], input[name=view][value=logout], input[name=task][value=user.logout]"
        guard let form = doc.one("form.cbLogoutForm") ?? doc.all("form").first(where: { $0.one(selector) != nil }),
              form.one("input[name=passwd]") == nil else { return nil }
        let fields = form.all("input[type=hidden]").map { ($0.at("name"), $0.at("value")) }.filter { !$0.0.isEmpty }
        return (form.abs("action").nilIfBlank ?? "\(base)/index.php/cb-login", fields)
    }

    public static func loginError(_ html: String) -> String? {
        parseDoc(html).one("div.alert-error div.alert-message, div.alert-message")?.txt
    }

    /// Het berichtformulier van Kunena (voor een reactie, een nieuw onderwerp of bewerken).
    /// Neemt verborgen velden en de gekozen waarden van keuzelijsten over.
    public static func postForm(_ html: String, url: String, fallbackSubject: String) throws -> PostForm {
        try postForm(parseDoc(html, url), url: url, fallbackSubject: fallbackSubject)
    }

    static func postForm(_ doc: Document, url: String, fallbackSubject: String) throws -> PostForm {
        guard let form = doc.one("form#postform, form[name=postform]")
            ?? doc.all("form").first(where: { $0.one("textarea[name=message]") != nil }) else {
            // Gast: inlogveld van de website, of (alleen forumgedeelte) "Welkom, Gasten" in het profielblok.
            if doc.one("input[name=passwd]") != nil || doc.one("div.k_guest") != nil { throw NotLoggedInError() }
            throw ForumError(pageError(doc) ?? "Formulier niet gevonden")
        }
        var fields: [(String, String)] = []
        func has(_ n: String) -> Bool { fields.contains { $0.0 == n } }
        for input in form.all("input[type=hidden]") where !input.at("name").isEmpty {
            fields.append((input.at("name"), input.at("value")))
        }
        for sel in form.all("select[name]") {
            let name = sel.at("name")
            if name.hasSuffix("[]") { continue }
            if let opt = sel.one("option[selected]") ?? sel.one("option:not([disabled])"), !has(name) {
                fields.append((name, opt.at("value")))
            }
        }
        for input in form.all("input[type=radio][checked], input[type=checkbox][checked]") {
            let name = input.at("name")
            if !name.isEmpty && !has(name) { fields.append((name, input.at("value"))) }
        }
        let subject = form.one("input[name=subject]")?.at("value").nilIfBlank ?? fallbackSubject
        let message = form.one("textarea[name=message]")?.wholeTextContent ?? ""
        let subjectEditable = !(form.one("input[name=subject]:not([type=hidden])")?.hasAttr("disabled") ?? false)
        let attachments: [FormAttachment] = form.all("li.kattachment-old").compactMap { li in
            guard let id = li.one("input[type=checkbox][name^='attachment[']")?.at("name")
                .after("[").before("]").nilIfBlank else { return nil }
            let link = li.one("a[href]:not(.kattachment-insert)")
            return FormAttachment(
                id: id,
                name: li.one("input[type=hidden][name='attachments[\(id)]']")?.at("value").nilIfBlank ?? link?.at("title") ?? "",
                url: link.map { fixUrl($0.abs("href")) } ?? "",
                thumb: li.one("img")?.abs("src").nilIfBlank.map(fixUrl)
            )
        }
        // De smileybalk: plaatjes die bij een tik hun code invoegen (kbbcode.insert), met de code in alt.
        var seen = Set<String>()
        let smileys: [Smiley] = doc.all("img[onclick*=kbbcode]").compactMap { img in
            let code = img.at("alt").trimmed.nilIfBlank ?? img.at("title").trimmed
            let src = img.abs("src")
            guard !code.isEmpty, !src.isEmpty, seen.insert(code).inserted else { return nil }
            return Smiley(code: code, image: fixUrl(src))
        }
        return PostForm(postUrl: url, fields: fields, subject: subject, message: message,
                        subjectEditable: subjectEditable, attachments: attachments, smileys: smileys)
    }

    private static let succeededRe = regex(#"succesvol\s+(geplaatst|bijgewerkt|bewerkt|gewijzigd|opgeslagen)"#, caseInsensitive: true)

    /// "Bericht succesvol geplaatst" na een reactie, "Bericht succesvol bijgewerkt." na bewerken.
    public static func replySucceeded(_ html: String) -> Bool { succeededRe.matches(html) }

    /// Na bewerken: gelukt als die melding er is, of als er geen foutmelding staat en het
    /// bewerkformulier niet opnieuw wordt getoond.
    public static func editSucceeded(_ html: String) -> Bool {
        if replySucceeded(html) { return true }
        let doc = parseDoc(html)
        // Let op: onder een onderwerp staat ook een snel-reageervak met textarea[name=message].
        return doc.one("div.alert-error, dd.error, dl#system-message dd.error") == nil &&
            doc.one("form#postform") == nil && doc.one("input[name=passwd]") == nil
    }

    /// Foutmelding na "Verwijder", of nil als het bericht weg is.
    public static func deleteError(_ html: String) -> String? {
        if regex(#"succesvol\s+verwijderd|is\s+verwijderd"#, caseInsensitive: true).matches(html) { return nil }
        return parseDoc(html).one("div.alert-error div.alert-message, div.alert-error")?.txt.nilIfBlank
    }

    /// Het meldformulier ("Rapporteren aan moderator"): adres en verborgen velden (onderwerp, bericht en het
    /// beveiligingstoken). De reden en je toelichting komen erbij in de velden "reason" en "text".
    public static func reportForm(_ html: String, url: String) -> (action: String, fields: [(String, String)])? {
        guard let form = parseDoc(html, url).one("form.kform-report") else { return nil }
        var fields: [(String, String)] = []
        for input in form.all("input[type=hidden][name]") {
            let name = input.at("name")
            fields.removeAll { $0.0 == name }
            fields.append((name, input.at("value")))
        }
        return (form.abs("action").nilIfBlank ?? url, fields)
    }

    /// Melding gelukt? Een foutmelding van de site, of nil als alles goed ging.
    public static func reportError(_ html: String) -> String? {
        parseDoc(html).one("div.alert-error, div.alert-danger")?.txt.nilIfBlank
    }

    /// Wacht het bericht op goedkeuring door een moderator (zoals in "Te koop aangeboden")? Dan de melding van het
    /// forum zelf; anders nil. Zelfde als Android (13 december 2026).
    public static func pendingReview(_ html: String) -> String? {
        let doc = parseDoc(html)
        // Zonder het sluitkruisje en de kop ("Bericht") van het meldvak; de kortste treffer is de melding zelf.
        // Echte tekst (13 december 2026): "Bericht succesvol geplaatst. Het wordt beoordeeld door een moderator
        // voordat het wordt gepubliceerd op het forum."
        doc.all("button, a.close, .close, h4, .alert-heading").forEach { _ = try? $0.remove() }
        let candidates = doc.all("div.alert-message, dl#system-message dd, #system-message-container .alert, div.alert, div.kmessage")
            .map { $0.txt.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "× ")) }
            .filter { !$0.isEmpty && $0.count < 400 && $0.range(of: "moderator", options: .caseInsensitive) != nil }
        if let hit = candidates.min(by: { $0.count < $1.count }) { return hit }
        return regex(#"succesvol\s+geplaatst[^<]{0,200}moderator[^<]{0,200}"#, caseInsensitive: true).group(0, in: html)?.trimmed
    }

    public static func pageError(_ html: String) -> String? { pageError(parseDoc(html)) }

    static func pageError(_ doc: Document) -> String? {
        doc.one("div.alert-error div.alert-message, div.alert-error, div.alert-message")?.txt
    }

    // MARK: - Hulpfuncties

    private static let countRe = regex(#"^(\d+(?:[.,]\d+)?)\s*([KkMm]?)$"#)

    /// Aantal zoals Kunena het toont: "1.234" = 1234, "10.1K" = 10100, "1,2M" = 1200000, "3.89m" = 3890000.
    /// Zonder K/M is een punt of komma een duizendtal-scheiding; met K/M een decimaal. Onleesbaar = 0.
    /// Gelijk aan count() in de Android-app.
    public static func count(_ text: String?) -> Int {
        let t = (text ?? "").trimmed
        guard let g = countRe.groups(in: t) else { return 0 }
        let factor: Double
        switch g[2].lowercased() {
        case "k": factor = 1_000
        case "m": factor = 1_000_000
        default: factor = 1
        }
        if factor == 1 { return Int(g[1].replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: "")) ?? 0 }
        guard let n = Double(g[1].replacingOccurrences(of: ",", with: ".")) else { return 0 }
        return Int((n * factor).rounded())
    }

    private static let profileBoxRe = regex(#"(?<![\w-])id\s*=\s*["']kprofilebox["']"#)
    private static let guestClassRe = regex(#"(?<![\w-])class\s*=\s*["'][^"']*\bk_guest\b"#)

    /// Snel (zonder de pagina door te lezen) of een forumpagina als lid terugkwam: true/false via het
    /// profielblok, nil als de pagina geen profielblok heeft. Gelijk aan quickLoggedIn() in de Android-app.
    public static func quickLoggedIn(_ html: String) -> Bool? {
        guard profileBoxRe.matches(html) else { return nil }
        return !guestClassRe.matches(html)
    }

    public static func topicId(_ url: String) -> String {
        regex(#"/(\d+)-[^/?#]*"#).lastGroup(1, in: url) ?? url
    }

    /// Basisadres van een onderwerp: zonder ?start=, #anker en "/unread" aan het eind. Met nieuwe berichten linken de
    /// onderwerplijsten van het forum naar ".../unread"; die pagina negeert ?start= en geeft altijd de pagina met het
    /// eerste ongelezen bericht. Bleef dat in het basisadres staan, dan kwam bij het laden van de pagina erboven steeds
    /// dezelfde pagina terug en kon je niet verder omhoog scrollen. Gelijk aan baseTopicUrl in de Android-app.
    public static func baseTopicUrl(_ url: String) -> String {
        var base = url.before("#").before("?")
        if base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/unread") { base.removeLast("/unread".count) }
        return base
    }

    public static func startOf(_ url: String) -> Int { startRe.group(1, in: url).flatMap(Int.init) ?? 0 }

    public static func pageUrl(_ baseUrl: String, page: Int, perPage: Int) -> String {
        page <= 1 ? baseUrl : "\(baseUrl)?start=\((page - 1) * perPage)"
    }

    /// Spaties in bijlagenamen e.d. coderen, http-links van het forum zelf naar https.
    public static func fixUrl(_ url: String) -> String {
        url.replacingOccurrences(of: " ", with: "%20")
            .replacingOccurrences(of: "http://zeilersforum.nl", with: base)
            .replacingOccurrences(of: "http://www.zeilersforum.nl", with: base)
            .replacingOccurrences(of: "https://www.zeilersforum.nl", with: base)
    }

    /// Is dit een link naar een onderwerp op het forum (om in de app te openen)?
    public static func isTopicUrl(_ url: String) -> Bool {
        let u = fixUrl(url)
        return u.hasPrefix(base) && regex(#"/index\.php/forum-[^/]+/[^/]+/\d+-[^/?#]+"#).matches(u)
    }
}
