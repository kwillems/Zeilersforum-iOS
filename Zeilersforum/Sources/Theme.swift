import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// Huisstijl van zeilersforum.nl, gelijk aan ui/Theme.kt in de Android-app: blauw #5388B4 in de kopbalk (met wit),
// grijs #737373 voor de kopjes, titels in #457296 op witte rijen tegen een lichtgrijze achtergrond, en lichtgeel
// voor vastgezette onderwerpen. Donker: hetzelfde blauw gedempt op een rustige donkergrijze achtergrond.

extension Color {
    /// Kleur die meeverandert met licht/donker.
    init(light: UInt32, dark: UInt32) {
        func rgb(_ v: UInt32) -> (Double, Double, Double) {
            (Double((v >> 16) & 0xff) / 255, Double((v >> 8) & 0xff) / 255, Double(v & 0xff) / 255)
        }
        let (lr, lg, lb) = rgb(light), (dr, dg, db) = rgb(dark)
        #if os(iOS)
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark
            ? UIColor(red: dr, green: dg, blue: db, alpha: 1) : UIColor(red: lr, green: lg, blue: lb, alpha: 1) })
        #else
        self.init(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: dr, green: dg, blue: db, alpha: 1) : NSColor(red: lr, green: lg, blue: lb, alpha: 1) })
        #endif
    }

    /// Kopbalk (blauw van de site); daarop wit.
    static let zfBar = Color(light: 0x5388B4, dark: 0x3F6E96)
    /// Grijze kopjes, zoals de tabbladen van de site ("Recente discussies"); daarop wit.
    static let zfTab = Color(light: 0x737373, dark: 0x555B60)
    static let zfOnTab = Color(light: 0xFFFFFF, dark: 0xF0F0F0)
    /// Titels van onderwerpen.
    static let zfTitle = Color(light: 0x457296, dark: 0xA9CBEA)
    /// Achtergrond achter de lijsten, en de rijen zelf.
    static let zfBackground = Color(light: 0xF2F5F8, dark: 0x16191C)
    static let zfRow = Color(light: 0xFFFFFF, dark: 0x1D2125)
    /// Gewone tekst en wat minder belangrijke tekst.
    static let zfText = Color(light: 0x2B2B2B, dark: 0xD0D4D8)
    static let zfSecondary = Color(light: 0x555555, dark: 0x959BA1)
    static let zfOutline = Color(light: 0x8A8F94, dark: 0x8A9096)
    /// Vastgezette onderwerpen (lichtgeel op de site; donker amber).
    static let zfSticky = Color(light: 0xFFFFCC, dark: 0x3A3020)
    /// Het grote aantal reacties links in de lijst.
    static let zfCount = Color(light: 0x999999, dark: 0x959BA1)
}

/// De twee gestileerde zeilen uit het logo van het forum (zelfde paden als art/iconen, in een vlak van 108 × 108).
struct SailsShape: Shape {
    private static let paths = [
        "M75,16.5 C55,30 42,60 40.3,97.5 L70.3,76 Q60,48 75,16.5 Z",
        "M96.5,10.3 Q70,42 82.5,78 L46,102 Q72,95 94.7,85 Q86,50 96.5,10.3 Z",
    ]
    /// Het deel van het vlak waar de zeilen staan (zonder de lege rand).
    private static let bounds = CGRect(x: 38, y: 8, width: 61, height: 96)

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
        HStack(spacing: 6) {
            SailsShape().fill(.white).frame(width: 18, height: 24)
            Text("ZeilersForum.nl").font(.headline).foregroundStyle(.white)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Grijs kopje met witte tekst en ronde bovenhoeken, zoals de tabbladen van de site.
struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.zfOnTab)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Color.zfTab, in: UnevenRoundedRectangle(topLeadingRadius: 6, topTrailingRadius: 6))
    }
}

extension View {
    /// Blauwe kopbalk met witte titel en knoppen, zoals de kop van de website.
    func zfBar() -> some View {
        #if os(iOS)
        toolbarBackground(Color.zfBar, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        #else
        self
        #endif
    }

    /// Lijst in de huisstijl: lichtgrijze achtergrond, witte rijen zonder losse kaarten.
    func zfListBackground() -> some View {
        scrollContentBackground(.hidden).background(Color.zfBackground)
            // Weinig ruimte tussen de kopbalk en het eerste grijze kopje (dat zelf 4 punten afstand houdt).
            .contentMargins(.top, 0, for: .scrollContent)
    }
}
