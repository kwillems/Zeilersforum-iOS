import SwiftUI
#if os(iOS)
import UIKit
#endif
import ZeilersforumKit

/// Tabblad Mijn: inloggen, je onderwerpen, privéberichten en instellingen.
struct MineView: View {
    @Environment(AppModel.self) private var app
    @State private var showLogin = false
    @State private var confirmLogout = false

    var body: some View {
        List {
            if app.status.loggedIn, let user = app.status.username {
                Section {
                    HStack(spacing: 12) {
                        Avatar(url: app.status.avatar, size: 52)
                        VStack(alignment: .leading) {
                            Text(user).font(.title3.weight(.semibold))
                            Text("Ingelogd").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("Onderwerpen") {
                    NavigationLink(value: Route.topicList(url: ForumClient.myPostedUrl, title: "Meegedaan", needsLogin: true)) {
                        Label("Meegedaan", systemImage: "bubble.left.and.bubble.right")
                    }
                    NavigationLink(value: Route.topicList(url: ForumClient.myStartedUrl, title: "Zelf gestart", needsLogin: true)) {
                        Label("Zelf gestart", systemImage: "flag")
                    }
                }
                Section {
                    NavigationLink(value: Route.messages) {
                        Label("Privéberichten", systemImage: "envelope")
                            .badge(app.status.pmUnread ?? 0)
                    }
                }
            } else {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Niet ingelogd").font(.headline)
                        Text("Log in om te reageren, onderwerpen te starten, privéberichten te lezen en het Clubhuis te zien.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button("Inloggen") { showLogin = true }.buttonStyle(.borderedProminent).padding(.top, 4)
                    }
                    .padding(.vertical, 6)
                }
            }
            Section {
                NavigationLink(value: Route.settings) { Label("Instellingen", systemImage: "gearshape") }
                if app.status.username != nil {
                    Button("Uitloggen", role: .destructive) { confirmLogout = true }
                }
            }
        }
        .navigationTitle("Mijn")
        .sheet(isPresented: $showLogin) { LoginView() }
        .confirmationDialog("Uitloggen?", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("Uitloggen", role: .destructive) { Task { await app.client.logout() } }
        } message: { Text("Je gebruikersnaam en wachtwoord worden van dit toestel gewist.") }
        .task { await app.client.ensureAvatar() }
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
    @Environment(AppModel.self) private var app

    var body: some View {
        Form {
            Section {
                Picker("Volgorde", selection: $orderRaw) {
                    ForEach(PostOrder.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Toggle("Verder waar je was (oud → nieuw)", isOn: $resumeOldest)
                Toggle("Verder waar je was (nieuw → oud)", isOn: $resumeNewest)
            } header: {
                Text("Berichten sorteren")
            } footer: {
                Text("Met 'verder waar je was' opent een onderwerp weer bij het bericht waar je was gebleven. Via ⋯ ga je naar het begin of het nieuwste.")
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
            Section("Foto's in berichten") {
                Picker("Laden", selection: $imageRaw) {
                    ForEach(ImageMode.allCases) { Text($0.label).tag($0.rawValue) }
                }
            }
            Section("Over") {
                LabeledContent("Versie", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")
                Link("zeilersforum.nl", destination: URL(string: "https://zeilersforum.nl")!)
                Text("Deze app is vrije software onder de Mozilla Public License 2.0 (MPL-2.0). De naam Zeilersforum, het logo en de inhoud van het forum zijn van het forum.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Instellingen")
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
