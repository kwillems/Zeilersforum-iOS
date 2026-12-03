import SwiftUI
import ZeilersforumKit

/// Tabblad Berichten: alleen voor leden.
struct MessagesTab: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if app.status.username == nil {
            LoginPrompt(text: "Log in om je privéberichten te lezen en te versturen.")
                .navigationTitle("Berichten")
        } else {
            MessagesView()
        }
    }
}

/// Privéberichten (uddeIM): postvak in en verzonden.
struct MessagesView: View {
    @Environment(AppModel.self) private var app
    @State private var box = PmBox.inbox
    @State private var items: [PmSummary] = []
    @State private var page = 0
    @State private var totalPages = 1
    @State private var loading = false
    @State private var error: String?
    @State private var compose: ComposeKind?

    /// Postvak in: berichten van leden die je negeert weglaten.
    private var shown: [PmSummary] {
        guard box == .inbox, !app.ignored.keys.isEmpty else { return items }
        return items.filter { !app.ignored.contains($0.partner) }
    }

    var body: some View {
        List {
            ForEach(shown) { m in
                NavButton(route: Route.pm(id: m.id, box: box, partner: m.partner), before: {
                    let (id, b) = (m.id, box)
                    Task { await app.client.prefetchPm(id, box: b) }
                }) { PmRow(item: m, box: box) }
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
            }
            .pickerStyle(.segmented)
            .readingColumn()
            .padding(.horizontal).padding(.vertical, 6)
            .background(.bar)
        }
        .overlay {
            if shown.isEmpty {
                if let error { ErrorView(message: error) { Task { await reload() } } }
                else if loading { ProgressView() }
                else if page > 0 { ContentUnavailableView("Geen berichten", systemImage: "envelope.open") }
            }
        }
        .navigationTitle("Privéberichten")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { compose = .pmNew(to: nil) } label: { Label("Nieuw bericht", systemImage: "square.and.pencil") }
            }
        }
        .sheet(item: $compose) { kind in ComposeView(kind: kind) { _ in Task { await reload() } } }
        .refreshable { await reload() }
        .task(id: box) { items = []; page = 0; await reload() }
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
                    BlocksView(blocks: m.blocks) { gallery = Gallery(urls: [$0], index: 0) }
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
            Button("Verwijderen", role: .destructive) { Task { await delete() } }
        }
        .sheet(item: $compose) { kind in ComposeView(kind: kind) { _ in } }
        .galleryCover(item: $gallery)
        .task { if message == nil { await load() } }
    }

    private func load() async {
        do { message = try await app.client.pmMessage(id, box: box); error = nil }
        catch { self.error = describe(error) }
    }

    private func delete() async {
        do { try await app.client.pmDelete(id, box: box); dismiss() }
        catch { self.error = describe(error) }
    }
}
