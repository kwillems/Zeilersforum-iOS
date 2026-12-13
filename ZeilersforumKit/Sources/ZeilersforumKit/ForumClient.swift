import Foundation
import SwiftSoup

/// Een bijlage om te versturen. [key] koppelt een foto aan zijn [attachment:key] in de tekst;
/// zonder key komt het bestand alleen als bijlage onder het bericht.
public struct Upload: Sendable {
    public var fileName: String
    public var data: Data
    public var mimeType: String
    public var key: Int?
    public init(fileName: String, data: Data, mimeType: String, key: Int?) {
        self.fileName = fileName; self.data = data; self.mimeType = mimeType; self.key = key
    }
}

/// Of je ingelogd bent, met welk account, en hoeveel ongelezen privéberichten er zijn.
public struct ForumStatus: Sendable, Equatable {
    public var loggedIn = false
    public var username: String?
    public var pmUnread: Int?
    public var avatar: String?
    /// Sessienummer: verandert bij uitloggen en bij wisselen van account. Schermen gooien dan de lijsten van de
    /// vorige sessie weg in plaats van ze te laten staan tot iemand ververst.
    public var session = 0
    public init(loggedIn: Bool = false, username: String? = nil, pmUnread: Int? = nil, avatar: String? = nil) {
        self.loggedIn = loggedIn; self.username = username; self.pmUnread = pmUnread; self.avatar = avatar
    }
}

/// Wat het forum na versturen teruggaf: de pagina van het onderwerp met je bericht erin.
public struct Posted: Sendable {
    public var topicBase: String
    public var page: TopicPage
    public var focusPost: String?
    /// De melding van het forum als het bericht nog door een moderator moet worden goedgekeurd (dan staat het er
    /// nog niet in). Zelfde als Android.
    public var pendingReview: String? = nil
}

/// Alle communicatie met zeilersforum.nl. Overgenomen van ForumRepository.kt in de Android-app.
public actor ForumClient {

    public static let base = ForumParser.base
    public static let recentUrl = "\(base)/index.php/forum-hoofdmenu-37/recente-onderwerpen"
    public static let indexUrl = "\(base)/index.php/forum-125/index"
    public static let searchUrlBase = "\(base)/index.php/forum-hoofdmenu-37/zoeken"
    public static let myStartedUrl = "\(base)/index.php/forum-hoofdmenu-37/topics/user/mode-started"
    public static let myPostedUrl = "\(base)/index.php/forum-hoofdmenu-37/topics/user/mode-posted"
    /// Je favoriete onderwerpen (menu "Favorieten" van het forum).
    public static let myFavoritesUrl = "\(base)/index.php/forum-hoofdmenu-37/favorieten"
    /// Onderwerpen waarop je bent geabonneerd (op de site niet in het menu, wel als pagina).
    public static let mySubscriptionsUrl = "\(base)/index.php/forum-hoofdmenu-37/topics/user/mode-subscriptions"
    public static let pmUrl = "\(base)/index.php/component/uddeim/"
    /// Zelfde adres als de knop "Voorbeeld" op de site gebruikt.
    public static let previewUrl = "\(base)/index.php/forum-hoofdmenu-37/topic/edit?format=raw"
    public static let userAgent = "Mozilla/5.0 (iPhone; iOS) ZeilersforumApp/1"

    /// Bestandstypen die het forum als bijlage accepteert.
    public static let allowedExtensions = [
        "jpg", "jpeg", "gif", "png", "eps", "zip", "txt", "doc", "gz", "tgz",
        "docx", "pdf", "xlsx", "odt", "gpx", "ods",
    ]
    public static let maxAttachments = 6

    private let session: URLSession
    private let cookies: CookieKeeper
    private let credentials: CredentialStore
    private let cache: PageCache?
    private let defaults: UserDefaults

    public private(set) var status: ForumStatus
    private var statusContinuations: [UUID: AsyncStream<ForumStatus>.Continuation] = [:]

    public init(directory: URL? = nil, credentials: CredentialStore = CredentialStore(), defaults: UserDefaults = .standard) {
        let dir = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Zeilersforum", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let storage = HTTPCookieStorage.shared
        storage.cookieAcceptPolicy = .always
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = storage
        config.httpShouldSetCookies = true
        config.timeoutIntervalForRequest = 60
        config.httpAdditionalHeaders = ["User-Agent": Self.userAgent, "Accept-Language": "nl-NL,nl;q=0.9"]
        // Doorverwijzingen alleen naar het forum zelf (veiligheidsreview 3.1.0, H-01).
        session = URLSession(configuration: config, delegate: ForumOnlyRedirects(), delegateQueue: nil)
        let store = credentials
        cookies = CookieKeeper(storage: storage, directory: dir) { store.blocked }
        self.credentials = credentials
        cache = PageCache(directory: dir)
        self.defaults = defaults
        status = ForumStatus(loggedIn: false, username: credentials.load()?.username,
                             pmUnread: nil, avatar: defaults.string(forKey: "avatar"))
    }

    // MARK: - Status volgen

    /// Stroom met de status; geeft meteen de huidige en daarna elke wijziging.
    public func statusUpdates() -> AsyncStream<ForumStatus> {
        let id = UUID()
        return AsyncStream { cont in
            cont.yield(status)
            statusContinuations[id] = cont
            cont.onTermination = { [weak self] _ in Task { await self?.removeContinuation(id) } }
        }
    }

    private func removeContinuation(_ id: UUID) { statusContinuations[id] = nil }

    private func update(_ change: (inout ForumStatus) -> Void) {
        var s = status
        change(&s)
        guard s != status else { return }
        status = s
        if s.avatar != defaults.string(forKey: "avatar") { defaults.set(s.avatar, forKey: "avatar") }
        statusContinuations.values.forEach { $0.yield(s) }
    }

    private func track(_ html: String, epoch: Int) { track(parseDoc(html), epoch: epoch) }

    /// Alleen als er sinds het ophalen ([epoch]) niet is uitgelogd (hertoets M-05).
    private func track(_ doc: Document, epoch: Int) {
        guard epoch == sessionEpoch else { return }
        let loggedIn = ForumParser.isLoggedIn(doc)
        let unread = loggedIn ? (ForumParser.pmUnread(doc) ?? status.pmUnread) : nil
        let avatar = loggedIn ? ForumParser.myAvatar(doc) : nil
        update {
            $0.loggedIn = loggedIn
            $0.pmUnread = unread
            if let avatar { $0.avatar = avatar }
        }
    }

    /// Ongelezen-teller bijwerken nadat je de lijst met privéberichten hebt gezien.
    public func setPmUnread(_ n: Int) { update { $0.pmUnread = n } }

    public var hasCredentials: Bool { credentials.load() != nil }

    // MARK: - Sessiepoort

    /// Na zo lang geen antwoord als lid kan de sessie verlopen zijn: dan eerst één verzoek alleen.
    /// Gemeten (nov. 2026): een sessie blijft bij de site minstens 31 minuten geldig; 15 is ruim veilig.
    public static let sessionQuiet: TimeInterval = 15 * 60

    /// Wanneer de site voor het laatst als lid antwoordde. Is de sessie verlopen, dan logt Joomla je bij het
    /// volgende verzoek in met het onthoud-cookie en geeft een nieuw cookie mee. Komen er dan twee verzoeken
    /// tegelijk met hetzelfde oude cookie, dan ziet Joomla dat als gestolen cookie en wist het álle onthoud-cookies
    /// van het account (ook die van de browser). Daarom gaat na een stilte eerst één verzoek alleen; de rest wacht
    /// tot dat met een vers cookie terug is. Zoals oneAtATimeAfterQuiet in de Android-app.
    private var lastAlive = Date.distantPast
    private var gateBusy = false
    private var gateWaiters: [CheckedContinuation<Void, Never>] = []

    private func sessionAlive() { lastAlive = Date() }

    private var sessionMayHaveExpired: Bool {
        Date().timeIntervalSince(lastAlive) > Self.sessionQuiet && credentials.load() != nil
    }

    private func enterGate() async {
        if !gateBusy { gateBusy = true; return }
        await withCheckedContinuation { gateWaiters.append($0) }
    }

    private func leaveGate() {
        if gateWaiters.isEmpty { gateBusy = false } else { gateWaiters.removeFirst().resume() }
    }

    private func oneAtATimeAfterQuiet<T>(_ block: () async throws -> T) async throws -> T {
        if !sessionMayHaveExpired { return try await block() }
        await enterGate()
        if !sessionMayHaveExpired {
            leaveGate()
            return try await block()
        }
        defer { leaveGate() }
        return try await block()
    }

    /// Antwoord van een forumpagina: kwam die als lid terug, dan is de sessie (weer) goed.
    private func noteSession(_ html: String) {
        if ForumParser.quickLoggedIn(html) == true { sessionAlive() }
    }

    // MARK: - HTTP

    /// GET; bij een tijdelijke serverfout (5xx) wordt het na een korte pauze nog één keer geprobeerd.
    /// Hooguit 10 MB per forumpagina (een gewone pagina is ~0,1 MB); URLSession pakt compressie zelf uit,
    /// dus dit telt de uitgepakte bytes (review 3).
    static let maxPageBytes = 10 * 1024 * 1024

    private func limitedData(for req: URLRequest) async throws -> (Data, URLResponse) {
        let (bytes, resp) = try await session.bytes(for: req)
        guard let data = try await collectAtMost(bytes, max: Self.maxPageBytes) else {
            throw ForumError("Pagina te groot")
        }
        return (data, resp)
    }

    private func get(_ url: String, headers: [String: String] = [:], epoch planned: Int? = nil) async throws -> String {
        // Oude forumlinks (http, www) eerst naar https://zeilersforum.nl; andere sites niet.
        guard let u = URL(string: ForumParser.fixUrl(url)), ForumUrls.isForum(u) else { throw ForumError("Alleen pagina's van zeilersforum.nl") }
        let epoch = planned ?? sessionEpoch
        // Hoort het verzoek bij een eerdere sessie (bijvoorbeeld een uitgestelde actie), dan niet versturen.
        try checkEpoch(epoch)
        var req = URLRequest(url: u)
        headers.forEach { req.setValue($1, forHTTPHeaderField: $0) }
        for attempt in 0..<2 {
            let html: String? = try await oneAtATimeAfterQuiet {
                // Vlak vóór het versturen, ook na wachten in de rij en bij de tweede poging (broncodereview, 01).
                try Task.checkCancellation()
                try checkEpoch(epoch)
                let (data, resp) = try await limitedData(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if (200..<300).contains(code) {
                    try checkEpoch(epoch)
                    cookies.persist()
                    let html = decode(data)
                    noteSession(html)
                    return html
                }
                if code < 500 || attempt == 1 { throw ForumError("Server gaf \(code)") }
                return nil
            }
            if let html { return html }
            try await Task.sleep(nanoseconds: 800_000_000)
        }
        throw ForumError("Onbereikbaar")
    }

    /// POST; geeft de HTML en de uiteindelijke URL (na doorverwijzingen) terug.
    /// [planned]: de sessie waarin het formulier is opgehaald; hoort dat bij een eerdere sessie, dan niet versturen.
    private func post(_ url: String, body: Data, contentType: String, headers: [String: String] = [:], epoch planned: Int? = nil) async throws -> (String, String) {
        guard let u = URL(string: ForumParser.fixUrl(url)), ForumUrls.isForum(u) else { throw ForumError("Alleen pagina's van zeilersforum.nl") }
        let epoch = planned ?? sessionEpoch
        try checkEpoch(epoch)
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        req.setValue(url, forHTTPHeaderField: "Referer")
        headers.forEach { req.setValue($1, forHTTPHeaderField: $0) }
        return try await oneAtATimeAfterQuiet {
            // Vlak vóór het versturen, ook na wachten in de rij: een wijziging op het forum is niet terug te draaien
            // (broncodereview, 01).
            try Task.checkCancellation()
            try checkEpoch(epoch)
            let (data, resp) = try await limitedData(for: req)
            let http = resp as? HTTPURLResponse
            let code = http?.statusCode ?? 0
            if !(200..<400).contains(code) { throw ForumError("Server gaf \(code)") }
            try checkEpoch(epoch)
            cookies.persist()
            let html = decode(data)
            noteSession(html)
            return (html, http?.url?.absoluteString ?? url)
        }
    }

    private func decode(_ data: Data) -> String {
        String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
    }

    private static func formEncode(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._*")
        func enc(_ s: String) -> String {
            (s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s).replacingOccurrences(of: "%20", with: "+")
        }
        return Data(fields.map { "\(enc($0.0))=\(enc($0.1))" }.joined(separator: "&").utf8)
    }

    private static func multipart(_ fields: [(String, String)], files: [(name: String, upload: Upload)]) -> (Data, String) {
        let boundary = "zf-\(UUID().uuidString)"
        var d = Data()
        func line(_ s: String) { d.append(Data((s + "\r\n").utf8)) }
        for (k, v) in fields {
            line("--\(boundary)")
            line("Content-Disposition: form-data; name=\"\(k)\"")
            line("")
            line(v)
        }
        for f in files {
            let safe = f.upload.fileName.replacingOccurrences(of: "\"", with: "")
            line("--\(boundary)")
            line("Content-Disposition: form-data; name=\"\(f.name)\"; filename=\"\(safe)\"")
            line("Content-Type: \(f.upload.mimeType)")
            line("")
            d.append(f.upload.data)
            line("")
        }
        line("--\(boundary)--")
        return (d, "multipart/form-data; boundary=\(boundary)")
    }

    // MARK: - Alleen het forumgedeelte

    /// Zelfde adres, maar dan alleen het forumgedeelte (tmpl=component). Zonder paginanummer komt er "start=0" bij:
    /// Joomla onthoudt per sessie op welke pagina je in een lijst was en geeft die anders terug in plaats van
    /// pagina 1 (na pagina 2 van een categorie kwam "pagina 1" dan als pagina 2 terug). Alleen in het opgevraagde
    /// adres; bewaarde pagina's en vooruit ophalen gebruiken het gewone adres. Gelijk aan componentUrl in Android.
    public static func componentUrl(_ url: String) -> String {
        guard var c = URLComponents(string: url) else { return url }
        c.fragment = nil
        var items = (c.queryItems ?? []).filter { $0.name != "tmpl" }
        if !items.contains(where: { $0.name == "start" || $0.name == "limitstart" }) {
            items.append(URLQueryItem(name: "start", value: "0"))
        }
        items.append(URLQueryItem(name: "tmpl", value: "component"))
        c.queryItems = items
        return c.string ?? url
    }

    /// Een opgehaalde pagina: de HTML (om te bewaren) en de al doorgelezen versie (om uit te lezen).
    /// Zo wordt elke pagina maar één keer doorgelezen (op een oude iPad ~20 ms per keer).
    private struct FetchedPage {
        let html: String
        let doc: Document
        var loggedIn: Bool { ForumParser.isLoggedIn(doc) }
    }

    /// Een forumpagina (lijst, onderwerp, index, zoeken, formulier) als alleen het forumgedeelte.
    /// Ingelogd bouwt Joomla dan niet de hele website eromheen op: ~0,4 s in plaats van ~0,9 s.
    /// Is de sessie verlopen terwijl er inloggegevens zijn opgeslagen, dan eerst opnieuw inloggen.
    private func forumPage(_ url: String) async throws -> FetchedPage {
        let cu = Self.componentUrl(url)
        func fetch() async throws -> FetchedPage {
            let html = ForumParser.withoutComponent(try await get(cu))
            return FetchedPage(html: html, doc: parseDoc(html, url))
        }
        let page = try await fetch()
        if page.loggedIn || credentials.load() == nil { return page }
        // Opnieuw inloggen en meteen op deze pagina laten uitkomen: één verzoek minder.
        switch await tryAutoLogin(landing: cu) {
        case .done(let landed?):
            let html = ForumParser.withoutComponent(landed)
            return FetchedPage(html: html, doc: parseDoc(html, url))
        case .done(nil): return try await fetch()
        case .failed: return page
        }
    }

    /// Een actie via een link van de site (favoriet, abonnement, categorie als gelezen, bericht verwijderen; de link
    /// bevat de beveiligingscode van de sessie). Anders dan get: alleen in de sessie [epoch] waarin de link is
    /// opgehaald, gecontroleerd vlak vóór het versturen, en hooguit één keer: geen herhaling bij een serverfout (de
    /// eerste kan al verwerkt zijn), en na opnieuw inloggen niet opnieuw versturen (de code hoort bij de oude
    /// sessie). Bij twijfel haalt de aanroeper de stand opnieuw op (broncodereview 13 december 2026, I1). Zelfde als
    /// Android.
    private func action(_ url: String, epoch planned: Int?) async throws -> String {
        guard let epoch = planned else { throw ForumError("Even wachten tot de pagina is ververst, en probeer het dan nog eens") }
        guard let u = URL(string: ForumParser.fixUrl(url)), ForumUrls.isForum(u) else { throw ForumError("Alleen pagina's van zeilersforum.nl") }
        try checkEpoch(epoch)
        let req = URLRequest(url: u)
        let html: String = try await oneAtATimeAfterQuiet {
            try Task.checkCancellation()
            try checkEpoch(epoch)
            let (data, resp) = try await limitedData(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else { throw ForumError("Server gaf \(code)") }
            try checkEpoch(epoch)
            cookies.persist()
            let html = decode(data)
            noteSession(html)
            return html
        }
        if !ForumParser.isLoggedIn(html) {
            // Sessie op het forum verlopen: opnieuw inloggen voor wat hierna komt, maar deze actie niet herhalen.
            if credentials.load() != nil { _ = await tryAutoLogin(landing: nil) }
            throw ForumError("Je was even uitgelogd op het forum. Probeer het nog eens.")
        }
        return html
    }

    /// GET als lid: is de sessie verlopen terwijl er inloggegevens zijn opgeslagen, dan eerst
    /// opnieuw inloggen. Anders mist de pagina alles wat alleen voor leden is.
    /// Niet op het adres laten uitkomen: dit is ook voor adressen die iets doen (zoals verwijderen).
    private func getAsMember(_ url: String) async throws -> String {
        let html = try await get(url)
        if ForumParser.isLoggedIn(html) || credentials.load() == nil { return html }
        if case .done = await tryAutoLogin(landing: nil) { return try await get(url) }
        return html
    }

    /// Een pagina waarvoor je ingelogd moet zijn; logt zo nodig eerst automatisch in.
    private func getLoggedIn(_ url: String, epoch planned: Int? = nil) async throws -> String {
        let epoch = planned ?? sessionEpoch
        var html = try await get(url, epoch: epoch)
        var doc = parseDoc(html, url)
        if !ForumParser.isLoggedIn(doc) {
            // Een actie die bij een eerdere sessie hoort, logt niet opnieuw in met het huidige account.
            try checkEpoch(epoch)
            guard case .done = await tryAutoLogin(landing: nil) else { throw NotLoggedInError() }
            html = try await get(url, epoch: epoch)
            doc = parseDoc(html, url)
        }
        track(doc, epoch: epoch)
        return html
    }

    // MARK: - Bewaarde pagina's

    /// Per account apart, zodat je na uitloggen niet ziet wat alleen voor leden is.
    private func cacheKey(_ url: String) -> String { (status.username ?? "-") + "|" + url.before("#") }
    /// Bewaart een pagina, maar alleen als er sinds het ophalen ([epoch]) niet is uitgelogd (hertoets M-05).
    /// Ook ledenpagina's (zoals het Clubhuis) worden bewaard: beschermd door iOS, per account, gewist bij uitloggen,
    /// niet in de iCloud-back-up, en hooguit 50 MB en 30 dagen. Bewuste keuze (hertoets 3).
    private func store(_ url: String, _ html: String, epoch: Int) {
        guard epoch == sessionEpoch else { return }
        cache?.put(cacheKey(url), html)
    }
    private func cached(_ url: String) -> String? { cache?.get(cacheKey(url)) }
    private func lastPageKey(_ url: String) -> String { ForumParser.baseTopicUrl(url) + "?laatste" }

    // MARK: - Lezen

    public static func recentUrl(sel: Int) -> String { sel == 0 ? recentUrl : "\(recentUrl)?sel=\(sel)" }

    private static func listUrl(_ base: String, page: Int, perPage: Int) -> String {
        page <= 1 ? base : base + (base.contains("?") ? "&" : "?") + "start=\((page - 1) * perPage)"
    }

    private var listPrefetch: [String: Task<TopicsPage, Error>] = [:]
    private var topicPrefetch: [String: Task<TopicPage, Error>] = [:]
    private var pmPrefetch: [String: Task<PmMessage, Error>] = [:]

    /// Een lijst met onderwerpen: recent, een categorie of "mijn onderwerpen".
    public func topicList(_ baseUrl: String, page: Int, perPage: Int = 40, needsLogin: Bool = false) async throws -> TopicsPage {
        let url = Self.listUrl(baseUrl, page: page, perPage: perPage)
        if !needsLogin, let t = listPrefetch.removeValue(forKey: url) { return try await t.value }
        return try await fetchTopicList(url, needsLogin: needsLogin)
    }

    /// Begint alvast met de eerste pagina van een lijst (bij een tik op een categorie, of bij het opstarten).
    public func prefetchTopicList(_ url: String) {
        guard listPrefetch[url] == nil else { return }
        listPrefetch[url] = Task { try await self.fetchTopicList(url, needsLogin: false) }
    }

    private func fetchTopicList(_ url: String, needsLogin: Bool) async throws -> TopicsPage {
        let epoch = sessionEpoch
        let page = try await forumPage(url)
        if needsLogin && !page.loggedIn { throw NotLoggedInError() }
        track(page.doc, epoch: epoch)
        store(url, page.html, epoch: epoch)
        var result = ForumParser.parseTopics(page.doc, url: url)
        result.session = epoch
        return result
    }

    public func cachedTopicList(_ baseUrl: String, page: Int, perPage: Int = 40) -> TopicsPage? {
        let url = Self.listUrl(baseUrl, page: page, perPage: perPage)
        return cached(url).map { ForumParser.parseTopics($0, url: url) }
    }

    public func forumIndex() async throws -> [Section] {
        let epoch = sessionEpoch
        let page = try await forumPage(Self.indexUrl)
        track(page.doc, epoch: epoch)
        store(Self.indexUrl, page.html, epoch: epoch)
        return ForumParser.parseIndex(page.doc, url: Self.indexUrl)
    }

    public func cachedForumIndex() -> [Section]? {
        cached(Self.indexUrl).map { ForumParser.parseIndex($0, url: Self.indexUrl) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Zoekadres; [period] beperkt hoe ver terug (alles doorzoeken kost het forum ~20 s).
    public static func searchUrl(query: String, titleOnly: Bool, user: String, page: Int, period: SearchPeriod) -> String {
        var c = URLComponents(string: searchUrlBase)!
        var q = [URLQueryItem(name: "query", value: query), URLQueryItem(name: "titleonly", value: titleOnly ? "1" : "0")]
        if !user.trimmed.isEmpty { q.append(URLQueryItem(name: "searchuser", value: user)) }
        q += [URLQueryItem(name: "searchdate", value: period.rawValue), URLQueryItem(name: "sortby", value: "lastpost"),
              URLQueryItem(name: "order", value: "dec"), URLQueryItem(name: "limit", value: "25")]
        if page > 1 { q.append(URLQueryItem(name: "start", value: String((page - 1) * 25))) }
        c.queryItems = q
        // "+" in de zoekterm moet gecodeerd worden, anders leest PHP het als spatie.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.string!
    }

    public func search(query: String, titleOnly: Bool, user: String = "", page: Int, period: SearchPeriod) async throws -> SearchPage {
        let url = Self.searchUrl(query: query, titleOnly: titleOnly, user: user, page: page, period: period)
        return ForumParser.parseSearch(try await forumPage(url).doc, url: url)
    }

    // MARK: - Een onderwerp
    // Vooraf ophalen alleen bij een echte tik: het forum markeert een geopend onderwerp als gelezen.

    public func prefetchTopicPage(_ url: String) {
        guard topicPrefetch[url] == nil else { return }
        topicPrefetch[url] = Task { try await self.fetchTopicPage(url) }
    }

    /// Haalt een pagina van een onderwerp op (logt zo nodig eerst automatisch opnieuw in).
    public func topicPage(_ url: String) async throws -> TopicPage {
        if let t = topicPrefetch.removeValue(forKey: url) { return try await t.value }
        return try await fetchTopicPage(url)
    }

    private func fetchTopicPage(_ url: String) async throws -> TopicPage {
        let epoch = sessionEpoch
        let fetched = try await forumPage(url)
        var page = try ForumParser.parseTopic(fetched.doc, url: url)
        page.session = epoch
        track(fetched.doc, epoch: epoch)
        if !page.posts.isEmpty {
            store(url, fetched.html, epoch: epoch)
            if page.page >= page.totalPages { store(lastPageKey(url), fetched.html, epoch: epoch) }
        }
        return page
    }

    // MARK: - Eerste ongelezen bericht

    private var unreadLookups: [String: (at: Date, task: Task<String?, Never>)] = [:]

    /// Adres van het eerste ongelezen bericht van een onderwerp volgens het forum, zoals
    /// "…/609339-x?start=925#1711013", of nil. Het forum stuurt ".../unread" daarnaartoe door; de app
    /// vraagt alleen die doorverwijzing op (±0,2 s), niet de pagina zelf. Gedeeld tussen de tik en het scherm.
    public func firstUnread(_ topicUrl: String) async -> String? {
        let base = ForumParser.baseTopicUrl(topicUrl)
        let now = Date()
        unreadLookups = unreadLookups.filter { now.timeIntervalSince($0.value.at) < 20 }
        if let t = unreadLookups[base]?.task { return await t.value }
        let t = Task { await self.fetchFirstUnread(base) }
        unreadLookups[base] = (now, t)
        return await t.value
    }

    private func fetchFirstUnread(_ base: String) async -> String? {
        guard let u = URL(string: base + "/unread"),
              let (_, resp) = try? await session.data(for: URLRequest(url: u), delegate: NoRedirects()),
              let http = resp as? HTTPURLResponse, (300..<400).contains(http.statusCode),
              let location = http.value(forHTTPHeaderField: "Location"),
              let target = URL(string: location, relativeTo: u)?.absoluteString
        else { return nil }
        let fixed = ForumParser.fixUrl(target)
        return ForumParser.topicId(fixed) == ForumParser.topicId(base) ? fixed : nil
    }

    public func cachedTopicPage(_ url: String) -> TopicPage? {
        cached(url).flatMap { try? ForumParser.parseTopic($0, url: url) }.flatMap { $0.posts.isEmpty ? nil : $0 }
    }

    /// Bewaarde laatste pagina van een onderwerp (voor nieuw → oud), of nil.
    public func cachedLastTopicPage(_ baseUrl: String) -> TopicPage? {
        cached(lastPageKey(baseUrl)).flatMap { try? ForumParser.parseTopic($0, url: baseUrl) }.flatMap { $0.posts.isEmpty ? nil : $0 }
    }

    // MARK: - Inloggen

    private var loginTask: Task<LoginResult, Error>?

    /// Waar de site na het inloggen naartoe stuurde: de HTML en het adres.
    struct LoginResult: Sendable { let html: String; let url: String }

    /// Het losse inlogformulier (2 kB) in plaats van de voorpagina van de website (90 kB).
    public static let loginFormUrl = "\(base)/index.php/cb-login?tmpl=component"

    /// Logt in; gooit een ForumError met de melding van de site als het mislukt.
    public func login(username: String, password: String) async throws {
        _ = try await login(username: username, password: password, landing: Self.componentUrl(Self.recentUrl))
    }

    /// Logt in en laat de site daarna doorsturen naar [landing] (alleen het forumgedeelte); die pagina komt terug
    /// in het resultaat, zodat hij niet nog een keer opgehaald hoeft te worden.
    private func login(username: String, password: String, landing: String) async throws -> LoginResult {
        // Eén inlogpoging tegelijk.
        while let t = loginTask { _ = try? await t.value; if loginTask == t { loginTask = nil } }
        let task = Task { try await self.doLogin(username: username.trimmed, password: password, landing: landing) }
        loginTask = task
        defer { if loginTask == task { loginTask = nil } }
        return try await task.value
    }

    /// Doorsturen na het inloggen (Community Builder): "B:" + base64 van het adres, net als in het
    /// verborgen veld "return" van het inlogformulier zelf.
    public static func cbReturn(_ url: String) -> String { "B:" + Data(url.utf8).base64EncodedString() }

    /// Of het inloggen uitkwam op [landing] (zonder #anker vergeleken).
    static func landedOn(_ finalUrl: String, _ landing: String) -> Bool { finalUrl.before("#") == landing.before("#") }

    private func doLogin(username: String, password: String, landing: String) async throws -> LoginResult {
        // Van account wisselen: het werk van het vorige account afbreken en zijn pagina's wissen, net als bij
        // uitloggen (review 3). Automatisch opnieuw inloggen met hetzelfde account laat lopend werk staan.
        if let previous = status.username, previous != username {
            sessionEpoch += 1
            listPrefetch.values.forEach { $0.cancel() }
            topicPrefetch.values.forEach { $0.cancel() }
            pmPrefetch.values.forEach { $0.cancel() }
            listPrefetch = [:]; topicPrefetch = [:]; pmPrefetch = [:]; unreadLookups = [:]
            cache?.clear()
            posted = nil
            onSessionWipe?()
            update { $0.session = sessionEpoch }
        }
        // Wordt er uitgelogd terwijl deze inlog loopt, dan bewaart hij aan het eind niets (review 3).
        let epoch = sessionEpoch
        // Schone sessie, zodat altijd met het opgegeven account wordt ingelogd.
        cookies.clear()
        if username != status.username { cache?.clear() }
        var form = (try? await get(Self.loginFormUrl)).flatMap(ForumParser.loginForm)
        if form == nil { form = ForumParser.loginForm(try await get("\(Self.base)/")) }
        guard let (action, hidden) = form else {
            throw ForumError("Inlogformulier niet gevonden op de website")
        }
        let fields = hidden.filter { $0.0 != "return" } + [("return", Self.cbReturn(landing)),
            ("username", username), ("passwd", password), ("remember", "yes"), ("Submit", "")]
        // Het wachtwoord gaat alleen naar het forum, ook als de pagina een ander adres zou noemen.
        let safeAction = ForumUrls.formAction(action, fallback: "\(Self.base)/index.php/cb-login")
        let (result, finalUrl) = try await post(safeAction, body: Self.formEncode(fields), contentType: "application/x-www-form-urlencoded", epoch: epoch)
        var ok = ForumParser.isLoggedIn(result)
        if !ok { ok = ForumParser.isLoggedIn(try await get("\(Self.base)/")) }
        guard ok else {
            update { $0.loggedIn = false }
            throw ForumError(ForumParser.loginError(result) ?? "Inloggen mislukt")
        }
        guard epoch == sessionEpoch else { throw ForumError("Uitgelogd tijdens het inloggen") }
        credentials.save(.init(username: username, password: password))
        sessionAlive()
        let avatar = ForumParser.myAvatar(result)
        update {
            if $0.username != username { $0.avatar = nil }
            $0.username = username
            $0.loggedIn = true
            if let avatar { $0.avatar = avatar }
        }
        if status.avatar == nil { Task { await self.lookupAvatar(username) } }
        return LoginResult(html: result, url: finalUrl)
    }

    private enum Relogin {
        /// Opnieuw ingelogd; de gevraagde pagina als die meteen meekwam, anders nil.
        case done(String?)
        case failed
    }

    private var autoLoginTask: Task<LoginResult?, Never>?
    private var lastAutoLoginFailure: Date?

    /// Opnieuw inloggen; laden er meerdere schermen tegelijk, dan logt er maar één in.
    /// Na een mislukte poging (wachtwoord gewijzigd, geen verbinding) wordt het 2 minuten niet opnieuw geprobeerd.
    /// Met [landing] stuurt de site je na het inloggen meteen door naar die pagina.
    private func tryAutoLogin(landing: String?) async -> Relogin {
        guard let c = credentials.load() else { return .failed }
        func result(_ r: LoginResult?) -> Relogin {
            guard let r else { return .failed }
            if let landing, Self.landedOn(r.url, landing), ForumParser.quickLoggedIn(r.html) == true { return .done(r.html) }
            return .done(nil)
        }
        if let t = autoLoginTask { return result(await t.value) }
        if let f = lastAutoLoginFailure, Date().timeIntervalSince(f) < 120 { return .failed }
        let target = landing ?? Self.componentUrl(Self.recentUrl)
        let task = Task { () -> LoginResult? in
            try? await self.login(username: c.username, password: c.password, landing: target)
        }
        autoLoginTask = task
        let r = await task.value
        autoLoginTask = nil
        lastAutoLoginFailure = r == nil ? Date() : nil
        return result(r)
    }

    /// Reserve: avatar opzoeken via een bericht van jezelf in de zoekfunctie.
    private func lookupAvatar(_ username: String) async {
        let epoch = sessionEpoch
        var c = URLComponents(string: Self.searchUrlBase)!
        c.queryItems = [("query", ""), ("searchuser", username), ("exactname", "1"), ("titleonly", "0"),
                        ("searchdate", "all"), ("sortby", "lastpost"), ("order", "dec"), ("limit", "5")]
            .map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let html = try? await get(c.string!), let a = ForumParser.avatarOf(html, username: username),
              epoch == sessionEpoch else { return }
        update { $0.avatar = a }
    }

    /// Zorgt dat de eigen avatar bekend is.
    public func ensureAvatar() async {
        if let user = status.username, status.avatar == nil, status.loggedIn { await lookupAvatar(user) }
    }

    /// Hoeveel ruimte de bewaarde forumpagina's innemen (bytes).
    public func savedPagesSize() -> Int { cache?.size ?? 0 }

    /// Bewaarde forumpagina's en wat al vooruit is opgehaald weggooien. Je blijft ingelogd.
    public func clearSavedPages() {
        cache?.clear()
        listPrefetch = [:]
        topicPrefetch = [:]
        pmPrefetch = [:]
        unreadLookups = [:]
    }

    /// Telt op bij elk uitloggen. Een antwoord van een verzoek dat vóór het uitloggen vertrok, wordt daarna
    /// genegeerd: het kan de ingelogde status of de opgeslagen pagina's niet terugzetten (veiligheidsreview 3.1.0, M-05).
    private var sessionEpoch = 0

    private func checkEpoch(_ epoch: Int) throws {
        guard epoch != sessionEpoch else { return }
        // Een laat antwoord van na het uitloggen kan al een cookie hebben gezet (dat doet URLSession zelf).
        // Is er niemand meer ingelogd, dan die meteen weer weg (hertoets M-05).
        if credentials.load() == nil && !status.loggedIn { cookies.clear() }
        throw ForumError("Uitgelogd tijdens het ophalen")
    }

    /// Uitloggen, in twee stappen (review 3, hertoets 3):
    /// 1. meteen alles op het toestel wissen ([logout]), zodat de app direct uitgelogd is;
    /// 2. daarna, met een kopie van de cookies van zojuist, ook op het forum uitloggen, zodat de sessie en het
    ///    "onthoud mij"-token daar ongeldig worden. Met een harde grens van 6 seconden; lukt het niet, dan blijft
    ///    het bij stap 1.
    /// Geeft terug wat er op het forum gebeurde: "gelukt" alleen als het forum daarna het inlogformulier toont.
    @discardableResult
    public func logoutEverywhere() async -> String {
        let hadSession = status.loggedIn || credentials.load() != nil
        let snapshot = (HTTPCookieStorage.shared.cookies ?? []).filter(ForumUrls.isForumCookie)
        await logout()
        guard hadSession, !snapshot.isEmpty else { return "niet ingelogd" }
        return await Self.logoutOnServer(snapshot)
    }

    /// Stap 2 van [logoutEverywhere]: een eigen, kortlevende verbinding met alleen de kopie van de cookies.
    private static func logoutOnServer(_ snapshot: [HTTPCookie]) async -> String {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 6
        config.httpAdditionalHeaders = ["User-Agent": userAgent, "Accept-Language": "nl-NL,nl;q=0.9"]
        config.httpCookieAcceptPolicy = .always
        snapshot.forEach { config.httpCookieStorage?.setCookie($0) }
        let http = URLSession(configuration: config, delegate: ForumOnlyRedirects(), delegateQueue: nil)
        defer { http.invalidateAndCancel() }
        func fetch(_ req: URLRequest) async throws -> String {
            guard ForumUrls.isForum(req.url) else { throw ForumError("Alleen pagina's van zeilersforum.nl") }
            let (bytes, resp) = try await http.bytes(for: req)
            guard (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false,
                  let data = try await collectAtMost(bytes, max: maxPageBytes) else { throw ForumError("Mislukt") }
            return String(decoding: data, as: UTF8.self)
        }
        do {
            let page = try await fetch(URLRequest(url: URL(string: loginFormUrl)!))
            guard let (action, fields) = ForumParser.logoutForm(page) else { return "geen uitlogformulier gevonden" }
            let target = ForumUrls.formAction(action, fallback: "\(base)/index.php/cb-login")
            var req = URLRequest(url: URL(string: target)!)
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.httpBody = formEncode(fields)
            let result = try await fetch(req)
            // Alleen "gelukt" als het forum ons daarna duidelijk als gast ziet: het inlogformulier staat er weer.
            let after = ForumParser.loginForm(result) != nil ? result : try await fetch(URLRequest(url: URL(string: loginFormUrl)!))
            return ForumParser.loginForm(after) != nil && !ForumParser.isLoggedIn(after) ? "gelukt" : "verstuurd, maar niet bevestigd"
        } catch {
            return "fout"
        }
    }

    /// Uitloggen (veiligheidsreview M-05, hertoets 2): nieuw sessienummer, alles wissen, en daarna alle
    /// lopende verzoeken afbreken. Een antwoord van een oud verzoek kan niets meer terugzetten.
    public func logout() async {
        sessionEpoch += 1
        // Vooruit ophalen stoppen en wat al klaarstond vergeten.
        listPrefetch.values.forEach { $0.cancel() }
        topicPrefetch.values.forEach { $0.cancel() }
        pmPrefetch.values.forEach { $0.cancel() }
        listPrefetch = [:]; topicPrefetch = [:]; pmPrefetch = [:]; unreadLookups = [:]
        // Wissen met controle: lukt het niet, dan blokkeert de app automatisch inloggen en de bewaarde cookies tot je
        // zelf weer inlogt (broncodereview 13 december 2026, I4).
        let cookiesGone = cookies.clear()
        cache?.clear()
        let loginGone = credentials.clear()
        if !(cookiesGone && loginGone) { credentials.block() }
        update { $0 = ForumStatus(); $0.session = sessionEpoch }
        posted = nil
        onSessionWipe?()
        for task in await session.allTasks { task.cancel() }
    }

    // MARK: - Privéberichten (uddeIM)

    public func pmList(_ box: PmBox, page: Int) async throws -> PmPage {
        let task = switch box { case .inbox: "inbox"; case .outbox: "outbox"; case .trash: "trashcan" }
        let url = "\(Self.pmUrl)?task=\(task)" + (page > 1 ? "&limit=20&start=\((page - 1) * 20)" : "")
        let html = try await getLoggedIn(url)
        return box == .trash ? try ForumParser.parsePmTrash(html, url: url) : try ForumParser.parsePmList(html, url: url)
    }

    /// Zet een bericht uit de prullenbak terug in postvak in of verzonden (zoals "terug zetten" op de site).
    public func pmRestore(_ id: String) async throws {
        _ = try await getLoggedIn("\(Self.pmUrl)?task=restore&messageid=\(id)&limit=20&start=0")
    }

    private static func pmMessageUrl(_ id: String, _ box: PmBox) -> String {
        "\(pmUrl)?task=\(box == .inbox ? "show" : "showout")&messageid=\(id)"
    }

    public func pmMessage(_ id: String, box: PmBox) async throws -> PmMessage {
        let url = Self.pmMessageUrl(id, box)
        if let t = pmPrefetch.removeValue(forKey: url) { return try await t.value }
        return try await fetchPm(url)
    }

    /// Begint alvast met een privébericht (bij een tik in de lijst; openen markeert het als gelezen).
    public func prefetchPm(_ id: String, box: PmBox) {
        let url = Self.pmMessageUrl(id, box)
        guard pmPrefetch[url] == nil else { return }
        pmPrefetch[url] = Task { try await self.fetchPm(url) }
    }

    private func fetchPm(_ url: String) async throws -> PmMessage {
        // Het antwoordformulier hoort bij de sessie waarin het is opgehaald (broncodereview 13 december 2026, I2).
        let epoch = sessionEpoch
        var m = try ForumParser.parsePm(try await getLoggedIn(url, epoch: epoch), url: url)
        m.replyForm?.session = epoch
        return m
    }

    public func pmNewForm() async throws -> PostForm {
        let url = "\(Self.pmUrl)?task=new"
        let epoch = sessionEpoch
        var form = try ForumParser.pmNewForm(try await getLoggedIn(url), url: url)
        form.session = epoch
        return form
    }

    /// Verstuurt een privébericht. [toName] alleen bij een nieuw bericht (bij beantwoorden staat de ontvanger in het formulier).
    public func pmSend(_ form: PostForm, text: String, toName: String?, copyToMe: Bool) async throws {
        var fields = form.fields.filter { $0.0 != "to_name" || toName == nil }
        if let toName { fields.append(("to_name", toName.trimmed)) }
        fields.append(("pmessage", ForumText.forForum(text).text))
        if copyToMe { fields.append(("copytome", "1")) }
        fields += [("addccinfo", "1"), ("reply", "Verstuur")]
        let (body, type) = Self.multipart(fields, files: [])
        // Verplicht: een formulier zonder sessie (of van een eerdere) wordt niet verstuurd (I2).
        guard let epoch = form.session else { throw ForumError("Open het bericht opnieuw en probeer het nog eens") }
        let (html, _) = try await post(form.postUrl, body: body, contentType: type, epoch: epoch)
        if let err = ForumParser.pmSendResult(html, sentText: text) { throw ForumError(err) }
        track(html, epoch: epoch)
    }

    /// Wordt aangeroepen als een sessie eindigt (uitloggen of ander account): de app wist dan ook de opgeslagen
    /// foto's en breekt lopende foto-verzoeken af (hertoets 3).
    private var onSessionWipe: (@Sendable () -> Void)?
    public func setOnSessionWipe(_ f: @escaping @Sendable () -> Void) { onSessionWipe = f }

    /// Het huidige sessienummer, om een uitgestelde actie aan dit account te koppelen (hertoets 3).
    public func currentSession() -> Int { sessionEpoch }

    /// Verwijdert een privébericht. [session]: de sessie waarin het verwijderen werd gepland (vegen, met
    /// "Zet terug"). Is er sindsdien uitgelogd of van account gewisseld, dan gaat er niets naar het forum.
    public func pmDelete(_ id: String, box: PmBox, session: Int? = nil) async throws {
        let url = box == .inbox ? "\(Self.pmUrl)?task=delete&messageid=\(id)&ret=top"
            : "\(Self.pmUrl)?task=deletefromoutbox&messageid=\(id)&limit=20&start=0"
        _ = try await getLoggedIn(url, epoch: session)
    }

    // MARK: - Reageren, nieuw onderwerp, bewerken

    /// Voorbeeld: het forum maakt de tekst op zoals hij geplaatst zou worden. Er wordt niets geplaatst.
    /// Alleen voor leden; het antwoord is JSON met "preview" (HTML).
    public func preview(_ message: String) async throws -> [Block] {
        func ask() async throws -> String {
            try await post(Self.previewUrl, body: Self.formEncode([("body", message)]),
                           contentType: "application/x-www-form-urlencoded",
                           headers: ["X-Requested-With": "XMLHttpRequest", "Accept": "application/json"]).0
        }
        // Verlopen sessie: het forum geeft dan een leeg antwoord ("[]"); eerst opnieuw inloggen.
        var html = ForumParser.previewHtml(try await ask())
        if html == nil, credentials.load() != nil, case .done = await tryAutoLogin(landing: nil) { html = ForumParser.previewHtml(try await ask()) }
        guard let html else { throw ForumError("Voorbeeld niet beschikbaar") }
        return ForumParser.previewBlocks(html)
    }

    // Formulieren worden als alleen het forumgedeelte opgehaald; versturen gaat naar de gewone pagina,
    // zodat de meldingen van de site ("Bericht succesvol …") gewoon werken.

    public func replyForm(_ replyUrl: String, topicTitle: String) async throws -> PostForm {
        let epoch = sessionEpoch
        var form = try ForumParser.postForm(try await forumPage(replyUrl).doc, url: replyUrl, fallbackSubject: topicTitle)
        form.session = epoch
        return form
    }

    /// Plaatst een reactie. Foto's gaan mee als kattachment1, kattachment2, …
    public func postReply(_ form: PostForm, message: String, uploads: [Upload]) async throws {
        _ = try await submit(form, subject: form.subject, message: message, uploads: uploads)
    }

    /// Bewerkformulier van een eigen bericht (link "Bewerk"), met de huidige tekst.
    public func editForm(_ editUrl: String) async throws -> PostForm {
        let epoch = sessionEpoch
        var form = try ForumParser.postForm(try await forumPage(editUrl).doc, url: editUrl, fallbackSubject: "")
        form.session = epoch
        return form
    }

    /// Slaat een bewerkt bericht op. Nieuwe bijlagen komen erbij; bestaande blijven staan,
    /// behalve die in [removeAttachments] (hun vakje "behouden" wordt dan niet meegestuurd).
    public func editPost(_ form: PostForm, subject: String, message: String, uploads: [Upload], removeAttachments: Set<String> = []) async throws {
        let drop = Set(form.attachments.filter { removeAttachments.contains($0.id) }.map(\.keepField))
        var kept = form
        kept.fields = form.fields.filter { !drop.contains($0.0) }
        let mesid = regex(#"/edit/(\d+)"#).group(1, in: form.postUrl)
        _ = try await submit(kept, subject: subject.trimmed.isEmpty ? form.subject : subject, message: message,
                             uploads: uploads, succeeded: ForumParser.editSucceeded, focusPost: mesid)
    }

    /// "Markeer alles als gelezen": het formulier van de forumindex versturen. Daarna tellen alle berichten als gelezen
    /// (op de site niet terug te draaien); de opgeslagen lijsten worden weggegooid zodat de tellers verdwijnen.
    public func markAllRead() async throws {
        let epoch = sessionEpoch
        let page = try await forumPage(Self.indexUrl)
        guard page.loggedIn else { throw NotLoggedInError() }
        guard let form = ForumParser.markAllReadForm(page.html, url: Self.indexUrl) else {
            throw ForumError("De knop \"Markeer alles als gelezen\" staat niet op het forum")
        }
        let (result, _) = try await post(form.postUrl, body: Self.formEncode(form.fields),
                                         contentType: "application/x-www-form-urlencoded", epoch: epoch)
        guard ForumParser.isLoggedIn(result) else { throw NotLoggedInError() }
        listPrefetch = [:]
        for u in [Self.recentUrl, Self.indexUrl] { cache?.remove(cacheKey(u)) }
    }

    /// "Markeer forum als gelezen" voor één categorie, via de knop van de site (TopicsPage.markReadUrl).
    public func markCategoryRead(_ markReadUrl: String, categoryUrl: String, pageSession: Int?) async throws {
        _ = try await action(markReadUrl, epoch: pageSession)
        listPrefetch = [:]
        for u in [categoryUrl, Self.recentUrl, Self.indexUrl] { cache?.remove(cacheKey(u)) }
    }

    /// Zet een favoriet of abonnement aan of uit, via de knop van de site (TopicFlags). Geeft de nieuwe stand terug,
    /// of nil als de site geen onderwerppagina terugstuurde (dan opnieuw laden). Zelfde als in de Android-app.
    public func toggleTopicFlag(_ actionUrl: String, pageSession: Int?) async throws -> TopicFlags? {
        let html = try await action(actionUrl, epoch: pageSession)
        // De lijsten "Favorieten" en "Abonnementen" veranderen hierdoor; opgeslagen kopieën niet meer gebruiken.
        for u in [Self.myFavoritesUrl, Self.mySubscriptionsUrl] { cache?.remove(cacheKey(u)) }
        let flags = ForumParser.topicFlags(html, url: actionUrl)
        return flags.hasAny ? flags : nil
    }

    /// Verwijdert een eigen bericht via de link "Verwijder" (bevat het beveiligingstoken van de site).
    public func deletePost(_ deleteUrl: String, pageSession: Int?) async throws {
        let html = try await action(deleteUrl, epoch: pageSession)
        if let err = ForumParser.deleteError(html) { throw ForumError(err) }
    }

    /// Meldt een bericht aan de moderators, via het formulier achter "Rapporteren aan moderator".
    /// [reason] komt als onderwerp bij de moderators binnen, [text] als toelichting.
    public func reportPost(_ reportUrl: String, reason: String, text: String) async throws {
        let epoch = sessionEpoch
        let html = try await getAsMember(reportUrl)
        guard ForumParser.isLoggedIn(html) else { throw NotLoggedInError() }
        guard let (action, fields) = ForumParser.reportForm(html, url: reportUrl) else { throw ForumError("Melden kan nu niet") }
        let body = Self.formEncode(fields + [("reason", reason), ("text", text)])
        let (result, _) = try await post(action, body: body, contentType: "application/x-www-form-urlencoded", epoch: epoch)
        if let err = ForumParser.reportError(result) { throw ForumError(err) }
    }

    /// Formulier voor een nieuw onderwerp, via de link "Nieuw onderwerp" van een categorie.
    public func newTopicForm(_ createUrl: String) async throws -> PostForm {
        let epoch = sessionEpoch
        let page = try await forumPage(createUrl)
        guard page.loggedIn else { throw NotLoggedInError() }
        var form = try ForumParser.postForm(page.doc, url: createUrl, fallbackSubject: "")
        form.session = epoch
        return form
    }

    /// Start een nieuw onderwerp; geeft de URL van het nieuwe onderwerp terug (als bekend).
    public func createTopic(_ form: PostForm, subject: String, message: String, uploads: [Upload]) async throws -> String? {
        let finalUrl = try await submit(form, subject: subject.trimmed, message: message, uploads: uploads)
        guard regex(#"/\d+-[^/]+"#).matches(finalUrl), !finalUrl.contains("/create") else { return nil }
        return finalUrl
    }

    private func submit(_ form: PostForm, subject: String, message: String, uploads: [Upload],
                        succeeded: (String) -> Bool = ForumParser.replySucceeded, focusPost: String? = nil) async throws -> String {
        let text = Self.withAttachmentNumbers(message.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression), uploads)
        var fields = form.fields.filter { $0.0 != "subject" && $0.0 != "message" }
        // Emoji die het forum niet kan opslaan: smiley of weglaten (zie ForumText).
        fields += [("subject", ForumText.forForum(subject, smileys: false).text.trimmed),
                   ("message", ForumText.forForum(text).text)]
        let files = uploads.enumerated().map { (name: "kattachment\($0.offset + 1)", upload: $0.element) }
        let (body, type) = Self.multipart(fields, files: files)
        let epoch = form.session ?? sessionEpoch
        let (result, finalUrl) = try await post(form.postUrl, body: body, contentType: type, epoch: epoch)
        guard succeeded(result) else { throw ForumError(ForumParser.pageError(result) ?? "Bericht niet geplaatst") }
        rememberPosted(result, finalUrl: finalUrl, focusPost: focusPost, epoch: epoch)
        return finalUrl
    }

    private var posted: Posted?

    /// Na versturen stuurt het forum je door naar het onderwerp en geeft die pagina meteen mee.
    /// Die wordt bewaard, zodat het onderwerp hem kan tonen zonder opnieuw op te halen.
    private func rememberPosted(_ html: String, finalUrl: String, focusPost: String?, epoch: Int) {
        guard let page = try? ForumParser.parseTopic(html, url: finalUrl), !page.posts.isEmpty else { return }
        let anchor = finalUrl.after("#", fallback: "")
        let pending = ForumParser.pendingReview(html)
        // Je nieuwe bericht: het nummer uit de link, anders het nieuwste bericht op de pagina, maar alleen als dat van
        // jou is. Wacht je bericht op goedkeuring, dan staat het er nog niet en zou zo een bericht van een ander
        // "Jouw bericht" worden (13 december 2026). Zelfde als Android.
        let me = status.username?.lowercased()
        let newest = page.posts.max { (Int($0.id) ?? 0) < (Int($1.id) ?? 0) }
        let focus = focusPost
            ?? (page.posts.contains { $0.id == anchor } ? anchor : nil)
            ?? (pending == nil && me != nil && newest?.author.lowercased() == me ? newest?.id : nil)
        track(html, epoch: epoch)
        store(finalUrl, html, epoch: epoch)
        if page.page >= page.totalPages { store(lastPageKey(finalUrl), html, epoch: epoch) }
        guard epoch == sessionEpoch else { return }
        posted = Posted(topicBase: ForumParser.baseTopicUrl(finalUrl), page: page, focusPost: focus, pendingReview: pending)
    }

    /// Het resultaat van het laatste versturen voor dit onderwerp, één keer; anders nil.
    public func takePosted(_ topicUrl: String) -> Posted? {
        guard let p = posted else { return nil }
        posted = nil
        return p.topicBase == ForumParser.baseTopicUrl(topicUrl) ? p : nil
    }

    /// In de tekst staan foto's als [attachment:key]; de site verwacht het nummer van de upload
    /// (kattachment1, 2, …). Nummert om.
    public static func withAttachmentNumbers(_ message: String, _ uploads: [Upload]) -> String {
        var indexByKey: [Int: Int] = [:]
        for (i, u) in uploads.enumerated() { if let k = u.key { indexByKey[k] = i + 1 } }
        return regex(#"\[attachment:(\d+)\]"#).replace(in: message) { g in
            Int(g[1]).flatMap { indexByKey[$0] }.map { "[attachment:\($0)]" } ?? g[0]
        }
    }
}

/// Volgt geen doorverwijzingen: de app wil alleen weten waar het forum naartoe zou sturen.
private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}
