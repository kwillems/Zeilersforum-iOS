import SwiftUI
import ZeilersforumKit

/// Een onderwerp: berichten over meerdere pagina's die bijladen tijdens het scrollen,
/// in de volgorde oud → nieuw of nieuw → oud.
struct TopicView: View {
    let url: String
    let title: String

    @Environment(AppModel.self) private var app
    @AppStorage(Settings.postOrderKey) private var orderRaw = PostOrder.oldestFirst.rawValue
    @AppStorage(Settings.resumeOldestKey) private var resumeOldest = true
    @AppStorage(Settings.resumeNewestKey) private var resumeNewest = false

    @State private var pages: [Int: TopicPage] = [:]
    @State private var topicTitle = ""
    @State private var totalPages = 1
    @State private var perPage = 25
    @State private var replyUrl: String?
    @State private var readers: [OnlineMember]?
    @State private var forumName = ""
    @State private var forumUrl: String?
    @State private var loading = false
    @State private var error: String?
    @State private var scrollTarget: String?
    @State private var compose: ComposeKind?
    @State private var gallery: Gallery?
    @State private var askPage = false
    @State private var pageInput = ""
    @State private var deleting: Post?
    @State private var actionError: String?
    @State private var started = false
    /// Het bericht (of de kop) dat nu bovenaan in beeld staat.
    @State private var topId: String?
    @State private var showLogin = false
    @AppStorage(Settings.imageModeKey) private var imageModeRaw = ImageMode.always.rawValue
    /// Foto's die al vooruit zijn opgehaald.
    @State private var prefetched = Set<String>()
    @Environment(\.displayScale) private var displayScale

    private static let headerId = "kop"
    private static let earlierId = "eerder"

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
                                 onEdit: { if let e = row.post.editUrl { compose = .edit(editUrl: e) } },
                                 onDelete: { deleting = row.post },
                                 shareUrl: "\(ForumParser.pageUrl(baseUrl, page: row.page, perPage: perPage))#\(row.post.id)")
                            .id(row.post.id)
                            .onAppear {
                                remember(row.post, page: row.page)
                                prefetchImages(after: row.post.id)
                                loadAhead(from: row.post.id)
                                loadAheadUp(from: row.post.id)
                            }
                        Divider()
                    }
                    if let p = laterPage {
                        HStack { Spacer(); ProgressView(); Spacer() }
                            .padding()
                            .task(id: p) {
                                // Ruim van tevoren: zodra dit onderaan in beeld komt, de volgende pagina laden.
                                while loading { try? await Task.sleep(nanoseconds: 100_000_000) }
                                await load(page: p, scrollToFirst: false)
                            }
                    } else if !pages.isEmpty {
                        footer
                    }
                }
                .scrollTargetLayout()
                .readingTextSize()
                .readingColumn()
            }
            // Houdt bij welk bericht bovenaan staat, en houdt dat op zijn plek als er erboven berichten bijkomen.
            .scrollPosition(id: $topId, anchor: .topLeading)
            .onChange(of: scrollTarget) {
                guard let t = scrollTarget else { return }
                // Even wachten tot de lijst is opgebouwd.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    // Het eerste bericht: helemaal naar boven, met de categorie en "Leest mee" erboven in beeld
                    // (zoals in de Android-app). Anders verdwijnt die kop onder de titelbalk.
                    if t == rows.first?.post.id {
                        proxy.scrollTo(Self.headerId, anchor: .topLeading)
                    } else {
                        proxy.scrollTo(t, anchor: .topLeading)
                    }
                    scrollTarget = nil
                }
            }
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
        .sheet(item: $compose) { kind in
            ComposeView(kind: kind) { _ in Task { await afterPosting() } }
        }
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
        .safeAreaInset(edge: .bottom) {
            if replyUrl == nil && app.status.username == nil && !pages.isEmpty {
                // Zoals in de Android-app: als gast een knop om in te loggen (daarna staat Reageer er).
                HStack {
                    Spacer()
                    Button { showLogin = true } label: {
                        Label("Inloggen om te reageren", systemImage: "person.crop.circle")
                            .padding(.horizontal, 6).padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                    .background(.regularMaterial, in: Capsule())
                }
                .padding(.horizontal).padding(.bottom, 8)
            } else if replyUrl != nil && app.status.loggedIn {
                HStack {
                    Spacer()
                    Button { compose = .reply(replyUrl: replyUrl!, title: topicTitle, quote: nil) } label: {
                        Label("Reageer", systemImage: "arrowshape.turn.up.left.fill")
                            .padding(.horizontal, 6).padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .shadow(radius: 3, y: 1)
                }
                .padding(.horizontal).padding(.bottom, 8)
            }
        }
    }

    @ViewBuilder private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !forumName.isEmpty, let f = forumUrl {
                NavigationLink(value: Route.category(url: f, name: forumName)) {
                    Label(forumName, systemImage: "folder").font(.subheadline)
                }
            }
            if let readers, !readers.isEmpty {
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

    private func apply(_ p: TopicPage) {
        // De opgemaakte tekst alvast buiten het tekenen berekenen; RichTextView pakt hem daarna zo uit het geheugen.
        let blocks = p.posts.flatMap(\.blocks)
        Task.detached(priority: .userInitiated) { RichText.prepare(blocks) }
        pages[p.page] = p
        if !p.title.isEmpty { topicTitle = p.title }
        totalPages = max(p.totalPages, p.page)
        perPage = p.perPage
        replyUrl = p.replyUrl ?? replyUrl
        if p.readers != nil { readers = p.readers }
        if !p.forumName.isEmpty { forumName = p.forumName; forumUrl = p.forumUrl }
    }

    private var resumeEnabled: Bool { order == .oldestFirst ? resumeOldest : resumeNewest }

    private func start() async {
        error = nil
        if let posted = await app.client.takePosted(url) {
            apply(posted.page); scrollTarget = posted.focusPost; return
        }
        let anchor = url.after("#", fallback: "")
        let hasStart = url.contains("start=")
        if hasStart || !anchor.isEmpty {
            // Een link naar een bepaald bericht of een bepaalde pagina.
            await load(url: url, focus: anchor.isEmpty ? nil : anchor)
        } else if resumeEnabled, let pos = ReadingPositions.get(url) {
            await load(url: ForumParser.pageUrl(baseUrl, page: pos.page, perPage: perPage), focus: pos.post)
        } else if order == .newestFirst {
            await jump(to: 0, newest: true)
        } else {
            if let c = await app.client.cachedTopicPage(baseUrl) { apply(c) }
            await load(url: baseUrl, focus: nil)
        }
    }

    /// Eén pagina ophalen en toevoegen.
    private func load(url pageUrl: String, focus: String?) async {
        loading = true
        defer { loading = false }
        do {
            // In een eigen taak: verdwijnt het laadregeltje dat dit startte uit beeld, dan breekt iOS
            // die af; het ophalen moet dan gewoon doorgaan.
            let client = app.client
            let p = try await Task { try await client.topicPage(pageUrl) }.value
            apply(p)
            if let focus { scrollTarget = focus }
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
        do {
            var target = page
            if newest {
                if pages.isEmpty, let c = await app.client.cachedLastTopicPage(baseUrl) { apply(c) }
                let first = try await app.client.topicPage(baseUrl)
                target = first.totalPages
                if target <= 1 { pages = [:]; apply(first); scrollTarget = (order == .oldestFirst ? first.posts.last : first.posts.last)?.id; return }
            }
            let p = try await app.client.topicPage(ForumParser.pageUrl(baseUrl, page: target, perPage: perPage))
            pages = [:]
            apply(p)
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
            if !adjacent { pages = [:] }
            apply(posted.page)
            scrollTarget = posted.focusPost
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

    /// De pagina boven de getoonde laden (omhoog scrollen), zonder dat wat je leest verspringt.
    private func loadEarlier(_ page: Int) async {
        // Eerst het openen afmaken (springen naar waar je was), anders laadt dit al voordat je iets doet.
        while loading || scrollTarget != nil { try? await Task.sleep(nanoseconds: 100_000_000) }
        guard pages[page] == nil, earlierPage == page else { return }
        await load(page: page, scrollToFirst: false)
        // Het bericht dat bovenaan stond, daar laten staan (bovenaan gescrold: het eerste oude bericht).
        let oldFirst = rows.first { $0.page != page }?.post.id
        let anchor = (topId == nil || topId == Self.headerId || topId == Self.earlierId) ? oldFirst : topId
        if let anchor {
            topId = anchor
            DispatchQueue.main.async { topId = anchor }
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
                case .quote(let q): collect(q)
                default: break
                }
            }
        }
        collect(post.blocks)
        out += post.attachments.filter(\.isImage).map { ($0.thumb ?? $0.url, PostImage.maxPoints(forHeight: 96)) }
        return out
    }

    private func remember(_ post: Post, page: Int) {
        ReadingPositions.set(baseUrl, post: post.id, page: page)
    }

    // MARK: - Acties

    private func quote(_ post: Post) {
        guard let r = replyUrl else { return }
        let q = "[quote=\"\(post.author)\" post=\(post.id)]\(post.plainText)[/quote]\n"
        compose = .reply(replyUrl: r, title: topicTitle, quote: q)
    }

    private func delete(_ post: Post) async {
        guard let d = post.deleteUrl else { return }
        do {
            try await app.client.deletePost(d)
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
                case .quote(let q): collect(q)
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
    let shareUrl: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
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
                Spacer()
                Menu {
                    if canReply { Button(action: onQuote) { Label("Citeer", systemImage: "quote.bubble") } }
                    Button { copyToClipboard(post.plainText) } label: { Label("Kopieer tekst", systemImage: "doc.on.doc") }
                    if let u = URL(string: shareUrl) {
                        ShareLink(item: u) { Label("Deel link naar dit bericht", systemImage: "link") }
                    }
                    if post.editUrl != nil { Button(action: onEdit) { Label("Bewerk", systemImage: "pencil") } }
                    if post.deleteUrl != nil {
                        Button(role: .destructive, action: onDelete) { Label("Verwijder", systemImage: "trash") }
                    }
                } label: {
                    Image(systemName: "ellipsis").padding(8).contentShape(Rectangle())
                }
                .foregroundStyle(.secondary)
            }
            if showsTitle {
                Text(post.title).font(.subheadline.weight(.semibold))
            }
            BlocksView(blocks: post.blocks, onImage: onImage)
            if !post.attachments.isEmpty {
                AttachmentsView(attachments: post.attachments, onImage: onImage)
            }
        }
        .padding()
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
