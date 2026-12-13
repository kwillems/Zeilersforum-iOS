import SwiftUI
import ZeilersforumKit

/// Tabblad Berichten: alleen voor leden.
struct MessagesTab: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if app.status.username == nil {
            LoginPrompt(text: "Log in om je privéberichten te lezen en te versturen.")
                .accountAndSettingsButtons()
                .navigationTitle("Berichten")
        } else {
            MessagesView(asTab: true)
        }
    }
}

/// Zo werkt de prullenbak van uddeIM op de site (geldt voor postvak in en verzonden).
enum PmTrash {
    static let note = "Ze gaan naar de prullenbak op de site en worden daar na 48 uur definitief verwijderd."
}

/// Verwijderen vanuit een geopend bericht, uitgevoerd door de lijst.
struct PmDeleteRequest: Equatable {
    let id: String
    let box: PmBox
}

/// Privéberichten (uddeIM): postvak in en verzonden.
struct MessagesView: View {
    /// Geopend als tabblad Berichten (met tandwiel en avatar), niet vanuit Recent.
    var asTab = false
    @Environment(AppModel.self) private var app
    @State private var box = PmBox.inbox
    @State private var items: [PmSummary] = []
    @State private var page = 0
    @State private var totalPages = 1
    @State private var loading = false
    @State private var error: String?
    @State private var compose: ComposeKind?
    /// Meerdere berichten selecteren ("Selecteer"): de aangevinkte ids.
    @State private var selecting = false
    @State private var selection = Set<String>()
    @State private var confirmBulk = false
    /// Net verwijderd, wacht nog op "Ongedaan maken" ("box:id"); pas daarna gaat het naar het forum.
    @State private var pending = Set<String>()
    @State private var pendingBatch: [(id: String, box: PmBox)] = []
    @State private var pendingTask: Task<Void, Never>?
    /// De sessie waarin de wachtende verwijdering werd gepland (hertoets 3).
    @State private var pendingSession: Task<Int, Never>?
    @State private var banner: String?
    @State private var deleteError: String?
    /// Korte melding na terugzetten uit de prullenbak.
    @State private var restoredBanner: String?

    private static func key(_ id: String, _ box: PmBox) -> String { "\(box):\(id)" }

    /// Postvak in: berichten van leden die je negeert weglaten. Net verwijderde berichten ook.
    private var shown: [PmSummary] {
        let visible = pending.isEmpty ? items : items.filter { !pending.contains(Self.key($0.id, box)) }
        guard box == .inbox, !app.ignored.keys.isEmpty else { return visible }
        return visible.filter { !app.ignored.contains($0.partner) }
    }

    var body: some View {
        List {
            if box == .trash && !shown.isEmpty {
                Text("Verwijderde berichten blijven hier 48 uur staan. Om een bericht te lezen, zet je het terug.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .listRowSeparator(.hidden)
            }
            ForEach(shown) { m in
                Group {
                    if box == .trash {
                        TrashRow(item: m) { restore(m) }
                    } else if selecting {
                        let on = selection.contains(m.id)
                        Button {
                            if on { selection.remove(m.id) } else { selection.insert(m.id) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .font(.title3).foregroundStyle(on ? AnyShapeStyle(ZfColor.zfBlue) : AnyShapeStyle(.secondary))
                                PmRow(item: m, box: box)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    } else {
                        NavButton(route: Route.pm(id: m.id, box: box, partner: m.partner), before: {
                            let (id, b) = (m.id, box)
                            Task { await app.client.prefetchPm(id, box: b) }
                        }) { PmRow(item: m, box: box) }
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    if box == .trash {
                        Button { restore(m) } label: { Label("Zet terug", systemImage: "arrow.uturn.backward") }.tint(ZfColor.zfBlue)
                    } else {
                        Button(role: .destructive) { delete([m.id]) } label: { Label("Verwijder", systemImage: "trash") }
                    }
                }
                .onAppear { if isNearEnd(m.id, in: items.map(\.id), ahead: 10) { Task { await loadMore() } } }
            }
            if loading && !items.isEmpty { HStack { Spacer(); ProgressView(); Spacer() } }
        }
        .listStyle(.plain)
        .readingTextSize()
        .safeAreaInset(edge: .top) {
            Picker("Postvak", selection: $box) {
                Text("Postvak in").tag(PmBox.inbox)
                Text("Verzonden").tag(PmBox.outbox)
                Text("Prullenbak").tag(PmBox.trash)
            }
            .pickerStyle(.segmented)
            .readingColumn()
            .padding(.horizontal).padding(.vertical, 6)
            .background(.bar)
            .disabled(selecting)
        }
        .overlay {
            if shown.isEmpty {
                if let error { ErrorView(message: error) { Task { await reload() } } }
                else if loading { ProgressView() }
                else if page > 0 {
                    if box == .trash { ContentUnavailableView("De prullenbak is leeg", systemImage: "trash") }
                    else { ContentUnavailableView("Geen berichten", systemImage: "envelope.open") }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let banner {
                UndoBanner(text: banner) { undoDelete() }
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottom) {
            if let restoredBanner, banner == nil {
                Text(restoredBanner).font(.subheadline).foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(Color.black.opacity(0.85), in: Capsule())
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: banner)
        .animation(.easeOut(duration: 0.2), value: restoredBanner)
        .navigationTitle("Privéberichten")
        // Tandwiel en avatar vóór de eigen knoppen: dan komen ze als laatste, helemaal rechts. Alleen als tabblad.
        .accountAndSettingsButtons(asTab)
        .toolbar {
            // Zoals in Mail en Foto's: "Selecteer" rechtsboven; tijdens het selecteren links "Selecteer alles",
            // rechts de prullenbak en "Klaar" (op de plek van "Selecteer").
            if selecting {
                ToolbarItem(placement: .topBarLeading) {
                    let all = !shown.isEmpty && selection.count == shown.count
                    Button(all ? "Deselecteer alles" : "Selecteer alles") {
                        selection = all ? [] : Set(shown.map(\.id))
                    }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button(role: .destructive) { confirmBulk = true } label: {
                        Label(selection.isEmpty ? "Verwijder" : "Verwijder \(selection.count)", systemImage: "trash")
                    }
                    .disabled(selection.isEmpty)
                    Button("Klaar") { stopSelecting() }.fontWeight(.semibold)
                }
            } else {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { compose = .pmNew(to: nil) } label: { Label("Nieuw bericht", systemImage: "square.and.pencil") }
                    if box != .trash {
                        Button("Selecteer") { withAnimation { selecting = true } }.disabled(shown.isEmpty)
                    }
                }
            }
        }
        .confirmationDialog(selection.count == 1 ? "Bericht verwijderen?" : "\(selection.count) berichten verwijderen?",
                            isPresented: $confirmBulk, titleVisibility: .visible) {
            Button("Verwijderen", role: .destructive) { delete(Array(selection)); stopSelecting() }
        } message: { Text(PmTrash.note) }
        .alert("Verwijderen is niet gelukt", isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(deleteError ?? "") }
        .sheet(item: $compose) { kind in ComposeView(kind: kind) { _ in Task { await reload() } } }
        .refreshable { await reload() }
        .task(id: box) { stopSelecting(); items = []; page = 0; await reload() }
        .onDisappear { commitPending() }
        .onChange(of: app.pmDeleteRequest) { _, r in
            guard let r else { return }
            app.pmDeleteRequest = nil
            delete([r.id], in: r.box)
        }
    }

    private func stopSelecting() {
        withAnimation { selecting = false }
        selection = []
    }

    /// Verwijderen met "Ongedaan maken": meteen uit de lijst, na een paar seconden echt naar het forum.
    private func delete(_ ids: [String], in box: PmBox? = nil) {
        guard !ids.isEmpty else { return }
        commitPending()
        let target = box ?? self.box
        let batch = ids.map { (id: $0, box: target) }
        pendingBatch = batch
        // De sessie waarin dit werd gepland; na uitloggen of wisselen gaat het niet meer door (hertoets 3).
        let planned = Task { await app.client.currentSession() }
        withAnimation { pending.formUnion(batch.map { Self.key($0.id, $0.box) }) }
        banner = ids.count == 1 ? "Bericht verwijderd" : "\(ids.count) berichten verwijderd"
        pendingTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if Task.isCancelled { return }
            await commit(batch, session: await planned.value)
        }
        pendingSession = planned
    }

    private func undoDelete() {
        pendingTask?.cancel(); pendingTask = nil
        let batch = pendingBatch; pendingBatch = []
        withAnimation { pending.subtract(batch.map { Self.key($0.id, $0.box) }) }
        banner = nil
    }

    /// Prullenbak: een bericht terugzetten in postvak in of verzonden.
    private func restore(_ m: PmSummary) {
        let key = Self.key(m.id, .trash)
        withAnimation { _ = pending.insert(key) }
        banner = nil
        Task {
            do {
                try await app.client.pmRestore(m.id)
                restoredBanner = m.sent ? "Teruggezet in verzonden" : "Teruggezet in postvak in"
            } catch { deleteError = describe(error) }
            await reload()
            pending.remove(key)
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            restoredBanner = nil
        }
    }

    /// Een verwijdering die nog wacht, nu meteen uitvoeren (bij een nieuwe verwijdering of weggaan).
    private func commitPending() {
        let batch = pendingBatch
        guard !batch.isEmpty else { return }
        pendingTask?.cancel(); pendingTask = nil
        let planned = pendingSession
        Task { await commit(batch, session: await planned?.value) }
    }

    private func commit(_ batch: [(id: String, box: PmBox)], session: Int?) async {
        if pendingBatch.map(\.id) == batch.map(\.id) { pendingBatch = []; banner = nil }
        var failed: String?
        for b in batch {
            do { try await app.client.pmDelete(b.id, box: b.box, session: session) } catch { failed = describe(error) }
        }
        await reload()
        pending.subtract(batch.map { Self.key($0.id, $0.box) })
        if let failed { deleteError = failed }
    }

    private func reload() async {
        loading = true
        defer { loading = false }
        do {
            let p = try await app.client.pmList(box, page: 1)
            items = p.items; page = p.page; totalPages = p.totalPages; error = nil
            if box == .inbox && p.page == 1 { await app.client.setPmUnread(p.items.filter(\.unread).count) }
        } catch { if items.isEmpty { self.error = describe(error) } }
    }

    private func loadMore() async {
        guard !loading, page < totalPages else { return }
        loading = true
        defer { loading = false }
        if let p = try? await app.client.pmList(box, page: page + 1) {
            let known = Set(items.map(\.id))
            items += p.items.filter { !known.contains($0.id) }
            page = p.page; totalPages = p.totalPages
        }
    }
}

/// Eén regel in de prullenbak: van of aan wie, de eerste woorden, wanneer verwijderd, en "Zet terug".
private struct TrashRow: View {
    let item: PmSummary
    let restore: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text((item.sent ? "Aan " : "Van ") + item.partner).font(.subheadline.weight(.semibold))
                Text(item.preview).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                Text("Verwijderd \(item.date)").font(.caption).foregroundStyle(.tertiary)
            }
            Spacer()
            Button("Zet terug", action: restore).buttonStyle(.bordered).font(.subheadline)
        }
        .padding(.vertical, 2)
    }
}

private struct PmRow: View {
    let item: PmSummary
    let box: PmBox

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(item.unread ? AnyShapeStyle(ZfColor.zfBlue) : AnyShapeStyle(Color.clear)).frame(width: 8, height: 8).padding(.top, 6)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text((box == .outbox ? "Aan " : "") + item.partner)
                        .font(.subheadline.weight(item.unread ? .bold : .semibold))
                    if item.partnerOnline { Circle().fill(.green).frame(width: 7, height: 7) }
                    Spacer()
                    Text(item.date).font(.caption).foregroundStyle(.secondary)
                }
                Text(item.preview).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                if box == .outbox && item.unread {
                    Text("Nog niet gelezen").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct PmView: View {
    let id: String
    let box: PmBox
    let partner: String

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var message: PmMessage?
    @State private var error: String?
    @State private var compose: ComposeKind?
    @State private var gallery: Gallery?
    @State private var confirmDelete = false

    var body: some View {
        ScrollView {
            if let m = message {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Avatar(url: m.avatar, size: 44)
                        VStack(alignment: .leading) {
                            Text((box == .outbox ? "Aan " : "Van ") + (m.partner.isEmpty ? partner : m.partner)).font(.headline)
                            Text(m.date).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    BlocksView(blocks: m.blocks, onImage: { gallery = Gallery(urls: [$0], index: 0) }, onlyForumImagesAuto: true)
                }
                .padding()
                .readingTextSize()
                .readingColumn()
            }
        }
        .overlay {
            if message == nil {
                if let error { ErrorView(message: error) { Task { await load() } } } else { ProgressView() }
            }
        }
        .navigationTitle(partner)
        .inlineTitle()
        .toolbar {
            if let m = message, let form = m.replyForm {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button { compose = .pmReply(form: form, partner: m.partner, quote: nil) } label: {
                            Label("Beantwoorden", systemImage: "arrowshape.turn.up.left")
                        }
                        Button {
                            compose = .pmReply(form: form, partner: m.partner, quote: "[quote]\(m.plainText)[/quote]\n")
                        } label: { Label("Beantwoorden met citaat", systemImage: "quote.bubble") }
                    } label: { Label("Beantwoorden", systemImage: "arrowshape.turn.up.left") }
                }
            }
            if message != nil {
                ToolbarItem(placement: .destructiveAction) {
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Verwijderen", systemImage: "trash") }
                }
            }
        }
        .confirmationDialog("Bericht verwijderen?", isPresented: $confirmDelete, titleVisibility: .visible) {
            // Terug naar de lijst; die verwijdert het, met "Ongedaan maken" (zoals bij vegen).
            Button("Verwijderen", role: .destructive) { app.pmDeleteRequest = PmDeleteRequest(id: id, box: box); dismiss() }
        } message: { Text("Het bericht gaat naar de prullenbak op de site en wordt daar na 48 uur definitief verwijderd.") }
        .sheet(item: $compose) { kind in ComposeView(kind: kind) { _ in } }
        .galleryCover(item: $gallery)
        .task { if message == nil { await load() } }
    }

    private func load() async {
        do { message = try await app.client.pmMessage(id, box: box); error = nil }
        catch { self.error = describe(error) }
    }

}
