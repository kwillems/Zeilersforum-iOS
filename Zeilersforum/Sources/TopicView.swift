import SwiftUI
import ZeilersforumKit

/// Een onderwerp: berichten over meerdere pagina's die bijladen tijdens het scrollen,
/// in de volgorde oud → nieuw of nieuw → oud.
struct TopicView: View {
    let url: String
    let title: String
    /// Aantal nieuwe berichten volgens de lijst waaruit je kwam; dan openen bij het eerste nieuwe bericht.
    var newCount = 0
    /// Aantal reacties volgens de lijst (nil = onbekend, bijv. bij een link of zoekresultaat).
    var replies: Int? = nil

    @Environment(AppModel.self) private var app
    @AppStorage(Settings.postOrderKey) private var orderRaw = PostOrder.oldestFirst.rawValue
    @AppStorage(Settings.resumeOldestKey) private var resumeOldest = true
    @AppStorage(Settings.resumeNewestKey) private var resumeNewest = false

    @State private var pages: [Int: TopicPage] = [:]
    @State private var topicTitle = ""
    @State private var totalPages = 1
    @State private var perPage = 25
    @State private var replyUrl: String?
    /// Favoriet en abonnement van dit onderwerp (knoppen van de site).
    @State private var flags = TopicFlags()
    /// Sessie van de laatst vers opgehaalde pagina: daarin horen de knoppen favoriet en abonnement (I1).
    @State private var flagsSession: Int?
    @State private var readers: [OnlineMember]?
    @State private var forumName = ""
    @State private var forumUrl: String?
    @State private var loading = false
    @State private var error: String?
    @State private var scrollTarget: String?
    /// Het schrijfvak staat naast of onder het onderwerp (zie ComposeHost, TabStack).
    @Environment(ComposeHost.self) private var composer
    @State private var gallery: Gallery?
    @State private var askPage = false
    @State private var pageInput = ""
    @State private var deleting: Post?
    /// Bericht dat je aan het melden bent.
    @State private var reporting: Post?
    /// Link naar het bericht dat gemeld wordt (voor een melding per e-mail).
    @State private var reportLink = ""
    /// Melding onderaan: net genegeerd (met "Ongedaan maken"), of melding verstuurd.
    @State private var banner: Banner?
    @State private var bannerTask: Task<Void, Never>?
    @State private var actionError: String?
    @State private var started = false
    /// Het bericht (of de kop) dat nu bovenaan in beeld staat.
    @State private var topId: String?
    /// Leesplek die nog opgeslagen moet worden (pas als het scrollen tot rust is gekomen). Een gewoon object, geen
    /// @State-waarden: wijzigen mag het scherm niet opnieuw laten opbouwen (dat hield een lus in stand).
    @State private var topSaver = TopSaver()
    /// Pagina's die alvast worden opgehaald terwijl je naar de rand scrolt (zie scrolled(up:)), op URL.
    @State private var pagePrefetch = PagePrefetch()
    /// De ScrollViewReader-proxy, om ook buiten de opbouw van het scherm te kunnen scrollen (na het invoegen erboven).
    @State private var scrollProxy = ProxyHolder()
    /// Houdt de plek vast als er een pagina boven de lijst bij komt, zonder een veegbeweging te stoppen.
    @State private var insertKeeper = InsertKeeper()
    @State private var showLogin = false
    @AppStorage(Settings.imageModeKey) private var imageModeRaw = ImageMode.always.rawValue
    /// Foto's die al vooruit zijn opgehaald.
    @State private var prefetched = Set<String>()
    @Environment(\.displayScale) private var displayScale
    /// Bericht waar naartoe gesprongen is: de kop licht even op, met een labeltje dat zegt waarom.
    @State private var highlight: Highlight?
    /// Berichten met dit nummer of hoger zijn nieuw (sinds je vorige bezoek); nil = niet bekend.
    @State private var newFrom: Int?
    /// Waar het eerste nieuwe bericht staat, zolang die pagina nog niet geladen is.
    @State private var newAt: (page: Int, index: Int)?
    /// Of het einde van de lijst (de voettekst) in beeld is.
    @State private var footerVisible = false
    /// Niet helemaal bovenaan (vanaf iOS 18 gemeten aan de scrollpositie; daarvoor geschat met het bericht bovenaan).
    @State private var awayFromTop: Bool?
    /// Houdt de lijst na "Naar het einde" even onderaan, terwijl foto's nog binnenkomen.
    @State private var stayAtEndTask: Task<Void, Never>?
    /// De pagina erboven die net niet opgehaald kon worden (geen verbinding): niet in een lus opnieuw proberen,
    /// alleen bij een nieuwe veegbeweging of nadat een andere pagina wel binnenkwam (verversen klaar).
    @State private var earlierFailed: Int?
    /// De pagina erboven die nu geladen wordt (of daarop wacht): niet nog eens starten.
    @State private var earlierPending: Int?
    /// De volgende sprong (naar begin of einde) met een animatie, omdat hij kort is.
    @State private var animateScroll = false
    /// Een springknop wacht op het forum (de pagina aan het begin of einde moet nog worden opgehaald).
    @State private var jumping: JumpTarget?
    enum JumpTarget { case top, end }
    /// Telt mee bij elke veegbeweging: een bijsturing na een sprong gaat niet door als je intussen zelf scrolt.
    @State private var userScrolls = 0

    private static let headerId = "kop"
    private static let earlierId = "eerder"
    private static let footerId = "einde"

    struct Banner: Equatable {
        let text: String
        /// Lid dat je net negeert (dan met "Ongedaan maken").
        var ignored: String? = nil
    }

    struct Highlight: Equatable {
        let post: String
        let label: String
    }

    /// De pagina waarmee een onderwerp begint bij nieuwe berichten (oud → nieuw): die van het eerste nieuwe bericht.
    /// Welke pagina een onderwerp als eerste laat zien, en bij welk bericht. Dezelfde keuze maakt de lijst
    /// bij een tik (vooruit ophalen), zodat dat ophalen niet voor niets is. Met het aantal reacties uit de lijst
    /// kan de pagina meteen worden uitgerekend: één verzoek aan het forum in plaats van twee na elkaar
    /// (eerst "waar is het eerste nieuwe" of "hoeveel pagina's", dan pas de pagina).
    /// nil: een link met ?start= of #bericht, of te weinig bekend; dan doet start() het zelf.
    struct OpenPlan {
        /// .earliest: de leesplek of het bericht op die plek van de pagina, welke van de twee het eerst komt.
        enum Focus { case none, post(String), index(Int), newest, earliest(post: String, index: Int) }
        let pageUrl: String
        let focus: Focus
        let label: String?
        /// Waar het eerste nieuwe bericht staat (pagina, plek op de pagina), voor de labels "Nieuw".
        var newAt: (page: Int, index: Int)? = nil
    }

    static let postsPerPage = 25

    static func openPlan(url: String, newCount: Int, replies: Int?) -> OpenPlan? {
        guard !url.contains("start="), !url.contains("#") else { return nil }
        let base = ForumParser.baseTopicUrl(url)
        let d = UserDefaults.standard
        let order = PostOrder(rawValue: d.string(forKey: Settings.postOrderKey) ?? "") ?? .oldestFirst
        let resume = order == .oldestFirst ? (d.object(forKey: Settings.resumeOldestKey) as? Bool ?? true)
                                           : (d.object(forKey: Settings.resumeNewestKey) as? Bool ?? false)
        let posts = replies.map { $0 + 1 }
        func page(_ p: Int) -> String { ForumParser.pageUrl(base, page: p, perPage: postsPerPage) }

        if newCount > 0 && order == .oldestFirst {
            // "(N nieuw)" zijn de laatste N berichten: het eerste nieuwe staat op een uit te rekenen plek.
            guard let posts else { return nil }
            let index = max(0, posts - newCount)
            let newPage = index / postsPerPage + 1, newIndex = index % postsPerPage
            let newAt = (page: newPage, index: newIndex)
            // Met "verder waar je was": open bij wat het eerst komt, je leesplek of het eerste nieuwe bericht.
            // Verliet je het onderwerp halverwege, dan sla je zo niet over wat je nog niet had gelezen
            // (het forum telt alleen berichten van na je vorige bezoek als nieuw).
            if resume, let pos = ReadingPositions.get(url), pos.page <= newPage {
                let focus: OpenPlan.Focus = pos.page < newPage ? .post(pos.post) : .earliest(post: pos.post, index: newIndex)
                return OpenPlan(pageUrl: page(pos.page), focus: focus, label: "Hier was je", newAt: newAt)
            }
            return OpenPlan(pageUrl: page(newPage), focus: .index(newIndex), label: "Eerste nieuwe", newAt: newAt)
        }
        if resume, let pos = ReadingPositions.get(url) {
            return OpenPlan(pageUrl: page(pos.page), focus: .post(pos.post), label: "Hier was je")
        }
        if order == .newestFirst {
            guard let posts else { return nil }
            return OpenPlan(pageUrl: page(max(1, (posts - 1) / postsPerPage + 1)), focus: .newest, label: nil)
        }
        return OpenPlan(pageUrl: base, focus: .none, label: nil)
    }

    static func unreadPageUrl(_ target: String) -> String {
        let base = ForumParser.baseTopicUrl(target)
        let start = ForumParser.startOf(target)
        return start > 0 ? "\(base)?start=\(start)" : base
    }

    private var order: PostOrder { PostOrder(rawValue: orderRaw) ?? .oldestFirst }
    private var baseUrl: String { ForumParser.baseTopicUrl(url) }

    /// De berichten in leesvolgorde, met het paginanummer erbij.
    private var rows: [(page: Int, post: Post)] {
        let sorted = pages.keys.sorted()
        if order == .oldestFirst {
            return sorted.flatMap { p in pages[p]!.posts.map { (p, $0) } }
        }
        return sorted.reversed().flatMap { p in pages[p]!.posts.reversed().map { (p, $0) } }
    }

    /// Nog niet geladen pagina's vóór de eerste getoonde (bovenaan) en ná de laatste (onderaan).
    private var earlierPage: Int? {
        guard let lo = pages.keys.min(), let hi = pages.keys.max() else { return nil }
        return order == .oldestFirst ? (lo > 1 ? lo - 1 : nil) : (hi < totalPages ? hi + 1 : nil)
    }
    private var laterPage: Int? {
        guard let lo = pages.keys.min(), let hi = pages.keys.max() else { return nil }
        return order == .oldestFirst ? (hi < totalPages ? hi + 1 : nil) : (lo > 1 ? lo - 1 : nil)
    }

    var body: some View {
        ScrollViewReader { proxy in
            let _ = scrollProxy.set(proxy)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    header.id(Self.headerId)
                    if let p = earlierPage {
                        // Ook naar boven doorlopend: komt dit in beeld, dan de pagina erboven laden,
                        // terwijl de berichten die je ziet op hun plek blijven.
                        HStack(spacing: 8) {
                            Spacer()
                            ProgressView()
                            Text(order == .oldestFirst ? "Eerdere berichten (pagina \(p))" : "Nieuwere berichten (pagina \(p))")
                                .font(.footnote).foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding()
                        .id(Self.earlierId)
                        .task(id: p) { await loadEarlier(p) }
                    }
                    ForEach(rows, id: \.post.id) { row in
                        PostView(post: row.post,
                                 topicTitle: topicTitle,
                                 canReply: replyUrl != nil && app.status.loggedIn,
                                 onImage: { open(post: row.post, image: $0) },
                                 onQuote: { quote(row.post) },
                                 onEdit: { if let e = row.post.editUrl { composer.open(.edit(editUrl: e)) { _ in Task { await afterPosting() } } } },
                                 onDelete: { deleting = row.post },
                                 // Ingelogd via het meldformulier van het forum; als gast per e-mail aan de beheerders.
                                 onReport: row.post.reportUrl == nil && app.status.loggedIn ? nil : {
                                     reportLink = "\(ForumParser.pageUrl(baseUrl, page: row.page, perPage: perPage))#\(row.post.id)"
                                     reporting = row.post
                                 },
                                 ignored: app.ignored.contains(row.post.author),
                                 onIgnore: canIgnore(row.post) ? { ignore(row.post.author, $0) } : nil,
                                 shareUrl: "\(ForumParser.pageUrl(baseUrl, page: row.page, perPage: perPage))#\(row.post.id)",
                                 highlightLabel: highlight?.post == row.post.id ? highlight?.label : nil,
                                 isNew: newFrom.map { from in (Int(row.post.id) ?? 0) >= from } ?? false)
                            .id(row.post.id)
                            .onAppear {
                                prefetchImages(after: row.post.id)
                                loadAhead(from: row.post.id)
                                loadAheadUp(from: row.post.id)
                            }
                        Divider()
                    }
                    if let p = laterPage {
                        HStack { Spacer(); ProgressView(); Spacer() }
                            .padding()
                            // Per pagina een eigen regel: anders bleef het dezelfde regel, en startte zijn taak voor
                            // de volgende pagina meteen opnieuw, ook al stond hij dan 25 berichten verder buiten beeld
                            // (bij het openen werd zo ook de pagina daarna al opgehaald).
                            .id("later-\(p)")
                            .task(id: p) {
                                // Ruim van tevoren: zodra dit onderaan in beeld komt, de volgende pagina laden.
                                while loading || scrollTarget != nil {
                                    if Task.isCancelled { return }
                                    try? await Task.sleep(nanoseconds: 100_000_000)
                                }
                                // Alleen als je echt bij het einde bent. Net toegevoegde berichten zijn nog niet gemeten
                                // (hun hoogte wordt te klein geschat), dus deze regel kan al "in beeld" komen terwijl hij
                                // nog 25 berichten verder staat; dan zou zonder scrollen al de pagina daarna komen.
                                let index = topIndex
                                guard index != Int.max, rows.count - index <= 15 else { return }
                                await load(page: p, scrollToFirst: false)
                            }
                    } else if !pages.isEmpty {
                        footer
                            .id(Self.footerId)
                            .onAppear { footerVisible = true }
                            .onDisappear { footerVisible = false }
                    }
                }
                .scrollTargetLayout()
                .readingTextSize()
                .readingColumn()
                .background(ScrollViewFinder(keeper: insertKeeper))
            }
            .onScrollSpotChange { insertKeeper.update($0) }
            // Houdt bij welk bericht bovenaan staat, en houdt dat op zijn plek als er erboven berichten bijkomen.
            .scrollPosition(id: $topId, anchor: .topLeading)
            // Waar je bent: het bericht bovenaan het scherm (niet een bericht dat al onder het scherm klaarstaat).
            .onChange(of: topId) { scheduleRememberTop() }
            .onDisappear { saveTop() }
            // Scrol je zelf, dan niet meer onderaan vasthouden. En bovenaan de pagina erboven opnieuw proberen,
            // voor het geval het ophalen eerder mislukte (geen verbinding) of werd overgeslagen.
            .onUserScroll { userScrolls += 1; stopStayingAtEnd(); retryEarlier(gesture: true) }
            .onUserScrollStep { up in scrolled(up: up) }
            // Ook opnieuw proberen zodra het laden of de sprong klaar is: werd het eerder overgeslagen terwijl je
            // al bovenaan stond, dan zat je anders vast bovenaan de geladen pagina (je moest eerst weer omlaag).
            .onChange(of: loading) { if !loading { retryEarlier() } }
            .onChange(of: scrollTarget == nil) { if scrollTarget == nil { retryEarlier() } }
            .onAwayFromTopChange { awayFromTop = $0 }
            .onChange(of: scrollTarget) {
                guard let t = scrollTarget else { return }
                let animated = animateScroll
                animateScroll = false
                // Ook het onthouden bovenste bericht meteen op de nieuwe plek zetten. Na een sprong met de knoppen werkt
                // de lijst dat niet altijd zelf bij; stond er nog een oud bericht, dan zette de lijst je daar weer neer
                // zodra dat bericht terug in beeld kwam (de sprong naar boven eindigde dan halverwege).
                if t == Self.footerId { topId = nil }
                else if t == Self.headerId || isTopicStart(t) { topId = Self.headerId }
                else { topId = t }
                // Even wachten tot de lijst is opgebouwd.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    withAnimation(animated ? .default : nil) {
                        if t == Self.footerId {
                            proxy.scrollTo(Self.footerId, anchor: .bottom)
                        } else if t == Self.headerId || isTopicStart(t) {
                            // Het allereerste bericht: helemaal naar boven, met de categorie en "Leest mee" erboven in beeld
                            // (zoals in de Android-app). Anders verdwijnt die kop onder de titelbalk. Bij het eerste bericht
                            // van een latere pagina niet: dan zou het laadregeltje van de pagina erboven in beeld komen.
                            proxy.scrollTo(Self.headerId, anchor: .topLeading)
                            // De hoogtes van de berichten onderweg zijn geschat (ze worden pas gemeten als ze in beeld
                            // komen), dus kom je soms een stuk te laag uit, vooral na een animatie. Daarom twee keer
                            // bijsturen, na afloop van een eventuele animatie, zolang je niet zelf scrolt.
                            let scrolls = userScrolls
                            for delay in animated ? [0.5, 1.0] : [0.3, 0.7] {
                                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                                    if userScrolls == scrolls { proxy.scrollTo(Self.headerId, anchor: .topLeading) }
                                }
                            }
                        } else {
                            proxy.scrollTo(t, anchor: .topLeading)
                        }
                    }
                    scrollTarget = nil
                }
            }
        }
        // Na 5 seconden niet meer oplichten (ook niet bij terugscrollen); het labeltje is dan al vervaagd.
        .task(id: highlight) {
            guard highlight != nil else { return }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled { highlight = nil }
        }
        .overlay {
            if pages.isEmpty {
                if let error { ErrorView(message: error) { Task { await start() } } } else { ProgressView() }
            }
        }
        .refreshable { await refresh() }
        .navigationTitle(topicTitle.isEmpty ? title : topicTitle)
        .inlineTitle()
        .toolbar { toolbar }
        .task { if !started { started = true; await start() } }
        #if DEBUG
        // Alleen ontwikkelversie (simulator): schrijfvak openen zonder in te loggen, om het paneel te testen.
        .task {
            if ProcessInfo.processInfo.arguments.contains("-zfComposeTest") {
                composer.open(.reply(replyUrl: url, title: topicTitle, quote: nil)) { _ in }
            }
        }
        #endif

        .galleryCover(item: $gallery)
        .alert("Naar pagina", isPresented: $askPage) {
            TextField("1–\(totalPages)", text: $pageInput).numberKeyboard()
            Button("Ga") { if let n = Int(pageInput), (1...totalPages).contains(n) { Task { await jump(to: n) } } }
            Button("Annuleer", role: .cancel) {}
        } message: { Text("Dit onderwerp heeft \(totalPages) pagina's.") }
        .confirmationDialog("Bericht verwijderen?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Verwijderen", role: .destructive) { if let p = deleting { Task { await delete(p) } } }
        } message: { Text("Dit kan niet ongedaan worden gemaakt.") }
        .alert("Niet gelukt", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button("OK") {}
        } message: { Text(actionError ?? "") }
        .sheet(isPresented: $showLogin, onDismiss: { Task { await refresh() } }) { LoginView() }
        .sheet(item: $reporting) { post in
            ReportView(post: post, link: reportLink, topicTitle: topicTitle) { show(Banner(text: "Melding verstuurd naar de moderators")) }
        }
        .overlay(alignment: .bottom) {
            if let b = banner {
                Group {
                    if let name = b.ignored {
                        UndoBanner(text: b.text) { app.ignored.unignore(name); banner = nil }
                    } else {
                        Text(b.text).font(.subheadline).foregroundStyle(.white)
                            .padding(.horizontal, 18).padding(.vertical, 12)
                            .background(Color.black.opacity(0.85), in: Capsule())
                            .shadow(radius: 6, y: 2)
                    }
                }
                .padding(.bottom, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: banner)
        // Linksonder: in één keer naar het begin of het einde, ook bij heel lange onderwerpen. Als zwevende laag,
        // niet in de balk hieronder: die knoppen hangen af van de scrollpositie, en als ze de ruimte onderaan
        // veranderen schuift de lijst, verandert het bericht bovenaan, en daarmee weer de knoppen. Op een grens
        // (bijv. een leesplek vlak voor het einde) ging dat eindeloos rond en liep de app vast.
        .overlay(alignment: .bottomLeading) {
            // Niet tegelijk met een melding onderaan: die zou eroverheen vallen.
            if !pages.isEmpty && (showTop || showEnd) && banner == nil {
                // Elke knop op een vaste plek: verdwijnt de ene, dan schuift de andere niet op. Anders tikte je
                // net op het moment dat een knop verdween op de verkeerde.
                VStack(spacing: 8) {
                    jumpButton("chevron.up", "Naar het begin", busy: jumping == .top, action: goToTop)
                        .opacity(showTop ? 1 : 0).allowsHitTesting(showTop).accessibilityHidden(!showTop)
                    jumpButton("chevron.down", "Naar het einde", busy: jumping == .end, action: goToEnd)
                        .opacity(showEnd ? 1 : 0).allowsHitTesting(showEnd).accessibilityHidden(!showEnd)
                }
                .animation(.easeOut(duration: 0.15), value: showTop)
                .animation(.easeOut(duration: 0.15), value: showEnd)
                .padding(.leading).padding(.bottom, 8)
            }
        }
        .safeAreaInset(edge: .bottom) {
            let guest = replyUrl == nil && app.status.username == nil
            let canReply = replyUrl != nil && app.status.loggedIn
            if !pages.isEmpty && (guest || canReply) {
                HStack(alignment: .bottom) {
                    Spacer()
                    if guest {
                        // Zoals in de Android-app: als gast een knop om in te loggen (daarna staat Reageer er).
                        Button { showLogin = true } label: {
                            Label("Inloggen om te reageren", systemImage: "person.crop.circle")
                                .padding(.horizontal, 6).padding(.vertical, 4)
                        }
                        .buttonStyle(.bordered)
                        .background(.regularMaterial, in: Capsule())
                    } else if canReply && composer.kind == nil {
                        // Staat het schrijfvak al open, dan geen knop "Reageer" (er kan er maar één open).
                        Button { composer.open(.reply(replyUrl: replyUrl!, title: topicTitle, quote: nil)) { _ in Task { await afterPosting() } } } label: {
                            Label("Reageer", systemImage: "arrowshape.turn.up.left.fill")
                                .padding(.horizontal, 6).padding(.vertical, 4)
                        }
                        .buttonStyle(.borderedProminent)
                        .shadow(radius: 3, y: 1)
                    }
                }
                .padding(.horizontal).padding(.bottom, 8)
            }
        }
    }

    // MARK: - Naar begin en einde

    /// Plek van het bericht bovenaan het scherm in de lijst (0 = bovenaan).
    private var topIndex: Int {
        guard let topId, topId != Self.headerId, topId != Self.earlierId else { return 0 }
        // Een bericht van vóór een sprong (dat niet meer in de lijst staat) zegt niets over waar je bent. Als 0
        // geteld liet het de app pagina na pagina erboven laden, en daarna naar dat oude bericht springen.
        return rows.firstIndex { $0.post.id == topId } ?? Int.max
    }

    /// Knop naar het begin: zodra je niet helemaal bovenaan bent, of als het begin van het onderwerp nog niet geladen is.
    private var showTop: Bool { jumping != .end && (earlierPage != nil || (awayFromTop ?? (topIndex > 0))) }
    /// Knop naar het einde: zolang je daar nog niet bent (of het einde nog niet geladen is).
    private var showEnd: Bool { jumping != .top && (laterPage != nil || !footerVisible) }

    /// Dicht bij de bovenkant van wat geladen is (dan de pagina erboven laden)? Staat het bericht bovenaan nog op de
    /// kop van het onderwerp, dan zegt dat weinig: na een sprong naar het einde wordt het niet altijd bijgewerkt.
    /// Dan telt de echte scrollpositie. Anders laadde de app na "naar het einde" (een korte laatste pagina) de
    /// pagina's ervoor, en zette je daarna terug bij het eerste bericht.
    private var nearTop: Bool {
        let atHead = topId == nil || topId == Self.headerId || topId == Self.earlierId
        if atHead { return awayFromTop != true }
        return topIndex < 10
    }

    private func jumpButton(_ icon: String, _ label: String, busy: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            // Moet de pagina nog van het forum komen, dan een wieltje: anders lijkt de knop niets te doen.
            Group {
                if busy { ProgressView() } else { Image(systemName: icon) }
            }
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .background(.regularMaterial, in: Circle())
                .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
        }
        .buttonStyle(.plain)
        .foregroundStyle(ZfColor.zfBlue)
        .disabled(jumping != nil)
        .accessibilityLabel(label)
    }

    /// "Naar het begin" (oud → nieuw) of "Naar het nieuwste" (nieuw → oud): het eerste bericht van de lijst.
    private func goToTop() {
        stopStayingAtEnd()
        if earlierPage == nil {
            // Het begin is al geladen. Dichtbij: erheen scrollen. Ver weg (bijv. vanaf de laatste post): alleen de
            // eerste pagina laten staan. Scrollen over honderden nog niet gemeten berichten (hun hoogte is geschat)
            // eindigde anders ergens halverwege. De rest komt weer vanzelf bij als je verder scrolt.
            let far = topIndex > 30
            if far, pages.count > 1, let first = rows.first?.page, let p = pages[first] { pages = [first: p]; topId = nil }
            animateScroll = !far
            scrollTarget = Self.headerId
        } else {
            jumping = .top
            Task {
                if order == .oldestFirst { await jump(to: 1) } else { await jump(to: 0, newest: true) }
                jumping = nil
            }
        }
    }

    /// Naar het einde van het onderwerp: bij oud → nieuw het nieuwste bericht, bij nieuw → oud het oudste.
    private func goToEnd() {
        if laterPage == nil {
            // Het einde is al geladen. Ver weg: alleen de laatste pagina laten staan (zie goToTop).
            let index = topIndex
            let far = index == Int.max || rows.count - index > 30
            if far, pages.count > 1, let last = rows.last?.page, let p = pages[last] { pages = [last: p]; topId = nil }
            animateScroll = !far
            scrollTarget = Self.footerId
            stayAtEnd()
        } else {
            jumping = .end
            Task { await jumpToEnd(); jumping = nil }
        }
    }

    private func jumpToEnd() async {
        loading = true
        defer { loading = false }
        let endPage = order == .oldestFirst ? totalPages : 1
        do {
            let p = try await app.client.topicPage(ForumParser.pageUrl(baseUrl, page: endPage, perPage: perPage))
            pages = [:]; topId = nil
            apply(p)
            markRead(p)
            scrollTarget = Self.footerId
            stayAtEnd()
        } catch {
            actionError = describe(error)
        }
    }

    /// Foto's die na de sprong nog binnenkomen, maken berichten hoger; daarom nog even onderaan blijven,
    /// tot je zelf scrolt. Dat zelf scrollen ziet de app pas vanaf iOS 18; daarvoor maar één keer bijsturen.
    private func stayAtEnd() {
        stopStayingAtEnd()
        let moments: [Double]
        if #available(iOS 18.0, macOS 15.0, *) { moments = [0.4, 0.9, 1.6, 2.5, 3.5, 5] } else { moments = [0.5] }
        stayAtEndTask = Task {
            var waited = 0.0
            for m in moments {
                try? await Task.sleep(nanoseconds: UInt64((m - waited) * 1_000_000_000))
                waited = m
                if Task.isCancelled { return }
                if scrollTarget == nil { scrollTarget = Self.footerId }
            }
            stayAtEndTask = nil
        }
    }

    private func stopStayingAtEnd() {
        stayAtEndTask?.cancel()
        stayAtEndTask = nil
    }

    @ViewBuilder private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !forumName.isEmpty, let f = forumUrl {
                NavigationLink(value: Route.category(url: f, name: forumName)) {
                    Label(forumName, systemImage: "folder").font(.subheadline)
                }
            }
            // "Wie leest er mee?" hoort bovenaan het onderwerp; pas tonen als de eerste pagina er is.
            if let readers, !readers.isEmpty, earlierPage == nil {
                ReadersLine(readers: readers)
            }
        }
        .padding(.horizontal).padding(.top, 8)
        // Even breed als de berichten: anders schuift het onderwerp opzij als de app naar de kop springt.
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        HStack {
            Spacer()
            Text(totalPages > 1 ? "Pagina \(pages.keys.max() ?? 1) van \(totalPages)" : "Einde van het onderwerp")
                .font(.footnote).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.vertical, 24)
        .padding(.bottom, 40)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Picker("Volgorde", selection: $orderRaw) {
                    ForEach(PostOrder.allCases) { Label($0.label, systemImage: "arrow.up.arrow.down").tag($0.rawValue) }
                }
                Divider()
                Button { Task { await jump(to: 1) } } label: { Label("Naar het begin", systemImage: "arrow.up.to.line") }
                Button { Task { await jump(to: totalPages, newest: true) } } label: { Label("Naar het nieuwste", systemImage: "arrow.down.to.line") }
                if totalPages > 1 {
                    Button { pageInput = ""; askPage = true } label: { Label("Naar pagina…", systemImage: "number") }
                }
                // Favoriet en abonnement: alleen als je bent ingelogd en de site de knoppen geeft.
                if app.status.loggedIn, flags.hasAny {
                    Divider()
                    if let u = flags.favoriteUrl {
                        Button { Task { await toggleFlag(u, message: flags.isFavorite ? "Uit favorieten gehaald" : "Toegevoegd aan favorieten") } } label: {
                            Label(flags.isFavorite ? "Uit favorieten halen" : "Toevoegen aan favorieten", systemImage: flags.isFavorite ? "star.fill" : "star")
                        }
                    }
                    if let u = flags.subscribeUrl {
                        Button { Task { await toggleFlag(u, message: flags.isSubscribed ? "Abonnement opgezegd" : "Geabonneerd: je krijgt een mail bij nieuwe reacties") } } label: {
                            Label(flags.isSubscribed ? "Abonnement opzeggen" : "Abonneren op reacties", systemImage: flags.isSubscribed ? "bell.slash" : "bell")
                        }
                    }
                }
                Divider()
                if let u = URL(string: baseUrl) {
                    ShareLink(item: u) { Label("Delen", systemImage: "square.and.arrow.up") }
                    Link(destination: u) { Label("Open in browser", systemImage: "safari") }
                }
            } label: {
                Label("Meer", systemImage: "ellipsis.circle")
            }
        }
    }

    // MARK: - Laden

    /// [fresh]: net van het forum (niet de bewaarde versie).
    private func apply(_ p: TopicPage, fresh: Bool = true) {
        // Een pagina boven wat er al staat: zorgen dat de plek blijft (zie InsertKeeper).
        if pages[p.page] == nil, let lo = pages.keys.min(), let hi = pages.keys.max(),
           order == .oldestFirst ? p.page < lo : p.page > hi {
            insertKeeper.arm()
        }
        defer { if fresh { updateNewFrom() } }
        // De opgemaakte tekst alvast buiten het tekenen berekenen; RichTextView pakt hem daarna zo uit het geheugen.
        let blocks = p.posts.flatMap(\.blocks)
        Task.detached(priority: .userInitiated) { RichText.prepare(blocks) }
        pages[p.page] = p
        // Er kwam een pagina binnen (bijv. verversen klaar): de pagina erboven mag dan weer geprobeerd worden.
        earlierFailed = nil
        // De pagina met het eerste nieuwe bericht is binnen: vanaf dat bericht krijgen ze het label "Nieuw".
        if let n = newAt, n.page == p.page, newFrom == nil, let id = (p.posts.indices.contains(n.index) ? p.posts[n.index] : p.posts.last)?.id {
            newFrom = Int(id)
            newAt = nil
        }
        if !p.title.isEmpty { topicTitle = p.title }
        totalPages = max(p.totalPages, p.page)
        perPage = p.perPage
        replyUrl = p.replyUrl ?? replyUrl
        if p.flags.hasAny { flags = p.flags } else if !p.loggedIn { flags = TopicFlags() }
        if let s = p.session { flagsSession = s }
        if p.readers != nil { readers = p.readers }
        if !p.forumName.isEmpty { forumName = p.forumName; forumUrl = p.forumUrl }
    }

    private var resumeEnabled: Bool { order == .oldestFirst ? resumeOldest : resumeNewest }

    private func start() async {
        error = nil
        if let posted = await app.client.takePosted(url) {
            apply(posted.page); scrollTarget = posted.focusPost
            if let f = posted.focusPost { highlight = Highlight(post: f, label: "Jouw bericht") }
            return
        }
        let anchor = url.after("#", fallback: "")
        let hasStart = url.contains("start=")
        if hasStart || !anchor.isEmpty {
            // Een link naar een bepaald bericht of een bepaalde pagina.
            await load(url: url, focus: anchor.isEmpty ? nil : anchor, label: "Gelinkt bericht")
            return
        }
        if let plan = Self.openPlan(url: url, newCount: newCount, replies: replies) {
            await open(plan)
            return
        }
        // Nieuwe berichten bij oud → nieuw: openen bij het eerste nieuwe bericht (adres van het forum zelf).
        // Bij nieuw → oud staan die al bovenaan; dan gewoon bovenaan beginnen. Geen melding: het label
        // "Eerste nieuwe" en de labels "Nieuw" laten het zien.
        if newCount > 0 && order == .oldestFirst, let target = await app.client.firstUnread(url) {
            let first = target.after("#", fallback: "")
            if let n = Int(first) {
                newFrom = n
                await load(url: Self.unreadPageUrl(target), focus: first, label: "Eerste nieuwe")
                return
            }
        }
        if resumeEnabled, let pos = ReadingPositions.get(url) {
            await load(url: ForumParser.pageUrl(baseUrl, page: pos.page, perPage: perPage), focus: pos.post, label: "Hier was je")
        } else if order == .newestFirst {
            await jump(to: 0, newest: true)
        } else {
            if let c = await app.client.cachedTopicPage(baseUrl) { apply(c, fresh: false) }
            await load(url: baseUrl, focus: nil)
        }
    }

    /// Is dit het allereerste bericht van het onderwerp (er staat geen pagina meer boven)?
    private func isTopicStart(_ id: String) -> Bool { id == rows.first?.post.id && earlierPage == nil }

    /// Meteen op de goede plek tekenen (via de scrollpositie), in plaats van eerst bovenaan en dan te springen.
    private func placeAt(_ id: String) { topId = isTopicStart(id) ? Self.headerId : id }

    /// Waar een onderwerp opent: bij een bericht (met het labeltje bij het oplichten), of bovenaan (post nil).
    struct OpenTarget: Equatable {
        var post: String?
        var label: String?
    }

    /// Waar [plan] uitkomt op pagina [p]. Bij een bewaarde versie ([cached]) alleen als die het zeker weet: staat het
    /// bericht er niet in (zoals het eerste nieuwe bericht, dat er bij je vorige bezoek nog niet was), dan nil.
    static func target(_ plan: OpenPlan, in p: TopicPage, cached: Bool) -> OpenTarget? {
        let has = { (id: String) in p.posts.contains { $0.id == id } }
        let at = { (i: Int) -> String? in p.posts.indices.contains(i) ? p.posts[i].id : (cached ? nil : p.posts.last?.id) }
        switch plan.focus {
        case .none:
            return OpenTarget()
        case .newest:
            return OpenTarget(post: p.posts.last?.id)
        case .post(let id):
            if cached && !has(id) { return nil }
            return OpenTarget(post: id, label: has(id) ? plan.label : nil)
        case .index(let i):
            guard let id = at(i) else { return nil }
            return OpenTarget(post: id, label: plan.label)
        case .earliest(let post, let i):
            if let firstNew = at(i), (Int(firstNew) ?? 0) < (Int(post) ?? 0) || !has(post) {
                return OpenTarget(post: firstNew, label: "Eerste nieuwe")
            }
            // Het eerste nieuwe bericht staat nog niet in de bewaarde versie: dan komt je leesplek eerst
            // (nieuwe berichten zijn van na je vorige bezoek).
            if has(post) { return OpenTarget(post: post, label: plan.label) }
            return cached ? nil : OpenTarget(post: post)
        }
    }

    /// Een onderwerp openen volgens [plan]. Staat het bericht waar je heen gaat in de bewaarde versie van die pagina,
    /// dan die meteen, al op die plek; de nieuwe versie werkt de berichten daarna alleen bij, zonder opnieuw te springen
    /// (zoals in de Android-app). Anders wachten op de nieuwe versie en dan meteen op de goede plek beginnen.
    /// Eerst bovenaan de bewaarde versie staan en dan springen zodra de nieuwe binnen was, liet het bericht bij het
    /// openen steeds verspringen.
    private func open(_ plan: OpenPlan) async {
        var shown: (page: Int, target: OpenTarget)?
        if pages.isEmpty, let c = await app.client.cachedTopicPage(plan.pageUrl),
           let t = Self.target(plan, in: c, cached: true) {
            apply(c, fresh: false)
            go(to: t, in: c)
            shown = (c.page, t)
        }
        loading = true
        defer { loading = false }
        do {
            let client = app.client
            let u = plan.pageUrl
            let p = try await Task { try await client.topicPage(u) }.value
            let t = Self.target(plan, in: p, cached: false) ?? OpenTarget()
            newAt = plan.newAt
            if let shown, shown.page == p.page, shown.target.post == t.post {
                // Je staat al op de goede plek (of scrolde intussen zelf verder): alleen bijwerken.
                apply(p)
            } else {
                pages = [:]; topId = nil
                apply(p)
                go(to: t, in: p)
            }
            markRead(p)
            error = nil
        } catch {
            guard !isCancellation(error) else { return }
            if pages.isEmpty { self.error = describe(error) } else { actionError = describe(error) }
        }
    }

    /// Naar het bericht van [t] gaan, met oplichten en labeltje; zonder bericht bovenaan blijven.
    private func go(to t: OpenTarget, in p: TopicPage) {
        guard let id = t.post else { return }
        placeAt(id)
        scrollTarget = id
        if let label = t.label, p.posts.contains(where: { $0.id == id }) { highlight = Highlight(post: id, label: label) }
    }

    /// Als lid geopend: het forum telt de berichten nu als gelezen, dus de lijsten laten "N nieuw" weg.
    private func markRead(_ p: TopicPage) {
        if p.loggedIn { app.markRead(ForumParser.topicId(baseUrl)) }
    }

    /// Nieuw → oud: de nieuwe berichten zijn de [newCount] nieuwste. Zodra die geladen zijn (vanaf de laatste
    /// pagina), weet de app vanaf welk nummer ze "Nieuw" zijn.
    private func updateNewFrom() {
        guard newCount > 0, order == .newestFirst, newFrom == nil, pages[totalPages] != nil else { return }
        let ids = pages.values.flatMap(\.posts).compactMap { Int($0.id) }.sorted(by: >)
        if ids.count >= newCount { newFrom = ids[newCount - 1] }
    }

    /// Eén pagina ophalen en toevoegen. [label]: bij een sprong naar [focus] licht dat bericht op, met dit labeltje.
    private func load(url pageUrl: String, focus: String?, label: String? = nil) async {
        loading = true
        defer { loading = false }
        do {
            // In een eigen taak: verdwijnt het laadregeltje dat dit startte uit beeld, dan breekt iOS
            // die af; het ophalen moet dan gewoon doorgaan.
            let client = app.client
            // Alvast opgehaald (terwijl je hierheen scrolde)? Dan die; mislukte dat, dan gewoon opnieuw.
            let early = await pagePrefetch.take(pageUrl)?.value
            let p: TopicPage
            if let early { p = early } else { p = try await Task { try await client.topicPage(pageUrl) }.value }
            apply(p)
            markRead(p)
            if let focus {
                placeAt(focus)
                scrollTarget = focus
                if let label, p.posts.contains(where: { $0.id == focus }) { highlight = Highlight(post: focus, label: label) }
            }
            error = nil
        } catch {
            guard !isCancellation(error) else { return }
            if pages.isEmpty { self.error = describe(error) } else { actionError = describe(error) }
        }
    }

    private func load(page: Int, scrollToFirst: Bool) async {
        guard !loading, pages[page] == nil else { return }
        await load(url: ForumParser.pageUrl(baseUrl, page: page, perPage: perPage), focus: nil)
    }

    /// Opnieuw beginnen bij een pagina. [newest]: de laatste pagina (het aantal is dan nog onbekend: eerst pagina 1).
    private func jump(to page: Int, newest: Bool = false) async {
        loading = true
        defer { loading = false }
        stopStayingAtEnd()
        do {
            var target = page
            if newest {
                if pages.isEmpty, let c = await app.client.cachedLastTopicPage(baseUrl) { apply(c, fresh: false) }
                let first = try await app.client.topicPage(baseUrl)
                markRead(first)
                target = first.totalPages
                if target <= 1 { pages = [:]; topId = nil; apply(first); scrollTarget = (order == .oldestFirst ? first.posts.last : first.posts.last)?.id; return }
            }
            let p = try await app.client.topicPage(ForumParser.pageUrl(baseUrl, page: target, perPage: perPage))
            pages = [:]; topId = nil
            apply(p)
            markRead(p)
            // Oud → nieuw: naar het laatste bericht van de pagina; nieuw → oud staat het nieuwste al bovenaan.
            let focus = newest && order == .oldestFirst ? p.posts.last?.id : (order == .oldestFirst ? p.posts.first?.id : p.posts.last?.id)
            scrollTarget = focus
            error = nil
        } catch {
            if pages.isEmpty { self.error = describe(error) } else { actionError = describe(error) }
        }
    }

    /// Verversen: de nieuwste geladen pagina opnieuw ophalen (daar komen nieuwe berichten bij).
    private func refresh() async {
        guard let hi = pages.keys.max() else { await start(); return }
        if let p = try? await app.client.topicPage(ForumParser.pageUrl(baseUrl, page: hi, perPage: perPage)) {
            apply(p)
        }
    }

    private func afterPosting() async {
        if let posted = await app.client.takePosted(baseUrl) {
            // Sluit de pagina aan bij wat er staat, of begin opnieuw bij die pagina.
            let adjacent = pages.isEmpty || pages[posted.page.page] != nil || pages[posted.page.page - 1] != nil || pages[posted.page.page + 1] != nil
            if !adjacent { pages = [:]; topId = nil }
            apply(posted.page)
            // Wacht het bericht op goedkeuring, dan naar het einde (waar het later komt), met de melding van het forum.
            scrollTarget = posted.focusPost ?? (posted.pendingReview != nil ? posted.page.posts.last?.id : nil)
            if let f = posted.focusPost { highlight = Highlight(post: f, label: "Jouw bericht") }
            if let msg = posted.pendingReview { show(Banner(text: msg)) }
        } else {
            await refresh()
        }
    }

    /// Omhoog net zo: de pagina erboven al laden als je binnen 10 berichten van de bovenkant bent,
    /// zodat je niet bovenaan hoeft te wachten.
    private func loadAheadUp(from postId: String) {
        guard let earlier = earlierPage else { return }
        let all = rows
        guard let i = all.firstIndex(where: { $0.post.id == postId }), i < 10 else { return }
        Task { await loadEarlier(earlier) }
    }

    /// Je scrolt (zelf) een stuk omhoog of omlaag. Het forum doet een paar seconden over een pagina: bij vlot
    /// scrollen ben je de laatste 10 berichten voorbij voordat hij binnen is. Daarom de pagina aan die kant alvast
    /// ophalen (nog niet tonen) zodra je binnen 25 berichten van de rand bent, maar alleen als je die kant op
    /// scrolt: bij het openen, bij stil lezen of tijdens een sprong gaat er geen extra verzoek naar het forum.
    private func scrolled(up: Bool) {
        guard !loading, scrollTarget == nil, stayAtEndTask == nil else { return }
        let index = topIndex
        guard index != Int.max else { return }
        if up {
            if let earlier = earlierPage, index < 25 { prefetch(page: earlier) }
        } else if let later = laterPage, rows.count - index <= 28 {
            // Het bericht bovenaan het scherm; daaronder staan er nog een paar in beeld.
            prefetch(page: later)
        }
    }

    /// Een pagina alvast op de achtergrond ophalen; het toevoegen (bij 10 berichten van de rand) pakt hem op.
    private func prefetch(page: Int) {
        guard pages[page] == nil else { return }
        let url = ForumParser.pageUrl(baseUrl, page: page, perPage: perPage)
        guard pagePrefetch.tasks[url] == nil else { return }
        let client = app.client
        pagePrefetch.tasks[url] = Task { try? await client.topicPage(url) }
    }

    /// De pagina erboven opnieuw proberen als je bovenaan bent en er niets anders bezig is.
    private func retryEarlier(gesture: Bool = false) {
        guard let earlier = earlierPage, !pages.isEmpty, !loading, scrollTarget == nil, stayAtEndTask == nil,
              nearTop else { return }
        if gesture { earlierFailed = nil } else if earlierFailed == earlier { return }
        // Even wachten: na een sprong staat de scrollpositie (topId) pas daarna goed.
        Task {
            try? await Task.sleep(nanoseconds: 150_000_000)
            await loadEarlier(earlier)
        }
    }

    /// De pagina boven de getoonde laden (omhoog scrollen), zonder dat wat je leest verspringt.
    private func loadEarlier(_ page: Int) async {
        guard earlierPending != page else { return }
        earlierPending = page
        defer { if earlierPending == page { earlierPending = nil } }
        // Eerst het openen afmaken (springen naar waar je was, of onderaan blijven na "Naar het einde"),
        // anders laadt dit al voordat je iets doet.
        // Afgebroken (bijv. het laadregeltje ging uit beeld)? Dan meteen stoppen: Task.sleep wacht dan niet meer,
        // en dit lusje zou de app tot seconden lang volledig bezighouden.
        while loading || scrollTarget != nil || stayAtEndTask != nil {
            if Task.isCancelled { return }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        // Na een sprong (naar het einde) ben je misschien niet meer bovenaan; dan pas laden als je weer omhoog scrolt.
        guard !Task.isCancelled, nearTop, pages[page] == nil, earlierPage == page else { return }
        await load(page: page, scrollToFirst: false)
        // Mislukt: onthouden, zodat het einde van dit laden niet meteen weer een poging start.
        if pages[page] == nil { earlierFailed = page; return }
        // Het bericht dat bovenaan stond, daar laten staan (bovenaan gescrold: het eerste oude bericht).
        let oldFirst = rows.first { $0.page != page }?.post.id
        // Het bericht dat nu bovenaan staat (het scherm is nog niet bijgewerkt); stond de kop of het laadregeltje
        // bovenaan, dan het eerste bericht van wat er al stond.
        let current = topId.flatMap { id in rows.contains { $0.post.id == id } ? id : nil }
        guard let anchor = current ?? oldFirst else { return }
        // Het verschuiven gebeurt via de scrollview zelf (InsertKeeper): dat laat een veegbeweging doorlopen.
        // Alleen als die er niet is, zelf terugzetten als de plek kwijt is (dat stopt een veegbeweging).
        guard !insertKeeper.canKeep else { return }
        topId = anchor
        let anchorIndex = rows.firstIndex { $0.post.id == anchor } ?? 0
        for delay in [0.0, 0.15] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                let index = topIndex
                let lost = topId == nil || topId == Self.headerId || topId == Self.earlierId
                    || (index != Int.max && index < anchorIndex - 6)
                guard lost else { return }
                var quiet = Transaction()
                quiet.disablesAnimations = true
                withTransaction(quiet) { scrollProxy.proxy?.scrollTo(anchor, anchor: .topLeading) }
                topId = anchor
            }
        }
    }

    /// Zoals in de Android-app: de volgende pagina al laden als je nog 10 berichten van het einde bent,
    /// zodat het scrollen doorloopt in plaats van onderaan op de pagina te wachten.
    private func loadAhead(from postId: String) {
        guard let next = laterPage, !loading else { return }
        let all = rows
        guard let i = all.firstIndex(where: { $0.post.id == postId }), i >= all.count - 10 else { return }
        Task { await load(page: next, scrollToFirst: false) }
    }

    /// Zoals in de Android-app: de foto's van de volgende berichten alvast ophalen (5 berichten via wifi,
    /// 2 via mobiel), zodat ze er meteen zijn. Alleen als foto's automatisch geladen mogen worden.
    private func prefetchImages(after postId: String) {
        let mode = ImageMode(rawValue: imageModeRaw) ?? .always
        let wifi = app.network.onWifi
        guard mode == .always || (mode == .wifiOnly && wifi) else { return }
        let all = rows
        guard let i = all.firstIndex(where: { $0.post.id == postId }) else { return }
        let urls = all.dropFirst(i + 1).prefix(wifi ? 5 : 2).flatMap { Self.imageURLs($0.post) }
            .filter { prefetched.insert($0.0).inserted }
        for (u, points) in urls {
            guard let url = URL(string: u) else { continue }
            // Meteen verkleind uitgepakt, op de maat die PostImage straks vraagt.
            ImagePipeline.shared.prefetch(url, maxPixels: Int((points * displayScale).rounded()))
        }
    }

    /// De adressen die PostImage en AttachmentsView voor dit bericht laden, met de maat waarop.
    private static func imageURLs(_ post: Post) -> [(String, CGFloat)] {
        var out: [(String, CGFloat)] = []
        func collect(_ blocks: [Block]) {
            for b in blocks {
                switch b {
                case .image(let src, _): out.append((src, PostImage.maxPoints(forHeight: 420)))
                case .quote(let q, _), .spoiler(_, let q): collect(q)
                default: break
                }
            }
        }
        collect(post.blocks)
        out += post.attachments.filter(\.isImage).map { ($0.thumb ?? $0.url, PostImage.maxPoints(forHeight: 96)) }
        return out
    }

    /// Het bericht dat bovenaan in beeld staat onthouden, voor "verder waar je was".
    /// Niet tijdens het openen (dan springt de app nog naar zijn plek). Staat de kop bovenaan, dan het eerste bericht.
    /// Opslaan gebeurt pas 0,8 s nadat het scrollen tot rust is gekomen (en bij het verlaten), en alleen als de
    /// plek echt anders is: elke tussenstand opslaan liet het scherm steeds opnieuw opbouwen, en bij een plek
    /// vlak voor het einde (die niet bovenaan kan staan) bleef dat rondgaan tot iOS de app stopte.
    private func scheduleRememberTop() {
        guard scrollTarget == nil, let topId, !rows.isEmpty else { return }
        let row = (topId == Self.headerId || topId == Self.earlierId) ? rows.first : rows.first { $0.post.id == topId }
        guard let row else { return }
        topSaver.schedule(url: baseUrl, post: row.post.id, page: row.page)
    }

    private func saveTop() { topSaver.saveNow() }

    // MARK: - Acties

    private func quote(_ post: Post) {
        guard let r = replyUrl else { return }
        let q = "[quote=\"\(post.author)\" post=\(post.id)]\(post.plainText)[/quote]\n"
        // Schrijfvak al open: het citaat bij de lopende tekst zetten, niet opnieuw beginnen.
        if !composer.addQuote(q) {
            composer.open(.reply(replyUrl: r, title: topicTitle, quote: q)) { _ in Task { await afterPosting() } }
        }
    }

    /// Negeren kan bij iedereen behalve jezelf.
    private func canIgnore(_ post: Post) -> Bool {
        let name = post.author.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return false }
        return IgnoredNames.key(name) != app.status.username.map(IgnoredNames.key)
    }

    private func ignore(_ name: String, _ on: Bool) {
        if on {
            app.ignored.ignore(name)
            show(Banner(text: "\(name) wordt genegeerd", ignored: name))
        } else {
            app.ignored.unignore(name)
        }
    }

    /// Klikt de knop van de site aan. Stuurt de site de onderwerppagina terug, dan komt de nieuwe stand daaruit;
    /// anders (doorverwijzing, tussenpagina) wordt het onderwerp opnieuw geladen, met de echte stand.
    private func toggleFlag(_ actionUrl: String, message: String) async {
        do {
            let new = try await app.client.toggleTopicFlag(actionUrl, pageSession: flagsSession)
            show(Banner(text: message))
            if let new { flags = new } else { await refresh() }
        } catch {
            show(Banner(text: describe(error)))
        }
    }

    private func show(_ b: Banner) {
        banner = b
        bannerTask?.cancel()
        bannerTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled { banner = nil }
        }
    }

    private func delete(_ post: Post) async {
        guard let d = post.deleteUrl else { return }
        do {
            // De verwijderlink hoort bij de pagina waarop het bericht staat, en bij de sessie daarvan.
            let session = pages.values.first { $0.posts.contains { $0.id == post.id } }?.session
            try await app.client.deletePost(d, pageSession: session)
            if let page = pages.first(where: { $0.value.posts.contains { $0.id == post.id } })?.key {
                if let p = try? await app.client.topicPage(ForumParser.pageUrl(baseUrl, page: page, perPage: perPage)) {
                    pages[page] = p
                } else {
                    pages[page]?.posts.removeAll { $0.id == post.id }
                }
            }
        } catch { actionError = describe(error) }
        deleting = nil
    }

    private func open(post: Post, image: String) {
        var urls: [String] = []
        func collect(_ blocks: [Block]) {
            for b in blocks {
                switch b {
                case .image(let src, let link):
                    let ext = ((link ?? "").before("?") as NSString).pathExtension.lowercased()
                    urls.append(link.flatMap { ["jpg", "jpeg", "png", "gif", "webp"].contains(ext) || $0.contains("/attachments/") ? $0 : nil } ?? src)
                case .quote(let q, _), .spoiler(_, let q): collect(q)
                default: break
                }
            }
        }
        collect(post.blocks)
        urls += post.attachments.filter(\.isImage).map(\.url)
        if !urls.contains(image) { urls.insert(image, at: 0) }
        gallery = Gallery(urls: urls, index: urls.firstIndex(of: image) ?? 0)
    }
}

/// Eén bericht.
struct PostView: View {
    let post: Post
    var topicTitle = ""
    let canReply: Bool
    let onImage: (String) -> Void
    let onQuote: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    /// Melden aan de moderators: ingelogd via het forum (als de site de link geeft), als gast per e-mail.
    var onReport: (() -> Void)? = nil
    /// Schrijver wordt genegeerd: bericht ingeklapt, met een knop om het toch te tonen.
    var ignored = false
    /// Schrijver negeren (true) of niet meer (false); nil bij je eigen berichten.
    var onIgnore: ((Bool) -> Void)? = nil
    let shareUrl: String
    /// Hier ben je naartoe gesprongen: de kop licht even op, met dit labeltje ("Hier was je", "Eerste nieuwe", …).
    var highlightLabel: String? = nil
    /// Nieuw sinds je vorige bezoek: blijvend labeltje "Nieuw".
    var isNew = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var glow = 0.0
    @State private var shownLabel: String?
    @State private var labelOpacity = 0.0
    @State private var reveal = false

    var body: some View {
        if ignored && !reveal {
            HStack(spacing: 10) {
                Image(systemName: "eye.slash").foregroundStyle(.tertiary)
                Text("Bericht van \(post.author) verborgen").foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("Tonen") { reveal = true }.buttonStyle(.borderless)
                menu
            }
            .font(.subheadline)
            .padding(.horizontal).padding(.vertical, 10)
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Verwijderd bericht (alleen moderators zien het nog): grijze achtergrond, zoals op de site, met een labeltje.
            if post.deleted {
                Label("Verwijderd bericht, alleen zichtbaar voor moderators", systemImage: "trash")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.red)
            }
            header
            if showsTitle {
                Text(post.title).font(.subheadline.weight(.semibold))
            }
            BlocksView(blocks: post.blocks, onImage: onImage)
            if !post.attachments.isEmpty {
                AttachmentsView(attachments: post.attachments, onImage: onImage)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(post.deleted ? ZfPair(0xE2E2E2, 0x3A3A3C).color(scheme) : Color.clear)
        // Rode streep langs de linkerkant, zodat het niet op een (ook grijs) citaat lijkt.
        .overlay(alignment: .leading) { if post.deleted { Rectangle().fill(.red).frame(width: 4) } }
        .task(id: highlightLabel) { await flash() }
    }

    /// Oplichten: zachte achtergrond in de accentkleur achter de kop, die in anderhalve seconde vervaagt;
    /// het labeltje is 4 seconden te lezen en vervaagt dan. Met "Beperk beweging" zonder animatie.
    private func flash() async {
        guard let label = highlightLabel else { return }
        shownLabel = label
        glow = 1
        labelOpacity = 1
        try? await Task.sleep(nanoseconds: reduceMotion ? 2_000_000_000 : 800_000_000)
        guard !Task.isCancelled else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 1.5)) { glow = 0 }
        try? await Task.sleep(nanoseconds: reduceMotion ? 2_000_000_000 : 3_200_000_000)
        guard !Task.isCancelled else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.5)) { labelOpacity = 0 }
    }

    private var header: some View {
            HStack(alignment: .center, spacing: 10) {
                Avatar(url: post.avatar, size: 40)
                    .overlay(alignment: .bottomTrailing) {
                        if post.online { Circle().fill(.green).frame(width: 10, height: 10).overlay(Circle().stroke(.background, lineWidth: 2)) }
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(post.author).font(.subheadline.weight(.semibold))
                    Text([post.rank, post.dateAgo.isEmpty ? post.date : post.dateAgo].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                // Rechts naast de naam is ruimte, dus de kop wordt niet hoger. Het labeltje bij een sprong vervaagt,
                // maar houdt zijn plek, zodat er bij het verdwijnen niets verspringt.
                if isNew || shownLabel != nil {
                    HStack(spacing: 6) {
                        if let shownLabel { PostTag(text: shownLabel, filled: true).opacity(labelOpacity) }
                        if isNew { PostTag(text: "Nieuw", filled: false) }
                    }
                    .fixedSize()
                }
                menu
            }
            .background {
                if glow > 0 {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(ZfColor.zfBlue.opacity(0.3 * glow))
                        .padding(-8)
                }
            }
    }

    private var menu: some View {
                Menu {
                    if canReply { Button(action: onQuote) { Label("Citeer", systemImage: "quote.bubble") } }
                    Button { copyToClipboard(post.plainText) } label: { Label("Kopieer tekst", systemImage: "doc.on.doc") }
                    // Meteen op het klembord, zonder deelscherm, om te plakken (zoals in de Android-app).
                    if URL(string: shareUrl) != nil {
                        Button { copyToClipboard(shareUrl) } label: { Label("Kopieer link naar dit bericht", systemImage: "link") }
                    }
                    if post.editUrl != nil { Button(action: onEdit) { Label("Bewerk", systemImage: "pencil") } }
                    if post.deleteUrl != nil {
                        Button(role: .destructive, action: onDelete) { Label("Verwijder", systemImage: "trash") }
                    }
                    if onReport != nil || onIgnore != nil {
                        Divider()
                        if let onReport {
                            Button(action: onReport) { Label("Melden aan moderators", systemImage: "flag") }
                        }
                        if let onIgnore {
                            Button { onIgnore(!ignored) } label: {
                                if ignored { Label("\(post.author) niet meer negeren", systemImage: "eye") }
                                else { Label("\(post.author) negeren", systemImage: "eye.slash") }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis").padding(8).contentShape(Rectangle())
                }
                .foregroundStyle(.secondary)
    }

    /// Alleen een eigen titel tonen, niet de titel van het onderwerp (met of zonder "Re:").
    private var showsTitle: Bool {
        var t = post.title.trimmingCharacters(in: .whitespaces)
        for prefix in ["Re:", "RE:", "Antw:"] where t.hasPrefix(prefix) {
            t = String(t.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        return !t.isEmpty && t.caseInsensitiveCompare(topicTitle.trimmingCharacters(in: .whitespaces)) != .orderedSame
    }
}

/// "Wie leest er mee?": de namen in de kleur van hun rol (zoals de legenda op de site), als link
/// naar hun profiel. Een lange lijst eerst op twee regels, met een knop om alles te tonen.
struct ReadersLine: View {
    let readers: [OnlineMember]
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text)
                .font(.caption)
                .lineLimit(expanded ? nil : 2)
            if readers.count > 12 && !expanded {
                Button("Toon alle \(readers.count)") { expanded = true }
                    .font(.caption.weight(.semibold))
            }
        }
    }

    private var text: AttributedString {
        var out = AttributedString("Leest mee: ")
        out.foregroundColor = .secondary
        out.inlinePresentationIntent = .stronglyEmphasized
        for (i, m) in readers.enumerated() {
            if i > 0 {
                var sep = AttributedString(", ")
                sep.foregroundColor = .secondary
                out.append(sep)
            }
            var name = AttributedString(m.name)
            name.foregroundColor = Self.color(m.role)
            if let u = URL(string: m.profileUrl) { name.link = u }
            out.append(name)
        }
        return out
    }

    static func color(_ role: MemberRole) -> Color {
        switch role {
        case .admin: Color(red: 0.83, green: 0.18, blue: 0.18)
        case .globalModerator: Color(red: 0.48, green: 0.12, blue: 0.64)
        case .moderator: Color(red: 0.18, green: 0.49, blue: 0.20)
        case .banned: .secondary
        case .user: .accentColor
        }
    }
}

/// Klein labeltje in de kop van een bericht ("Nieuw", "Hier was je", …), in de accentkleur.
struct PostTag: View {
    let text: String
    let filled: Bool

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .foregroundStyle(filled ? ZfColor.zfOnAccent : ZfColor.zfBlue)
            .background {
                if filled {
                    RoundedRectangle(cornerRadius: 6).fill(ZfColor.zfBlue)
                } else {
                    RoundedRectangle(cornerRadius: 6).stroke(ZfColor.zfBlue, lineWidth: 1)
                }
            }
    }
}

private extension View {
    /// Als je zelf met je vinger scrolt (vanaf iOS 18; daarvoor ziet de app dat niet).
    /// Meldt of de lijst een stuk omlaag gescrold is (meer dan 60 punten), alleen bij een verandering daarvan.
    @ViewBuilder func onAwayFromTopChange(_ action: @escaping (Bool) -> Void) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 60 } action: { _, away in action(away) }
        } else {
            self
        }
    }

    /// Bij elke 150 punten die je zelf scrolt (tijdens slepen of uitlopen, niet bij een sprong van de app): omhoog of niet.
    /// Inhoudshoogte en scrollpositie bij elke verandering (voor InsertKeeper).
    @ViewBuilder func onScrollSpotChange(_ action: @escaping (ScrollSpot) -> Void) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            onScrollGeometryChange(for: ScrollSpot.self) {
                ScrollSpot(height: $0.contentSize.height, offset: $0.contentOffset.y)
            } action: { _, spot in action(spot) }
        } else {
            self
        }
    }

    @ViewBuilder func onUserScrollStep(_ action: @escaping (_ up: Bool) -> Void) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            modifier(UserScrollStep(action: action))
        } else {
            self
        }
    }

    @ViewBuilder func onUserScroll(_ action: @escaping () -> Void) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            onScrollPhaseChange { _, phase in if phase == .interacting { action() } }
        } else {
            self
        }
    }
}

@available(iOS 18.0, macOS 15.0, *)
private struct UserScrollStep: ViewModifier {
    let action: (Bool) -> Void
    /// Gewone klasse: bijhouden of jij scrolt mag het scherm niet opnieuw laten opbouwen.
    private final class State { var byUser = false }
    @SwiftUI.State private var state = State()

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in state.byUser = phase == .interacting || phase == .decelerating }
            .onScrollGeometryChange(for: Int.self) { Int(($0.contentOffset.y / 150).rounded(.down)) } action: { old, new in
                // Een grote sprong is geen veegbeweging maar het opschuiven na het invoegen van een pagina erboven.
                if state.byUser && new != old && abs(new - old) < 20 { action(new < old) }
            }
    }
}

/// Inhoudshoogte en scrollpositie van de lijst.
struct ScrollSpot: Equatable {
    var height: CGFloat
    var offset: CGFloat
}

/// Komt er een pagina boven de lijst bij, dan wordt de lijst 25 berichten hoger. Blijft de scrollpositie gelijk, dan
/// sta je ineens bovenaan de nieuwe pagina (zo ging het op de iPad; SwiftUI houdt de plek niet altijd vast). Dit
/// schuift de scrollpositie dan direct in de scrollview zelf even ver op als de lijst groeide: zo blijft je plek, en
/// loopt een veegbeweging gewoon door, zoals in de Android-app. Hield SwiftUI de plek wel vast, dan gebeurt er niets.
@MainActor
final class InsertKeeper {
    #if os(iOS)
    weak var scrollView: UIScrollView?
    /// Alleen met de scrollview én de scrollmeting (iOS 18); anders zet TopicView de plek zelf terug.
    var canKeep: Bool {
        guard scrollView != nil else { return false }
        if #available(iOS 18.0, *) { return true } else { return false }
    }
    #else
    var canKeep: Bool { false }
    #endif
    private var last = ScrollSpot(height: 0, offset: 0)
    private var before: ScrollSpot?

    /// Er komt zo een pagina boven de lijst bij.
    func arm() { before = last }

    func update(_ spot: ScrollSpot) {
        defer { last = spot }
        guard let b = before else { return }
        let grew = spot.height - b.height
        guard grew > 50 else { return }
        before = nil
        // Is de scrollpositie meegeschoven (door SwiftUI), dan is de plek al goed.
        guard abs(spot.offset - b.offset) < grew / 2 else { return }
        #if os(iOS)
        if let sv = scrollView { sv.contentOffset.y += grew }
        #endif
    }
}

#if os(iOS)
/// Zoekt de UIScrollView waarin de lijst staat (voor InsertKeeper).
private struct ScrollViewFinder: UIViewRepresentable {
    let keeper: InsertKeeper
    func makeUIView(context: Context) -> FinderView { FinderView(keeper: keeper) }
    func updateUIView(_ view: FinderView, context: Context) {}

    final class FinderView: UIView {
        let keeper: InsertKeeper
        init(keeper: InsertKeeper) { self.keeper = keeper; super.init(frame: .zero); isUserInteractionEnabled = false }
        required init?(coder: NSCoder) { fatalError() }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            var v = superview
            while let current = v, !(current is UIScrollView) { v = current.superview }
            if let sv = v as? UIScrollView { keeper.scrollView = sv }
        }
    }
}
#else
private struct ScrollViewFinder: View {
    let keeper: InsertKeeper
    var body: some View { Color.clear }
}
#endif

/// Houdt de ScrollViewReader-proxy vast (gewone klasse: bijwerken laat het scherm niet opnieuw opbouwen).
@MainActor
final class ProxyHolder {
    private(set) var proxy: ScrollViewProxy?
    func set(_ p: ScrollViewProxy) { proxy = p }
}

/// Pagina's die alvast worden opgehaald, op URL, zonder houdbaarheid: het toevoegen haalt ze eruit. Zo wordt een
/// pagina nooit twee keer opgevraagd, ook niet als je eerst een tijd leest voordat je verder scrolt.
@MainActor
final class PagePrefetch {
    var tasks: [String: Task<TopicPage?, Never>] = [:]
    func take(_ url: String) -> Task<TopicPage?, Never>? { tasks.removeValue(forKey: url) }
}

/// Slaat de leesplek op, 0,8 s nadat het scrollen tot rust is gekomen (of meteen bij het verlaten), en alleen als
/// die echt anders is. Elke tussenstand opslaan liet het scherm steeds opnieuw opbouwen; bij een plek vlak voor
/// het einde (die niet bovenaan kan staan) bleef dat rondgaan tot iOS de app stopte.
@MainActor
final class TopSaver {
    private var pending: (url: String, post: String, page: Int)?
    private var task: Task<Void, Never>?
    private var saved: String?

    func schedule(url: String, post: String, page: Int) {
        pending = (url, post, page)
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            if !Task.isCancelled { self?.saveNow() }
        }
    }

    func saveNow() {
        task?.cancel()
        task = nil
        guard let p = pending else { return }
        pending = nil
        guard p.post != saved else { return }
        saved = p.post
        ReadingPositions.set(p.url, post: p.post, page: p.page)
    }
}

/// Een bericht melden aan de moderators: een korte reden (verplicht) en eventueel een toelichting.
/// Gaat via het meldformulier van het forum ("Rapporteren aan moderator").
/// Als gast (geen meldlink) wordt het een e-mail aan de beheerders, met de link naar het bericht.
struct ReportView: View {
    let post: Post
    var link = ""
    var topicTitle = ""
    let onSent: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var reason = ""
    @State private var text = ""
    @State private var sending = false
    @State private var error: String?
    @FocusState private var reasonFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Bijvoorbeeld: beledigend, spam", text: $reason)
                        .focused($reasonFocused)
                        .onChange(of: reason) { _, v in if v.count > 100 { reason = String(v.prefix(100)) } }
                } header: {
                    Text("Reden")
                } footer: {
                    if byMail {
                        Text("Je bent niet ingelogd. Je melding over het bericht van \(post.author) (#\(post.id)) gaat daarom per e-mail naar de beheerders (\(ForumLinks.contactEmail)). Na Verder opent je e-mailapp, met de link naar het bericht erin.")
                    } else {
                        Text("Je melding over het bericht van \(post.author) (#\(post.id)) gaat naar de moderators van het forum.")
                    }
                }
                Section("Toelichting (mag leeg)") {
                    TextField("Toelichting", text: $text, axis: .vertical)
                        .lineLimit(3...10)
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
                Section {
                    Link(destination: ForumLinks.childSafety) {
                        Label("Gaat het om misbruik van kinderen? Lees wat je kunt doen", systemImage: "hand.raised")
                    }
                    .font(.footnote)
                }
            }
            .readingTextSize()
            .navigationTitle("Bericht melden")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuleren") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if sending { ProgressView() } else {
                        Button(byMail ? "Verder" : "Versturen") { Task { await send() } }
                            .disabled(reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .disabled(sending)
            .onAppear { reasonFocused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private var byMail: Bool { post.reportUrl == nil }

    private func send() async {
        guard let url = post.reportUrl else { sendMail(); return }
        sending = true
        error = nil
        do {
            try await app.client.reportPost(url, reason: reason.trimmingCharacters(in: .whitespacesAndNewlines),
                                            text: text.trimmingCharacters(in: .whitespacesAndNewlines))
            dismiss()
            onSent()
        } catch {
            self.error = describe(error)
        }
        sending = false
    }

    private func sendMail() {
        let reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var body = "Ik meld een bericht van \(post.author) (#\(post.id))"
        if !topicTitle.isEmpty { body += " in \"\(topicTitle)\"" }
        body += ".\n\(link)\n\nReden: \(reason)\n"
        if !text.isEmpty { body += "\nToelichting:\n\(text)\n" }
        openURL(ForumLinks.mail(subject: "Melding: bericht van \(post.author)", body: body)) { accepted in
            if accepted { dismiss() }
            else { error = "Er is geen e-mailapp ingesteld. Stuur je melding naar \(ForumLinks.contactEmail), met de link naar het bericht." }
        }
    }
}






