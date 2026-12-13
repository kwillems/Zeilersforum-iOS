import SwiftUI
import ZeilersforumKit

/// Bovenaan Recent in Lime: een begroeting met het aantal nieuwe berichten, een groot geel blok met nieuwe reacties
/// in jouw onderwerpen (niet ingelogd: de drukste categorie), twee kleine tegels (privéberichten en Mijn
/// onderwerpen) en de periodekeuze. Zoals LimeHeader in de Android-app.
struct LimeHeader: View {
    /// De onderwerpen van Recent.
    let topics: [TopicSummary]
    /// Telt het verversen van Recent; dan ook de eigen onderwerpen opnieuw ophalen.
    let reloads: Int

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @Environment(\.selectTab) private var selectTab
    @AppStorage(Settings.recentPeriodKey) private var periodRaw = RecentPeriod.sinceLastVisit.rawValue
    /// Onderwerpen waaraan je hebt meegedaan; nil zolang ze nog laden.
    @State private var mine: [TopicSummary]?
    @State private var mineFetched = Date.distantPast

    private var period: RecentPeriod { RecentPeriod(rawValue: periodRaw) ?? .sinceLastVisit }
    private var loggedIn: Bool { app.status.username != nil }

    var body: some View {
        let withNew = topics.filter { $0.newCount > 0 }
        let newTotal = withNew.reduce(0) { $0 + $1.newCount }
        VStack(alignment: .leading, spacing: 0) {
            Text(hello).font(.subheadline).foregroundStyle(ZfColor.zfSecondary)
            // Op één regel, zodat de onderwerpen hoger op het scherm beginnen.
            HStack(alignment: .firstTextBaseline) {
                Group {
                    if newTotal > 0 {
                        Text("\(newTotal) nieuw") + Text(" in \(withNew.count) " + (withNew.count == 1 ? "onderwerp" : "onderwerpen"))
                            .foregroundStyle(ZfColor.zfSecondary)
                    } else {
                        Text("Alles gelezen")
                    }
                }
                .font(.title2.weight(.semibold))
                .tracking(-0.5)
                .foregroundStyle(ZfColor.zfText)
                .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                // Precies waar je de tellers ziet: alles in één keer als gelezen markeren (met bevestiging).
                if loggedIn && newTotal > 0 {
                    Button("Markeer als gelezen") { app.askMarkAllRead = true }.font(.subheadline)
                }
            }
            .padding(.top, 2)

            GeometryReader { g in
                let big = (g.size.width - 8) * 1.3 / 2.3
                HStack(spacing: 8) {
                    bigBlock.frame(width: big, height: g.size.height)
                    VStack(spacing: 8) {
                        LimeTile(value: loggedIn ? String(app.status.pmUnread ?? 0) : "–",
                                 label: app.status.pmUnread == 1 ? "privébericht" : "privéberichten",
                                 background: ZfColor.zfBlue, foreground: ZfColor.zfOnAccent) { selectTab(.messages) }
                        LimeTile(value: "Mijn", label: "onderwerpen",
                                 background: ZfColor.zfChip, foreground: ZfColor.zfOnChip) { selectTab(.mine) }
                    }
                }
            }
            .frame(height: 132)
            .padding(.top, 14)

            // "Recent" met rechts de periode als keuzemenu.
            HStack {
                Text("Recent").font(.headline).foregroundStyle(ZfColor.zfText)
                Spacer()
                Menu {
                    Picker("Periode", selection: $periodRaw) {
                        ForEach(RecentPeriod.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                } label: {
                    HStack(spacing: 2) {
                        Text(period.label)
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(ZfColor.zfSecondary)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                }
            }
            .padding(.top, 16)
        }
        .padding(.horizontal, 6).padding(.bottom, 4)
        .task(id: "\(reloads)-\(loggedIn)") { await loadMine() }
    }

    private var hello: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 6...11: "Goedemorgen"
        case 12...17: "Goedemiddag"
        case 18...23: "Goedenavond"
        default: "Goedenacht"
        }
    }

    /// Je onderwerpen met nieuwe berichten; wat je na het ophalen al las, telt niet meer.
    private var mineNew: [TopicSummary] {
        (mine ?? []).filter { t in t.newCount > 0 && (app.readAt[t.id] ?? .distantPast) < mineFetched }
    }

    private func loadMine() async {
        guard loggedIn else { mine = nil; return }
        if let p = try? await app.client.topicList(ForumClient.myPostedUrl, page: 1, needsLogin: true) {
            mine = p.topics
            mineFetched = Date()
        } else if mine == nil {
            mine = []
        }
    }

    private func blockSubtitle(busiest: Int?) -> String? {
        if !loggedIn { return busiest.map { "\($0) " + ($0 == 1 ? "onderwerp" : "onderwerpen") + " met nieuwe berichten" } }
        return mine == nil ? nil : "Tik voor Mijn onderwerpen"
    }

    /// Het grote gele blok, met de zeilen groot en vaag rechts als watermerk.
    private var bigBlock: some View {
        let new = mineNew
        let busiest = loggedIn ? nil : Dictionary(grouping: topics.filter { !$0.category.isEmpty }, by: \.category)
            .max { $0.value.count < $1.value.count }
        return ZStack(alignment: .topLeading) {
            Color.clear
            if loggedIn && !new.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Nieuw in jouw onderwerpen").font(.caption.weight(.medium)).padding(.bottom, 4)
                    ForEach(new.prefix(3)) { t in
                        Button {
                            navigate(Route.topic(url: t.url, title: t.title, newCount: t.newCount, replies: t.replies))
                        } label: {
                            HStack(spacing: 0) {
                                Text("+\(t.newCount)").font(.headline.bold()).frame(minWidth: 34, alignment: .leading)
                                Text(t.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 14).padding(.trailing, 10).padding(.top, 12).padding(.bottom, 6)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Text(loggedIn ? "Jouw onderwerpen" : "Drukst · \(period.label.lowercased())").font(.caption.weight(.medium))
                    Spacer(minLength: 0)
                    Text(!loggedIn ? (busiest?.key ?? "Nog niets") : mine == nil ? "Even kijken…" : "Geen nieuwe reacties")
                        .font(.headline).lineLimit(2)
                    if let sub = blockSubtitle(busiest: busiest?.value.count) {
                        Text(sub).font(.caption.weight(.medium)).lineLimit(1)
                    }
                }
                .padding(14)
            }
        }
        .foregroundStyle(Color.onVolt)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            // De zeilen groot en vaag rechts, als watermerk; het blok snijdt ze af.
            Color.volt.overlay(alignment: .trailing) {
                SailsShape().fill(Color.onVolt.opacity(0.12))
                    .frame(width: 210, height: 330)
                    .offset(x: 40, y: 6)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .contentShape(RoundedRectangle(cornerRadius: 24))
        .onTapGesture { if loggedIn && new.isEmpty { selectTab(.mine) } }
    }
}

/// Een kleine tegel naast het gele blok: groot getal of woord, met een klein label eronder.
private struct LimeTile: View {
    let value: String
    let label: String
    let background: ZfColor
    let foreground: ZfColor
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Text(value).font(.title3.weight(.semibold))
                Text(label).font(.caption2).opacity(0.75)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(background, in: RoundedRectangle(cornerRadius: 24))
            .contentShape(RoundedRectangle(cornerRadius: 24))
        }
        .buttonStyle(.plain)
    }
}
