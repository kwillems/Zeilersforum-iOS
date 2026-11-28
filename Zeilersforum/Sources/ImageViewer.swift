import SwiftUI

/// Foto's om te bekijken, met de foto waarop getikt is.
struct Gallery: Identifiable {
    let id = UUID()
    let urls: [String]
    let index: Int
}

/// Fotoviewer: vegen tussen de foto's, knijpen of dubbeltikken om te zoomen.
struct ImageViewer: View {
    let gallery: Gallery
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0

    var body: some View {
        NavigationStack {
            TabView(selection: $index) {
                ForEach(Array(gallery.urls.enumerated()), id: \.offset) { i, url in
                    ZoomableImage(url: url).tag(i)
                }
            }
            .pagedTabStyle()
            .background(Color.black)
            .ignoresSafeArea(edges: .bottom)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Sluit") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if let u = URL(string: gallery.urls[min(index, gallery.urls.count - 1)]) {
                        ShareLink(item: u) { Image(systemName: "square.and.arrow.up") }
                    }
                }
            }
            .navigationTitle(gallery.urls.count > 1 ? "\(index + 1) van \(gallery.urls.count)" : "")
            .inlineTitle()
            .darkToolbar()
        }
        .onAppear { index = gallery.index }
    }
}

private struct ZoomableImage: View {
    let url: String
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        // Groot genoeg om in te zoomen; de foto's van het forum zijn meestal hooguit 1024 px.
        RemoteImage(url: URL(string: url), maxPoints: 2000) { phase in
            switch phase {
            case .success(let img):
                img.resizable().scaledToFit()
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(MagnifyGesture()
                        .onChanged { v in scale = max(1, min(6, lastScale * v.magnification)) }
                        .onEnded { _ in lastScale = scale; if scale == 1 { reset() } })
                    .simultaneousGesture(scale > 1 ? DragGesture()
                        .onChanged { v in offset = CGSize(width: lastOffset.width + v.translation.width, height: lastOffset.height + v.translation.height) }
                        .onEnded { _ in lastOffset = offset } : nil)
                    .onTapGesture(count: 2) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if scale > 1 { reset() } else { scale = 2.5; lastScale = 2.5 }
                        }
                    }
            case .failure:
                Label("Foto niet geladen", systemImage: "photo.badge.exclamationmark").foregroundStyle(.white)
            case .empty:
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }

    private func reset() { scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero }
}
