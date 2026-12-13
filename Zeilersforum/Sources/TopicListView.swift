import SwiftUI
import ZeilersforumKit

/// Tabblad Recent: "Recente discussies" met een instelbare periode.
struct RecentView: View {
    @AppStorage(Settings.recentPeriodKey) private var periodRaw = RecentPeriod.sinceLastVisit.rawValue
    @Environment(\.appStyle) private var style
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    private var period: RecentPeriod { RecentPeriod(rawValue: periodRaw) ?? .sinceLastVisit }

    var body: some View {
        TopicListView(url: ForumClient.recentUrl(sel: period.rawValue),
                      title: "Recent",
                      sectionTitle: period == .sinceLastVisit ? "Recente discussies"
                                                              : "Recente discussies · \(period.label.lowercased())",
                      logoTitle: true, limeHeader: true, showUpdate: true, markAllRead: true)
            // Tandwiel en avatar zo diep mogelijk: dan komen ze als laatste, helemaal rechts (na de knoppen van Recent).
            .accountAndSettingsButtons()
            .id("\(period.rawValue)-\(app.markedAllRead)")
            // Bij openen of terugkomen in de app (hooguit eens per uur) de App Store vragen of er een nieuwere versie is.
            .task { await app.storeUpdates.checkIfDue() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await app.storeUpdates.checkIfDue() } }
            }
            .markAllReadConfirm(isPresented: Binding(get: { app.askMarkAllRead }, set: { app.askMarkAllRead = $0 }))
            .toolbar {
                // Lime: de periode staat in de kop van de lijst zelf.
                if style != .lime { ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker("Periode", selection: $periodRaw) {
                            ForEach(RecentPeriod.allCases) { Text($0.label).tag($0.rawValue) }
                        }
                    } label: {
                        Label("Periode", systemImage: "calendar")
                    }
                } }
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
    /// Lime: bovenaan de begroeting met de blokken (bij Recent) in plaats van het kopje.
    var limeHeader = false
    /// Bovenaan de melding als er een nieuwere versie in de App Store staat (bij Recent).
    var showUpdate = false
    /// Recent: "Markeer als gelezen" naast het kopje, als er iets nieuw is (Lime: in LimeHeader).
    var markAllRead = false

    @Environment(AppModel.self) private var app
    @Environment(\.appStyle) private var style
    @Environment(\.wideScreen) private var wide
    @Environment(\.landscapeScreen) private var landscape
    @State private var listWidth: CGFloat = 0
    /// Telt het verversen, zodat de kop (Lime) zijn eigen lijst ook ververst.
    @State private var reloads = 0
    @State private var topics: [TopicSummary] = []
    @State private var subcategories: [ZeilersforumKit.Category] = []
    @State private var page = 0
    @State private var totalPages = 1
    @State private var perPage = 40
    @State private var createUrl: String?
    /// Knop "Markeer forum als gelezen" van een categorie (van de site).
    @State private var markReadUrl: String?
    /// Sessie waarin markReadUrl is opgehaald (de beveiligingscode hoort daarbij; I1).
    @State private var markReadSession: Int?
    @State private var confirmMarkRead = false
    @State private var markReadError: String?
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

    /// De onderwerpen zonder de verborgen threads (als verbergen aan staat) en zonder de onderwerpen
    /// gestart door leden die je negeert.
    private var visibleTopics: [TopicSummary] {
        var list = topics
        if hideEnabled, !app.hidden.ids.isEmpty { list = list.filter { !app.hidden.ids.contains($0.id) } }
        if !app.ignored.keys.isEmpty { list = list.filter { !app.ignored.contains($0.author) } }
        return list
    }

    var body: some View {
        List {
            if showUpdate && app.storeUpdates.available && !app.storeUpdates.dismissed {
                UpdateBanner().zfCardRow()
            }
            if !subcategories.isEmpty {
                SectionLabel(text: "Subcategorieën").zfLabelRow()
                ForEach(subcategories) { c in
                    NavButton(route: Route.category(url: c.url, name: c.name), onPress: { prefetchList(c.url) }, chevronPadding: 12) {
                        CategoryRow(category: c)
                    }
                    .zfRow()
                }
            }
            if style == .lime && limeHeader {
                LimeHeader(topics: topics.map(withReadCount), reloads: reloads).zfLabelRow(first: true)
            } else if let label = isCategory ? "Onderwerpen" : sectionTitle, !topics.isEmpty {
                HStack {
                    SectionLabel(text: label)
                    Spacer()
                    if markAllRead && app.status.loggedIn && topics.map(withReadCount).contains(where: { $0.newCount > 0 }) {
                        Button("Markeer als gelezen") { app.askMarkAllRead = true }.font(.subheadline)
                    }
                }
                .zfLabelRow(first: subcategories.isEmpty)
            }
            if style == .lime {
                // Lime: tegels in rijen, even hoog per rij, van links naar rechts en dan omlaag (nieuw naar oud).
                let rows = visibleTopics.chunked(tileColumns)
                ForEach(rows, id: \.first!.id) { row in
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(row) { t in tile(t) }
                        ForEach(0..<(tileColumns - row.count), id: \.self) { _ in
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .zfCardRow()
                    .onAppear { if isNearEnd(row.last!.id, in: visibleTopics.map(\.id), ahead: 15) { Task { await loadMore() } } }
                }
            } else {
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
                                .foregroundStyle(ZfColor.zfOutline)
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
            }
            if loading && !topics.isEmpty {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .zfListBackground()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { listWidth = $0 }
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
        .navigationTitle(logoTitle ? (style == .classic ? "ZeilersForum.nl" : "Zeilersforum") : title)
        .inlineTitle()
        .toolbar {
            if logoTitle && style == .classic { LeadingLogoItem { ForumLogoTitle() } }
            // Clean: alleen de naam, links, zoals op Android.
            if logoTitle && style == .clean {
                LeadingLogoItem {
                    Text("Zeilersforum").font(.system(size: 25, weight: .semibold)).foregroundStyle(ZfColor.zfText)
                }
            }
        }
        .refreshable { await reload() }
        .task { if page == 0 { await firstLoad() } }
        .toolbar {
            // Alleen deze categorie als gelezen markeren (als de site de knop geeft, dus ingelogd).
            if isCategory && markReadUrl != nil && app.status.loggedIn {
                ToolbarItem(placement: .primaryAction) {
                    Button { confirmMarkRead = true } label: { Label("Categorie als gelezen markeren", systemImage: "checkmark.circle") }
                }
            }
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
        .alert("\(title) als gelezen markeren?", isPresented: $confirmMarkRead) {
            Button("Annuleer", role: .cancel) {}
            Button("Markeer") {
                guard let u = markReadUrl else { return }
                Task {
                    do {
                        try await app.client.markCategoryRead(u, categoryUrl: url, pageSession: markReadSession)
                        app.showToast("\(title) is als gelezen gemarkeerd")
                        await reload()
                    }
                    catch { markReadError = describe(error) }
                }
            }
        } message: { Text("Alle berichten in deze categorie tellen dan als gelezen, ook op de website. Dit kun je niet ongedaan maken.") }
        .alert("Niet gelukt", isPresented: Binding(get: { markReadError != nil }, set: { if !$0 { markReadError = nil } })) {
            Button("OK") {}
        } message: { Text(markReadError ?? "") }
        .navigationDestination(item: $newTopicUrl) { u in TopicView(url: u, title: "") }
    }

    /// Lime: zoveel tegels naast elkaar als er van minstens 220 punten breed passen in de kolom: op de iPhone 1,
    /// op de iPad rechtop 2 en in de breedte 3 (zoals de Android-app).
    private var tileColumns: Int {
        let content = wide ? min(listWidth - 32, ReadingLayout.columnWidth(landscape: landscape)) : listWidth
        return max(1, Int((content - 2 * zfCardMargin + 8) / 228))
    }

    /// Lime: een onderwerp als tegel, met de knop "verbergen" rechtsonder.
    private func tile(_ t: TopicSummary) -> some View {
        let shown = withReadCount(t)
        return NavButton(route: Route.topic(url: t.url, title: t.title, newCount: shown.newCount, replies: shown.replies),
                         before: { prefetchTopic(shown) }, chevron: false) {
            TopicTile(topic: shown, showCategory: !isCategory, hideSpace: hideEnabled)
        }
        .overlay(alignment: .bottomTrailing) {
            if hideEnabled {
                Button { hide(t) } label: {
                    Image(systemName: "eye.slash")
                        .font(.footnote)
                        .foregroundStyle(ZfColor.zfOutline)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Thread verbergen")
                .padding(.bottom, 4).padding(.trailing, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        if p.markReadUrl != nil || replace { markReadUrl = p.markReadUrl }
        if let s = p.session { markReadSession = s }
    }

    private func firstLoad() async {
        if !needsLogin, let cached = await app.client.cachedTopicList(url, page: 1) { apply(cached, replace: true, fresh: false) }
        await reload()
    }

    private func reload() async {
        reloads += 1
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
    @Environment(\.appStyle) private var style

    var body: some View {
        switch style {
        case .classic: classic
        case .clean, .lime: CleanTopicRow(topic: topic, showCategory: showCategory, hideSpace: hideSpace)
        }
    }

    private var classic: some View {
        HStack(alignment: .top, spacing: 6) {
            // Zoals de site het toont, ook afgekort ("10.1K"); lange getallen iets kleiner zodat ze passen.
            let replies = topic.repliesText.isEmpty ? String(topic.replies) : topic.repliesText
            VStack(spacing: 0) {
                Text(replies)
                    .font(replies.count > 3 ? .headline : .title2)
                    .lineLimit(1).minimumScaleFactor(0.7)
                // Op één regel: met de grotere letter op de iPad iets kleiner, in plaats van "reac-ties".
                Text(topic.replies == 1 ? "reactie" : "reacties").font(.caption2)
                    .lineLimit(1).minimumScaleFactor(0.7)
                // Vastgezet: een speldje onder het aantal reacties, in het gele vak.
                if topic.sticky {
                    Image(systemName: "pin.fill").font(.system(size: 13)).padding(.top, 4)
                        .accessibilityLabel("Vastgezet")
                }
            }
            .foregroundStyle(ZfColor.zfCount)
            .frame(width: 56)
            VStack(alignment: .leading, spacing: 2) {
                // Titel met rechts "N nieuw" en de paperclip op één regel.
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(topic.title)
                        .font(.headline)
                        .foregroundStyle(ZfColor.zfTitle)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if topic.newCount > 0 {
                        Text("\(topic.newCount) nieuw")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(ZfColor.zfBlue, in: Capsule())
                            .foregroundStyle(ZfColor.zfOnAccent)
                    }
                    if topic.hasAttachment {
                        Image(systemName: "paperclip").font(.caption).foregroundStyle(ZfColor.zfSecondary)
                            .accessibilityLabel("Bijlage")
                    }
                    if hideSpace { Color.clear.frame(width: 26, height: 1) }
                }
                // Categorie, met rechts klein het aantal keer bekeken.
                let views = topic.viewsText.isEmpty ? (topic.views > 0 ? String(topic.views) : "") : topic.viewsText
                if (showCategory && !topic.category.isEmpty) || !views.isEmpty {
                    HStack(spacing: 8) {
                        Text(showCategory ? topic.category : "")
                            .foregroundStyle(ZfColor.zfSecondary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if !views.isEmpty {
                            Text("\(views) bekeken").foregroundStyle(ZfColor.zfOutline).lineLimit(1)
                        }
                    }
                    .font(.caption)
                }
                Text("Laatste bericht" + (topic.lastPostBy.isEmpty ? "" : " door \(topic.lastPostBy)")
                     + " · " + (topic.lastPostAgo.isEmpty ? topic.lastPostAt : topic.lastPostAgo))
                    .font(.footnote)
                    .foregroundStyle(ZfColor.zfSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 10)
    }
}

/// Lime: een onderwerp als tegel. Met nieuwe berichten zachtgeel met een groot "+N", anders wit met een dun randje.
/// In een rij worden alle tegels even hoog.
struct TopicTile: View {
    let topic: TopicSummary
    var showCategory = true
    var hideSpace = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let fresh = topic.newCount > 0
        let fg: AnyShapeStyle = fresh ? AnyShapeStyle(ZfPair(0x2C3410, 0xE6F7A0).color(scheme)) : AnyShapeStyle(ZfColor.zfText)
        let sub: AnyShapeStyle = fresh ? AnyShapeStyle(ZfPair(0x2C3410, 0xE6F7A0).color(scheme).opacity(0.75)) : AnyShapeStyle(ZfColor.zfSecondary)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(showCategory ? topic.category : "")
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(shortAgo(topic.lastPostAgo.isEmpty ? topic.lastPostAt : topic.lastPostAgo))
                    .padding(.trailing, 6)
                if topic.sticky { StickyBadge() }
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(sub)
            if fresh {
                Text("+\(topic.newCount)")
                    .font(.system(size: 28, weight: .medium))
                    .tracking(-1.5)
                    .foregroundStyle(fg)
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
            Text(topic.title)
                .font(.system(size: 15, weight: .semibold))
                .tracking(-0.2)
                .foregroundStyle(fg)
                .lineLimit(4)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8).padding(.trailing, 6)
            HStack(spacing: 3) {
                Image(systemName: "bubble.left").font(.system(size: 10))
                Text(topic.repliesText.isEmpty ? String(topic.replies) : topic.repliesText)
                    .padding(.trailing, 7)
                if topic.hasAttachment {
                    Image(systemName: "paperclip").font(.system(size: 11)).accessibilityLabel("Bijlage")
                }
                Spacer(minLength: 0)
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(sub)
            .frame(height: 28)
            .padding(.top, 4)
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.top, 12).padding(.bottom, 8)
        .frame(maxWidth: .infinity, minHeight: 112, maxHeight: .infinity, alignment: .topLeading)
        .background(fresh ? AnyShapeStyle(ZfPair(0xEEF5C6, 0x262C12).color(scheme)) : AnyShapeStyle(ZfColor.zfRow),
                    in: RoundedRectangle(cornerRadius: 22))
        .overlay {
            if !fresh { RoundedRectangle(cornerRadius: 22).stroke(ZfColor.zfSeparator, lineWidth: 0.5) }
        }
        .contentShape(RoundedRectangle(cornerRadius: 22))
        .accessibilityElement(children: .combine)
    }
}

/// Korte tijd voor een tegel: "23 minuten geleden" → "23 min", "1 uur 29 minuten geleden" → "1 u".
func shortAgo(_ ago: String) -> String {
    let parts = ago.trimmingCharacters(in: .whitespaces).split(separator: " ")
    guard parts.count >= 2, Int(parts[0]) != nil else { return ago }
    let unit = parts[1]
    let u: String
    if unit.hasPrefix("minu") { u = "min" }
    else if unit.hasPrefix("uur") || unit.hasPrefix("uren") { u = "u" }
    else if unit.hasPrefix("dag") { u = "d" }
    else if unit.hasPrefix("wee") { u = "w" }
    else if unit.hasPrefix("maand") { u = "mnd" }
    else if unit.hasPrefix("jaar") || unit.hasPrefix("jaren") { u = "j" }
    else if unit.hasPrefix("sec") { u = "s" }
    else { return ago }
    return "\(parts[0]) \(u)"
}

extension Array {
    /// In stukken van [size] (de laatste kan korter zijn).
    func chunked(_ size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: Swift.max(1, size)).map { Array(self[$0..<Swift.min($0 + Swift.max(1, size), count)]) }
    }
}

/// Stijl Clean (zoals de Android-app tot en met 3.0.16): bovenaan de categorie in het accent met rechts "N nieuw",
/// paperclip en het aantal reacties; daaronder de titel, en het laatste bericht met rechts het aantal keer bekeken.
struct CleanTopicRow: View {
    let topic: TopicSummary
    var showCategory = true
    var hideSpace = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(showCategory ? topic.category : "")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ZfColor.zfBlue)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if topic.newCount > 0 {
                    Text("\(topic.newCount) nieuw")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(ZfColor.zfBlue, in: Capsule())
                        .foregroundStyle(ZfColor.zfOnAccent)
                }
                if topic.hasAttachment {
                    Image(systemName: "paperclip").font(.caption).foregroundStyle(ZfColor.zfSecondary)
                        .accessibilityLabel("Bijlage")
                }
                // Vastgezet: een labeltje met een speldje in het accent, naast dat met het aantal reacties.
                if topic.sticky {
                    Image(systemName: "pin.fill").font(.system(size: 10))
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(ZfColor.zfChip, in: Capsule())
                        .foregroundStyle(ZfColor.zfBlue)
                        .accessibilityLabel("Vastgezet")
                }
                HStack(spacing: 3) {
                    Image(systemName: "bubble.left").font(.system(size: 10))
                    Text(topic.repliesText.isEmpty ? String(topic.replies) : topic.repliesText)
                }
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(ZfColor.zfChip, in: Capsule())
                .foregroundStyle(ZfColor.zfOnChip)
                .accessibilityLabel("\(topic.replies) reacties")
                if hideSpace { Color.clear.frame(width: 26, height: 1) }
            }
            Text(topic.title)
                .font(.headline.weight(.regular))
                .foregroundStyle(ZfColor.zfText)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            let views = topic.viewsText.isEmpty ? (topic.views > 0 ? String(topic.views) : "") : topic.viewsText
            HStack(spacing: 8) {
                Text("Laatste bericht" + (topic.lastPostBy.isEmpty ? "" : " door \(topic.lastPostBy)")
                     + " · " + (topic.lastPostAgo.isEmpty ? topic.lastPostAt : topic.lastPostAgo))
                    .foregroundStyle(ZfColor.zfSecondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !views.isEmpty {
                    Text("\(views) bekeken").foregroundStyle(ZfColor.zfOutline).lineLimit(1)
                }
            }
            .font(.footnote)
            .padding(.top, 2)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

extension View {
    /// Een rij in een lijst in de gekozen stijl. Classic: wit (of lichtgeel als vastgezet), tot de rand, met een
    /// dunne lijn. Clean en Lime: een losse kaart.
    func zfRow(sticky: Bool = false) -> some View { modifier(ZfRow(sticky: sticky)) }

    /// Een kopje als rij in een lijst; het eerste met weinig ruimte onder de kopbalk (4 punten).
    func zfLabelRow(first: Bool = false) -> some View { modifier(ZfLabelRow(first: first)) }
}

/// Ruimte links en rechts van losse kaarten (Clean en Lime), zoals in de Android-app.
let zfCardMargin: CGFloat = 12

private struct ZfRow: ViewModifier {
    let sticky: Bool
    @Environment(\.appStyle) private var style
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        switch style {
        case .classic:
            content
                .listRowInsets(EdgeInsets())
                .listRowBackground(Rectangle().fill(sticky ? ZfColor.zfSticky : ZfColor.zfRow))
                .listRowSeparatorTint(ZfColor.color(.separator, style, scheme))
        case .clean:
            content
                .background(ZfColor.zfRow, in: RoundedRectangle(cornerRadius: 12))
                .shadow(color: .black.opacity(scheme == .dark ? 0.4 : 0.12), radius: 1.5, y: 1)
                .zfCardRow()
        case .lime:
            content
                .background(ZfColor.zfRow, in: RoundedRectangle(cornerRadius: 24))
                .overlay(RoundedRectangle(cornerRadius: 24).stroke(ZfColor.zfSeparator, lineWidth: 0.5))
                .zfCardRow()
        }
    }
}

private struct ZfLabelRow: ViewModifier {
    let first: Bool
    @Environment(\.appStyle) private var style

    func body(content: Content) -> some View {
        let side = style == .classic ? 0 : zfCardMargin
        content
            .listRowInsets(EdgeInsets(top: first ? 4 : (style == .classic ? 8 : 12), leading: side, bottom: 0, trailing: side))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

extension View {
    /// Een losse kaart als rij: 4 punten boven en onder (samen 8 tussen kaarten), zonder lijn of achtergrond.
    func zfCardRow() -> some View {
        listRowInsets(EdgeInsets(top: 4, leading: zfCardMargin, bottom: 4, trailing: zfCardMargin))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// Tabblad Forum: de secties en categorieën.
struct ForumIndexView: View {
    @Environment(AppModel.self) private var app
    @State private var askMarkRead = false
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
        // Tandwiel en avatar zo diep mogelijk: dan komen ze als laatste, helemaal rechts (na het vinkje).
        .accountAndSettingsButtons()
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
        .toolbar {
            // Eén tik naar de bevestiging.
            if app.status.loggedIn { ToolbarItem(placement: .primaryAction) {
                Button { askMarkRead = true } label: { Label("Alles als gelezen markeren", systemImage: "checkmark.circle") }
            } }
        }
        .markAllReadConfirm(isPresented: $askMarkRead)
        .onChange(of: app.markedAllRead) { Task { await load() } }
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
            Text(category.name).font(.headline).foregroundStyle(ZfColor.zfTitle)
            if !category.description.isEmpty {
                Text(category.description).font(.subheadline).foregroundStyle(ZfColor.zfText).lineLimit(2)
            }
            if !category.lastTopic.isEmpty {
                Text("Laatst: \(category.lastTopic)" + (category.lastBy.isEmpty ? "" : " — \(category.lastBy)"))
                    .font(.caption).foregroundStyle(ZfColor.zfSecondary).lineLimit(1)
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

/// Lime: een vastgezet onderwerp krijgt rechtsboven een limoengeel speldje op een zwart rondje (in het donker
/// andersom), net als het logo. Het valt op op een witte en op een gele tegel.
struct StickyBadge: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        Circle().fill(dark ? Color.volt : Color.onVolt)
            .frame(width: 22, height: 22)
            .overlay(Image(systemName: "pin.fill").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(dark ? Color.onVolt : Color.volt))
            .accessibilityElement()
            .accessibilityLabel("Vastgezet")
    }
}

/// "Markeer alles als gelezen" (Recent en Forum): bevestigen, versturen, melding tonen. Op de site niet terug te draaien.
private struct MarkAllReadConfirm: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(AppModel.self) private var app
    @State private var error: String?

    func body(content: Content) -> some View {
        content
            .alert("Alles als gelezen markeren?", isPresented: $isPresented) {
                Button("Annuleer", role: .cancel) {}
                Button("Markeer") {
                    Task {
                        do {
                            try await app.client.markAllRead()
                            app.markedAllRead += 1
                            app.showToast("Alles is als gelezen gemarkeerd")
                        } catch { self.error = describe(error) }
                    }
                }
            } message: { Text("Alle berichten op het forum tellen dan als gelezen, ook op de website. Dit kun je niet ongedaan maken.") }
            .alert("Niet gelukt", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") {}
            } message: { Text(error ?? "") }
    }
}

extension View {
    func markAllReadConfirm(isPresented: Binding<Bool>) -> some View { modifier(MarkAllReadConfirm(isPresented: isPresented)) }
}
