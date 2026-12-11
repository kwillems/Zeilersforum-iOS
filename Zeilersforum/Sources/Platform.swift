import ImageIO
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
/// Grootste foto die de app wil inlezen, als bestand en in beeldpunten (hertoets M-03/M-04).
let maxPhotoBytes = 50_000_000
let maxPhotoPixels = 200_000_000

func compressPhoto(_ data: Data) -> Data? {
    #if os(iOS)
    // Eerst de grootte en de afmetingen nakijken, vóórdat de foto wordt uitgepakt.
    guard data.count <= maxPhotoBytes, let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return compressPhoto(src)
    #else
    return data
    #endif
}

/// Zelfde, maar rechtstreeks uit een bestand: de grootte wordt nagekeken vóór er iets wordt ingelezen, en de
/// foto wordt nooit helemaal in het geheugen gezet (broncodereview iOS, 06).
func compressPhoto(fileAt url: URL) -> Data? {
    guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxPhotoBytes else { return nil }
    #if os(iOS)
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return compressPhoto(src)
    #else
    return try? Data(contentsOf: url)
    #endif
}

#if os(iOS)
private func compressPhoto(_ src: CGImageSource) -> Data? {
    guard let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
          let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
          w > 0, h > 0, w * h <= maxPhotoPixels else { return nil }
    // Meteen verkleind uitpakken tot hooguit 1024 px (en rechtop gezet volgens de EXIF), zonder eerst de hele foto
    // in het geheugen uit te pakken (hertoets 3; zoals de foto's in berichten).
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 1024,
        kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let small = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return nil }
    return UIImage(cgImage: small).jpegData(compressionQuality: 0.85)
}
#endif

func imageFromData(_ data: Data) -> Image? {
    #if os(iOS)
    UIImage(data: data).map { Image(uiImage: $0) }
    #else
    NSImage(data: data).map { Image(nsImage: $0) }
    #endif
}

/// Op brede schermen (iPad) leest het prettigst met regels van ongeveer 66 tekens: de inhoud staat in een
/// kolom in het midden, met grotere letters dan de tekstgrootte die in iOS is ingesteld. Staand twee stappen
/// groter in een kolom van 670 punten; liggend nog een stap groter in een evenredig bredere kolom, zodat er
/// evenveel tekens op een regel staan maar de tekst meer van het brede scherm vult. Op de iPhone verandert er niets.
enum ReadingLayout {
    /// Kolombreedte bij de standaard iOS-tekstgrootte (letter 17, twee stappen groter: 21).
    static func columnWidth(landscape: Bool) -> CGFloat { landscape ? 735 : 670 }
    static func extraTextSteps(landscape: Bool) -> Int { landscape ? 3 : 2 }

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
    /// Ligt het hoofdscherm (breder dan hoog)? Dan een grotere letter en een bredere leeskolom.
    @Entry var landscapeScreen = false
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
    @State private var landscape = false
    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { landscape = $0 }
            .environment(\.wideScreen, wide)
            .environment(\.landscapeScreen, landscape)
    }
}

/// Past iets toe als het hoofdscherm breed is (en geeft door of het ligt).
private struct WideKey: ViewModifier {
    @Environment(\.wideScreen) private var wide
    @Environment(\.landscapeScreen) private var landscape
    let apply: (AnyView, Bool, Bool) -> AnyView
    func body(content: Content) -> some View { apply(AnyView(content), wide, landscape) }
}

extension View {
    /// Grotere letters voor de hele app op brede schermen (bovenaan de app en op elk venster).
    func readingTextSize() -> some View {
        modifier(WideKey { content, wide, landscape in
            AnyView(content.transformEnvironment(\.dynamicTypeSize) { size in
                if wide { size = ReadingLayout.larger(size, steps: ReadingLayout.extraTextSteps(landscape: landscape)) }
            })
        })
    }

    /// Alle lijsten en scrollgebieden hieronder in de leeskolom; de achtergrond loopt over de hele breedte.
    func readingWidth() -> some View {
        modifier(WideKey { content, wide, landscape in
            guard wide else { return content }
            let column = ReadingLayout.columnWidth(landscape: landscape)
            return AnyView(GeometryReader { g in
                content.contentMargins(.horizontal, max(16, (g.size.width - column) / 2), for: .scrollContent)
            })
        })
    }

    /// Eén blok (bijv. het berichtveld of een keuzebalk) hooguit zo breed als de leeskolom, in het midden.
    func readingColumn() -> some View {
        modifier(WideKey { content, wide, landscape in
            guard wide else { return content }
            return AnyView(content.frame(maxWidth: ReadingLayout.columnWidth(landscape: landscape)).frame(maxWidth: .infinity))
        })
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

extension View {
    /// Klok en batterij: wit boven de blauwe kopbalk van Classic, anders passend bij licht of donker.
    func statusBarForStyle(_ style: AppStyle) -> some View {
        #if os(iOS)
        onAppear { StatusBarStyle.apply(style) }
            .onChange(of: style) { _, s in StatusBarStyle.apply(s) }
        #else
        self
        #endif
    }
}

#if os(iOS)
/// SwiftUI laat de statusbalk de kleur van de inhoud volgen (donkere tekst bij licht), ook onder een blauwe kopbalk.
/// Boven de kopbalk van Classic moet hij wit. Daarom krijgt de rootcontroller van het venster (de UIHostingController
/// van SwiftUI) een eigen preferredStatusBarStyle.
@MainActor enum StatusBarStyle {
    nonisolated(unsafe) private static var current: UIStatusBarStyle = .default
    private static var patched: Set<ObjectIdentifier> = []

    static func apply(_ appStyle: AppStyle) {
        current = appStyle == .classic ? .lightContent : .default
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                guard let root = window.rootViewController, let cls = object_getClass(root) else { continue }
                if !patched.contains(ObjectIdentifier(cls)) {
                    patched.insert(ObjectIdentifier(cls))
                    let style: @convention(block) (AnyObject) -> Int = { _ in StatusBarStyle.current.rawValue }
                    class_replaceMethod(cls, #selector(getter: UIViewController.preferredStatusBarStyle),
                                        imp_implementationWithBlock(style), "q@:")
                    let child: @convention(block) (AnyObject) -> UIViewController? = { _ in nil }
                    class_replaceMethod(cls, #selector(getter: UIViewController.childForStatusBarStyle),
                                        imp_implementationWithBlock(child), "@@:")
                }
                root.setNeedsStatusBarAppearanceUpdate()
            }
        }
    }
}
#endif
