import SwiftUI
import ZeilersforumKit

/// Tabblad Zoeken: hele bericht of alleen titels; afgelopen jaar of alles
/// (alles doorzoeken duurt op het forum zo'n 20 seconden).
struct SearchView: View {
    @Environment(AppModel.self) private var app
    @AppStorage(Settings.searchPeriodKey) private var periodRaw = SearchPeriod.year.rawValue
    @State private var query = ""
    @State private var titleOnly = false
    @State private var results: [SearchResult] = []
    @State private var page = 0
    @State private var totalPages = 1
    @State private var total = 0
    @State private var searching = false
    @State private var error: String?
    @State private var searched: String?

    private var period: SearchPeriod { SearchPeriod(rawValue: periodRaw) ?? .year }

    var body: some View {
        List {
            Section {
                Picker("Zoeken in", selection: $titleOnly) {
                    Text("Hele bericht").tag(false)
                    Text("Alleen titels").tag(true)
                }
                .pickerStyle(.segmented)
                Picker("Periode", selection: $periodRaw) {
                    ForEach(SearchPeriod.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                if period == .all {
                    Text("Alles doorzoeken duurt op het forum zo'n 20 seconden.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let searched, !searching || !results.isEmpty {
                Section(results.isEmpty ? "" : "\(total) resultaten") {
                    if results.isEmpty, error == nil {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(period == .year ? "Niets gevonden in het afgelopen jaar" : "Niets gevonden voor “\(searched)”")
                            if period == .year {
                                Button("Zoek in alles") { periodRaw = SearchPeriod.all.rawValue; Task { await search() } }
                            }
                        }
                    }
                    ForEach(results) { r in
                        NavButton(route: Route.topic(url: r.url, title: r.title), before: {
                            let u = r.url
                            Task { await app.client.prefetchTopicPage(u) }
                        }) { SearchRow(result: r) }
                            .onAppear { if isNearEnd(r.id, in: results.map(\.id), ahead: 10) { Task { await loadMore() } } }
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
            if searching { HStack { Spacer(); ProgressView(); Spacer() } }
        }
        .readingTextSize()
        .navigationTitle("Zoeken")
        .alwaysSearchable(text: $query, prompt: "Zoek op het forum")
        .onSubmit(of: .search) { Task { await search() } }
        .onChange(of: titleOnly) { if searched != nil { Task { await search() } } }
        .onChange(of: periodRaw) { if searched != nil { Task { await search() } } }
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true
        error = nil
        results = []
        searched = q
        defer { searching = false }
        do {
            let p = try await app.client.search(query: q, titleOnly: titleOnly, page: 1, period: period)
            results = p.results; page = p.page; totalPages = p.totalPages; total = p.total
        } catch { self.error = describe(error) }
    }

    private func loadMore() async {
        guard !searching, page < totalPages, let q = searched else { return }
        searching = true
        defer { searching = false }
        if let p = try? await app.client.search(query: q, titleOnly: titleOnly, page: page + 1, period: period) {
            let known = Set(results.map(\.id))
            results += p.results.filter { !known.contains($0.id) }
            page = p.page; totalPages = p.totalPages
        }
    }
}

struct SearchRow: View {
    let result: SearchResult

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(result.title).font(.headline).lineLimit(2)
            Text(RichText.plain(result.snippetHtml))
                .font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
            HStack(spacing: 4) {
                Text(result.author).fontWeight(.medium)
                Text("·")
                Text(result.dateAgo.isEmpty ? result.date : result.dateAgo)
                Spacer()
                Text(result.category).foregroundStyle(ZfColor.zfBlue).lineLimit(1)
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}
