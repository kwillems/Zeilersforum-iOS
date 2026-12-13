import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import ZeilersforumKit

/// Wat er geschreven wordt.
enum ComposeKind: Identifiable {
    case reply(replyUrl: String, title: String, quote: String?)
    case newTopic(createUrl: String, category: String)
    case edit(editUrl: String)
    case pmNew(to: String?)
    case pmReply(form: PostForm, partner: String, quote: String?)

    var id: String {
        switch self {
        case .reply(let u, _, let q): "reply|\(u)|\(q?.hashValue ?? 0)"
        case .newTopic(let u, _): "new|\(u)"
        case .edit(let u): "edit|\(u)"
        case .pmNew(let to): "pm|\(to ?? "")"
        case .pmReply(let f, _, _): "pmreply|\(f.postUrl)"
        }
    }

    var isPm: Bool { if case .pmNew = self { true } else if case .pmReply = self { true } else { false } }

    var title: String {
        switch self {
        case .reply: "Reageren"
        case .newTopic: "Nieuw onderwerp"
        case .edit: "Bewerken"
        case .pmNew: "Nieuw bericht"
        case .pmReply(_, let p, _): "Aan \(p)"
        }
    }
}

/// Een gekozen foto (al verkleind) of bestand om mee te sturen.
struct PickedFile: Identifiable {
    let id = UUID()
    /// Alleen foto's: koppelt aan [attachment:key] in de tekst.
    let key: Int?
    let fileName: String
    let data: Data
    let mimeType: String
    var isPhoto: Bool { key != nil }
}

struct ComposeView: View {
    let kind: ComposeKind
    /// Na versturen; bij een nieuw onderwerp met het adres ervan.
    let onDone: (String?) -> Void
    /// Sluiten als het schrijfvak naast of onder het onderwerp staat (inspector); anders gewoon dismiss.
    var close: (() -> Void)? = nil
    /// Citaat dat er tijdens het schrijven bij komt ("Citeer" bij een ander bericht); wordt achter de tekst gezet.
    var addQuote: Binding<String?> = .constant(nil)
    /// Paneel naast het onderwerp (iPad): smal of breed. nil = geen paneel (gewoon blad).
    var wide: Binding<Bool>? = nil
    /// Schrijfvak over het hele scherm (knop "Volledig scherm"); nil = geen knop (gewoon blad).
    var full: Binding<Bool>? = nil
    @Environment(\.horizontalSizeClass) private var sizeClass

    private func closeView() { if let close { close() } else { dismiss() } }

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var form: PostForm?
    @State private var loadError: String?
    @State private var subject = ""
    /// Emoji die het forum niet kan opslaan (zie ForumText): eerst vragen of het zonder mag.
    @State private var droppedEmoji: [String] = []
    @State private var value = EditorText("")
    @State private var original = ""
    @State private var toName = ""
    @State private var copyToMe = false
    @State private var files: [PickedFile] = []
    @State private var removeExisting: Set<String> = []
    @State private var nextKey = 1
    @State private var sending = false
    @State private var sendError: String?
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var showPreview = false
    @State private var showSmileys = false
    @State private var confirmDiscard = false
    @AppStorage(Settings.editorToolbarTopKey) private var toolbarTop = false

    private var dirty: Bool { value.text != original || !files.isEmpty }
    private var showsSubject: Bool {
        switch kind {
        case .newTopic: true
        case .edit: form?.subjectEditable ?? false
        default: false
        }
    }
    private var canSend: Bool {
        guard form != nil, !sending, !value.text.trimmed.isEmpty else { return false }
        if case .newTopic = kind, subject.trimmed.isEmpty { return false }
        if case .pmNew = kind, toName.trimmed.isEmpty { return false }
        return true
    }
    private var uploadCount: Int { files.count + (form?.attachments.filter { !removeExisting.contains($0.id) }.count ?? 0) }

    var body: some View {
        NavigationStack {
            Group {
                if case .edit = kind, form == nil {
                    // Bewerken: eerst de bestaande tekst ophalen (zoals in de Android-app).
                    if let loadError { ErrorView(message: loadError) { Task { await loadForm() } } } else { ProgressView() }
                } else {
                    // Reageren, nieuw onderwerp, privébericht: meteen typen terwijl het formulier laadt.
                    editor.readingTextSize().readingColumn()
                        .safeAreaInset(edge: .top, spacing: 0) { formStatus }
                }
            }
            .navigationTitle(kind.title)
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuleer") { if dirty { confirmDiscard = true } else { closeView() } }
                }
                // iPad: het paneel breder (meer ruimte om te schrijven) of smaller (meer van het onderwerp te zien).
                // Volledig scherm: meer ruimte om te schrijven; met dezelfde knop terug naar het onderwerp.
                if wide != nil || full != nil {
                    ToolbarItem(placement: .principal) {
                        HStack(spacing: 16) {
                            if let wide, sizeClass == .regular, full?.wrappedValue != true {
                                Button { withAnimation { wide.wrappedValue.toggle() } } label: {
                                    Label(wide.wrappedValue ? "Smaller" : "Breder",
                                          systemImage: wide.wrappedValue ? "arrow.right.to.line" : "arrow.left.to.line")
                                }
                                .labelStyle(.titleAndIcon)
                            }
                            if let full {
                                Button { withAnimation(.easeInOut(duration: 0.25)) { full.wrappedValue.toggle() } } label: {
                                    Image(systemName: full.wrappedValue ? "arrow.down.right.and.arrow.up.left"
                                                                        : "arrow.up.left.and.arrow.down.right")
                                }
                                .accessibilityLabel(full.wrappedValue ? "Terug naar het onderwerp" : "Volledig scherm")
                            }
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if sending { ProgressView() } else {
                        Button("Verstuur") { sendChecked() }.disabled(!canSend)
                    }
                }
            }
            .confirmationDialog("Weggooien wat je hebt geschreven?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Weggooien", role: .destructive) { closeView() }
            }
            .alert("Emoji worden weggelaten", isPresented: Binding(get: { !droppedEmoji.isEmpty }, set: { if !$0 { droppedEmoji = [] } })) {
                Button("Aanpassen", role: .cancel) {}
                Button("Versturen zonder") { Task { await send() } }
            } message: {
                Text("Het forum kan deze emoji niet opslaan: \(droppedEmoji.joined(separator: " "))\n\nZe worden weggelaten. Emoji waar het forum een smiley voor heeft (zoals 🙂 en 😉) blijven als smiley staan.")
            }
            .alert("Niet verstuurd", isPresented: Binding(get: { sendError != nil }, set: { if !$0 { sendError = nil } })) {
                Button("OK") {}
            } message: { Text(sendError ?? "") }
            .sheet(isPresented: $showPreview) { PreviewSheet(text: Self.previewText(value.text, files: files)) }
            .sheet(isPresented: $showSmileys) {
                SmileySheet(smileys: form?.smileys ?? []) { value = BBCode.smiley(value, $0); showSmileys = false }
                    .presentationDetents([.medium])
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: Self.allowedTypes, allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { addFiles(urls) }
            }
            .onChange(of: photoItems) { Task { await addPhotos() } }
        }
        .interactiveDismissDisabled(dirty)
        .onChange(of: addQuote.wrappedValue) {
            guard let q = addQuote.wrappedValue else { return }
            let t = value.text
            value = EditorText(t + (t.isEmpty || t.hasSuffix("\n") ? "" : "\n") + q)
            addQuote.wrappedValue = nil
        }
        .task {
            guard form == nil else { return }
            // Wat al bekend is meteen in het berichtveld, zodat je direct kunt beginnen.
            switch kind {
            case .reply(_, _, let quote): if let quote, value.text.isEmpty { value = EditorText(quote); original = quote }
            case .pmNew(let to): if toName.isEmpty { toName = to ?? "" }
            default: break
            }
            await loadForm()
        }
    }

    /// Bovenaan het berichtveld zolang het formulier van het forum nog niet binnen is.
    @ViewBuilder private var formStatus: some View {
        if form == nil {
            if let loadError {
                HStack {
                    Label(loadError, systemImage: "exclamationmark.triangle").font(.footnote)
                    Spacer()
                    Button("Opnieuw") { Task { await loadForm() } }.font(.footnote.weight(.semibold))
                }
                .padding(.horizontal).padding(.vertical, 8)
                .background(.orange.opacity(0.15))
            } else {
                ProgressView().progressViewStyle(.linear).tint(ZfColor.zfBlue)
            }
        }
    }

    private var editor: some View {
        VStack(spacing: 0) {
            if case .pmNew = kind {
                TextField("Aan (gebruikersnaam)", text: $toName).plainInput()
                    .padding(.horizontal).padding(.vertical, 10)
                Divider()
            }
            if showsSubject {
                TextField("Onderwerp", text: $subject)
                    .font(.headline)
                    .padding(.horizontal).padding(.vertical, 10)
                Divider()
            }
            if toolbarTop {
                formatBar
                Divider()
            }
            BBTextEditor(value: $value)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !files.isEmpty || !(form?.attachments.isEmpty ?? true) {
                Divider()
                attachmentsBar
            }
            if kind.isPm {
                Divider()
                Toggle("Kopie naar mezelf", isOn: $copyToMe).padding(.horizontal).padding(.vertical, 8)
            }
            if !toolbarTop {
                // Onderaan: direct boven het toetsenbord, bij je duim.
                Divider()
                formatBar.background(.bar)
            }
        }
    }

    private var formatBar: some View {
        FormatBar(value: $value, hasSmileys: !(form?.smileys.isEmpty ?? true),
                  canAttach: !kind.isPm && uploadCount < ForumClient.maxAttachments,
                  canPreview: !kind.isPm,
                  pm: kind.isPm,
                  photoItems: $photoItems,
                  maxPhotos: ForumClient.maxAttachments - uploadCount,
                  onSmileys: { showSmileys = true },
                  onFile: { importing = true },
                  onPreview: { showPreview = true })
    }

    /// Bijlagen: foto's met "Invoegen" (op de plek van de cursor) en bestanden; bij bewerken ook de bestaande.
    private var attachmentsBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(form?.attachments ?? []) { a in
                    let removed = removeExisting.contains(a.id)
                    AttachmentChip(title: a.name, thumbURL: a.thumb, thumbData: nil, crossed: removed,
                                   insertTitle: value.text.contains("[attachment=\(a.id)]") || removed ? nil : "Invoegen",
                                   onInsert: { value = BBCode.insert(value, BBCode.existingTag(id: a.id, name: a.name)) },
                                   onRemove: {
                                       if removed { removeExisting.remove(a.id) } else {
                                           removeExisting.insert(a.id)
                                           value.text = BBCode.removeExisting(value.text, id: a.id)
                                       }
                                   })
                }
                ForEach(files) { f in
                    AttachmentChip(title: f.fileName, thumbURL: nil, thumbData: f.isPhoto ? f.data : nil, crossed: false,
                                   insertTitle: f.isPhoto && !value.text.contains("[attachment:\(f.key!)]") ? "Invoegen" : nil,
                                   onInsert: { value = BBCode.insert(value, BBCode.photoTag(key: f.key!, fileName: f.fileName) + "\n") },
                                   onRemove: {
                                       if let k = f.key { value.text = BBCode.removePhoto(value.text, key: k) }
                                       files.removeAll { $0.id == f.id }
                                   })
                }
            }
            .padding(.horizontal).padding(.vertical, 8)
        }
        .frame(height: 96)
    }

    // MARK: - Laden en versturen

    private func loadForm() async {
        loadError = nil
        do {
            switch kind {
            case .reply(let url, let title, let quote):
                let f = try await app.client.replyForm(url, topicTitle: title)
                form = f
                // Zet het forum zelf al tekst klaar en is er nog niet getypt, dan die ervoor.
                if !f.message.trimmed.isEmpty && value.text == original {
                    let start = f.message + (quote ?? "")
                    value = EditorText(start); original = start
                }
            case .newTopic(let url, _):
                form = try await app.client.newTopicForm(url)
            case .edit(let url):
                let f = try await app.client.editForm(url)
                form = f
                subject = f.subject
                value = EditorText(f.message); original = f.message
            case .pmNew(let to):
                form = try await app.client.pmNewForm()
                if toName.isEmpty { toName = to ?? "" }
            case .pmReply(let f, _, let quote):
                form = f
                value = EditorText(quote ?? ""); original = quote ?? ""
            }
        } catch { loadError = describe(error) }
    }

    private var uploads: [Upload] {
        files.map { Upload(fileName: $0.fileName, data: $0.data, mimeType: $0.mimeType, key: $0.key) }
    }

    /// Versturen, met eerst een waarschuwing als er emoji in staan die het forum niet kan opslaan.
    /// De titel telt alleen mee waar die wordt meegestuurd, en daar mogen geen smileys in.
    private func sendChecked() {
        var texts: [(String, Bool)] = [(value.text, true)]
        if showsSubject { texts.append((subject, false)) }
        let dropped = ForumText.unsupported(texts)
        if dropped.isEmpty { Task { await send() } } else { droppedEmoji = dropped }
    }

    private func send() async {
        guard let form else { return }
        sending = true
        defer { sending = false }
        do {
            var result: String?
            switch kind {
            case .reply:
                try await app.client.postReply(form, message: value.text, uploads: uploads)
            case .newTopic:
                result = try await app.client.createTopic(form, subject: subject, message: value.text, uploads: uploads)
            case .edit:
                try await app.client.editPost(form, subject: subject, message: value.text, uploads: uploads, removeAttachments: removeExisting)
            case .pmNew:
                try await app.client.pmSend(form, text: value.text, toName: toName, copyToMe: copyToMe)
            case .pmReply:
                try await app.client.pmSend(form, text: value.text, toName: nil, copyToMe: copyToMe)
            }
            onDone(result)
            closeView()
        } catch { sendError = describe(error) }
    }

    private func addPhotos() async {
        let items = photoItems
        photoItems = []
        for item in items where files.count < ForumClient.maxAttachments {
            // Als bestand ophalen, zodat de grens van 50 MB vóór het inlezen geldt (broncodereview iOS, 06).
            guard let picked = try? await item.loadTransferable(type: PickedPhotoFile.self) else {
                sendError = "Foto kon niet worden gelezen."
                continue
            }
            let jpeg = compressPhoto(fileAt: picked.url)
            try? FileManager.default.removeItem(at: picked.url)
            guard let jpeg else {
                sendError = "Foto te groot (max. \(maxPhotoBytes / 1_000_000) MB) of onleesbaar."
                continue
            }
            // Alle bijlagen samen hooguit 30 MB, ook met foto's (broncodereview iOS, 06).
            guard files.reduce(0, { $0 + $1.data.count }) + jpeg.count <= Self.maxTotalBytes else {
                sendError = "De bijlagen worden samen te groot (max. \(Self.maxTotalBytes / 1_000_000) MB per bericht)."
                continue
            }
            let key = nextKey
            nextKey += 1
            files.append(PickedFile(key: key, fileName: "foto-\(key).jpg", data: jpeg, mimeType: "image/jpeg"))
        }
    }

    private func addFiles(_ urls: [URL]) {
        for url in urls where uploadCount < ForumClient.maxAttachments {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            // Hooguit 10 MB, ook als de grootte vooraf onbekend is (veiligheidsreview 3.1.0, M-04).
            guard let data = Self.readAtMost(url, max: Self.maxFileBytes) else {
                sendError = "\(url.lastPathComponent): te groot (max. \(Self.maxFileBytes / 1_000_000) MB)."
                continue
            }
            let ext = url.pathExtension.lowercased()
            let isImage = ["jpg", "jpeg", "png", "gif"].contains(ext)
            if isImage, let jpeg = compressPhoto(data),
               files.reduce(0, { $0 + $1.data.count }) + jpeg.count <= Self.maxTotalBytes {
                let key = nextKey
                nextKey += 1
                files.append(PickedFile(key: key, fileName: url.deletingPathExtension().lastPathComponent + ".jpg", data: jpeg, mimeType: "image/jpeg"))
            } else {
                // Alle bijlagen samen hooguit 30 MB (review 3); foto's worden verkleind en tellen nauwelijks.
                guard files.reduce(0, { $0 + $1.data.count }) + data.count <= Self.maxTotalBytes else {
                    sendError = "\(url.lastPathComponent): de bijlagen worden samen te groot (max. \(Self.maxTotalBytes / 1_000_000) MB per bericht)."
                    continue
                }
                let mime = UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
                files.append(PickedFile(key: nil, fileName: url.lastPathComponent, data: data, mimeType: mime))
            }
        }
    }

    static let allowedTypes: [UTType] = ForumClient.allowedExtensions.compactMap { UTType(filenameExtension: $0) }

    /// Grens per bestand, zoals in de Android-app; de server weigert grote bestanden toch.
    static let maxFileBytes = 10_000_000
    /// Alle bijlagen van één bericht samen, zoals in de Android-app (review 3).
    static let maxTotalBytes = 30_000_000

    /// Leest hooguit `max` bytes; is het bestand groter (of onleesbaar), dan nil. Een enorm bestand wordt
    /// zo nooit helemaal in het geheugen gelezen.
    static func readAtMost(_ url: URL, max: Int) -> Data? {
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > max { return nil }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: max + 1), data.count <= max else { return nil }
        return data
    }

    /// Voor het voorbeeld: nieuwe foto's bestaan nog niet op het forum; laat de naam zien.
    static func previewText(_ text: String, files: [PickedFile]) -> String {
        var t = text
        for f in files where f.isPhoto {
            t = t.replacingOccurrences(of: BBCode.photoTag(key: f.key!, fileName: f.fileName), with: "[i]📷 \(f.fileName)[/i]")
        }
        return t
    }
}

/// De opmaakbalk boven het berichtveld.
private struct FormatBar: View {
    @Binding var value: EditorText
    let hasSmileys: Bool
    let canAttach: Bool
    let canPreview: Bool
    /// Privébericht (uddeIM): alleen wat uddeIM kent, zoals de knoppen op de site: vet, cursief, onderstrepen, link,
    /// lijsten, kleur, grootte 1-4, smileys en afbeelding (alleen https, zie `BBCode.pmImage`). Geen doorhalen,
    /// citaat, code, spoiler, centreren of video. Nagegaan december 2026.
    var pm = false
    @Binding var photoItems: [PhotosPickerItem]
    let maxPhotos: Int
    let onSmileys: () -> Void
    let onFile: () -> Void
    let onPreview: () -> Void

    @State private var askLink = false
    @State private var linkUrl = ""
    @State private var linkLabel = ""
    @State private var askUrl: UrlKind?

    enum UrlKind: String, Identifiable { case image = "Afbeelding", video = "Video"; var id: String { rawValue } }

    private static let colors: [(String, String)] = [
        ("#000000", "Zwart"), ("#888888", "Grijs"), ("#BB0000", "Donkerrood"), ("#FF0000", "Rood"),
        ("#FF8800", "Oranje"), ("#BB8800", "Okergeel"), ("#008800", "Groen"), ("#004400", "Donkergroen"),
        ("#0000FF", "Blauw"), ("#000088", "Donkerblauw"), ("#8800BB", "Paars"), ("#BB0088", "Roze"),
    ]
    private static let sizes: [(Int, String)] = [(1, "Heel klein"), (2, "Klein"), (3, "Normaal"), (4, "Groot"), (5, "Groter"), (6, "Grootst")]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                tool("bold", "Vet") { value = BBCode.bold(value) }
                tool("italic", "Cursief") { value = BBCode.italic(value) }
                tool("underline", "Onderstrepen") { value = BBCode.underline(value) }
                if !pm {
                    tool("strikethrough", "Doorhalen") { value = BBCode.strike(value) }
                    tool("text.quote", "Citaat") { value = BBCode.quote(value) }
                }
                tool("link", "Link") { linkUrl = ""; linkLabel = ""; askLink = true }
                Menu {
                    Button("Opsomming") { value = BBCode.list(value, ordered: false) }
                    Button("Genummerd") { value = BBCode.list(value, ordered: true) }
                } label: { icon("list.bullet") }
                Menu {
                    ForEach(Self.colors, id: \.0) { c in Button(c.1) { value = BBCode.color(value, c.0) } }
                } label: { icon("paintpalette") }
                Menu {
                    ForEach(Self.sizes.prefix(pm ? 4 : Self.sizes.count), id: \.0) { s in Button(s.1) { value = BBCode.size(value, s.0) } }
                } label: { icon("textformat.size") }
                if hasSmileys { tool("face.smiling", "Smileys", action: onSmileys) }
                if canAttach {
                    PhotosPicker(selection: $photoItems, maxSelectionCount: max(1, maxPhotos), matching: .images) { icon("photo") }
                    tool("paperclip", "Bestand", action: onFile)
                }
                if pm { tool("photo.badge.plus", "Afbeelding (adres)") { linkUrl = ""; askUrl = .image } }
                if !pm { Menu {
                    Button("Afbeelding (adres)") { linkUrl = ""; askUrl = .image }
                    Button("Video (adres)") { linkUrl = ""; askUrl = .video }
                    Button("Code") { value = BBCode.code(value) }
                    Button("Spoiler") { value = BBCode.spoiler(value) }
                    Button("Centreren") { value = BBCode.center(value) }
                } label: { icon("ellipsis.circle") } }
                if canPreview {
                    Button("Voorbeeld", action: onPreview).buttonStyle(.bordered).padding(.leading, 6)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
        }
        .alert("Link", isPresented: $askLink) {
            TextField("Adres", text: $linkUrl).plainInput()
            TextField("Tekst (mag leeg)", text: $linkLabel)
            Button("Invoegen") { if !linkUrl.trimmed.isEmpty { value = BBCode.link(value, url: linkUrl, label: linkLabel) } }
            Button("Annuleer", role: .cancel) {}
        }
        .alert(askUrl?.rawValue ?? "", isPresented: Binding(get: { askUrl != nil }, set: { if !$0 { askUrl = nil } })) {
            TextField("Adres", text: $linkUrl).plainInput()
            Button("Invoegen") {
                guard !linkUrl.trimmed.isEmpty, let k = askUrl else { return }
                value = k == .image ? (pm ? BBCode.pmImage(value, url: linkUrl) : BBCode.image(value, url: linkUrl))
                    : BBCode.video(value, url: linkUrl)
            }
            Button("Annuleer", role: .cancel) {}
        }
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name).frame(width: 36, height: 34).contentShape(Rectangle())
    }

    private func tool(_ name: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { icon(name) }.accessibilityLabel(label).buttonStyle(.plain).foregroundStyle(.tint)
    }
}

private struct AttachmentChip: View {
    let title: String
    let thumbURL: String?
    let thumbData: Data?
    let crossed: Bool
    let insertTitle: String?
    let onInsert: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let thumbData, let img = imageFromData(thumbData) { img.resizable().scaledToFill() }
                else if let thumbURL, let u = URL(string: thumbURL) {
                    RemoteImage(url: u, maxPoints: 56) { $0.resizable().scaledToFill() } placeholder: { Color.secondary.opacity(0.2) }
                } else { Image(systemName: "doc").font(.title2).foregroundStyle(.secondary) }
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .opacity(crossed ? 0.4 : 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption).lineLimit(1).strikethrough(crossed).frame(maxWidth: 130, alignment: .leading)
                HStack(spacing: 10) {
                    if let insertTitle { Button(insertTitle, action: onInsert).font(.caption.bold()) }
                    Button(crossed ? "Houden" : "Weg", role: crossed ? nil : .destructive, action: onRemove).font(.caption)
                }
            }
        }
        .padding(6)
        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// De smileys van het forum.
private struct SmileySheet: View {
    let smileys: [Smiley]
    let onPick: (String) -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 12) {
                ForEach(smileys, id: \.code) { s in
                    Button { onPick(s.code) } label: {
                        RemoteImage(url: URL(string: s.image), maxPoints: 30) { $0.resizable().scaledToFit() } placeholder: { Text(s.code).font(.caption2) }
                            .frame(width: 30, height: 30)
                            .frame(width: 48, height: 48)
                    }
                    .accessibilityLabel(s.code)
                }
            }
            .padding()
        }
    }
}

/// Voorbeeld: het forum maakt de tekst op zoals hij geplaatst zou worden (er wordt niets geplaatst).
private struct PreviewSheet: View {
    let text: String
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var blocks: [Block]?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                if let blocks {
                    BlocksView(blocks: blocks).padding()
                } else if let error {
                    Text(error).foregroundStyle(.secondary).padding()
                } else {
                    ProgressView().padding(40)
                }
            }
            .readingTextSize()
            .readingWidth()
            .navigationTitle("Voorbeeld")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Klaar") { dismiss() } } }
        }
        .task {
            do { blocks = try await app.client.preview(text) } catch { self.error = describe(error) }
        }
    }
}

/// Een gekozen foto als tijdelijk bestand (in plaats van als Data in het geheugen); wordt na het verkleinen gewist.
struct PickedPhotoFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + received.file.lastPathComponent)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return Self(url: copy)
        }
    }
}
