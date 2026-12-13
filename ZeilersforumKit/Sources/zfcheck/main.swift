import Foundation
import SwiftSoup
import ZeilersforumKit

// Controleert de parser. Zonder Xcode te gebruiken: `swift run zfcheck` (in de map ZeilersforumKit).
//  - Opgeslagen pagina's staan in Fixtures/ (niet in git: het is inhoud van het forum). Ontbreekt er
//    een, dan wordt die controle overgeslagen. Opnieuw ophalen: `swift run zfcheck --fetch`.
//  - `--live` haalt de pagina's als gast van de echte site en controleert die.

var failures = 0
var passed = 0
var skipped = 0

func check(_ ok: Bool, _ what: String, file: String = #file, line: Int = #line) {
    if ok { passed += 1 } else { failures += 1; print("  ✗ \(what)  (regel \(line))") }
}

let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures")

let args = CommandLine.arguments
let live = args.contains("--live")
let fetch = args.contains("--fetch")

let topicUrl = "https://zeilersforum.nl/index.php/forum-hoofdmenu-37/82-algemene-vragen-techniek-onderhoud/611296-winterklaar-maken?start=125"
let categoryUrl = "https://zeilersforum.nl/index.php/forum-125/fotoboek"
let searchUrl = ForumClient.searchUrl(query: "fok", titleOnly: false, user: "", page: 1, period: .year)

let pages: [(String, String)] = [
    ("recent.html", ForumClient.componentUrl(ForumClient.recentUrl)),
    ("index.html", ForumClient.componentUrl(ForumClient.indexUrl)),
    ("category.html", ForumClient.componentUrl(categoryUrl)),
    ("topic.html", ForumClient.componentUrl(topicUrl)),
    ("search.html", ForumClient.componentUrl(searchUrl)),
    ("home.html", "https://zeilersforum.nl/"),
    ("loginform.html", ForumClient.loginFormUrl),
]

func download(_ url: String) -> String? {
    var req = URLRequest(url: URL(string: url)!)
    req.setValue(ForumClient.userAgent, forHTTPHeaderField: "User-Agent")
    let sem = DispatchSemaphore(value: 0)
    var out: String?
    URLSession.shared.dataTask(with: req) { d, _, _ in out = d.flatMap { String(data: $0, encoding: .utf8) }; sem.signal() }.resume()
    sem.wait()
    return out.map(ForumParser.withoutComponent)
}

var liveCache: [String: String] = [:]
if live || fetch {
    for (name, url) in pages {
        guard let html = download(url) else { print("  ophalen mislukt: \(url)"); continue }
        liveCache[name] = html
        if fetch {
            try? FileManager.default.createDirectory(at: fixtures, withIntermediateDirectories: true)
            try? html.write(to: fixtures.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
    }
    if fetch { print("Opgeslagen in \(fixtures.path)") }
}

func page(_ name: String) -> String? {
    if let h = liveCache[name] { return h }
    if let h = try? String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8) {
        return ForumParser.withoutComponent(h)
    }
    return nil
}

func section(_ title: String, _ needs: String? = nil, _ body: (String) throws -> Void) {
    print("• \(title)")
    if let needs {
        guard let html = page(needs) else { skipped += 1; print("  (overgeslagen: \(needs) ontbreekt)"); return }
        do { try body(html) } catch { failures += 1; print("  ✗ fout: \(error)") }
    } else {
        do { try body("") } catch { failures += 1; print("  ✗ fout: \(error)") }
    }
}

// MARK: - Opgeslagen / echte pagina's

section("Recente discussies", "recent.html") { html in
    let p = ForumParser.parseTopics(html, url: ForumClient.recentUrl)
    check(p.topics.count == 40, "40 onderwerpen (kreeg \(p.topics.count))")
    check(p.perPage == 40, "40 per pagina")
    check(p.totalPages >= 2, "meerdere pagina's")
    if let t = p.topics.first {
        check(!t.title.isEmpty && t.url.hasPrefix("https://zeilersforum.nl/"), "titel en adres")
        check(!t.author.isEmpty && !t.lastPostBy.isEmpty, "auteur en laatste schrijver")
        check(!t.url.contains("tmpl=component"), "geen tmpl=component in links")
        print("  eerste: \(t.title) — \(t.lastPostBy), \(t.lastPostAt) (\(t.replies) reacties)")
    } else { check(false, "geen onderwerpen") }
    check(!p.loggedIn, "als gast niet ingelogd")
}

section("Forumindex", "index.html") { html in
    let s = ForumParser.parseIndex(html, url: ForumClient.indexUrl)
    check(!s.isEmpty, "secties gevonden")
    check(s.allSatisfy { !$0.categories.isEmpty }, "elke sectie heeft categorieën")
    print("  \(s.count) secties, \(s.flatMap(\.categories).count) categorieën; eerste: \(s.first?.name ?? "-")")
}

section("Categorie", "category.html") { html in
    let p = ForumParser.parseTopics(html, url: categoryUrl)
    check(!p.topics.isEmpty, "onderwerpen")
    check(!p.title.isEmpty, "titel (\(p.title))")
    check(p.createUrl == nil, "als gast geen Nieuw onderwerp")
}

section("Onderwerp", "topic.html") { html in
    let p = try ForumParser.parseTopic(html, url: topicUrl)
    check(!p.posts.isEmpty, "berichten")
    check(p.page == 6, "pagina 6 (kreeg \(p.page))")
    check(p.perPage == 25, "25 per pagina")
    check(p.posts.allSatisfy { !$0.author.isEmpty && !$0.id.isEmpty }, "auteur en nummer bij elk bericht")
    check(p.posts.contains { $0.blocks.contains { if case .quote = $0 { return true } else { return false } } }, "citaten")
    check(p.readers == nil, "als gast geen 'Wie leest er mee?'")
    check(p.forumName == "Algemene vragen techniek & onderhoud", "forum uit kruimelpad (\(p.forumName))")
    check(p.replyUrl == nil, "als gast geen Reageer")
    print("  \(p.title): \(p.posts.count) berichten, pagina \(p.page)/\(p.totalPages)")
}

section("Zoeken", "search.html") { html in
    let p = ForumParser.parseSearch(html, url: ForumClient.searchUrlBase)
    check(p.results.count == 25, "25 resultaten (kreeg \(p.results.count))")
    check(p.total >= 25, "totaal (\(p.total))")
    check(p.results.allSatisfy { !$0.title.isEmpty && !$0.url.isEmpty }, "titel en adres")
}

section("Inlogformulier", "home.html") { html in
    let f = ForumParser.loginForm(html)
    check(f != nil, "inlogformulier gevonden")
    check(f?.action.hasPrefix("https://zeilersforum.nl/") == true, "actie (\(f?.action ?? "-"))")
    check(!(f?.fields.isEmpty ?? true), "verborgen velden")
    check(!ForumParser.isLoggedIn(html), "niet ingelogd")
}

section("Los inlogformulier", "loginform.html") { html in
    let f = ForumParser.loginForm(html)
    check(f != nil, "inlogformulier gevonden")
    check(f?.fields.contains { $0.0 == "return" && $0.1.hasPrefix("B:") } == true, "veld return als B:base64")
    let r = ForumClient.cbReturn("https://zeilersforum.nl/index.php/cb-login?tmpl=component")
    check(f?.fields.first { $0.0 == "return" }?.1 == r, "cbReturn gelijk aan het veld van de site: \(r)")
}

// MARK: - Zonder opgeslagen pagina's

section("Nieuw-teller in titel") { _ in
    let html = """
    <table id="kflattable"><tr>
    <td><a class="ktopic-title km" href="/index.php/forum-hoofdmenu-37/82-x/611296-winterklaar-maken">winterklaar maken<sup class="knewchar">(2 Nieuw)</sup></a></td>
    </tr><tr><td><a class="ktopic-title km" href="/index.php/forum-hoofdmenu-37/82-x/611297-ander">Ander onderwerp</a></td></tr></table>
    """
    let t = ForumParser.parseTopics(html, url: "https://zeilersforum.nl/").topics
    check(t.count == 2, "twee onderwerpen")
    check(t.first?.title == "winterklaar maken", "titel zonder teller (\(t.first?.title ?? "-"))")
    check(t.first?.newCount == 2, "teller 2")
    check(t.last?.newCount == 0, "geen teller")
    check(t.first?.id == "611296", "nummer")
}

section("tmpl=component uit links") { _ in
    let html = #"<a href="/x?tmpl=component&amp;start=25">2</a><a href="/y?tmpl=component">y</a><a href="/z?a=1&tmpl=component">z</a>"#
    let out = ForumParser.withoutComponent(html)
    check(out == #"<a href="/x?start=25">2</a><a href="/y">y</a><a href="/z?a=1">z</a>"#, "opgeschoond: \(out)")
    check(ForumClient.componentUrl("https://zeilersforum.nl/a/b?start=25#9") == "https://zeilersforum.nl/a/b?start=25&tmpl=component",
          "componentUrl: \(ForumClient.componentUrl("https://zeilersforum.nl/a/b?start=25#9"))")
    // Zonder paginanummer start=0, anders geeft Joomla de in de sessie onthouden pagina.
    check(ForumClient.componentUrl("https://zeilersforum.nl/a/55-vaargebieden-ligplaatsen") == "https://zeilersforum.nl/a/55-vaargebieden-ligplaatsen?start=0&tmpl=component",
          "componentUrl pagina 1: \(ForumClient.componentUrl("https://zeilersforum.nl/a/55-vaargebieden-ligplaatsen"))")
    check(ForumClient.componentUrl("https://zeilersforum.nl/a/b?sel=24&limitstart=40") == "https://zeilersforum.nl/a/b?sel=24&limitstart=40&tmpl=component",
          "componentUrl met limitstart")
}

section("Blokken: tekst, smiley, citaat, foto, video") { _ in
    let html = """
    <div class="kmsgtext">Hallo <img class="bbcode_smiley" src="/media/kunena/emoticons/smile.png"> daar<br>
    <div class="kmsgtext-quote">geciteerd</div>
    <a href="https://zeilersforum.nl/groot.jpg"><img src="http://zeilersforum.nl/klein.jpg"></a>
    <iframe src="https://www.youtube-nocookie.com/embed/abc_123"></iframe><b>vet</b></div>
    """
    let root = parseDoc(html).one("div.kmsgtext")!
    let b = ForumParser.contentBlocks(root)
    check(b.count == 5, "5 blokken (kreeg \(b.count): \(b))")
    guard b.count == 5 else { return }
    if case .text(let t) = b[0] { check(t.contains("🙂") && t.contains("Hallo"), "tekst met smiley: \(t)") } else { check(false, "eerste blok is tekst") }
    check(b[1] == .quote([.text("geciteerd")], author: nil), "citaat: \(b[1])")
    check(b[2] == .image(src: "https://zeilersforum.nl/klein.jpg", link: "https://zeilersforum.nl/groot.jpg"), "foto: \(b[2])")
    check(b[3] == .video("https://www.youtube.com/watch?v=abc_123"), "video: \(b[3])")
    check(b[4] == .text("<b>vet</b>"), "vet: \(b[4])")
    let plain = ForumParser.plainText(root)
    check(plain.hasPrefix("Hallo 🙂 daar"), "platte tekst: \(plain)")
    check(!plain.contains("geciteerd"), "citaat niet in platte tekst")
}

section("Melden en citaatkop") { _ in
    // Het meldformulier zoals Kunena het toont (opbouw van zeilersforum.nl, december 2026).
    let reportPage = """
    <html><body>
    <form method="post" action="/index.php/forum-hoofdmenu-37" class="kform-report">
      <input type="hidden" name="view" value="topic">
      <input type="hidden" name="task" value="report">
      <input type="hidden" name="catid" value="116">
      <input type="hidden" name="id" value="611329">
      <input type="hidden" name="mesid" value="1711103">
      <input type="hidden" name="597017dd1ac220c350c90330eae1cbfd" value="1">
      <input type="text" name="reason" class="inputbox" id="kreport-reason">
      <textarea id="kreport-msg" name="text"></textarea>
      <input class="kbutton ks" type="submit" name="Submit" value="Verzend rapport">
    </form>
    </body></html>
    """
    if let (action, list) = ForumParser.reportForm(reportPage, url: "https://zeilersforum.nl/index.php/forum-hoofdmenu-37/x/611329-y/report/1711103") {
        let fields = Dictionary(list, uniquingKeysWith: { $1 })
        check(action == "https://zeilersforum.nl/index.php/forum-hoofdmenu-37", "meldadres: \(action)")
        check(fields["task"] == "report", "task")
        check(fields["mesid"] == "1711103", "mesid")
        check(fields["597017dd1ac220c350c90330eae1cbfd"] == "1", "token")
        check(fields["reason"] == nil && fields["text"] == nil, "reden en toelichting vult de app zelf in")
    } else { check(false, "meldformulier gevonden") }
    check(ForumParser.reportForm("<html><body>Geen toegang</body></html>", url: "https://zeilersforum.nl/") == nil, "geen meldformulier")
    check(ForumParser.reportError(#"<div class="alert alert-success"><div class="alert-message">Verzonden</div></div>"#) == nil, "melding gelukt")
    check(ForumParser.reportError(#"<div class="alert alert-error">Fout</div>"#) == "Fout", "melding mislukt")

    check(IgnoredNames.key("  BramBo ") == "brambo", "naam van genegeerd lid")

    func blocks(_ html: String) -> [Block] { ForumParser.previewBlocks(html) }
    let b = blocks(#"<b>brambo schreef :</b> <div class="kmsgtext-quote">Eerst dit</div><br>Mijn antwoord"#)
    check(b == [.quote([.text("Eerst dit")], author: "brambo"), .text("Mijn antwoord")], "citaat met kop: \(b)")
    let c = blocks(#"Tekst <div class="kmsgtext-quote">Citaat</div>"#)
    check(c.count == 2 && c[1] == .quote([.text("Citaat")], author: nil), "citaat zonder kop: \(c)")
    let d = blocks("<b>Hij schreef :</b> en verder")
    if d.count == 1, case .text(let h) = d[0] { check(h.contains("schreef"), "vet blijft tekst") } else { check(false, "vet zonder citaat: \(d)") }
}

section("Spoilers") { _ in
    // Zoals de site een spoiler opbouwt (voorbeeld van zeilersforum.nl, december 2026).
    func spoiler(_ title: String, _ content: String) -> String {
        #"<div class="kspoiler"><div class="kspoiler-header"><span class="kspoiler-title">\#(title)</span> "# +
            #"<span class="kspoiler-hide">[ Click to hide ]</span></div><div class="kspoiler-wrapper">"# +
            #"<div class="kspoiler-content">\#(content)</div></div></div>"#
    }
    let b = ForumParser.previewBlocks("Voor " + spoiler("Waarschuwing: Spoiler!", "Geheime tekst") + " na")
    check(b == [.text("Voor"), .spoiler(title: nil, blocks: [.text("Geheime tekst")]), .text("na")], "standaardtitel: \(b)")
    let own = ForumParser.previewBlocks(spoiler("Oplossing", "Geheim met <b>vet</b>"))
    check(own == [.spoiler(title: "Oplossing", blocks: [.text("Geheim met <b>vet</b>")])], "eigen titel: \(own)")
    let root = parseDoc("Kijk " + spoiler("Oplossing", "het antwoord")).body()!
    let plain = ForumParser.plainText(root)
    check(plain == "Kijk [spoiler=Oplossing]het antwoord[/spoiler]", "platte tekst: \(plain)")
}

section("Emoji voor het forum") { _ in
    func f(_ s: String, _ smileys: Bool = true) -> ForumText.Result { ForumText.forForum(s, smileys: smileys) }
    check(f("Gewoon ☺ ❤ ⛵ ✔ tekst") == ForumText.Result(text: "Gewoon ☺ ❤ ⛵ ✔ tekst", dropped: []), "gewone tekst blijft")
    check(f("Mooi 🙂 zo").text == "Mooi :) zo", "smiley: \(f("Mooi 🙂 zo").text)")
    check(f("Mooi🙂zo").text == "Mooi :) zo", "smiley tussen woorden: \(f("Mooi🙂zo").text)")
    check(f("Ha 😉 ").text == "Ha ;) ", "knipoog: \(f("Ha 😉 ").text)")
    check(f("😎").text == "B)", "zonnebril")
    let r = f("👍+1")
    check(r.text == "+1" && r.dropped == ["👍"], "duim weg: \(r)")
    check(f("Goed 👍 idee").text == "Goed idee", "geen dubbele spatie: \(f("Goed 👍 idee").text)")
    let seq = f("a 👍🏽 b 👨‍👩‍👧 c 🇳🇱 d")
    check(seq.text == "a b c d" && seq.dropped == ["👍🏽", "👨‍👩‍👧", "🇳🇱"], "hele reeksen weg: \(seq)")
    let title = f("Leuk 🙂", false)
    check(title.text == "Leuk " && title.dropped == ["🙂"], "titel zonder smileys: \(title)")
    check(ForumText.unsupported([("👍 🙂", true), ("🌊", false)]) == ["👍", "🌊"], "lijst voor de waarschuwing")
}

section("Opgemaakte tekst") { _ in
    let a = RichText.attributed(#"<br>Hallo <b>vet</b> en <a href="/index.php/x">link</a><br><br><br><br><ul><li>een</li><li>twee</li></ul><span style="color: #ff0000">rood</span>"#)
    let s = String(a.characters)
    check(s == "Hallo vet en link\n• een\n• twee\nrood", "tekst: \(s.debugDescription)")
    check(a.runs.contains { $0.link?.absoluteString == "https://zeilersforum.nl/index.php/x" }, "link absoluut")
    check(a.runs.contains { $0.inlinePresentationIntent == .stronglyEmphasized }, "vet")
    check(a.runs.contains { $0.foregroundColor != nil }, "kleur")
}

section("Lijsten als losse punten") { _ in
    // Zoals het forum een lijst met [ul][li] opmaakt: regeleinden tussen de punten worden <br>.
    let html = #"<b>Wat kan de app?</b><br><ul class="bbcode_list"><br>  <li>Recent: de recente discussies</li><br>  <li>Forum: alle categorieën<ol><li>sub</li></ol>en meer</li><br></ul>Tot slot."#
    let p = RichText.paragraphs(html)
    check(p.count == 6, "6 stukken (kreeg \(p.count): \(p.map { String(describing: $0).prefix(60) })")
    guard p.count == 6 else { return }
    if case .text(let t) = p[0] { check(String(t.characters) == "Wat kan de app?", "kop: \(String(t.characters).debugDescription)") } else { check(false, "kop is tekst") }
    if case .item(let m, let d, let t) = p[1] { check(m == "•" && d == 0 && String(t.characters) == "Recent: de recente discussies", "punt 1") } else { check(false, "punt 1") }
    if case .item(let m, _, let t) = p[2] { check(m == "•" && String(t.characters) == "Forum: alle categorieën", "punt 2: \(String(t.characters).debugDescription)") } else { check(false, "punt 2") }
    if case .item(let m, let d, let t) = p[3] { check(m == "1." && d == 1 && String(t.characters) == "sub", "genest punt") } else { check(false, "genest punt") }
    if case .item(let m, let d, let t) = p[4] { check(m == "" && d == 0 && String(t.characters) == "en meer", "vervolg van punt 2") } else { check(false, "vervolg") }
    if case .text(let t) = p[5] { check(String(t.characters) == "Tot slot.", "tekst na lijst") } else { check(false, "tekst na lijst") }
}

section("Tabellen") { _ in
    // Zoals het forum een tabel opmaakt (gezien in een bericht met [table]).
    let html = """
    <b>Vergelijking</b><br />
    <table>
    <tr><th>Eigenschap</th><th>Dyneema</th><th>RVS</th></tr>

    <tr><td>Gewicht</td><td>Extreem <i>licht</i></td><td>Zwaarder</td></tr>

    <tr><td>Prijs</td><td>Duurder</td><td>Voordeliger</td></tr>
    </table>
    <br />Daarna tekst.
    """
    let p = RichText.paragraphs(html)
    check(p.count == 3, "3 stukken (kreeg \(p.count))")
    guard p.count == 3 else { return }
    if case .table(let rows, let header) = p[1] {
        check(header, "koprij herkend")
        check(rows.count == 3 && rows.allSatisfy { $0.count == 3 }, "3 rijen van 3 cellen")
        check(String(rows[1][1].characters) == "Extreem licht", "cel met opmaak: \(String(rows[1][1].characters))")
        check(rows[1][1].runs.contains { $0.inlinePresentationIntent == .emphasized }, "cursief in cel")
        check(rows[0][0].runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }, "kop vet")
    } else { check(false, "tweede stuk is een tabel") }
    if case .text(let t) = p[2] { check(String(t.characters) == "Daarna tekst.", "tekst na tabel") } else { check(false, "tekst na tabel") }
    check(RichText.plain(html).contains("Gewicht | Extreem licht | Zwaarder"), "platte tekst met |")
}

section("Opgemaakte tekst in echt onderwerp", "topic.html") { html in
    let p = try ForumParser.parseTopic(html, url: topicUrl)
    var n = 0
    func count(_ blocks: [Block]) {
        for b in blocks {
            switch b {
            case .text(let h): if !RichText.plain(h).isEmpty { n += 1 }
            case .quote(let q, _), .spoiler(_, let q): count(q)
            default: break
            }
        }
    }
    p.posts.forEach { count($0.blocks) }
    check(n >= p.posts.count, "tekst in elk bericht (\(n) blokken)")
}

section("Opmaakknoppen (BBCode)") { _ in
    let sel = EditorText("ab cd", selection: NSRange(location: 3, length: 2))
    check(BBCode.bold(sel) == EditorText("ab [b]cd[/b]", selection: NSRange(location: 6, length: 2)), "vet om selectie")
    check(BBCode.italic(EditorText("x")) == EditorText("x[i][/i]", selection: NSRange(location: 4, length: 0)), "cursor tussen codes")
    check(BBCode.smiley(EditorText("hoi"), ":)").text == "hoi :) ", "smiley met spaties")
    check(BBCode.smiley(EditorText("hoi "), ":)").text == "hoi :) ", "geen dubbele spatie")
    let l = BBCode.list(EditorText("a\nb", selection: NSRange(location: 0, length: 3)), ordered: false)
    check(l.text == "[ul]\n  [li]a[/li]\n  [li]b[/li]\n[/ul]", "lijst: \(l.text.debugDescription)")
    let empty = BBCode.list(EditorText("x"), ordered: true)
    check(empty.text == "x\n[ol]\n  [li][/li]\n[/ol]" && empty.selection.location == 13, "lege lijst: \(empty)")
    check(BBCode.link(EditorText(""), url: "www.zeilersforum.nl", label: "forum").text == "[url=https://www.zeilersforum.nl]forum[/url]", "link")
    check(BBCode.removePhoto("a [attachment:3]x.jpg[/attachment]\nb", key: 3) == "a b", "foto weghalen")
    check(BBCode.smiley(EditorText("😀"), ":)").text == "😀 :) ", "emoji (UTF-16)")
}

section("Afgekorte aantallen en vastgezet") { _ in
    let cases: [(String?, Int)] = [("7", 7), ("1.234", 1234), ("1,234", 1234), ("10.1K", 10100), ("10,1k", 10100),
                                   ("620K", 620_000), ("1,2M", 1_200_000), ("3.89m", 3_890_000), (" 12 ", 12), ("", 0), (nil, 0), ("abc", 0)]
    for (text, want) in cases {
        check(ForumParser.count(text) == want, "count(\(text.map { "\"\($0)\"" } ?? "nil")) = \(ForumParser.count(text)), verwacht \(want)")
    }
    let html = """
    <table id="kflattable">
    <tr class="krow2-stickymsg"><td class="kcol-ktopicreplies"><strong>10.1K</strong></td><td><a class="ktopic-title" href="/index.php/forum-hoofdmenu-37/82-x/1-vast">Vast</a><span class="ktopic-views-number">3.89m</span></td></tr>
    <tr class="krow1"><td class="kcol-ktopicreplies"><strong>1</strong></td><td><a class="ktopic-title" href="/index.php/forum-hoofdmenu-37/82-x/2-los">Los</a><span class="ktopic-views-number">12</span></td></tr>
    </table>
    """
    let t = ForumParser.parseTopics(html, url: "https://zeilersforum.nl/").topics
    check(t.count == 2, "twee onderwerpen")
    guard t.count == 2 else { return }
    check(t[0].sticky && !t[1].sticky, "vastgezet herkend")
    check(t[0].replies == 10100 && t[0].repliesText == "10.1K", "reacties 10.1K: \(t[0].replies) / \(t[0].repliesText)")
    check(t[0].views == 3_890_000 && t[0].viewsText == "3.89M", "bekeken 3.89m: \(t[0].views) / \(t[0].viewsText)")
    check(t[1].replies == 1, "reacties 1")
    check(ForumParser.quickLoggedIn(#"<div id="kprofilebox"><div class="k_guest">"#) == false, "gast")
    check(ForumParser.quickLoggedIn(#"<div id="kprofilebox"><span>Welkom, Koen</span>"#) == true, "lid")
    check(ForumParser.quickLoggedIn("<html></html>") == nil, "geen profielblok")
}

section("Bijlagen omnummeren") { _ in
    let uploads = [
        Upload(fileName: "a.jpg", data: Data(), mimeType: "image/jpeg", key: 7),
        Upload(fileName: "b.pdf", data: Data(), mimeType: "application/pdf", key: nil),
        Upload(fileName: "c.jpg", data: Data(), mimeType: "image/jpeg", key: 5),
    ]
    let text = "x [attachment:5]c.jpg[/attachment] y [attachment:7]a.jpg[/attachment] [attachment:9]z[/attachment]"
    let out = ForumClient.withAttachmentNumbers(text, uploads)
    check(out == "x [attachment:3]c.jpg[/attachment] y [attachment:1]a.jpg[/attachment] [attachment:9]z[/attachment]", out)
}

section("Voorbeeld (JSON)") { _ in
    check(ForumParser.previewHtml(#"{"preview":"<b>hoi</b>"}"#) == "<b>hoi</b>", "preview gelezen")
    check(ForumParser.previewHtml("[]") == nil, "leeg antwoord = niet ingelogd")
}

section("Verwijderde berichten (moderators)") { _ in
    // Moderators zien verwijderde berichten nog; het forum geeft die tabel de klasse kdeleted (gelijk aan de Android-test).
    let html = """
        <div class="kmsg-header"><span class="kmsg-id-left"><a id="1">#1</a></span></div>
        <table class="kmsg"><tr><td><div class="kmsgtext">Gewoon</div></td></tr></table>
        <div class="kmsg-header"><span class="kmsg-id-left"><a id="2">#2</a></span></div>
        <table class="kmsg kdeleted"><tr><td><div class="kmsgtext">Weg</div></td></tr></table>
        """
    let posts = (try? ForumParser.parseTopic(html, url: "https://zeilersforum.nl/index.php/x/1-y"))?.posts ?? []
    check(posts.map(\.deleted) == [false, true], "verwijderd herkend: \(posts.map(\.deleted))")
}

section("Alles als gelezen markeren") { _ in
    let index = "https://zeilersforum.nl/index.php/forum-125/index"
    let form = ForumParser.markAllReadForm(#"<form action="/index.php/forum-125" name="markAllForumsRead" method="post"><input type="hidden" name="view" value="category"><input type="hidden" name="task" value="markread"><input type="hidden" name="abc123" value="1"><input type="submit" value="Markeer alles als gelezen"></form>"#, url: index)
    check(form?.postUrl == "https://zeilersforum.nl/index.php/forum-125", "formulier naar de forumindex")
    check(form.map { $0.fields.map { "\($0.0)=\($0.1)" } } == ["view=category", "task=markread", "abc123=1"], "velden met beveiligingscode")
    check(ForumParser.markAllReadForm("<div>geen knop</div>", url: index) == nil, "als gast geen knop")
    check(ForumParser.markAllReadForm(#"<form name="markAllForumsRead" action="/x"><input type="hidden" name="task" value="delete"></form>"#, url: index) == nil,
          "alleen task=markread")
    let cat = "https://zeilersforum.nl/index.php/forum-hoofdmenu-37/fotoboek"
    let catPage = ForumParser.parseTopics(#"<table><tr><td class="klist-actions-forum"><div class="kmessage-buttons-row"><a class="kicon-button kbuttonuser" href="/index.php/forum-hoofdmenu-37/fotoboek/task-markread?abc123=1"><span class="markread"><span>x</span></span></a></div></td></tr></table>"#, url: cat)
    check(catPage.markReadUrl == "\(cat)/task-markread?abc123=1", "knop per categorie")
}

section("Opmaak in privéberichten") { _ in
    // Echte opbouw van een testbericht (13 december 2026), zelfde als Android PmFormattingTest.
    let html = """
    <div class="uddeim-messageheader"><div class="uddeim-messagefrom"><a href="/x">kwillems</a> 13 December 2026, 11:35</div></div>
    <div class="uddeim-messagebody">
     1 <span style="font-weight: bold">vet</span> <span style="font-style: italic">cursief</span> <span style="text-decoration: underline">onderstreept</span>
     <br>3 <span style="color: #FF0000">rood-hex</span>
     <br>4 <font size="1&quot;">size1</font> <font size="3&quot;">size3</font> <font size="5&quot;">size5</font>
     <br>8 <img src="http://https://www.zeilersforum.nl/images/site_layout/ZF-logo-header.png" border="0">
     <br>10 smiley <img src="https://zeilersforum.nl/components/com_uddeim/templates/default/images/emoticon_smile.gif" alt="" border="0" align="middle"> einde
    </div>
    """
    guard let m = try? ForumParser.parsePm(html, url: "https://zeilersforum.nl/index.php?option=com_uddeim&task=show&messageid=1") else {
        check(false, "bericht gelezen"); return
    }
    let text = m.blocks.compactMap { if case .text(let h) = $0 { h } else { nil } }.joined(separator: " ")
    check(text.contains("<b>vet</b>") && text.contains("<i>cursief</i>") && text.contains("<u>onderstreept</u>"), "vet, cursief, onderstreept")
    check(text.contains("color: #FF0000"), "kleur blijft")
    check(text.contains("font-size: 70%\">size1") && text.contains("font-size: 150%\">size5") && !text.contains("<font"), "groottes")
    check(text.contains("smiley 🙂 einde"), "smiley wordt emoji")
    let images = m.blocks.compactMap { if case .image(let src, _) = $0 { src } else { nil } }
    check(images == ["https://zeilersforum.nl/images/site_layout/ZF-logo-header.png"], "afbeelding hersteld (http://https://)")
    check(ForumParser.pmSmileys.count == 13 && ForumParser.pmSmileys.first?.code == ":)", "smileys van uddeIM")
    let e = EditorText("")
    check(BBCode.pmImage(e, url: "https://zeilersforum.nl/a.png").text == "[img]zeilersforum.nl/a.png[/img]"
          && BBCode.pmImage(e, url: "http://x.nl/a.png").text == "[img]x.nl/a.png[/img]", "afbeelding zonder schema (alleen https)")
    if let m2 = try? ForumParser.parsePm(#"<div class="uddeim-messageheader"><div class="uddeim-messagefrom"><a href="/x">a</a></div></div><div class="uddeim-messagebody"><img src="http://www.x.nl/a.png"></div>"#, url: "https://zeilersforum.nl/x?messageid=1") {
        check(m2.blocks.contains { if case .image(let s, _) = $0 { s == "https://www.x.nl/a.png" } else { false } }, "http-afbeelding via https getoond")
        _ = m2
    } else { check(false, "bericht met http-afbeelding") }
    if let m3 = try? ForumParser.parsePm(#"<div class="uddeim-messageheader"><div class="uddeim-messagefrom"><a href="/x">a</a></div></div><div class="uddeim-messagebody"><img src="http:////x.nl/a.png"></div>"#, url: "https://zeilersforum.nl/x?messageid=1") {
        check(m3.blocks.contains { if case .image(let s, _) = $0 { s == "https://x.nl/a.png" } else { false } }, "[img]//… (http:////) via https getoond")
    } else { check(false, "bericht met //-afbeelding") }
}

section("Bericht wacht op goedkeuring") { _ in
    let pending = #"<div id="system-message-container"><div class="alert alert-message"><div class="alert-message">Bericht succesvol geplaatst. Het moet eerst door een moderator worden goedgekeurd.</div></div></div>"#
    check(ForumParser.pendingReview(pending)?.contains("moderator") == true, "melding van het forum gevonden")
    check(ForumParser.pendingReview(#"<div class="alert-message">Bericht succesvol geplaatst</div>"#) == nil, "gewoon bericht wacht niet")
    let real = #"<div id="system-message-container"><div class="alert alert-message"><a class="close" data-dismiss="alert">×</a><h4 class="alert-heading">Bericht</h4><div><div class="alert-message">Bericht succesvol geplaatst. Het wordt beoordeeld door een moderator voordat het wordt gepubliceerd op het forum.</div></div></div></div>"#
    check(ForumParser.pendingReview(real)?.hasPrefix("Bericht succesvol geplaatst. Het wordt beoordeeld") == true, "echte melding zonder kruisje en kop")
}

section("Favorieten en abonnementen") { _ in
    let topic = "https://zeilersforum.nl/index.php/forum-hoofdmenu-37/reisvoorbereiding-en-veiligheid/610877-gentlemen-never-sail-to-windward-maar"
    func buttons(_ fav: String, _ sub: String) -> String {
        "<table><tr><td class=\"klist-actions-forum\"><div class=\"kmessage-buttons-row\">" +
        "<a class=\"kicon-button\" href=\"/index.php/forum-hoofdmenu-37/reisvoorbereiding-en-veiligheid/610877-gentlemen-never-sail-to-windward-maar/\(sub)?abc123=1\"><span class=\"subscribe\"><span>x</span></span></a>" +
        "<a class=\"kicon-button\" href=\"/index.php/forum-hoofdmenu-37/reisvoorbereiding-en-veiligheid/610877-gentlemen-never-sail-to-windward-maar/\(fav)?abc123=1\"><span class=\"favorite\"><span>x</span></span></a>" +
        "</div></td></tr></table>"
    }
    let off = ForumParser.topicFlags(buttons("task-favorite", "task-subscribe"), url: topic)
    check(!off.isFavorite && !off.isSubscribed, "nog niet gekozen")
    check(off.favoriteUrl == "\(topic)/task-favorite?abc123=1" && off.subscribeUrl == "\(topic)/task-subscribe?abc123=1", "knoppen aanzetten")
    let on = ForumParser.topicFlags(buttons("task-unfavorite", "task-unsubscribe"), url: topic)
    check(on.isFavorite && on.isSubscribed, "al gekozen")
    check(on.favoriteUrl == "\(topic)/task-unfavorite?abc123=1" && on.subscribeUrl == "\(topic)/task-unsubscribe?abc123=1", "knoppen terugdraaien")
    check(!ForumParser.topicFlags("<div>geen knoppen</div>", url: topic).hasAny, "als gast geen knoppen")
    check(!ForumParser.topicFlags(#"<div class="kmsgtext"><a href="/index.php/forum-hoofdmenu-37/x/1-y/task-unfavorite?evil=1">klik</a><a class="kicon-button" href="/index.php/forum-hoofdmenu-37/x/1-y/task-unsubscribe?evil=1">klik</a></div>"#, url: topic).hasAny,
          "link in een bericht telt niet als knop (V-02)")
    let list = #"<form name="ktopicsform"><div class="kblock kflat"><div class="kheader"><h2><span>Favoriete onderwerpen</span></h2></div><table class="kblocktable" id="kflattable"><tbody><tr class="krow2"><td class="kcol-first kcol-ktopicreplies"><strong>114</strong> Reacties</td><td class="kcol-mid kcol-ktopictitle"><div class="ktopic-title-cover"><a href="/index.php/forum-hoofdmenu-37/reisvoorbereiding-en-veiligheid/610877-gentlemen-never-sail-to-windward-maar" class="ktopic-title km" rel="follow">Gentlemen never sail to windward... maar</a><span class="kicon kfavoritestar" title="Favoriet"></span></div><div class="ktopic-details"><span class="ktopic-category"> Categorie: <a href="/index.php/forum-hoofdmenu-37/reisvoorbereiding-en-veiligheid">Reisvoorbereiding en veiligheid</a></span></div><div class="ktopic-details-kcategory"><span class="ktopic-posted-time" title="3 maanden 1 week geleden">x</span> <span class="ktopic-by ks">door <a class="kwho-user" href="https://zeilersforum.nl/index.php/mijn-gegevens-mijn-menu-21/bape">bape</a></span></div></td></tr></tbody></table></div></form><table class="klist-actions"><tbody><tr><td class="klist-actions-info-all"><strong>1</strong> Onderwerpen</td></tr></tbody></table>"#
    let page = ForumParser.parseTopics(list, url: ForumClient.myFavoritesUrl)
    check(page.topics.count == 1 && page.topics.first?.title == "Gentlemen never sail to windward... maar" && page.topics.first?.url == topic,
          "gevulde lijst met favorieten")
}

section("Privéberichten: losse links en verzendbevestiging") { _ in
    func links(_ html: String) -> [String] {
        guard let el = try? SwiftSoup.parse("<div>\(html)</div>").select("div").first() else { return [] }
        ForumParser.linkifyPlainUrls(el)
        return ((try? el.select("a").array()) ?? []).map { ((try? $0.attr("href")) ?? "") + "|" + ((try? $0.text()) ?? "") }
    }
    check(links("Losse links: https://zeilersforum.nl/index.php/forum en www.knmi.nl.") ==
          ["https://zeilersforum.nl/index.php/forum|https://zeilersforum.nl/index.php/forum", "https://www.knmi.nl|www.knmi.nl"],
          "losse adressen worden links, zonder punt erachter")
    check(links("(zie http://a.nl/x), dank") == ["http://a.nl/x|http://a.nl/x"], "haakje en komma vallen erbuiten")
    check(links("<a href=\"https://b.nl\">https://b.nl</a>") == ["https://b.nl|https://b.nl"], "bestaande link blijft één link")
    check(links("geen adres, javascript:alert(1) of ftp://x.nl").isEmpty, "geen links van javascript: of ftp:")
    if let el = try? SwiftSoup.parse("<div>voor www.a.nl na<br>regel 2</div>").select("div").first() {
        ForumParser.linkifyPlainUrls(el)
        check(((try? el.text()) ?? "") == "voor www.a.nl na regel 2" && ((try? el.select("br").size()) ?? 0) == 1, "tekst rond de link blijft staan")
    }
    let ok = #"<div id="system-message"><div class="alert alert-message"><h4 class="alert-heading">Bericht</h4><div><div class="alert-message">Bericht is verzonden</div></div></div></div><div id="uddeim"></div>"#
    check(ForumParser.pmSendResult(ok, sentText: "Hallo") == nil, "verzonden met bevestiging")
    check(ForumParser.pmSendResult(#"<div id="uddeim"><div id="uddeim-overview"></div></div>"#, sentText: "Hallo") == ForumParser.pmSendUnsure,
          "geen bevestiging: onzeker, tekst blijft staan")
    check(ForumParser.pmSendResult(#"<div id="system-message"><div class="alert alert-message"><div class="alert-message">Bericht is niet verzonden</div></div></div>"#, sentText: "Hallo") == ForumParser.pmSendUnsure,
          "\"niet verzonden\" is geen bevestiging")
    check(ForumParser.pmSendResult(#"<div id="system-message"><div class="alert alert-error"><div class="alert-message">Verzonden mislukt</div></div></div>"#, sentText: "Hallo") == ForumParser.pmSendUnsure,
          "foutmelding is geen bevestiging")
    check(ForumParser.pmSendResult(#"<div id="uddeim-m"><b>Gebruiker bestaat niet</b><form name="sendeform"><textarea name="pmessage">Hallo daar</textarea></form></div>"#, sentText: "Hallo daar") == "Gebruiker bestaat niet",
          "foutmelding van uddeIM blijft")
}

section("Prullenbak privéberichten") { _ in
    // Nagebootst met dezelfde opbouw als de echte pagina (zonder echte namen); gelijk aan de Android-test.
    let pm = "https://zeilersforum.nl/index.php/component/uddeim/"
    let html = """
        <div id="uddeim"><div id="uddeim-overview"><table>
        <tr><th>&nbsp;</th><th>Van / Aan</th><th>Bericht</th><th>Verwijderd</th><th>&nbsp;</th></tr>
        <tr class="sectiontableentry1"><td><img src="/images/nonew_im.gif"></td>
          <td><a href="/index.php/mijn-gegevens-mijn-menu-21/lid-a">&lt; LidA</a>&nbsp;<img src="/x/icon_offline.gif"></td>
          <td>Eerste woorden van...</td><td>10 Dec 26, 12:03</td>
          <td><a href="\(pm)?task=restore&amp;Itemid=0&amp;limit=20&amp;messageid=111&amp;start=0"><img alt="terug zetten"></a></td></tr>
        <tr class="sectiontableentry2"><td><img src="/images/nonew_im.gif"></td>
          <td><a href="/index.php/mijn-gegevens-mijn-menu-21/lid-b">&gt; LidB</a>&nbsp;<img src="/x/icon_online.gif"></td>
          <td>Graag gedaan!</td><td>10 Dec 26, 14:49</td>
          <td><a href="\(pm)?task=restore&amp;Itemid=0&amp;limit=20&amp;messageid=222&amp;start=0"><img alt="terug zetten"></a></td></tr>
        </table></div></div>
        """
    let p = try ForumParser.parsePmTrash(html, url: pm + "?task=trashcan")
    check(p.items.map(\.id) == ["111", "222"], "ids: \(p.items.map(\.id))")
    check(p.items.map(\.partner) == ["LidA", "LidB"], "namen: \(p.items.map(\.partner))")
    check(p.items.map(\.sent) == [false, true], "richting: \(p.items.map(\.sent))")
    check(p.items.map(\.partnerOnline) == [false, true], "online")
    check(p.items.last?.preview == "Graag gedaan!", "eerste woorden")
    check(p.items.first?.date == "10 Dec 26, 12:03", "datum")
    check(p.items.first?.partnerUrl?.hasSuffix("/lid-a") == true, "link naar lid")
}

section("Veiligheid: alleen het forum (review 3.1.0)") { _ in
    // Gelijk aan SecurityRulesTest in de Android-app.
    check(ForumUrls.isForum("https://zeilersforum.nl/index.php/forum-125/index"), "forum via https")
    check(ForumUrls.isForum("https://www.zeilersforum.nl/index.php"), "www via https")
    for bad in ["http://zeilersforum.nl/index.php", "https://zeilersforum.nl.evil.example/", "https://evilzeilersforum.nl/",
                "https://user:pw@zeilersforum.nl/", "https://example.com/?u=https://zeilersforum.nl", "ftp://zeilersforum.nl/",
                "https://zeilersforum.nl:8443/"] {
        check(!ForumUrls.isForum(bad), "geweigerd: \(bad)")
    }
    let fallback = "https://zeilersforum.nl/index.php/cb-login"
    check(ForumUrls.formAction("https://zeilersforum.nl/index.php/cb-login?x=1", fallback: fallback) == "https://zeilersforum.nl/index.php/cb-login?x=1", "inlogactie forum")
    check(ForumUrls.formAction("https://evil.example/steal", fallback: fallback) == fallback, "inlogactie elders geweigerd")
    check(ForumUrls.formAction("http://zeilersforum.nl/index.php/cb-login", fallback: fallback) == fallback, "inlogactie via http geweigerd")
    check(ForumUrls.secureMedia(URL(string: "http://img.example/a.jpg")!).absoluteString == "https://img.example/a.jpg", "foto via https")
}

section("Veiligheid: links en thuisnetwerk (ronde 3)") { _ in
    // Gelijk aan SecurityRulesTest in de Android-app.
    for ok in ["https://example.com/a", "HTTP://example.com", "mailto:app@zeilersforum.nl"] {
        check(SafeLinks.isSafe(URL(string: ok)!), "link toegestaan: \(ok)")
    }
    for bad in ["tel:0612345678", "sms:0612345678", "itms-services://?action=download-manifest", "javascript:alert(1)",
                "file:///etc/passwd", "facetime:x", "whatsapp://send?text=x"] {
        check(!SafeLinks.isSafe(URL(string: bad)!), "link geweigerd: \(bad)")
    }
    for priv in ["127.0.0.1", "10.0.0.1", "172.16.5.4", "172.31.255.255", "192.168.1.1", "169.254.169.254", "100.64.0.1",
                 "0.0.0.0", "224.0.0.1", "::1", "::", "fe80::1", "fd00::1", "::ffff:192.168.1.1"] {
        check(PrivateAddresses.isPrivate(priv), "eigen netwerk: \(priv)")
    }
    for pub in ["8.8.8.8", "172.32.0.1", "192.169.1.1", "100.128.0.1", "2a00:1450:4001::1", "::ffff:8.8.8.8"] {
        check(!PrivateAddresses.isPrivate(pub), "openbaar: \(pub)")
    }
    for host in ["localhost", "router.local", "127.0.0.1", "[::1]", "192.168.178.1"] {
        check(PrivateAddresses.hostIsPrivate(host), "naam naar eigen netwerk: \(host)")
    }
    // Broncodereview iOS (11 december 2026): bij twijfel niet ophalen, en cookies alleen van het forum zelf.
    check(PrivateAddresses.hostIsPrivate("bestaat-niet.invalid"), "onvindbare naam: niet ophalen")
    for good in ["zeilersforum.nl", ".zeilersforum.nl", "www.zeilersforum.nl", "ZeilersForum.nl"] {
        check(ForumUrls.isForumCookieDomain(good), "cookie van het forum: \(good)")
    }
    for bad in ["xzeilersforum.nl", "zeilersforum.nl.evil.com", "evil.com", ".nl", "zeilersforum.nlx"] {
        check(!ForumUrls.isForumCookieDomain(bad), "geen forumcookie: \(bad)")
    }
}

// Async eerst uitrekenen; section zelf is niet async.
func byteStream(_ n: Int) -> AsyncStream<UInt8> {
    AsyncStream { c in for _ in 0..<n { c.yield(0) }; c.finish() }
}
let limitSmall: Data?? = try? await collectAtMost(byteStream(1000), max: 1000)
let limitBig: Data?? = try? await collectAtMost(byteStream(5000), max: 1000)
section("Veiligheid: foto's begrensd (hertoets R-01)") { _ in
    check(limitSmall??.count == 1000, "precies op de grens: gelezen")
    check(limitBig != nil && limitBig! == nil, "groter dan de grens: geweigerd (ook zonder opgegeven grootte)")
}

section("Forumlinks alleen naar onderwerpen (hertoets 3)") { _ in
    // Gelijk aan SecurityRulesTest.deepLinksOnlyToForumPages in de Android-app.
    let t = "https://zeilersforum.nl/index.php/forum-hoofdmenu-37/82-x/611296-y"
    check(ForumUrls.readLink("http://www.zeilersforum.nl/index.php/forum-hoofdmenu-37/82-x/611296-y") == t, "oude link wordt https")
    check(ForumUrls.readLink(t + "?task=delete&start=25&id=9#1712097") == t + "?start=25#1712097", "alleen start en anker blijven")
    check(ForumUrls.readLink(t + "/unread?x=1#abc") == t + "/unread", "unread mag, rest weg")
    for bad in ["https://zeilersforum.nl/index.php/privateberichten?task=restore&messageid=5",
                t + "/reply", "https://zeilersforum.nl/index.php/forum-hoofdmenu-37/82-x",
                "https://zeilersforum.nl/index.php/cb-logout", "https://evil.example" + "/index.php/forum-1/a/1-b",
                "https://zeilersforum.nl:8443/index.php/forum-hoofdmenu-37/82-x/611296-y"] {
        check(ForumUrls.readLink(bad) == nil, "geweigerd: \(bad)")
    }
}

section("Uitloggen op het forum (review 3)") { _ in
    // Gelijk aan SessionAndRedirectTest.logoutFormIsFoundForMembersOnly in de Android-app.
    let member = """
    <form action="https://zeilersforum.nl/index.php/cb-logout" method="post" class="cbLogoutForm">
      <input type="hidden" name="op2" value="logout" /><input type="hidden" name="cbsecuritym3" value="cbm_1234" />
    </form>
    """
    let form = ForumParser.logoutForm(member)
    check(form?.action == "https://zeilersforum.nl/index.php/cb-logout", "actie van het uitlogformulier")
    check(form?.fields.contains { $0.0 == "cbsecuritym3" && $0.1 == "cbm_1234" } == true, "beveiligingstoken mee")
    let joomla = #"<form action="/index.php" method="post"><input type="hidden" name="task" value="user.logout"/></form>"#
    check(ForumParser.logoutForm(joomla) != nil, "Joomla-uitlogformulier")
    check(ForumParser.logoutForm(#"<form class="cbLoginForm"><input type="hidden" name="op2" value="login"/><input name="passwd"/></form>"#) == nil,
          "gast: geen uitlogformulier")
}

section("Updatemelding: versie in de App Store") { _ in
    check(StoreVersion.isNewer("3.1.1", than: "3.1.0"), "3.1.1 nieuwer dan 3.1.0")
    check(StoreVersion.isNewer("3.1.10", than: "3.1.9"), "3.1.10 nieuwer dan 3.1.9")
    check(StoreVersion.isNewer("3.2", than: "3.1.9"), "3.2 nieuwer dan 3.1.9")
    check(!StoreVersion.isNewer("3.1.0", than: "3.1.0"), "gelijk is niet nieuwer")
    check(!StoreVersion.isNewer("3.1", than: "3.1.0"), "3.1 is gelijk aan 3.1.0")
    check(!StoreVersion.isNewer("3.0.20", than: "3.1.0"), "ouder is niet nieuwer")
    check(StoreVersion.runs(minimumOs: "17.0", on: "18.2"), "draait op nieuwere iOS")
    check(!StoreVersion.runs(minimumOs: "19.0", on: "18.2"), "niet op te oude iOS")
    check(StoreVersion.runs(minimumOs: nil, on: "17.0"), "zonder opgave: ja")
    let json = #"{"resultCount":1,"results":[{"trackId":6844092293,"version":"3.1.1","minimumOsVersion":"17.0"}]}"#
    let parsed = StoreVersion.parse(Data(json.utf8))
    check(parsed?.version == "3.1.1" && parsed?.minimumOs == "17.0", "antwoord van Apple gelezen")
    check(StoreVersion.parse(Data(#"{"resultCount":0,"results":[]}"#.utf8)) == nil, "geen resultaat: niets")
    check(StoreVersion.parse(Data("geen json".utf8)) == nil, "kapot antwoord: niets")
}

section("Adressen") { _ in
    check(ForumParser.isTopicUrl("http://www.zeilersforum.nl/index.php/forum-hoofdmenu-37/82-algemene/611296-winterklaar-maken?start=25#123"), "onderwerp herkend")
    check(!ForumParser.isTopicUrl(categoryUrl), "categorie is geen onderwerp")
    check(ForumParser.baseTopicUrl("https://z.nl/a/1-b?start=25#9") == "https://z.nl/a/1-b", "basisadres")
    // Met nieuwe berichten linken de lijsten naar ".../unread"; dat hoort niet bij het basisadres (gelijk aan de Android-test).
    let topic = "https://zeilersforum.nl/index.php/forum-hoofdmenu-37/solozeilen/610924-golden-globe-race-2026-start-6-september"
    check(ForumParser.baseTopicUrl("\(topic)/unread") == topic, "basisadres zonder /unread: \(ForumParser.baseTopicUrl("\(topic)/unread"))")
    check(ForumParser.baseTopicUrl("\(topic)/unread#1712097") == topic, "basisadres zonder /unread en anker")
    check(ForumParser.baseTopicUrl("\(topic)?start=125#1712097") == topic, "basisadres zonder start en anker")
    check(ForumParser.baseTopicUrl("\(topic)/") == topic, "basisadres zonder / aan het eind")
    let page5 = ForumParser.pageUrl(ForumParser.baseTopicUrl("\(topic)/unread"), page: 5, perPage: 25)
    check(page5 == "\(topic)?start=100", "pagina 5: \(page5)")
    check(searchUrl.contains("searchdate=365") && searchUrl.contains("query=fok"), "zoekadres: \(searchUrl)")
    check(ForumClient.searchUrl(query: "c++", titleOnly: true, user: "", page: 2, period: .all).contains("query=c%2B%2B"), "plus gecodeerd")
}

print("\n\(passed) goed, \(failures) fout, \(skipped) overgeslagen")
exit(failures == 0 ? 0 : 1)
