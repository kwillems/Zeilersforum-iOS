import SwiftUI
import ZeilersforumKit

/// Toont de inhoud van een bericht: tekst, foto's, citaten en video-links.
struct BlocksView: View {
    let blocks: [Block]
    /// Tik op een foto: het adres van de grote versie (de link eromheen) of de foto zelf.
    var onImage: (String) -> Void = { _ in }
    var depth = 0
    /// Alleen plaatjes van het forum zelf vanzelf laden; andere pas na een tik (privéberichten, veiligheidscheck
    /// 13 december 2026, V-01: anders ziet de server van de afzender wanneer en vanaf welk adres je het bericht opent).
    var onlyForumImagesAuto = false

    var body: some View {
        content.tint(ZfColor.zfLink)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .text(let html):
                    RichTextView(html: html)
                case .image(let src, let link):
                    PostImage(src: src, onlyForum: onlyForumImagesAuto) { onImage(bigImage(src: src, link: link)) }
                case .quote(let inner, let author):
                    QuoteBox(blocks: inner, author: author, onImage: onImage, depth: depth, onlyForumImagesAuto: onlyForumImagesAuto)
                case .spoiler(let title, let inner):
                    SpoilerBox(title: title, blocks: inner, onImage: onImage, depth: depth, onlyForumImagesAuto: onlyForumImagesAuto)
                case .video(let url):
                    if let u = URL(string: url) {
                        Link(destination: u) {
                            Label(u.host()?.contains("youtube") == true ? "Video op YouTube bekijken" : "Video bekijken",
                                  systemImage: "play.rectangle.fill")
                                .padding(.vertical, 8).padding(.horizontal, 12)
                                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
        }
    }

    /// Een foto met een link naar een plaatje eromheen: dan is de link de grote versie.
    private func bigImage(src: String, link: String?) -> String {
        guard let link else { return src }
        let ext = (link.before("?") as NSString).pathExtension.lowercased()
        return ["jpg", "jpeg", "png", "gif", "webp"].contains(ext) || link.contains("/attachments/") ? link : src
    }
}

/// Een citaat, met de kop "X schreef:" als de schrijver bekend is. Een citaat van iemand die je negeert
/// is ingeklapt, met een knop om het toch te lezen.
private struct QuoteBox: View {
    let blocks: [Block]
    let author: String?
    let onImage: (String) -> Void
    let depth: Int
    let onlyForumImagesAuto: Bool

    @Environment(AppModel.self) private var app
    @State private var reveal = false

    var body: some View {
        Group {
            if let author, !reveal, app.ignored.contains(author) {
                HStack {
                    Text("Citaat van \(author) verborgen").foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button("Tonen") { reveal = true }.buttonStyle(.borderless)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if let author {
                        Text("\(author) schreef:").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    BlocksView(blocks: blocks, onImage: onImage, depth: depth + 1, onlyForumImagesAuto: onlyForumImagesAuto)
                }
            }
        }
        .font(.callout)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .leading) {
            Rectangle().fill(ZfColor.zfBlue.opacity(0.6)).frame(width: 3)
                .clipShape(RoundedRectangle(cornerRadius: 1.5))
        }
    }
}

/// Een spoiler: een balk met de titel; de inhoud pas na een tik, net als op de site.
private struct SpoilerBox: View {
    let title: String?
    let blocks: [Block]
    let onImage: (String) -> Void
    let depth: Int
    let onlyForumImagesAuto: Bool

    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.2)) { open.toggle() } } label: {
                HStack(spacing: 10) {
                    Image(systemName: open ? "eye" : "eye.slash").foregroundStyle(.secondary)
                    Text(title ?? "Spoiler").fontWeight(.semibold).foregroundStyle(ZfColor.zfText)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Text(open ? "Verbergen" : "Tonen").foregroundStyle(ZfColor.zfBlue)
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(open ? "Verbergt de inhoud" : "Toont de inhoud")
            if open {
                BlocksView(blocks: blocks, onImage: onImage, depth: depth + 1, onlyForumImagesAuto: onlyForumImagesAuto)
                    .padding(.horizontal, 12).padding(.bottom, 12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.secondary.opacity(0.35), lineWidth: 1))
    }
}

/// Een foto in een bericht. Laadt meteen, alleen via wifi, of pas na een tik (Instellingen).
struct PostImage: View {
    let src: String
    var maxHeight: CGFloat = 420
    /// Alleen vanzelf laden als de foto van het forum komt (zie `BlocksView.onlyForumImagesAuto`).
    var onlyForum = false
    /// Hoe groot (in punten) de foto hooguit getoond wordt: een miniatuur, of de breedte van de leeskolom.
    static func maxPoints(forHeight h: CGFloat) -> CGFloat { h <= 120 ? 200 : 720 }
    let onTap: () -> Void

    @Environment(AppModel.self) private var app
    @AppStorage(Settings.imageModeKey) private var modeRaw = ImageMode.always.rawValue
    @State private var revealed = false

    private var autoLoad: Bool {
        if onlyForum && !ForumUrls.isForum(URL(string: src)) { return false }
        return switch ImageMode(rawValue: modeRaw) ?? .always {
        case .always: true
        case .wifiOnly: app.network.onWifi
        case .onTap: false
        }
    }

    var body: some View {
        if autoLoad || revealed {
            RemoteImage(url: URL(string: src), maxPoints: Self.maxPoints(forHeight: maxHeight)) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFit()
                        .frame(maxHeight: maxHeight)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                        .onTapGesture(perform: onTap)
                case .failure:
                    Label("Foto niet geladen", systemImage: "photo.badge.exclamationmark")
                        .font(.caption).foregroundStyle(.secondary)
                        .onTapGesture(perform: onTap)
                case .empty:
                    RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.12))
                        .frame(height: 180)
                        .overlay(ProgressView())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Button { revealed = true } label: {
                Label(externalHost.map { "Foto bekijken (\($0))" } ?? "Foto bekijken", systemImage: "photo")
                    .padding(.vertical, 8).padding(.horizontal, 12)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
        }
    }
}

extension PostImage {
    /// De server van een foto buiten het forum, zodat je ziet waar hij vandaan komt voordat je hem laadt.
    fileprivate var externalHost: String? {
        guard let host = URL(string: src)?.host(), !ForumUrls.isForumHost(host) else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// Ronde avatar (of een poppetje als er geen is).
struct Avatar: View {
    let url: String?
    var size: CGFloat = 40

    var body: some View {
        Group {
            if let url, let u = URL(string: url) {
                RemoteImage(url: u, maxPoints: size) { img in img.resizable().scaledToFill() } placeholder: { placeholder }
            } else { placeholder }
        }
        .frame(width: size, height: size)
        // Lichte ondergrond: veel avatars van het forum zijn een zwart silhouet op doorzichtig, onzichtbaar in het donker.
        .background(Color(white: 0.85))
        .clipShape(Circle())
    }

    private var placeholder: some View {
        Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary.opacity(0.5))
    }
}

/// Bijlagen onder een bericht: foto's als miniaturen, andere bestanden als links.
struct AttachmentsView: View {
    let attachments: [Attachment]
    let onImage: (String) -> Void

    var body: some View {
        let images = attachments.filter(\.isImage)
        let files = attachments.filter { !$0.isImage }
        VStack(alignment: .leading, spacing: 8) {
            if !images.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(images, id: \.url) { a in
                        PostImage(src: a.thumb ?? a.url, maxHeight: 96) { onImage(a.url) }
                            .frame(width: 96, height: 96)
                            .clipped()
                    }
                }
            }
            ForEach(files, id: \.url) { a in
                if let u = URL(string: a.url) {
                    Link(destination: u) {
                        Label(a.name.isEmpty ? u.lastPathComponent : a.name, systemImage: "doc")
                            .font(.subheadline)
                    }
                }
            }
        }
    }
}

/// Opgemaakte tekst: alinea's, en lijstpunten met het bolletje (of nummer) ernaast, zodat lange
/// punten netjes inspringen onder de tekst in plaats van onder het bolletje.
struct RichTextView: View {
    let html: String
    @ScaledMetric(relativeTo: .body) private var indent: CGFloat = 22
    /// Regelafstand zoals in de Android-app (22 bij letter 16, dus 1,375 × de lettergrootte). De lettergrootte zelf
    /// gebruikt al ±1,19 × de letter; dit is wat erbij moet. Schaalt mee, ook met de grotere leesletter op de iPad.
    @ScaledMetric(relativeTo: .body) private var lineGap: CGFloat = 3

    var body: some View {
        let paragraphs = RichText.paragraphs(html)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { i, p in
                paragraph(p)
                    .padding(.top, i == 0 ? 0 : spacing(before: p, after: paragraphs[i - 1]))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func paragraph(_ p: RichParagraph) -> some View {
        switch p {
        case .text(let t):
            Text(t)
                .lineSpacing(lineGap)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .item(let marker, let depth, let t):
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(marker)
                    .monospacedDigit()
                    .frame(width: indent, alignment: .leading)
                Text(t)
                    .lineSpacing(lineGap)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(depth) * indent)
        case .table(let rows, let header):
            TableView(rows: rows, header: header)
        }
    }

    /// Weinig ruimte tussen punten van een lijst, wat meer tussen alinea's en rond een lijst.
    private func spacing(before p: RichParagraph, after prev: RichParagraph) -> CGFloat {
        switch (prev, p) {
        case (.item, .item): return 4
        default: return 8
        }
    }
}

/// Een tabel uit een bericht: kolommen naast elkaar, lange cellen lopen door binnen hun kolom.
/// De koprij vet, lijntjes tussen de rijen.
struct TableView: View {
    let rows: [[AttributedString]]
    let header: Bool

    private var columns: Int { rows.map(\.count).max() ?? 0 }

    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                if r > 0 {
                    Divider().gridCellUnsizedAxes(.horizontal)
                }
                GridRow {
                    ForEach(0..<columns, id: \.self) { c in
                        Text(c < row.count ? row[c] : AttributedString(""))
                            .font(.callout)
                            .fontWeight(header && r == 0 ? .semibold : nil)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))
    }
}
