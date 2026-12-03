import SwiftUI
import ZeilersforumKit

/// Tabblad Recent: "Recente discussies" met een instelbare periode.
struct RecentView: View {
    @AppStorage(Settings.recentPeriodKey) private var periodRaw = RecentPeriod.sinceLastVisit.rawValue

    private var period: RecentPeriod { RecentPeriod(rawValue: periodRaw) ?? .sinceLastVisit }

    var body: some View {
        TopicListView(url: ForumClient.recentUrl(sel: period.rawValue),
                      title: "Recent",
                      sectionTitle: period == .sinceLastVisit ? "Recente discussies"
                                                              : "Recente discussies · \(period.label.lowercased())",
                      logoTitle: true)
            .id(period)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker("Periode", selection: $periodRaw) {
                            ForEach(RecentPeriod.allCases) { Text($0.label).tag($0.rawValue) }
                        }
                    } label: {
                        Label("Periode", systemImage: "calendar")
                    }
                }
            }
    }
}

/// Een lijst met onderwerpen (recent, een categorie, mijn onderwerpen), met pagina's die
/// vanzelf bijladen. Eerst de bewaarde versie, dan de nieuwe.
struct TopicListView: View {
    let url: String
    let title: String
    /// Grijs kopje boven de onderwerpen, zoals de tabbladen van de site ("Recente discussies").
    var sectionTitle: String? = nil
    /// Het zeillogo met "ZeilersForum.nl" in de kopbalk (bij Recent, zoals de kop van de site).
    var logoTitle = false
    var isCategory = false
    var needsLogin = false

    @Environment(AppModel.self) private var app
    @State private var topics: [TopicSummary] = []
    @State private var subcategories: [ZeilersforumKit.Category] = []
    @State private var page = 0
    @State private var totalPages = 1
    @State private var perPage = 40
    @State private var createUrl: String?
    @State private var loading = false
    @State private var error: String?
    @State private var compose: ComposeKind?
    @State private var newTopicUrl: String?
    @AppStorage(Settings.hideTopicsKey) private var hideEnabled = false
    /// De laatst verborgen thread, voor "Ongedaan maken".
    @State private var justHidden: TopicSummary?
    @State private var undoTask: Task<Void, Never>?
    /// Wanneer elk onderwerp in de lijst is opgehaald (om "N nieuw" weg te laten als je het daarna las).
    @State private var fetchedAt: [String: Date] = [:]

    /// De onderwerpen zonder de verborgen threads (als verbergen aan staat).
    private var visibleTopics: [TopicSummary] {
        guard hideEnabled, !app.hidden.ids.isEmpty else { return topics }
        return topics.filter { !app.hidden.ids.contains($0.id) }
    }

    var body: some View {
        List {
            if !subcategories.isEmpty {
                SectionLabel(text: "Subcategorieën").zfLabelRow()
                ForEach(subcategories) { c in
                    NavButton(route: Route.category(url: c.url, name: c.name), onPress: { prefetchList(c.url) }, chevronPadding: 12) {
                        CategoryRow(category: c)
                    }
                    .zfRow()
                }
            }
            if let label = isCategory ? "Onderwerpen" : sectionTitle, !topics.isEmpty {
                SectionLabel(text: label).zfLabelRow(first: subcategories.isEmpty)
            }
            ForEach(visibleTopics) { t in
                let shown = withReadCount(t)
                NavButton(route: Route.topic(url: t.url, title: t.title, newCount: shown.newCount, replies: shown.replies),
                          before: { prefetchTopic(shown) }, chevron: false) {
                    TopicRow(topic: shown, showCategory: !isCategory, hideSpace: hideEnabled)
                }
                .overlay(alignment: .topTrailing) {
                    if hideEnabled {
                        // Klein houden: de rij zelf blijft het tikdoel om het onderwerp te openen.
                        Button { hide(t) } label: {
                            Image(systemName: "eye.slash")
                                .font(.subheadline)
                                .foregroundStyle(Color.zfOutline)
                                .frame(width: 32, height: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Thread verbergen")
                        .padding(.top, 4).padding(.trailing, 2)
                    }
                }
                .zfRow(sticky: shown.sticky)
                .swipeActions(edge: .trailing) {
                    if hideEnabled {
                        Button { hide(t) } label: { Label("Verberg", systemImage: "eye.slash") }
                            .tint(.gray)
                    }
                }
                // Zoals in de Android-app: 15 onderwerpen voor het einde al de volgende pagina laden.
                .onAppear { if isNearEnd(t.id, in: visibleTopics.map(\.id), ahead: 15) { Task { await loadMore() } } }
            }
            if loading && !topics.isEmpty {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .zfListBackground()
        .readingTextSize()
        .overlay(alignment: .bottom) {
            if let h = justHidden {
                UndoBanner(text: "Thread verborgen") {
                    app.hidden.show(h.id)
                    justHidden = nil
                }
                .padding(.bottom, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: justHidden?.id)
        .overlay {
            if topics.isEmpty {
                if let error { ErrorView(message: error) { Task { await reload() } } }
                else if loading { ProgressView() }
                else if page > 0 { ContentUnavailableView("Geen onderwerpen", systemImage: "tray") }
            }
        }
        .navigationTitle(logoTitle ? "ZeilersForum.nl" : title)
        .inlineTitle()
        .toolbar {
            if logoTitle { ToolbarItem(placement: .principal) { ForumLogoTitle() } }
        }
        .refreshable { await reload() }
        .task { if page == 0 { await firstLoad() } }
        .toolbar {
            if createUrl != nil && app.status.loggedIn {
                ToolbarItem(placement: .primaryAction) {
                    Button { compose = .newTopic(createUrl: createUrl!, category: title) } label: {
                        Label("Nieuw onderwerp", systemImage: "square.and.pencil")
                    }
                }
            }
        }
        .sheet(item: $compose) { kind in
            ComposeView(kind: kind) { result in newTopicUrl = result }
        }
        .navigationDestination(item: $newTopicUrl) { u in TopicView(url: u, title: "") }
    }

    private func hide(_ t: TopicSummary) {
        withAnimation { app.hidden.hide(t.id, title: t.title) }
        justHidden = t
        undoTask?.cancel()
        undoTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { justHidden = nil }
        }
        // Weinig over na verbergen: alvast de volgende pagina.
        if visibleTopics.count < 15 { Task { await loadMore() } }
    }

    /// Net gelezen onderwerp (na het ophalen van deze lijst): teller "N nieuw" meteen weg, zonder de lijst
    /// opnieuw op te halen.
    private func withReadCount(_ t: TopicSummary) -> TopicSummary {
        guard t.newCount > 0, let read = app.readAt[t.id], read > (fetchedAt[t.id] ?? .distantPast) else { return t }
        var copy = t
        copy.newCount = 0
        return copy
    }

    /// Bij een tik alvast de pagina ophalen die het onderwerp als eerste laat zien (zelfde keuze als TopicView):
    /// bij nieuwe berichten en oud → nieuw die van het eerste nieuwe bericht.
    private func prefetchTopic(_ t: TopicSummary) {
        let client = app.client
        // Weet de app al welke pagina het onderwerp opent, dan precies die (één verzoek, en het vooruit ophalen telt).
        if let plan = TopicView.openPlan(url: t.url, newCount: t.newCount, replies: t.replies) {
            let u = plan.pageUrl
            Task { await client.prefetchTopicPage(u) }
            return
        }
        let oldestFirst = (PostOrder(rawValue: UserDefaults.standard.string(forKey: Settings.postOrderKey) ?? "") ?? .oldestFirst) == .oldestFirst
        if t.newCount > 0 && oldestFirst {
            Task {
                if let target = await client.firstUnread(t.url) { await client.prefetchTopicPage(TopicView.unreadPageUrl(target)) }
            }
        } else {
            Task { await client.prefetchTopicPage(t.url) }
        }
    }

    private func prefetchList(_ u: String) { Task { await app.client.prefetchTopicList(u) } }

    /// [fresh]: net van het forum (niet de bewaarde versie); de tellers kloppen dan voor dat moment.
    private func apply(_ p: TopicsPage, replace: Bool, fresh: Bool = true) {
        let when = fresh ? Date() : .distantPast
        for t in p.topics { fetchedAt[t.id] = when }
        if replace { topics = p.topics } else {
            let known = Set(topics.map(\.id))
            topics += p.topics.filter { !known.contains($0.id) }
        }
        if replace || !p.subcategories.isEmpty { subcategories = p.subcategories }
        page = p.page
        totalPages = p.totalPages
        perPage = p.perPage
        if p.createUrl != nil || replace { createUrl = p.createUrl }
    }

    private func firstLoad() async {
        if !needsLogin, let cached = await app.client.cachedTopicList(url, page: 1) { apply(cached, replace: true, fresh: false) }
        await reload()
    }

    private func reload() async {
        loading = true
        defer { loading = false }
        do {
            apply(try await app.client.topicList(url, page: 1, perPage: perPage, needsLogin: needsLogin), replace: true)
            error = nil
        } catch {
            if topics.isEmpty { self.error = describe(error) }
        }
    }

    private func loadMore() async {
        guard !loading, page < totalPages else { return }
        loading = true
        defer { loading = false }
        if let p = try? await app.client.topicList(url, page: page + 1, perPage: perPage, needsLogin: needsLogin) {
            apply(p, replace: false)
        }
    }
}

/// Een onderwerp als regel in de lijst, zoals op de site en in de Android-app: links groot het aantal reacties,
/// rechts de titel in forumblauw met categorie, aantal keer bekeken en het laatste bericht.
struct TopicRow: View {
    let topic: TopicSummary
    var showCategory = true
    /// Ruimte rechtsboven vrijhouden voor de knop "verbergen" (die erover ligt).
    var hideSpace = false

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            // Zoals de site het toont, ook afgekort ("10.1K"); lange getallen iets kleiner zodat ze passen.
            let replies = topic.repliesText.isEmpty ? String(topic.replies) : topic.repliesText
            VStack(spacing: 0) {
                Text(replies)
                    .font(replies.count > 3 ? .headline : .title2)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(topic.replies == 1 ? "reactie" : "reacties").font(.caption2)
            }
            .foregroundStyle(Color.zfCount)
            .frame(width: 56)
            VStack(alignment: .leading, spacing: 2) {
                // Titel met rechts "N nieuw" en de paperclip op één regel.
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(topic.title)
                        .font(.headline)
                        .foregroundStyle(Color.zfTitle)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if topic.newCount > 0 {
                        Text("\(topic.newCount) nieuw")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.accentColor, in: Capsule())
                            .foregroundStyle(Color.zfRow)
                    }
                    if topic.hasAttachment {
                        Image(systemName: "paperclip").font(.caption).foregroundStyle(Color.zfSecondary)
                            .accessibilityLabel("Bijlage")
                    }
                    if hideSpace { Color.clear.frame(width: 26, height: 1) }
                }
                // Categorie, met rechts klein het aantal keer bekeken.
                let views = topic.viewsText.isEmpty ? (topic.views > 0 ? String(topic.views) : "") : topic.viewsText
                if (showCategory && !topic.category.isEmpty) || !views.isEmpty {
                    HStack(spacing: 8) {
                        Text(showCategory ? topic.category : "")
                            .foregroundStyle(Color.zfSecondary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if !views.isEmpty {
                            Text("\(views) bekeken").foregroundStyle(Color.zfOutline).lineLimit(1)
                        }
                    }
                    .font(.caption)
                }
                Text("Laatste bericht" + (topic.lastPostBy.isEmpty ? "" : " door \(topic.lastPostBy)")
                     + " · " + (topic.lastPostAgo.isEmpty ? topic.lastPostAt : topic.lastPostAgo))
                    .font(.footnote)
                    .foregroundStyle(Color.zfSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 10)
    }
}

extension View {
    /// Een rij in een lijst in de huisstijl: wit (of lichtgeel als vastgezet), tot de rand, met een dunne lijn.
    func zfRow(sticky: Bool = false) -> some View {
        listRowInsets(EdgeInsets())
            .listRowBackground(sticky ? Color.zfSticky : Color.zfRow)
            .listRowSeparatorTint(Color(light: 0xD9DFE5, dark: 0x2B3035))
    }

    /// Een grijs kopje als rij in een lijst; het eerste met weinig ruimte onder de kopbalk (4 punten).
    func zfLabelRow(first: Bool = false) -> some View {
        listRowInsets(EdgeInsets(top: first ? 4 : 8, leading: 0, bottom: 0, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// Tabblad Forum: de secties en categorieën.
struct ForumIndexView: View {
    @Environment(AppModel.self) private var app
    @State private var sections: [ZeilersforumKit.Section] = []
    @State private var error: String?
    @State private var loading = false

    var body: some View {
        List {
            ForEach(Array(sections.enumerated()), id: \.element.id) { i, s in
                SectionLabel(text: s.name).zfLabelRow(first: i == 0)
                ForEach(s.categories) { c in
                    // Al ophalen zodra je de categorie aanraakt, niet pas bij loslaten (scheelt 0,1-0,3 s). Voor een
                    // lijst mag dat: die markeert niets als gelezen. Zoals CategoryCard in de Android-app.
                    NavButton(route: Route.category(url: c.url, name: c.name), onPress: {
                        let u = c.url
                        Task { await app.client.prefetchTopicList(u) }
                    }, chevronPadding: 12) {
                        CategoryRow(category: c)
                    }
                    .zfRow()
                }
            }
        }
        .listStyle(.plain)
        .zfListBackground()
        .readingTextSize()
        .overlay {
            if sections.isEmpty {
                if let error { ErrorView(message: error) { Task { await load() } } }
                else if loading { ProgressView() }
            }
        }
        .navigationTitle("Forum")
        .inlineTitle()
        .refreshable { await load() }
        .task {
            if sections.isEmpty, let c = await app.client.cachedForumIndex() { sections = c }
            await load()
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do { sections = try await app.client.forumIndex(); error = nil }
        catch { if sections.isEmpty { self.error = describe(error) } }
    }
}

struct CategoryRow: View {
    let category: ZeilersforumKit.Category

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(category.name).font(.headline).foregroundStyle(Color.zfTitle)
            if !category.description.isEmpty {
                Text(category.description).font(.subheadline).foregroundStyle(Color.zfText).lineLimit(2)
            }
            if !category.lastTopic.isEmpty {
                Text("Laatst: \(category.lastTopic)" + (category.lastBy.isEmpty ? "" : " — \(category.lastBy)"))
                    .font(.caption).foregroundStyle(Color.zfSecondary).lineLimit(1)
            }
        }
        .padding(.leading, 12).padding(.vertical, 10)
    }
}

/// Melding met een knop om het opnieuw te proberen.
struct ErrorView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Niet gelukt", systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button("Opnieuw proberen", action: retry).buttonStyle(.borderedProminent)
        }
    }
}

/// Foutmelding in gewone woorden.
func describe(_ error: Error) -> String {
    if error is NotLoggedInError { return "Je bent niet ingelogd. Log in met de knop rechtsboven." }
    if let e = error as? URLError {
        switch e.code {
        case .notConnectedToInternet, .networkConnectionLost: return "Geen internetverbinding."
        case .timedOut: return "Het forum reageert niet (time-out)."
        default: return "Het forum is niet bereikbaar."
        }
    }
    return error.localizedDescription
}

/// Melding onderaan met "Ongedaan maken".
struct UndoBanner: View {
    let text: String
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            Text(text).foregroundStyle(.white)
            Button("Ongedaan maken", action: undo).fontWeight(.semibold).foregroundStyle(Color(red: 0.55, green: 0.75, blue: 1))
        }
        .font(.subheadline)
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(Color.black.opacity(0.85), in: Capsule())
        .shadow(radius: 6, y: 2)
    }
}

/// Staat [id] binnen de laatste [ahead] van de lijst? Dan alvast de volgende pagina laden.
func isNearEnd(_ id: String, in ids: [String], ahead: Int) -> Bool {
    guard let i = ids.lastIndex(of: id) else { return false }
    return i >= ids.count - ahead
}

/// Afgebroken (bijvoorbeeld omdat het scherm weg is): geen fout om te melden.
func isCancellation(_ error: Error) -> Bool {
    error is CancellationError || (error as? URLError)?.code == .cancelled
}
