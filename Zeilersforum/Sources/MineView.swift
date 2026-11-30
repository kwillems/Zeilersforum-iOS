import SwiftUI
#if os(iOS)
import UIKit
#endif
import ZeilersforumKit

/// Tabblad Mijn: onderwerpen waaraan je hebt meegedaan of die je zelf bent gestart.
struct MineView: View {
    @Environment(AppModel.self) private var app
    @State private var started = false

    var body: some View {
        Group {
            if app.status.username == nil {
                LoginPrompt(text: "Log in om de onderwerpen te zien waaraan je hebt meegedaan of die je zelf bent gestart.")
            } else {
                TopicListView(url: started ? ForumClient.myStartedUrl : ForumClient.myPostedUrl,
                              title: "Mijn", needsLogin: true)
                    .id(started)
                    .safeAreaInset(edge: .top) {
                        Picker("Onderwerpen", selection: $started) {
                            Text("Meegedaan").tag(false)
                            Text("Zelf gestart").tag(true)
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
    @Environment(AppModel.self) private var app
    @State private var showLogin = false
    @State private var showSettings = false
    @State private var confirmLogout = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .primaryAction) { account }
                ToolbarItem(placement: .primaryAction) {
                    Button { showSettings = true } label: { Label("Instellingen", systemImage: "gearshape") }
                }
            }
            .sheet(isPresented: $showLogin) { LoginView() }
            .sheet(isPresented: $showSettings) { SettingsSheet() }
            .confirmationDialog("Uitloggen?", isPresented: $confirmLogout, titleVisibility: .visible) {
                Button("Uitloggen", role: .destructive) { Task { await app.client.logout() } }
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
                    .overlay(Circle().stroke(Color.accentColor, lineWidth: 1.5))
                    .accessibilityLabel("Account (\(user))")
            }
        } else {
            Button { showLogin = true } label: { Label("Inloggen", systemImage: "person.crop.circle") }
        }
    }
}

extension View {
    func accountAndSettingsButtons() -> some View { modifier(AccountAndSettingsButtons()) }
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
                    Link("Nog geen account? Registreer op zeilersforum.nl",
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
    @Environment(AppModel.self) private var app
    /// Ruimte die de cache inneemt (bytes); nil = nog aan het tellen.
    @State private var cacheSize: Int?
    @State private var clearing = false
    @State private var cleared = false

    private var period: RecentPeriod { RecentPeriod(rawValue: periodRaw) ?? .sinceLastVisit }

    var body: some View {
        Form {
            Section {
                Picker("Periode", selection: $periodRaw) {
                    ForEach(RecentPeriod.allCases) { Text($0.label).tag($0.rawValue) }
                }
            } header: {
                Text("Recente discussies")
            } footer: {
                Text(period == .sinceLastVisit ? "Sinds je laatste bezoek (standaard op de site)."
                     : period == .all ? "Alle discussies, ook heel oude."
                     : "Discussies van de afgelopen \(period.label.lowercased()).")
            }
            Section {
                Picker("Volgorde", selection: $orderRaw) {
                    ForEach(PostOrder.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Toggle("Verder waar je was (oud → nieuw)", isOn: $resumeOldest)
                Toggle("Verder waar je was (nieuw → oud)", isOn: $resumeNewest)
            } header: {
                Text("Berichten sorteren")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Met 'verder waar je was' opent een onderwerp weer bij het bericht waar je was gebleven. Met de pijlen linksonder ga je naar het begin of het einde.")
                    if resumeOldest {
                        Text("Zijn er bij oud → nieuw sinds je vorige bezoek nieuwe berichten, dan opent het onderwerp bij wat het eerst komt: waar je was gebleven, of het eerste nieuwe bericht. Verliet je het onderwerp halverwege, dan begin je dus waar je was en kom je vanzelf bij de nieuwe berichten (met het label Nieuw). Had je alles gelezen, dan begin je bij het eerste nieuwe bericht. Staat het uit, dan opent het onderwerp altijd bij het eerste nieuwe bericht.")
                    }
                }
            }
            Section {
                Picker("Opmaakbalk", selection: $toolbarTop) {
                    Text("Onderaan").tag(false)
                    Text("Bovenaan").tag(true)
                }
            } header: {
                Text("Berichtveld")
            } footer: {
                Text(toolbarTop ? "Bovenaan het scherm, boven het berichtveld." : "Direct boven het toetsenbord, bij je duim.")
            }
            Section {
                Toggle("Threads kunnen verbergen", isOn: $hideTopics)
                if !app.hidden.items.isEmpty {
                    NavigationLink(value: Route.hiddenTopics) {
                        LabeledContent("Verborgen threads", value: "\(app.hidden.items.count)")
                    }
                }
            } header: {
                Text("Threads verbergen")
            } footer: {
                Text("Met het doorgestreepte oog (of naar links vegen) haal je een thread weg uit Recent, de categorieën en Mijn. Uit: alles wordt weer getoond, maar de app onthoudt wat je verborg.")
            }
            Section("App-icoon") {
                AppIconPicker()
            }
            Section("Weergave") {
                Picker("Weergave", selection: $themeRaw) {
                    ForEach(ThemeMode.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Section("Foto's in berichten") {
                Picker("Laden", selection: $imageRaw) {
                    ForEach(ImageMode.allCases) { Text($0.label).tag($0.rawValue) }
                }
            }
            Section {
                LabeledContent("Bewaard", value: cacheSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "…")
                Button("Cache legen") { Task { await clearCache() } }
                    .disabled(clearing)
            } header: {
                Text("Cache")
            } footer: {
                Text(cleared ? "De cache is geleegd. Pagina's en foto's worden opnieuw van het forum gehaald."
                     : "Opgehaalde forumpagina's en foto's, zodat ze meteen te zien zijn. Legen wist alleen die; je blijft ingelogd en je instellingen blijven staan.")
            }
            Section("Over") {
                LabeledContent("Versie", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")
                Link("zeilersforum.nl", destination: URL(string: "https://zeilersforum.nl")!)
                Text("Deze app is vrije software onder de Mozilla Public License 2.0 (MPL-2.0). De naam Zeilersforum, het logo en de inhoud van het forum zijn van het forum.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .readingTextSize()
        .navigationTitle("Instellingen")
        .task { await measureCache() }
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

/// Het app-icoon kiezen (dezelfde twaalf varianten als in de Android-app; "Ballon" is standaard).
/// De iconen worden gemaakt met scripts/maak-iconen.sh.
enum AppIconChoice: String, CaseIterable, Identifiable {
    case e = "E", ab = "AB", db = "DB", a = "A", b = "B", c = "C", d = "D", f = "F", n = "N", r = "R", o = "O", m = "M"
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
    var iconName: String? { self == .e ? nil : "AppIcon-\(rawValue)" }
    var preview: String { "Icoon-\(rawValue)" }
}

struct AppIconPicker: View {
    @State private var current = AppIconChoice.e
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
                                    .stroke(icon == current ? Color.accentColor : .clear, lineWidth: 3)
                                    .padding(-4)
                            )
                        Text(icon.label)
                            .font(.caption2)
                            .foregroundStyle(icon == current ? Color.accentColor : .secondary)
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
        return AppIconChoice.allCases.first { $0.iconName == name } ?? .e
        #else
        return .e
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
