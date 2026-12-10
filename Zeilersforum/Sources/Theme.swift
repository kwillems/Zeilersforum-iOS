import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// Drie stijlen, zoals ui/Theme.kt in de Android-app. Classic: de huisstijl van zeilersforum.nl, blauw #5388B4 in de
// kopbalk (met wit), grijze kopjes, titels in #457296 op witte rijen, lichtgeel voor vastgezette onderwerpen.
// Clean: rustig, losse kaarten, vaste blauwpaarse kleuren. Lime: gebroken wit of diep zwart, tegels, limoengeel
// accent. Elke stijl licht en donker; de kleuren komen uit het palet van de gekozen stijl (via de omgeving).

enum AppStyle: String, CaseIterable, Identifiable {
    case classic, clean, lime
    var id: String { rawValue }
    var label: String {
        switch self {
        case .classic: "Classic"
        case .clean: "Clean"
        case .lime: "Lime"
        }
    }
    var summary: String {
        switch self {
        case .classic: "De huisstijl van het forum: blauwe kopbalk met zeillogo, grijze kopjes, het aantal reacties vooraan en vastgezette onderwerpen lichtgeel."
        case .clean: "Rustig en kaal, met losse kaarten en een zacht blauwpaars accent."
        case .lime: "Tegels op gebroken wit of diep zwart, met limoengeel als enige felle kleur en een begroeting bovenaan Recent."
        }
    }
}

extension EnvironmentValues {
    /// De gekozen stijl (Instellingen → Uiterlijk). Wordt bovenaan de app gezet.
    @Entry var appStyle: AppStyle = .classic
}

/// Een kleur met een lichte en een donkere waarde (0xRRGGBB).
struct ZfPair: Sendable {
    let light: UInt32, dark: UInt32
    init(_ light: UInt32, _ dark: UInt32) { self.light = light; self.dark = dark }
    func color(_ scheme: ColorScheme) -> Color {
        let v = scheme == .dark ? dark : light
        return Color(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

/// De kleuren van een stijl.
enum ZfToken: Sendable {
    /// Kopbalk en wat erop staat.
    case bar, onBar
    /// Kopjes ("Recente discussies"): de grijze balk van Classic, en de tekstkleur ervan.
    case tab, onTab
    /// Titels van onderwerpen.
    case title
    /// Achtergrond achter de lijsten, en de rijen/kaarten zelf.
    case background, row
    /// Gewone tekst, minder belangrijke tekst, nog minder belangrijk, en dunne lijnen.
    case text, secondary, outline, separator
    /// Vastgezette onderwerpen.
    case sticky
    /// Het grote aantal reacties links in de lijst (Classic).
    case count
    /// Accent (knoppen, labels) en de tekst daarop.
    case accent, onAccent
    /// Zachte vlakjes (zoals het aantal reacties bij Clean) en de tekst daarop.
    case chip, onChip
    /// Links in berichten. In Lime niet het inktzwarte accent (dan zie je ze niet), maar blauw; in het donker limoengeel.
    case link

    func pair(_ style: AppStyle) -> ZfPair {
        switch style {
        case .classic:
            switch self {
            case .bar: ZfPair(0x5388B4, 0x3F6E96)
            case .onBar: ZfPair(0xFFFFFF, 0xFFFFFF)
            case .tab: ZfPair(0x737373, 0x555B60)
            case .onTab: ZfPair(0xFFFFFF, 0xF0F0F0)
            case .title: ZfPair(0x457296, 0xA9CBEA)
            case .background: ZfPair(0xF2F5F8, 0x16191C)
            case .row: ZfPair(0xFFFFFF, 0x1D2125)
            case .text: ZfPair(0x2B2B2B, 0xD0D4D8)
            case .secondary: ZfPair(0x555555, 0x959BA1)
            case .outline: ZfPair(0x8A8F94, 0x8A9096)
            case .separator: ZfPair(0xD9DFE5, 0x2B3035)
            case .sticky: ZfPair(0xFFFFCC, 0x3A3020)
            case .count: ZfPair(0x999999, 0x959BA1)
            case .accent, .link: ZfPair(0x457296, 0xA9CBEA)
            case .onAccent: ZfPair(0xFFFFFF, 0x0E2E47)
            case .chip: ZfPair(0xE1ECF5, 0x34597A)
            case .onChip: ZfPair(0x173A56, 0xE1ECF5)
            }
        case .clean:
            switch self {
            case .bar, .background, .tab: ZfPair(0xFBF8FF, 0x121318)
            case .onBar, .title, .text: ZfPair(0x1B1B21, 0xE4E1E9)
            case .onTab, .accent, .link: ZfPair(0x515B92, 0xBAC3FF)
            case .row, .sticky: ZfPair(0xF5F2FA, 0x1B1B21)
            case .secondary, .count: ZfPair(0x46464F, 0xC7C5D0)
            case .outline: ZfPair(0x767680, 0x90909A)
            case .separator: ZfPair(0xC7C5D0, 0x46464F)
            case .onAccent: ZfPair(0xFFFFFF, 0x222C61)
            case .chip: ZfPair(0xE0E1F9, 0x434659)
            case .onChip: ZfPair(0x434659, 0xE0E1F9)
            }
        case .lime:
            switch self {
            case .bar, .background, .tab: ZfPair(0xEFEEEA, 0x0A0A0A)
            case .onBar, .title, .text, .onTab: ZfPair(0x111111, 0xF2F2F2)
            case .row, .sticky: ZfPair(0xFFFFFF, 0x161616)
            case .secondary, .count: ZfPair(0x6B6B6B, 0x8A8A8A)
            case .outline: ZfPair(0x8E8E8E, 0x6E6E6E)
            case .separator: ZfPair(0xE4E2DC, 0x242424)
            case .accent: ZfPair(0x111111, 0xD4F53C)
            case .link: ZfPair(0x1F5FA8, 0xD4F53C)
            case .onAccent: ZfPair(0xFFFFFF, 0x111111)
            case .chip: ZfPair(0xE3E1DA, 0x1F1F1F)
            case .onChip: ZfPair(0x111111, 0xF2F2F2)
            }
        }
    }
}

/// Een kleur uit het palet van de gekozen stijl, licht of donker volgens de omgeving.
struct ZfColor: ShapeStyle {
    let token: ZfToken
    func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        token.pair(environment.appStyle).color(environment.colorScheme).resolve(in: environment)
    }
    /// Als gewone Color, voor plekken die geen ShapeStyle aannemen.
    static func color(_ token: ZfToken, _ style: AppStyle, _ scheme: ColorScheme) -> Color { token.pair(style).color(scheme) }

    static var zfBar: ZfColor { .init(token: .bar) }
    static var zfOnBar: ZfColor { .init(token: .onBar) }
    static var zfTab: ZfColor { .init(token: .tab) }
    static var zfOnTab: ZfColor { .init(token: .onTab) }
    static var zfTitle: ZfColor { .init(token: .title) }
    static var zfBackground: ZfColor { .init(token: .background) }
    static var zfRow: ZfColor { .init(token: .row) }
    static var zfText: ZfColor { .init(token: .text) }
    static var zfSecondary: ZfColor { .init(token: .secondary) }
    static var zfOutline: ZfColor { .init(token: .outline) }
    static var zfSeparator: ZfColor { .init(token: .separator) }
    static var zfSticky: ZfColor { .init(token: .sticky) }
    static var zfCount: ZfColor { .init(token: .count) }
    /// Het accent: het blauw van het forum bij Classic.
    static var zfBlue: ZfColor { .init(token: .accent) }
    static var zfOnAccent: ZfColor { .init(token: .onAccent) }
    /// Links in berichten (gelijk aan het accent, behalve in Lime).
    static var zfLink: ZfColor { .init(token: .link) }
    static var zfChip: ZfColor { .init(token: .chip) }
    static var zfOnChip: ZfColor { .init(token: .onChip) }
}

/// Limoengeel van Lime, in licht en donker gelijk, en de tekst daarop.
extension Color {
    static let volt = Color(red: 0xD4 / 255, green: 0xF5 / 255, blue: 0x3C / 255)
    static let onVolt = Color(red: 0x11 / 255, green: 0x11 / 255, blue: 0x11 / 255)
}

/// De twee zeilen uit het logo van het forum (zelfde paden als art/iconen en de Android-app, in een vlak van 108 × 108).
struct SailsShape: Shape {
    private static let paths = [
        "M70.13,74.99 C47.71,31.93 77.64,16.09 77.64,16.09 C77.64,16.09 24.34,32.57 42.25,97.93 C52.22,83.85 70.41,75.52 70.13,74.99 Z",
        "M96.11,84.96 C72.02,38.78 97.43,10 97.43,10 C97.43,10 51.82,25.32 82.92,77.94 C83.22,78.44 53.5,89.34 46.25,102 C70.13,87.65 96.66,85.42 96.11,84.96 Z",
    ]
    /// Het deel van het vlak waar de zeilen staan (zonder de lege rand): de zeilen lopen van 38,6 tot 97,4 en van 10 tot 102.
    private static let bounds = CGRect(x: 36.5, y: 8, width: 63, height: 96)

    func path(in rect: CGRect) -> Path {
        let b = Self.bounds
        let scale = min(rect.width / b.width, rect.height / b.height)
        let dx = rect.midX - b.midX * scale, dy = rect.midY - b.midY * scale
        var out = Path()
        for d in Self.paths { out.addPath(Self.parse(d), transform: CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: dx, ty: dy)) }
        return out
    }

    /// Eenvoudige SVG-padlezer voor M, L, C, Q en Z (absoluut), genoeg voor deze twee paden.
    private static func parse(_ d: String) -> Path {
        var p = Path()
        let tokens = d.replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: #"([MLCQZ])"#, with: " $1 ", options: .regularExpression)
            .split(separator: " ").map(String.init)
        var i = 0
        func num() -> CGFloat { defer { i += 1 }; return CGFloat(Double(tokens[i]) ?? 0) }
        func pt() -> CGPoint { let x = num(); return CGPoint(x: x, y: num()) }
        while i < tokens.count {
            let cmd = tokens[i]; i += 1
            switch cmd {
            case "M": p.move(to: pt())
            case "L": p.addLine(to: pt())
            case "C": let c1 = pt(), c2 = pt(); p.addCurve(to: pt(), control1: c1, control2: c2)
            case "Q": let c = pt(); p.addQuadCurve(to: pt(), control: c)
            case "Z": p.closeSubpath()
            default: break
            }
        }
        return p
    }
}

/// Titel in de kopbalk met het witte zeillogo, zoals de kop van de website: "ZeilersForum.nl".
struct ForumLogoTitle: View {
    var body: some View {
        // Op de iPhone 22 punten, zodat het naast de drie knoppen past; op de iPad 25, net als Clean en Lime.
        #if os(iOS)
        let size: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 25 : 22
        #else
        let size: CGFloat = 22
        #endif
        HStack(spacing: size * 0.35) {
            SailsShape().fill(.white).frame(width: size * 1.05, height: size * 1.4)
            Text("ZeilersForum.nl").font(.system(size: size, weight: .semibold)).foregroundStyle(.white)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Kopje boven een lijst. Classic: grijze balk met witte tekst en ronde bovenhoeken, zoals de tabbladen van de
/// site. Clean: gewone tekst in het accent. Lime: vet in de tekstkleur.
struct SectionLabel: View {
    let text: String
    @Environment(\.appStyle) private var style

    var body: some View {
        switch style {
        case .classic:
            Text(text)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ZfColor.zfOnTab)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(ZfColor.zfTab, in: UnevenRoundedRectangle(topLeadingRadius: 6, topTrailingRadius: 6))
        case .clean:
            Text(text)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(ZfColor.zfBlue)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 4).padding(.bottom, 2)
        case .lime:
            Text(text)
                .font(.headline)
                .foregroundStyle(ZfColor.zfText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 6).padding(.bottom, 2)
        }
    }
}

extension View {
    /// Kopbalk: blauw met witte titel en knoppen bij Classic (zoals de kop van de website), anders in de achtergrondkleur.
    func zfBar() -> some View { modifier(ZfBar()) }

    /// Lijst in de huisstijl: achtergrond van de stijl, rijen of kaarten erop.
    func zfListBackground() -> some View {
        scrollContentBackground(.hidden).background(ZfColor.zfBackground)
            // Weinig ruimte tussen de kopbalk en het eerste kopje (dat zelf 4 punten afstand houdt).
            .contentMargins(.top, 0, for: .scrollContent)
    }
}

private struct ZfBar: ViewModifier {
    @Environment(\.appStyle) private var style

    func body(content: Content) -> some View {
        #if os(iOS)
        if style == .classic {
            content
                .toolbarBackground(ZfColor.zfBar, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
        } else {
            content
                .toolbarBackground(ZfColor.zfBar, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
        }
        #else
        content
        #endif
    }
}

/// Lime: het zeillogo in limoengeel op een zwart rondje (in het donker andersom), met "zeilersforum".
struct LimeLogoTitle: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        // Een rondje van 42 punten en de titel op 25 punten, halfvet: iets groter dan op Android.
        HStack(spacing: 11) {
            Circle().fill(dark ? Color.volt : Color.onVolt)
                .frame(width: 42, height: 42)
                .overlay(SailsShape().fill(dark ? Color.onVolt : Color.volt).frame(width: 21, height: 28))
            Text("zeilersforum").font(.system(size: 25, weight: .semibold)).foregroundStyle(ZfColor.zfText)
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Zeilersforum")
    }
}

extension View {
    /// Lime: bovenaan elk tabblad het logo met "zeilersforum"; welk tabblad open is, staat al in het zwevende menu.
    func limeTabLogo() -> some View { modifier(LimeTabLogo()) }

    /// Lime: ruimte onderaan voor het zwevende menu, en de gewone tabbladbalk weg.
    func limeFloatingNavSpace() -> some View { modifier(LimeFloatingNavSpace()) }
}

private struct LimeTabLogo: ViewModifier {
    @Environment(\.appStyle) private var style
    func body(content: Content) -> some View {
        content.toolbar {
            if style == .lime { LeadingLogoItem { LimeLogoTitle() } }
        }
    }
}

/// Een logo links in de kopbalk, zoals op Android, ook op de iPad (daar zet iOS het middenstuk echt in het
/// midden). Het lege middenstuk houdt de gewone titel weg.
struct LeadingLogoItem<Logo: View>: ToolbarContent {
    @ViewBuilder var logo: () -> Logo

    var body: some ToolbarContent {
        #if os(iOS)
        ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
        if #available(iOS 26, *) {
            // Zonder de glazen knopachtergrond die iOS 26 achter items in de balk zet.
            ToolbarItem(placement: .topBarLeading) { logo().fixedSize() }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarLeading) { logo().fixedSize() }
        }
        #else
        ToolbarItem(placement: .principal) { logo() }
        #endif
    }
}

private struct LimeFloatingNavSpace: ViewModifier {
    @Environment(\.appStyle) private var style
    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .toolbar(style == .lime ? .hidden : .automatic, for: .tabBar)
            .safeAreaPadding(.bottom, style == .lime ? 60 : 0)
        #else
        content.safeAreaPadding(.bottom, style == .lime ? 60 : 0)
        #endif
    }
}
