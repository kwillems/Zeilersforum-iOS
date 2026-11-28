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

/// Een prettige leeskolom op brede schermen (iPad): hooguit 660 punten breed, in het midden,
/// met de letters twee stappen groter dan de tekstgrootte die in iOS is ingesteld.
/// Zo komen er ongeveer 67 tekens op een regel. Op de iPhone verandert er niets.
private struct ReadingColumn: ViewModifier {
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var wide: Bool { sizeClass == .regular }
    #else
    private var wide: Bool { true }
    #endif
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        if wide {
            content
                .dynamicTypeSize(Self.larger(typeSize, steps: 2))
                .frame(maxWidth: 660)
                .frame(maxWidth: .infinity)
        } else {
            content.frame(maxWidth: .infinity)
        }
    }

    static func larger(_ size: DynamicTypeSize, steps: Int) -> DynamicTypeSize {
        let all = DynamicTypeSize.allCases
        guard let i = all.firstIndex(of: size) else { return size }
        return all[min(i + steps, all.count - 1)]
    }
}

extension View {
    func readingColumn() -> some View { modifier(ReadingColumn()) }
}
