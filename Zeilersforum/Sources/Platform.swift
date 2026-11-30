import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// Kleine verschillen tussen iOS en macOS op één plek. De app is voor iPhone en iPad; macOS is er
// alleen zodat de schermen ook zonder Xcode (met `swift build`) gecontroleerd kunnen worden.

extension View {
    /// Titel klein bovenaan (niet de grote titel).
    func inlineTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    func numberKeyboard() -> some View {
        #if os(iOS)
        keyboardType(.numberPad)
        #else
        self
        #endif
    }

    /// Geen hoofdletter aan het begin, geen autocorrectie (gebruikersnaam, adressen).
    func plainInput() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        autocorrectionDisabled()
        #endif
    }

    /// Zoekveld dat altijd zichtbaar is (niet pas na omlaag trekken).
    func alwaysSearchable(text: Binding<String>, prompt: String) -> some View {
        #if os(iOS)
        searchable(text: text, placement: .navigationBarDrawer(displayMode: .always), prompt: prompt)
        #else
        searchable(text: text, prompt: prompt)
        #endif
    }

    func pagedTabStyle() -> some View {
        #if os(iOS)
        tabViewStyle(.page(indexDisplayMode: .never))
        #else
        self
        #endif
    }

    func darkToolbar() -> some View {
        #if os(iOS)
        toolbarBackground(.black, for: .navigationBar).toolbarBackground(.visible, for: .navigationBar).toolbarColorScheme(.dark, for: .navigationBar)
        #else
        self
        #endif
    }

    /// De fotoviewer over het hele scherm.
    func galleryCover(item: Binding<Gallery?>) -> some View {
        #if os(iOS)
        fullScreenCover(item: item) { ImageViewer(gallery: $0) }
        #else
        sheet(item: item) { ImageViewer(gallery: $0) }
        #endif
    }
}

func copyToClipboard(_ text: String) {
    #if os(iOS)
    UIPasteboard.general.string = text
    #else
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #endif
}

/// Verkleint een foto tot max. 1024 px aan de lange kant (het forum verkleint zelf ook tot 1024),
/// zet hem rechtop en maakt er een JPEG van.
func compressPhoto(_ data: Data) -> Data? {
    #if os(iOS)
    guard let image = UIImage(data: data) else { return nil }
    let maxSide: CGFloat = 1024
    let size = image.size
    let scale = min(1, maxSide / max(size.width, size.height))
    let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    // Tekenen zet de foto ook rechtop (de oriëntatie uit de EXIF wordt toegepast).
    let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
        image.draw(in: CGRect(origin: .zero, size: target))
    }
    return resized.jpegData(compressionQuality: 0.85)
    #else
    return data
    #endif
}

func imageFromData(_ data: Data) -> Image? {
    #if os(iOS)
    UIImage(data: data).map { Image(uiImage: $0) }
    #else
    NSImage(data: data).map { Image(nsImage: $0) }
    #endif
}

/// Op brede schermen (iPad) leest het prettigst met korte regels: de inhoud staat in een kolom van
/// hooguit 660 punten in het midden, met de letters twee stappen groter dan de tekstgrootte die in iOS
/// is ingesteld. Zo komen er ongeveer 67 tekens op een regel. Op de iPhone verandert er niets.
enum ReadingLayout {
    static let columnWidth: CGFloat = 660
    static let extraTextSteps = 2

    static func larger(_ size: DynamicTypeSize, steps: Int) -> DynamicTypeSize {
        let all = DynamicTypeSize.allCases
        guard let i = all.firstIndex(of: size) else { return size }
        return all[min(i + steps, all.count - 1)]
    }
}

extension EnvironmentValues {
    /// Is het hoofdscherm breed (iPad, niet in een smal venster)? Wordt bovenaan de app gezet, zodat ook
    /// vensters zoals Instellingen het weten (die zijn zelf smal, maar horen dezelfde letter te hebben).
    @Entry var wideScreen = false
}

extension View {
    /// Bovenaan de app: geeft door of het hoofdscherm breed is.
    func detectWideScreen() -> some View { modifier(DetectWideScreen()) }
}

private struct DetectWideScreen: ViewModifier {
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var wide: Bool { sizeClass == .regular }
    #else
    private var wide: Bool { true }
    #endif
    func body(content: Content) -> some View { content.environment(\.wideScreen, wide) }
}

/// Past iets toe als het hoofdscherm breed is.
private struct WideKey: ViewModifier {
    @Environment(\.wideScreen) private var wide
    let apply: (AnyView, Bool) -> AnyView
    func body(content: Content) -> some View { apply(AnyView(content), wide) }
}

extension View {
    /// Grotere letters voor de hele app op brede schermen (bovenaan de app en op elk venster).
    func readingTextSize() -> some View {
        modifier(WideKey { content, wide in
            AnyView(content.transformEnvironment(\.dynamicTypeSize) { size in
                if wide { size = ReadingLayout.larger(size, steps: ReadingLayout.extraTextSteps) }
            })
        })
    }

    /// Alle lijsten en scrollgebieden hieronder in de leeskolom; de achtergrond loopt over de hele breedte.
    func readingWidth() -> some View {
        modifier(WideKey { content, wide in
            guard wide else { return content }
            return AnyView(GeometryReader { g in
                content.contentMargins(.horizontal, max(16, (g.size.width - ReadingLayout.columnWidth) / 2), for: .scrollContent)
            })
        })
    }

    /// Eén blok (bijv. het berichtveld of een keuzebalk) hooguit zo breed als de leeskolom, in het midden.
    func readingColumn() -> some View {
        frame(maxWidth: ReadingLayout.columnWidth).frame(maxWidth: .infinity)
    }
}

/// De tabbladbalk ook op de iPad onderaan, zoals op de iPhone en in de Android-app. iPadOS zet hem bij een
/// breed scherm bovenin; met een smalle omgeving voor de TabView zelf komt hij onderaan. De tabbladen zelf
/// krijgen hun eigen (brede) omgeving terug, zodat de leeskolom en de rest gewoon blijven werken.
private struct TabBarAtBottom: ViewModifier {
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .environment(\.restoredSizeClass, sizeClass)
            .environment(\.horizontalSizeClass, .compact)
        #else
        content
        #endif
    }
}

extension EnvironmentValues {
    /// De echte breedte-klasse van het scherm, voor de tabbladen onder een TabView met tabbladbalk onderaan.
    @Entry var restoredSizeClass: UserInterfaceSizeClass? = nil
}

extension View {
    func tabBarAtBottom() -> some View { modifier(TabBarAtBottom()) }

    /// In een tabblad: de echte breedte-klasse terugzetten (zie TabBarAtBottom).
    func restoringSizeClass() -> some View { modifier(RestoreSizeClass()) }
}

private struct RestoreSizeClass: ViewModifier {
    @Environment(\.restoredSizeClass) private var restored
    func body(content: Content) -> some View {
        #if os(iOS)
        if let restored { content.environment(\.horizontalSizeClass, restored) } else { content }
        #else
        content
        #endif
    }
}
