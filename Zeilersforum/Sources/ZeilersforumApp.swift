import SwiftUI
import ZeilersforumKit

@main
struct ZeilersforumApp: App {
    @State private var app = AppModel()
    @AppStorage(Settings.themeModeKey) private var themeRaw = ThemeMode.system.rawValue
    @AppStorage(Settings.appStyleKey) private var styleRaw = AppStyle.classic.rawValue

    init() {
        // Ruime cache voor foto's en avatars (AsyncImage gebruikt URLSession.shared).
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 400 << 20)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .detectWideScreen()
                .environment(app)
                .tint(ZfColor.zfBlue)
                .environment(\.appStyle, AppStyle(rawValue: styleRaw) ?? .classic)
                .preferredColorScheme((ThemeMode(rawValue: themeRaw) ?? .system).colorScheme)
                .statusBarForStyle(AppStyle(rawValue: styleRaw) ?? .classic)
        }
    }
}

/// Gedeelde toestand: de verbinding met het forum en of je bent ingelogd.
@MainActor @Observable
final class AppModel {
    let client = ForumClient()
    private(set) var status = ForumStatus()
    /// Netwerk: wifi of niet (voor "foto's alleen via wifi").
    let network = NetworkWatcher()
    /// Verborgen threads.
    let hidden = HiddenTopics()
    /// Leden die je negeert.
    let ignored = IgnoredUsers()
    /// Updatemelding: staat er een nieuwere versie in de App Store?
    let storeUpdates = StoreUpdates()
    /// Onderwerpen (id) die je als lid hebt geopend, met wanneer. Het forum telt de berichten daarin dan als
    /// gelezen; de lijsten die al openstaan (Recent, categorie, Mijn) laten hun teller "N nieuw" daarom meteen weg.
    private(set) var readAt: [String: Date] = [:]
    /// Privébericht dat in het geopende bericht is verwijderd: de lijst (MessagesView) neemt het over, met
    /// "Ongedaan maken", net als bij vegen.
    var pmDeleteRequest: PmDeleteRequest?
    /// Gaat omhoog na "Markeer alles als gelezen": Recent en Forum laden dan opnieuw, zonder tellers.
    var markedAllRead = 0
    /// "Markeer als gelezen" bij de tellers van Recent gekozen: vraag om bevestiging (zie markAllReadConfirm).
    var askMarkAllRead = false
    /// Korte melding onderin het scherm (zoals een toast op Android); verdwijnt na een paar seconden.
    var toast: String?
    private var toastTask: Task<Void, Never>?
    func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    func markRead(_ topicId: String) { readAt[topicId] = Date() }

    /// Uitloggen: inlog, cookies en opgeslagen pagina's wissen (ForumClient), en ook de opgeslagen foto's,
    /// waaronder bijlagen uit het Clubhuis (hertoets, R-04).
    func logout() async {
        // Meteen op het toestel uitloggen, daarna ook op het forum (sessie en "onthoud mij" ongeldig).
        // De foto's wist ForumClient zelf via onSessionWipe (ook bij wisselen van account).
        let result = await client.logoutEverywhere()
        // Alleen in de testversie (installeer-op-ipad.sh): laten zien of het forum mee uitlogde.
        if Bundle.main.bundleIdentifier?.hasSuffix(".test") == true { testNotice = "Uitloggen op het forum: \(result)" }
    }

    /// Alleen in de testversie: een korte melding voor wie test (zie [logout]).
    var testNotice: String?

    init() {
        let client = client
        // Sessie voorbij (uitloggen of ander account): opgeslagen foto's weg en lopende foto-verzoeken afbreken.
        Task { await client.setOnSessionWipe {
            ImagePipeline.session.getAllTasks { $0.forEach { $0.cancel() } }
            URLCache.shared.removeAllCachedResponses()
            ImagePipeline.shared.clear()
        } }
        Task { [weak self] in
            for await s in await client.statusUpdates() { self?.status = s }
        }
        // Recent alvast ophalen bij het starten.
        let period = RecentPeriod(rawValue: UserDefaults.standard.integer(forKey: Settings.recentPeriodKey)) ?? .sinceLastVisit
        Task { await client.prefetchTopicList(ForumClient.recentUrl(sel: period.rawValue)) }
    }
}

/// Een scherm om naartoe te gaan binnen een tabblad.
enum Route: Hashable {
    /// [newCount]: aantal nieuwe berichten volgens de lijst waaruit je kwam (dan openen bij het eerste nieuwe).
    /// [replies]: aantal reacties uit de lijst (als bekend), om meteen de goede pagina te kunnen openen.
    case topic(url: String, title: String, newCount: Int = 0, replies: Int? = nil)
    case category(url: String, name: String)
    case topicList(url: String, title: String, needsLogin: Bool)
    case messages
    case pm(id: String, box: PmBox, partner: String)
    case settings
    case hiddenTopics
    case ignoredUsers
}

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.appStyle) private var style
    @State private var tab = Tab.recent

    enum Tab: Hashable { case recent, forum, search, mine, messages }

    /// Alleen in de testversie: de melding na het uitloggen (zie AppModel.testNotice).
    private var testNoticeShown: Binding<Bool> {
        Binding(get: { app.testNotice != nil }, set: { if !$0 { app.testNotice = nil } })
    }

    /// Andere sessie of ander account (wisselen, uitloggen, inloggen): de tabbladen beginnen opnieuw, zonder de
    /// lijsten van het vorige account. Het inlogvenster hangt aan de knoppen eromheen en blijft dus open.
    private var accountKey: String { "\(app.status.session)|\(app.status.username ?? "")" }

    var body: some View {
        TabView(selection: $tab) {
            Group {
            TabStack { RecentView().id(accountKey) }
                .tabItem { Label("Recent", systemImage: "clock") }
                .tag(Tab.recent)
            TabStack { ForumIndexView().id(accountKey) }
                .tabItem { Label("Forum", systemImage: "list.bullet.rectangle") }
                .tag(Tab.forum)
            TabStack { SearchView().id(accountKey).accountAndSettingsButtons() }
                .tabItem { Label("Zoeken", systemImage: "magnifyingglass") }
                .tag(Tab.search)
            TabStack { MineView().id(accountKey).accountAndSettingsButtons() }
                .tabItem { Label("Mijn", systemImage: "person") }
                .tag(Tab.mine)
            TabStack { MessagesTab().id(accountKey) }
                .tabItem { Label("Berichten", systemImage: "envelope") }
                .badge(app.status.pmUnread ?? 0)
                .tag(Tab.messages)
            }
            .environment(\.selectTab, { tab = $0 })
        }
        .overlay(alignment: .bottom) {
            if let t = app.toast {
                Text(t).font(.subheadline).foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(Color.black.opacity(0.85), in: Capsule())
                    .shadow(radius: 6, y: 2)
                    .padding(.bottom, 90)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.2), value: app.toast)
        .alert("Testversie", isPresented: testNoticeShown) {
            Button("OK", role: .cancel) {}
        } message: { Text(app.testNotice ?? "") }
        .tabBarAtBottom()
        .overlay(alignment: .bottom) {
            // Lime: geen gewone tabbladbalk, maar een zwevende donkere pil.
            if style == .lime {
                FloatingNav(selected: $tab, pmUnread: app.status.pmUnread ?? 0)
                    .padding(.bottom, 4)
            }
        }
    }
}

/// Zwevende menubalk van Lime: een donkere pil met pictogrammen; het gekozen tabblad limoengeel met naam.
private struct FloatingNav: View {
    @Binding var selected: RootView.Tab
    let pmUnread: Int
    @Environment(\.colorScheme) private var scheme

    private let tabs: [(RootView.Tab, String, String)] = [
        (.recent, "Recent", "clock"), (.forum, "Forum", "list.bullet.rectangle"), (.search, "Zoeken", "magnifyingglass"),
        (.mine, "Mijn", "person"), (.messages, "Berichten", "envelope"),
    ]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(tabs, id: \.0) { t, label, icon in
                let sel = t == selected
                Button { selected = t } label: {
                    HStack(spacing: 6) {
                        Image(systemName: sel && icon != "magnifyingglass" ? icon + ".fill" : icon)
                            .font(.system(size: 18, weight: .medium))
                            .overlay(alignment: .topTrailing) {
                                if t == .messages && pmUnread > 0 {
                                    Text("\(pmUnread)").font(.caption2.bold()).foregroundStyle(.white)
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(.red, in: Capsule())
                                        .offset(x: 10, y: -8)
                                }
                            }
                        if sel { Text(label).font(.subheadline.weight(.semibold)) }
                    }
                    .foregroundStyle(sel ? Color.onVolt : Color(white: 0x9A / 255))
                    .padding(.horizontal, sel ? 14 : 11)
                    .frame(height: 44)
                    .background(sel ? Color.volt : .clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label)
                .accessibilityAddTraits(sel ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(6)
        .background(Color(white: scheme == .dark ? 0x1C / 255 : 0x11 / 255), in: Capsule())
        .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
        .animation(.easeOut(duration: 0.15), value: selected)
    }
}

/// Een NavigationStack per tabblad. Links naar onderwerpen van het forum (in berichten)
/// openen hier in de app; andere links in de browser.
struct TabStack<Root: View>: View {
    @ViewBuilder var root: () -> Root
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            root()
                .limeTabLogo()
                .limeFloatingNavSpace()
                .zfBar()
                .navigationDestination(for: Route.self) { route in
                    Group {
                    switch route {
                    case .topic(let url, let title, let newCount, let replies): TopicView(url: url, title: title, newCount: newCount, replies: replies)
                    case .category(let url, let name): TopicListView(url: url, title: name, isCategory: true)
                    case .topicList(let url, let title, let needsLogin): TopicListView(url: url, title: title, needsLogin: needsLogin)
                    case .messages: MessagesView()
                    case .pm(let id, let box, let partner): PmView(id: id, box: box, partner: partner)
                    case .settings: SettingsView()
                    case .hiddenTopics: HiddenTopicsView()
                    case .ignoredUsers: IgnoredUsersView()
                    }
                    }
                    .limeFloatingNavSpace()
                    .zfBar()
                }
        }
        .readingWidth()
        .restoringSizeClass()
        .environment(\.navigate, { path.append($0) })
        .environment(\.openURL, OpenURLAction { url in
            let s = url.absoluteString
            // Een forumlink opent alleen als onderwerp om te lezen, zonder andere parameters (hertoets 3).
            if ForumParser.isTopicUrl(s), let link = ForumUrls.readLink(s) {
                path.append(Route.topic(url: link, title: ""))
                return .handled
            }
            // Alleen https, http en mailto openen. Een link in een bericht kan ook tel:, sms:, itms-services:
            // of de eigen link van een andere app zijn; die worden geweigerd (veiligheidsreview, N-01).
            return SafeLinks.isSafe(url) ? .systemAction : .discarded
        })
    }
}

extension EnvironmentValues {
    /// Naar een scherm gaan binnen het huidige tabblad.
    @Entry var navigate: (Route) -> Void = { _ in }
    /// Naar een ander tabblad gaan.
    @Entry var selectTab: (RootView.Tab) -> Void = { _ in }
}

/// Een rij die naar een scherm gaat. Eerst [before] (om alvast te beginnen met ophalen), dan navigeren.
/// Een NavigationLink met een extra tik-gebaar werkt niet: dat gebaar slokt de tik op.
struct NavButton<Label: View>: View {
    let route: Route
    var before: () -> Void = {}
    /// Al bij aanraken (niet pas bij loslaten). In een lijst die scrolt, meldt iOS een aanraking pas als je niet
    /// gaat vegen. Alleen voor wat niets als gelezen markeert (een lijst ophalen mag, een onderwerp niet).
    var onPress: (() -> Void)? = nil
    var chevron = true
    /// Ruimte rechts van het pijltje (in rijen die tot de rand lopen).
    var chevronPadding: CGFloat = 0
    @ViewBuilder let label: () -> Label
    @Environment(\.navigate) private var navigate

    var body: some View {
        Button {
            before()
            navigate(route)
        } label: {
            HStack(spacing: 8) {
                label()
                Spacer(minLength: 0)
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .padding(.trailing, chevronPadding)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressReportingStyle(onPress: onPress))
    }
}

/// Zoals .plain, maar meldt het moment van aanraken.
private struct PressReportingStyle: ButtonStyle {
    let onPress: (() -> Void)?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .onChange(of: configuration.isPressed) { _, pressed in if pressed { onPress?() } }
    }
}
