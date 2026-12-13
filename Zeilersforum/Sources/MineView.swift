import SwiftUI
#if os(iOS)
import UIKit
#endif
import ZeilersforumKit

/// Tabblad Mijn: onderwerpen waaraan je hebt meegedaan of die je zelf bent gestart.
struct MineView: View {
    @Environment(AppModel.self) private var app
    /// 0 Meegedaan, 1 Zelf gestart, 2 Favorieten, 3 Abonnementen.
    @State private var mode = 0
    private static let urls = [ForumClient.myPostedUrl, ForumClient.myStartedUrl,
                               ForumClient.myFavoritesUrl, ForumClient.mySubscriptionsUrl]

    var body: some View {
        Group {
            if app.status.username == nil {
                LoginPrompt(text: "Log in om de onderwerpen te zien waaraan je hebt meegedaan of die je zelf bent gestart.")
            } else {
                TopicListView(url: Self.urls[mode], title: "Mijn", needsLogin: true)
                    .id(mode)
                    .safeAreaInset(edge: .top) {
                        Picker("Onderwerpen", selection: $mode) {
                            Text("Meegedaan").tag(0)
                            Text("Zelf gestart").tag(1)
                            Text("Favorieten").tag(2)
                            Text("Abonnementen").tag(3)
                        }
                        .pickerStyle(.segmented)
                        .readingColumn()
                        .padding(.horizontal).padding(.vertical, 6)
                        .background(.bar)
                    }
            }
        }
        .navigationTitle("Mijn")
    }
}

/// Uitleg met een knop om in te loggen (voor tabbladen die alleen voor leden zijn).
struct LoginPrompt: View {
    let text: String
    @State private var showLogin = false

    var body: some View {
        ContentUnavailableView {
            Label("Niet ingelogd", systemImage: "person.crop.circle.badge.questionmark")
        } description: {
            Text(text)
        } actions: {
            Button("Inloggen") { showLogin = true }.buttonStyle(.borderedProminent)
        }
        .readingTextSize()
        .sheet(isPresented: $showLogin) { LoginView() }
    }
}

/// Rechtsboven op elk tabblad, zoals in de Android-app: je avatar (inloggen of je account)
/// en een tandwiel voor de instellingen.
struct AccountAndSettingsButtons: ViewModifier {
    /// false: niets tonen (bijvoorbeeld als het scherm niet als tabblad is geopend).
    var on = true
    @Environment(AppModel.self) private var app
    @State private var showLogin = false
    @State private var showSettings = false
    @State private var confirmLogout = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                // Tandwiel en dan de avatar helemaal rechts (zoals in de meeste apps); knoppen van het scherm links ervan.
                if on { ToolbarItem(placement: .primaryAction) {
                    // Oranje stipje zolang er een nieuwere versie in de App Store staat (ook na "Later").
                    Button { showSettings = true } label: {
                        if app.storeUpdates.available {
                            // Eén geheel (ZStack): een losse overlay op een Label tekent de werkbalk niet.
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: "gearshape")
                                Circle().fill(UpdateBanner.orange)
                                    .frame(width: 9, height: 9)
                                    .offset(x: 3, y: -2)
                            }
                        } else {
                            Label("Instellingen", systemImage: "gearshape")
                        }
                    }
                    .accessibilityLabel(app.storeUpdates.available ? "Instellingen, er is een nieuwe versie" : "Instellingen")
                } }
                if on { ToolbarItem(placement: .primaryAction) { account } }
            }
            .sheet(isPresented: $showLogin) { LoginView() }
            .sheet(isPresented: $showSettings) { SettingsSheet() }
            .confirmationDialog("Uitloggen?", isPresented: $confirmLogout, titleVisibility: .visible) {
                Button("Uitloggen", role: .destructive) { Task { await app.logout() } }
            } message: { Text("Je gebruikersnaam en wachtwoord worden van dit toestel gewist.") }
            .task { await app.client.ensureAvatar() }
    }

    @ViewBuilder private var account: some View {
        if let user = app.status.username {
            Menu {
                Section("Ingelogd als \(user)") {
                    Button("Uitloggen", role: .destructive) { confirmLogout = true }
                }
            } label: {
                Avatar(url: app.status.avatar, size: 28)
                    .overlay(Circle().stroke(ZfColor.zfBlue, lineWidth: 1.5))
                    .accessibilityLabel("Account (\(user))")
            }
        } else {
            Button { showLogin = true } label: { Label("Inloggen", systemImage: "person.crop.circle") }
        }
    }
}

extension View {
    func accountAndSettingsButtons(_ on: Bool = true) -> some View { modifier(AccountAndSettingsButtons(on: on)) }
}

/// De instellingen als los venster (via het tandwiel).
struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsView()
                .readingWidth()
                .navigationDestination(for: Route.self) { route in
                    if case .hiddenTopics = route { HiddenTopicsView() }
                    if case .ignoredUsers = route { IgnoredUsersView() }
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Klaar") { dismiss() } }
                }
        }
    }
}

struct LoginView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @FocusState private var focus: Field?

    enum Field { case user, password }

    /// Akkoord met de regels (richtlijn 1.2 van Apple: geen ruimte voor ongepaste inhoud), met links naar de pagina's.
    private static let agreement: AttributedString = {
        let md = "Door in te loggen ga je akkoord met de [forumregels\u{00A0}↗](\(ForumLinks.rules.absoluteString)) "
            + "en de [normen voor kindveiligheid\u{00A0}↗](\(ForumLinks.childSafety.absoluteString)). "
            + "Beledigingen, intimidatie, porno en misbruik van kinderen worden niet getolereerd: zulke berichten worden "
            + "verwijderd, en het account kan worden geblokkeerd. Het forum richt zich op zeilers van 18 jaar en ouder."
        return (try? AttributedString(markdown: md)) ?? AttributedString(md)
    }()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Gebruikersnaam", text: $username)
                        .plainInput()
                        .textContentType(.username)
                        .focused($focus, equals: .user)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                    SecureField("Wachtwoord", text: $password)
                        .textContentType(.password)
                        .focused($focus, equals: .password)
                        .submitLabel(.go)
                        .onSubmit { Task { await login() } }
                } footer: {
                    Text("Je gegevens worden alleen op dit toestel bewaard (in de sleutelhanger), zodat de app automatisch opnieuw kan inloggen.")
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
                Section {
                    Text(Self.agreement)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Link("Nog geen account? Registreer op zeilersforum.nl\u{00A0}↗",
                         destination: URL(string: "https://zeilersforum.nl/index.php/cb-registration")!)
                        .font(.footnote)
                }
            }
            .readingTextSize()
            .readingWidth()
            .navigationTitle("Inloggen")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuleer") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else {
                        Button("Log in") { Task { await login() } }
                            .disabled(username.trimmed.isEmpty || password.isEmpty)
                    }
                }
            }
            .onAppear { focus = .user }
        }
    }

    private func login() async {
        guard !username.trimmed.isEmpty, !password.isEmpty else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await app.client.login(username: username, password: password)
            dismiss()
        } catch { self.error = describe(error) }
    }
}

struct SettingsView: View {
    @AppStorage(Settings.postOrderKey) private var orderRaw = PostOrder.oldestFirst.rawValue
    @AppStorage(Settings.imageModeKey) private var imageRaw = ImageMode.always.rawValue
    @AppStorage(Settings.resumeOldestKey) private var resumeOldest = true
    @AppStorage(Settings.resumeNewestKey) private var resumeNewest = false
    @AppStorage(Settings.hideTopicsKey) private var hideTopics = false
    @AppStorage(Settings.editorToolbarTopKey) private var toolbarTop = false
    @AppStorage(Settings.recentPeriodKey) private var periodRaw = RecentPeriod.sinceLastVisit.rawValue
    @AppStorage(Settings.themeModeKey) private var themeRaw = ThemeMode.system.rawValue
    @AppStorage(Settings.appStyleKey) private var styleRaw = AppStyle.classic.rawValue
    @Environment(AppModel.self) private var app
    /// Ruimte die de cache inneemt (bytes); nil = nog aan het tellen.
    @State private var cacheSize: Int?
    @State private var clearing = false
    @State private var cleared = false

    private var period: RecentPeriod { RecentPeriod(rawValue: periodRaw) ?? .sinceLastVisit }

    @State private var showLogin = false
    @State private var confirmLogout = false
    @State private var chooseIcon = false
    @State private var confirmDelete = false
    @Environment(\.openURL) private var openURL

    private var style: AppStyle { AppStyle(rawValue: styleRaw) ?? .classic }
    private var order: PostOrder { PostOrder(rawValue: orderRaw) ?? .oldestFirst }
    private var imageMode: ImageMode { ImageMode(rawValue: imageRaw) ?? .always }

    // Vier groepen, elk met een kop met pictogram en een eigen kaart, zoals SettingsScreen in de Android-app.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SettingsGroup(title: "Uiterlijk", icon: "paintpalette") {
                    SettingLabel("Stijl")
                    HStack(spacing: 8) {
                        ForEach(AppStyle.allCases) { st in
                            StyleCard(style: st, selected: st == style) { styleRaw = st.rawValue }
                        }
                    }
                    .padding(.horizontal, 16)
                    SettingHint(style.summary)

                    SettingLabel("Licht of donker")
                    Picker("Licht of donker", selection: $themeRaw) {
                        Text("Systeem").tag(ThemeMode.system.rawValue)
                        Text("Licht").tag(ThemeMode.light.rawValue)
                        Text("Donker").tag(ThemeMode.dark.rawValue)
                    }
                    .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 16)
                    SettingHint("Geldt voor elke stijl")

                    SettingRow(title: "App-icoon", subtitle: "Twaalf varianten met de twee zeilen", systemImage: "app.badge") { chooseIcon = true }
                }

                SettingsGroup(title: "Lezen", icon: "book") {
                    Menu {
                        Picker("Recente discussies", selection: $periodRaw) {
                            ForEach(RecentPeriod.allCases) { Text($0.label).tag($0.rawValue) }
                        }
                    } label: {
                        SettingRowLabel(title: "Recente discussies",
                                        subtitle: period == .sinceLastVisit ? "Sinds je laatste bezoek (standaard op de site)"
                                            : period == .all ? "Alle discussies, ook heel oude"
                                            : "Van de afgelopen \(period.label.lowercased())",
                                        trailing: "chevron.up.chevron.down")
                    }
                    .buttonStyle(.plain)

                    SettingLabel("Berichten sorteren")
                    Picker("Berichten sorteren", selection: $orderRaw) {
                        Text("Oud → nieuw").tag(PostOrder.oldestFirst.rawValue)
                        Text("Nieuw → oud").tag(PostOrder.newestFirst.rawValue)
                    }
                    .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 16)
                    SettingHint(order == .newestFirst ? "Het nieuwste bericht van een onderwerp staat bovenaan"
                                : "Het eerste bericht van een onderwerp staat bovenaan, het nieuwste onderaan")

                    SettingLabel("Verder waar je was gebleven", top: 16)
                    SettingHint("Een onderwerp opent bij je laatste plek in plaats van bij het begin.", bottom: 2)
                    CheckRow(title: "Bij oud → nieuw", isOn: $resumeOldest)
                    if resumeOldest {
                        CheckHint("Met nieuwe berichten sinds je vorige bezoek opent het bij wat het eerst komt: je laatste plek of het eerste nieuwe bericht.")
                    }
                    CheckRow(title: "Bij nieuw → oud", isOn: $resumeNewest)
                    if resumeNewest {
                        CheckHint("Nieuwe berichten sinds je vorige bezoek staan dan boven je leesplek.")
                    }

                    SettingLabel("Foto's in berichten", top: 12)
                    Picker("Foto's in berichten", selection: $imageRaw) {
                        Text("Altijd").tag(ImageMode.always.rawValue)
                        Text("Alleen wifi").tag(ImageMode.wifiOnly.rawValue)
                        Text("Na tikken").tag(ImageMode.onTap.rawValue)
                    }
                    .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 16)
                    SettingHint(imageMode == .always ? "Foto's verschijnen meteen in het bericht"
                                : imageMode == .wifiOnly ? "Op mobiele data verschijnt een knop \"Foto bekijken\""
                                : "Foto's pas laden als je erop tikt; bespaart data")

                    // Threads verbergen: een eigen vak, zodat duidelijk is wat het doet.
                    VStack(alignment: .leading, spacing: 0) {
                        Toggle(isOn: $hideTopics) {
                            HStack(alignment: .top, spacing: 14) {
                                Image(systemName: "eye.slash").foregroundStyle(ZfColor.zfSecondary).frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Threads verbergen").foregroundStyle(ZfColor.zfText)
                                    Text("Zet een doorgestreept oogje bij elk onderwerp. Tik erop en de thread verdwijnt uit Recent, Forum en Mijn onderwerpen.")
                                        .font(.footnote).foregroundStyle(ZfColor.zfSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(14)
                        if !app.hidden.items.isEmpty {
                            NavigationLink(value: Route.hiddenTopics) {
                                SettingRowLabel(title: "Verborgen threads (\(app.hidden.items.count))", subtitle: "Bekijken of weer tonen",
                                                trailing: "chevron.right", indent: 38)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .background(ZfColor.zfChip.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
                    .padding(.horizontal, 12).padding(.vertical, 8)

                    // Genegeerde leden: alleen te openen als er iemand op de lijst staat.
                    let ignoredCount = app.ignored.items.count
                    if ignoredCount > 0 {
                        NavigationLink(value: Route.ignoredUsers) {
                            SettingRowLabel(title: "Genegeerde leden (\(ignoredCount))",
                                            subtitle: "Tik om te zien wie je negeert, of iemand weer te tonen",
                                            systemImage: "person.slash")
                        }
                        .buttonStyle(.plain)
                    } else {
                        SettingRowLabel(title: "Genegeerde leden",
                                        subtitle: "Negeer iemand met de drie puntjes (⋯) rechtsboven een bericht van die persoon, en dan “… negeren”. Hun berichten worden ingeklapt, hun onderwerpen en privéberichten verborgen.",
                                        systemImage: "person.slash", trailing: nil)
                    }
                }

                SettingsGroup(title: "Schrijven", icon: "pencil") {
                    SettingLabel("Opmaakbalk")
                    Picker("Opmaakbalk", selection: $toolbarTop) {
                        Text("Onderaan").tag(false)
                        Text("Bovenaan").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 16)
                    SettingHint(toolbarTop ? "Bovenaan het scherm, boven het berichtveld" : "Direct boven het toetsenbord, bij je duim")
                }

                SettingsGroup(title: "Account en app", icon: "person") {
                    if let user = app.status.username {
                        SettingRow(title: user, subtitle: "Tik om uit te loggen", systemImage: "person.crop.circle.fill") { confirmLogout = true }
                        SettingRow(title: "Account verwijderen",
                                   subtitle: "Je account op het forum laten verwijderen, per e-mail aan de beheerders",
                                   systemImage: "person.crop.circle.badge.xmark") { confirmDelete = true }
                    } else {
                        SettingRow(title: "Niet ingelogd", subtitle: "Tik om in te loggen", systemImage: "person.crop.circle") { showLogin = true }
                    }
                    SettingRow(title: "Cache legen",
                               subtitle: cleared ? "Geleegd. Pagina's en foto's worden opnieuw van het forum gehaald."
                                   : "Bewaard: " + (cacheSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "…")
                                   + ". Alleen opgehaalde pagina's en foto's; je blijft ingelogd.",
                               systemImage: "trash") { Task { await clearCache() } }
                        .disabled(clearing)
                    if app.storeUpdates.available {
                        // Gelijk aan Android: een nieuwere versie staat in de App Store.
                        Link(destination: StoreVersion.storeUrl) {
                            SettingRowLabel(title: "Nieuwe versie",
                                            subtitle: "Er is een nieuwe versie. Tik om bij te werken in de App Store",
                                            systemImage: "sparkles", trailing: "arrow.up.right", iconColor: UpdateBanner.orange)
                        }
                        .buttonStyle(.plain)
                    }
                    Link(destination: URL(string: "https://zeilersforum.nl")!) {
                        SettingRowLabel(title: "zeilersforum.nl",
                                        subtitle: "Versie " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"),
                                        systemImage: "safari", trailing: "arrow.up.right")
                    }
                    .buttonStyle(.plain)
                    SettingHint("Deze app is vrije software onder de Mozilla Public License 2.0 (MPL-2.0). De naam Zeilersforum, het logo en de inhoud van het forum zijn van het forum.")
                }

                SettingsGroup(title: "Over het forum", icon: "info.circle") {
                    SettingLink(title: "Forumregels", subtitle: "Wat wel en niet mag op het forum",
                                systemImage: "list.bullet.rectangle", url: ForumLinks.rules)
                    SettingLink(title: "Kindveiligheid", subtitle: "Misbruik van kinderen melden, en wat het forum ertegen doet",
                                systemImage: "hand.raised", url: ForumLinks.childSafety)
                    SettingLink(title: "Privacybeleid", subtitle: "Welke gegevens de app gebruikt, en waarvoor",
                                systemImage: "lock.shield", url: ForumLinks.privacy)
                    SettingLink(title: "Contact met de beheerders", subtitle: ForumLinks.contactEmail,
                                systemImage: "envelope", url: ForumLinks.mail(subject: "Zeilersforum-app"))
                    SettingHint("Het forum en de app zijn van de vereniging Zeilersforum.nl, en richten zich op zeilers van 18 jaar en ouder. Een ongepast bericht meld je met de drie puntjes (⋯) rechtsboven het bericht, en dan “Melden aan moderators”.")
                }
            }
            .padding(.bottom, 24)
        }
        .background(ZfColor.zfBackground)
        .readingTextSize()
        .navigationTitle("Instellingen")
        .task { await measureCache() }
        .confirmationDialog("Account verwijderen?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("E-mail opstellen") {
                openURL(ForumLinks.mail(subject: "Account verwijderen",
                                        body: "Graag wil ik mijn account op zeilersforum.nl laten verwijderen.\n\nGebruikersnaam: \(app.status.username ?? "")\n"))
            }
            Button("Privacybeleid lezen") { openURL(ForumLinks.privacy) }
            Button("Annuleer", role: .cancel) {}
        } message: {
            Text("Stuur een e-mail aan \(ForumLinks.contactEmail) vanaf het adres dat bij je account hoort. De beheerders verwijderen je account binnen een maand. Je berichten blijven op het forum staan, maar zonder je naam.")
        }
        .sheet(isPresented: $showLogin) { LoginView() }
        .sheet(isPresented: $chooseIcon) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Het icoon op je beginscherm verandert meteen; iOS meldt dat even.")
                            .font(.footnote).foregroundStyle(.secondary)
                        AppIconPicker()
                    }
                    .padding()
                }
                .navigationTitle("App-icoon")
                .inlineTitle()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Klaar") { chooseIcon = false } } }
            }
            .presentationDetents([.medium, .large])
        }
        .confirmationDialog("Uitloggen?", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("Uitloggen", role: .destructive) { Task { await app.logout() } }
        } message: { Text("Je gebruikersnaam en wachtwoord worden van dit toestel gewist.") }
    }

    /// Bewaarde forumpagina's plus de foto's en avatars op schijf. Die laatste geteld in de map zelf:
    /// URLCache.currentDiskUsage loopt na legen nog een tijd achter.
    private func measureCache() async {
        let pages = await app.client.savedPagesSize()
        let images = await Task.detached { Self.folderSize(FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]) }.value
        cacheSize = pages + images
    }

    private static func folderSize(_ url: URL) -> Int {
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
        var total = 0
        while let f = files?.nextObject() as? URL {
            total += (try? f.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0
        }
        return total
    }

    private func clearCache() async {
        clearing = true
        await app.client.clearSavedPages()
        URLCache.shared.removeAllCachedResponses()
        ImagePipeline.shared.clear()
        await measureCache()
        clearing = false
        cleared = true
    }
}

/// De verborgen threads, om ze weer te tonen.
struct HiddenTopicsView: View {
    @Environment(AppModel.self) private var app
    @State private var confirmAll = false

    var body: some View {
        List {
            ForEach(app.hidden.items) { h in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(h.title.isEmpty ? "Onderwerp \(h.id)" : h.title).lineLimit(2)
                        Text("Verborgen \(h.time.formatted(.relative(presentation: .named)))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Tonen") { withAnimation { app.hidden.show(h.id) } }
                        .buttonStyle(.bordered)
                }
            }
        }
        .readingTextSize()
        .overlay {
            if app.hidden.items.isEmpty {
                ContentUnavailableView("Geen verborgen threads", systemImage: "eye")
            }
        }
        .navigationTitle("Verborgen threads")
        .toolbar {
            if app.hidden.items.count > 1 {
                ToolbarItem(placement: .primaryAction) {
                    Button("Alles tonen") { confirmAll = true }
                }
            }
        }
        .confirmationDialog("Alle verborgen threads weer tonen?", isPresented: $confirmAll, titleVisibility: .visible) {
            Button("Alles tonen") { withAnimation { app.hidden.showAll() } }
        }
    }
}

/// Leden die je negeert, met per lid een knop om ze weer te tonen.
struct IgnoredUsersView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        List {
            ForEach(app.ignored.items) { u in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(u.name)
                        Text("Genegeerd \(u.time.formatted(.relative(presentation: .named)))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Niet meer negeren") { withAnimation { app.ignored.unignore(u.name) } }
                        .buttonStyle(.bordered)
                        .fixedSize()
                }
            }
        }
        .readingTextSize()
        .overlay {
            if app.ignored.items.isEmpty {
                ContentUnavailableView("Je negeert niemand meer", systemImage: "person.2")
            }
        }
        .navigationTitle("Genegeerde leden")
    }
}

/// Het app-icoon kiezen (dezelfde twaalf varianten als in de Android-app; "Klassiek" is standaard en staat bovenaan).
/// De iconen worden gemaakt met scripts/maak-iconen.sh.
enum AppIconChoice: String, CaseIterable, Identifiable {
    case a = "A", e = "E", ab = "AB", db = "DB", b = "B", c = "C", d = "D", f = "F", n = "N", r = "R", o = "O", m = "M"
    var id: String { rawValue }

    var label: String {
        switch self {
        case .e: "Ballon"
        case .ab: "Ballon licht"
        case .db: "Ballon zee"
        case .a: "Klassiek"
        case .b: "Diepzee"
        case .c: "Avond"
        case .d: "Zee"
        case .f: "Zeegroen"
        case .n: "Nacht"
        case .r: "Rood"
        case .o: "Oranje"
        case .m: "Mist"
        }
    }

    /// Naam van het alternatieve icoon voor iOS; nil = het standaardicoon.
    var iconName: String? { self == .a ? nil : "AppIcon-\(rawValue)" }
    var preview: String { "Icoon-\(rawValue)" }
}

struct AppIconPicker: View {
    @State private var current = AppIconChoice.a
    @State private var error: String?

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 10)], spacing: 14) {
            ForEach(AppIconChoice.allCases) { icon in
                Button { choose(icon) } label: {
                    VStack(spacing: 6) {
                        Image(icon.preview)
                            .resizable()
                            .frame(width: 60, height: 60)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(icon == current ? AnyShapeStyle(ZfColor.zfBlue) : AnyShapeStyle(Color.clear), lineWidth: 3)
                                    .padding(-4)
                            )
                        Text(icon.label)
                            .font(.caption2)
                            .foregroundStyle(icon == current ? AnyShapeStyle(ZfColor.zfBlue) : AnyShapeStyle(.secondary))
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(icon.label)
                .accessibilityAddTraits(icon == current ? .isSelected : [])
            }
        }
        .padding(.vertical, 8)
        .onAppear { current = currentIcon() }
        .alert("Icoon niet gewijzigd", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }

    private func currentIcon() -> AppIconChoice {
        #if os(iOS)
        let name = UIApplication.shared.alternateIconName
        return AppIconChoice.allCases.first { $0.iconName == name } ?? .a
        #else
        return .a
        #endif
    }

    private func choose(_ icon: AppIconChoice) {
        guard icon != current else { return }
        #if os(iOS)
        guard UIApplication.shared.supportsAlternateIcons else { error = "Dit toestel kan het icoon niet wijzigen."; return }
        UIApplication.shared.setAlternateIconName(icon.iconName) { err in
            Task { @MainActor in
                if let err { error = err.localizedDescription } else { current = icon }
            }
        }
        #else
        current = icon
        #endif
    }
}

// MARK: - Onderdelen van de instellingen

/// Een groep instellingen: kop met pictogram, daaronder alles in een eigen kaart.
private struct SettingsGroup<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(ZfColor.zfOnChip)
                .frame(width: 32, height: 32)
                .background(ZfColor.zfChip, in: Circle())
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(ZfColor.zfText)
        }
        .padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 8)
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ZfColor.zfRow, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(ZfColor.zfSeparator, lineWidth: 0.5))
            .padding(.horizontal, 12)
    }
}

/// Naam van een instelling boven een rij knoppen of kaartjes.
private struct SettingLabel: View {
    let text: String
    var top: CGFloat = 8
    init(_ text: String, top: CGFloat = 8) { self.text = text; self.top = top }
    var body: some View {
        Text(text).foregroundStyle(ZfColor.zfText)
            .padding(.horizontal, 16).padding(.top, top).padding(.bottom, 8)
    }
}

/// Korte uitleg onder een keuze.
private struct SettingHint: View {
    let text: String
    var bottom: CGFloat = 8
    init(_ text: String, bottom: CGFloat = 8) { self.text = text; self.bottom = bottom }
    var body: some View {
        Text(text).font(.footnote).foregroundStyle(ZfColor.zfSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, bottom)
    }
}

/// Uitleg van één regel direct onder een vinkje.
private struct CheckHint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.footnote).foregroundStyle(ZfColor.zfSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 52).padding(.trailing, 16).padding(.bottom, 6)
            .padding(.top, -6)
    }
}

/// Vinkje met tekst, compact, zodat de vinkjes en hun uitleg bij elkaar blijven.
private struct CheckRow: View {
    let title: String
    @Binding var isOn: Bool
    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 14) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.title3)
                    .foregroundStyle(isOn ? AnyShapeStyle(ZfColor.zfBlue) : AnyShapeStyle(ZfColor.zfOutline))
                    .frame(width: 24)
                Text(title).foregroundStyle(ZfColor.zfText)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Een regel met titel en uitleg (en eventueel een pictogram links en een teken rechts).
private struct SettingRowLabel: View {
    let title: String
    var subtitle: String? = nil
    var systemImage: String? = nil
    var trailing: String? = "chevron.right"
    var indent: CGFloat = 0
    /// Andere kleur voor het icoon (de nieuwe versie: oranje, net als het stipje op het tandwiel).
    var iconColor: Color? = nil

    var body: some View {
        HStack(spacing: 14) {
            if let systemImage {
                Image(systemName: systemImage).font(.title3).foregroundStyle(iconColor.map(AnyShapeStyle.init) ?? AnyShapeStyle(ZfColor.zfSecondary)).frame(width: 24)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(ZfColor.zfText)
                if let subtitle {
                    Text(subtitle).font(.footnote).foregroundStyle(ZfColor.zfSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.leading, indent)
            Spacer(minLength: 0)
            if let trailing {
                Image(systemName: trailing).font(.footnote.weight(.semibold)).foregroundStyle(ZfColor.zfOutline)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

private struct SettingRow: View {
    let title: String
    var subtitle: String? = nil
    var systemImage: String? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) { SettingRowLabel(title: title, subtitle: subtitle, systemImage: systemImage) }
            .buttonStyle(.plain)
    }
}

/// Een regel die een pagina in de browser opent (of een e-mail).
private struct SettingLink: View {
    let title: String
    var subtitle: String? = nil
    var systemImage: String? = nil
    let url: URL
    var body: some View {
        Link(destination: url) {
            SettingRowLabel(title: title, subtitle: subtitle, systemImage: systemImage, trailing: "arrow.up.right")
        }
        .buttonStyle(.plain)
    }
}

/// Kaartje met een klein voorbeeld van een stijl, in licht of donker zoals nu gekozen. De kleuren zijn vast, zodat
/// je ziet hoe de stijl eruitziet, welke stijl er nu ook aan staat.
private struct StyleCard: View {
    let style: AppStyle
    let selected: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    private func c(_ light: UInt32, _ dark: UInt32) -> Color { ZfPair(light, dark).color(scheme) }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                preview
                    .frame(height: 84)
                    .frame(maxWidth: .infinity)
                    .background(background)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .overlay {
                        if style == .classic && scheme == .light {
                            RoundedRectangle(cornerRadius: 9).stroke(Color(white: 0xDD / 255), lineWidth: 0.5)
                        }
                    }
                Text(style.label).font(.subheadline.weight(selected ? .bold : .medium)).foregroundStyle(ZfColor.zfText)
            }
            .padding(6)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(selected ? AnyShapeStyle(ZfColor.zfBlue) : AnyShapeStyle(ZfColor.zfSeparator),
                                                              lineWidth: selected ? 2 : 0.5))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Stijl \(style.label)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var background: Color {
        switch style {
        case .classic: c(0xFFFFFF, 0x16191C)
        case .clean: c(0xEFEDF4, 0x121318)
        case .lime: c(0xEFEEEA, 0x0A0A0A)
        }
    }

    private var card: Color {
        switch style {
        case .classic: c(0xF2F2F2, 0x1D2125)
        case .clean: c(0xFFFFFF, 0x29292F)
        case .lime: c(0xFFFFFF, 0x161616)
        }
    }

    @ViewBuilder private var preview: some View {
        let small = RoundedRectangle(cornerRadius: 5)
        switch style {
        case .classic:
            VStack(spacing: 5) {
                c(0x5388B4, 0x3F6E96).frame(height: 18)
                VStack(spacing: 5) {
                    c(0x737373, 0x555B60).frame(height: 9)
                    ForEach(0..<3, id: \.self) { _ in card.frame(height: 7) }
                }
                .padding(.horizontal, 5)
                Spacer(minLength: 0)
            }
        case .clean:
            VStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    card.frame(height: 20).clipShape(small)
                        .overlay(alignment: .topLeading) {
                            c(0x515B92, 0xBAC3FF).frame(width: i == 1 ? 26 : 34, height: 4).padding(.leading, 5).padding(.top, 5)
                        }
                }
                Spacer(minLength: 0)
            }
            .padding(5)
        case .lime:
            VStack(spacing: 4) {
                GeometryReader { g in
                    HStack(spacing: 3) {
                        Color.volt.frame(width: (g.size.width - 3) * 1.3 / 2.3).clipShape(small)
                        c(0x111111, 0x2A2A2A).clipShape(small)
                    }
                }
                .frame(height: 20)
                HStack(spacing: 3) {
                    c(0xEEF5C6, 0x262C12).frame(height: 20).clipShape(small)
                    card.frame(height: 20).clipShape(small)
                }
                c(0x111111, 0x2A2A2A).frame(width: 40, height: 9).clipShape(small)
                Spacer(minLength: 0)
            }
            .padding(5)
        }
    }
}
