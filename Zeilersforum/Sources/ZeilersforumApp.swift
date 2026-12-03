import SwiftUI
import ZeilersforumKit

@main
struct ZeilersforumApp: App {
    @State private var app = AppModel()
    @AppStorage(Settings.themeModeKey) private var themeRaw = ThemeMode.system.rawValue

    init() {
        // Ruime cache voor foto's en avatars (AsyncImage gebruikt URLSession.shared).
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 400 << 20)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .detectWideScreen()
                .environment(app)
                .tint(.zfBlue)
                .preferredColorScheme((ThemeMode(rawValue: themeRaw) ?? .system).colorScheme)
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
    /// Onderwerpen (id) die je als lid hebt geopend, met wanneer. Het forum telt de berichten daarin dan als
    /// gelezen; de lijsten die al openstaan (Recent, categorie, Mijn) laten hun teller "N nieuw" daarom meteen weg.
    private(set) var readAt: [String: Date] = [:]

    func markRead(_ topicId: String) { readAt[topicId] = Date() }

    init() {
        let client = client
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
}

struct RootView: View {
    @Environment(AppModel.self) private var app
    @State private var tab = Tab.recent

    enum Tab: Hashable { case recent, forum, search, mine, messages }

    var body: some View {
        TabView(selection: $tab) {
            TabStack { RecentView().accountAndSettingsButtons() }
                .tabItem { Label("Recent", systemImage: "clock") }
                .tag(Tab.recent)
            TabStack { ForumIndexView().accountAndSettingsButtons() }
                .tabItem { Label("Forum", systemImage: "list.bullet.rectangle") }
                .tag(Tab.forum)
            TabStack { SearchView().accountAndSettingsButtons() }
                .tabItem { Label("Zoeken", systemImage: "magnifyingglass") }
                .tag(Tab.search)
            TabStack { MineView().accountAndSettingsButtons() }
                .tabItem { Label("Mijn", systemImage: "person") }
                .tag(Tab.mine)
            TabStack { MessagesTab().accountAndSettingsButtons() }
                .tabItem { Label("Berichten", systemImage: "envelope") }
                .badge(app.status.pmUnread ?? 0)
                .tag(Tab.messages)
        }
        .tabBarAtBottom()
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
                    }
                    }
                    .zfBar()
                }
        }
        .readingWidth()
        .restoringSizeClass()
        .environment(\.navigate, { path.append($0) })
        .environment(\.openURL, OpenURLAction { url in
            let s = url.absoluteString
            if ForumParser.isTopicUrl(s) {
                path.append(Route.topic(url: ForumParser.fixUrl(s), title: ""))
                return .handled
            }
            return .systemAction
        })
    }
}

extension Color {
    /// Het blauw van het forum.
    /// Het blauw van het forum; in donkere weergave lichter (AccentColor in Assets.xcassets).
    static let zfBlue = Color("AccentColor")
}

extension EnvironmentValues {
    /// Naar een scherm gaan binnen het huidige tabblad.
    @Entry var navigate: (Route) -> Void = { _ in }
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
