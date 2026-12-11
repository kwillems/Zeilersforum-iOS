import ImageIO
import SwiftUI
import ZeilersforumKit

/// Haalt foto's op en pakt ze verkleind uit, tot de grootte waarop ze getoond worden.
/// AsyncImage pakt een foto bij elke keer in beeld komen opnieuw uit, op volle grootte;
/// op een oude iPad geeft dat haperend scrollen. Hier gebeurt het één keer, buiten het tekenen,
/// en blijft het resultaat in het geheugen. De bestanden zelf staan in URLCache.shared.
final class ImagePipeline: @unchecked Sendable {
    static let shared = ImagePipeline()

    private final class Box { let image: CGImage; init(_ i: CGImage) { image = i } }
    private let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.totalCostLimit = 120 << 20   // ±120 MB aan uitgepakte foto's
        return c
    }()
    private let lock = NSLock()
    private var inFlight: [String: Task<CGImage?, Never>] = [:]
    /// Gaat omhoog bij wissen (uitloggen, ander account, "Cache legen"). Een foto die daarna nog binnenkomt, hoort
    /// bij de vorige sessie: die wordt niet bewaard en niet getoond (broncodereview, 03).
    private var generation = 0
    private func isCurrent(_ g: Int) -> Bool { lock.withLock { generation == g } }

    private static func key(_ url: URL, _ maxPixels: Int) -> String { "\(maxPixels)|\(url.absoluteString)" }

    /// Eigen verbinding voor foto's (veiligheidsreview 3.1.0, M-03): forumcookies gaan alleen naar het forum
    /// (bijlagen in het Clubhuis), en andere sites kunnen geen cookies zetten.
    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = HTTPCookieStorage.shared
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()

    /// Per foto: doorverwijzingen naar het eigen netwerk weigeren, en stoppen als de server meldt dat de foto
    /// groter is dan 25 MB.
    private final class MediaGuard: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        static let maxBytes: Int64 = 25 * 1024 * 1024
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            // Ook na een doorverwijzing alleen https en niets uit het eigen netwerk (broncodereview iOS, 02).
            guard let url = request.url, url.scheme?.lowercased() == "https", let host = url.host,
                  !PrivateAddresses.hostIsPrivate(host) else { return nil }
            return request
        }
        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
            response.expectedContentLength > Self.maxBytes ? .cancel : .allow
        }
    }

    /// Alle uitgepakte foto's uit het geheugen halen (bij "Cache legen").
    func clear() {
        lock.withLock {
            generation += 1
            inFlight.values.forEach { $0.cancel() }
            inFlight = [:]
        }
        cache.removeAllObjects()
    }

    /// Al uitgepakt? Dan meteen, zonder te wachten (geen knipperen bij terugscrollen).
    func cached(_ url: URL, maxPixels: Int) -> CGImage? {
        cache.object(forKey: Self.key(url, maxPixels) as NSString)?.image
    }

    /// Ophalen en verkleind uitpakken. Vraagt een tweede scherm hetzelfde, dan wacht het op dezelfde klus.
    func image(_ url: URL, maxPixels: Int) async -> CGImage? {
        let key = Self.key(url, maxPixels)
        if let hit = cache.object(forKey: key as NSString) { return hit.image }
        let (task, gen): (Task<CGImage?, Never>, Int) = lock.withLock {
            if let t = inFlight[key] { return (t, generation) }
            let gen = generation
            let t = Task.detached(priority: .userInitiated) { () -> CGImage? in
                // Niets uit het eigen netwerk van de lezer (ook niet na een doorverwijzing), hooguit 25 MB.
                let safe = ForumUrls.secureMedia(url)
                guard let host = safe.host, !PrivateAddresses.hostIsPrivate(host),
                      let (bytes, resp) = try? await Self.session.bytes(for: URLRequest(url: safe), delegate: MediaGuard()),
                      (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
                      // Ook zonder opgegeven grootte: stoppen bij 25 MB.
                      let data = try? await collectAtMost(bytes, max: Int(MediaGuard.maxBytes))
                else { return nil }
                // Intussen gewist? Dan ook het bestand niet in de schijfcache laten staan.
                guard !Task.isCancelled, self.isCurrent(gen) else {
                    URLCache.shared.removeCachedResponse(for: URLRequest(url: safe))
                    return nil
                }
                return Self.downsample(data, maxPixels: maxPixels)
            }
            inFlight[key] = t
            return (t, gen)
        }
        let image = await task.value
        // Alleen bewaren en tonen als er sinds het begin niet is gewist.
        let current: Bool = lock.withLock {
            guard generation == gen else { return false }
            inFlight[key] = nil
            return true
        }
        guard current, let image else { return nil }
        cache.setObject(Box(image), forKey: key as NSString, cost: image.bytesPerRow * image.height)
        return image
    }

    /// Alvast ophalen en uitpakken (voor de foto's van de volgende berichten).
    func prefetch(_ url: URL, maxPixels: Int) {
        guard cached(url, maxPixels: maxPixels) == nil else { return }
        Task.detached(priority: .utility) { _ = await self.image(url, maxPixels: maxPixels) }
    }

    /// Verkleint tot hooguit [maxPixels] aan de lange kant en zet de foto rechtop (EXIF).
    private static func downsample(_ data: Data, maxPixels: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
    }
}

/// Zoals AsyncImage, maar via ImagePipeline: verkleind uitgepakt en onthouden.
/// [maxPoints] = de grootste maat (in punten) waarop de foto getoond wordt.
/// Hoe ver een foto is (buiten RemoteImage, zodat Swift het type van de inhoud kan afleiden).
enum RemoteImagePhase {
    case empty
    case success(Image)
    case failure
}

struct RemoteImage<Content: View>: View {
    typealias Phase = RemoteImagePhase

    let url: URL?
    let maxPoints: CGFloat
    @ViewBuilder let content: (Phase) -> Content

    @Environment(\.displayScale) private var scale
    @State private var loaded: CGImage?
    @State private var failed = false

    init(url: URL?, maxPoints: CGFloat, @ViewBuilder content: @escaping (Phase) -> Content) {
        self.url = url
        self.maxPoints = maxPoints
        self.content = content
    }

    private var maxPixels: Int { Int((maxPoints * scale).rounded()) }

    var body: some View {
        let ready = loaded ?? url.flatMap { ImagePipeline.shared.cached($0, maxPixels: maxPixels) }
        content(ready.map { .success(Image(decorative: $0, scale: scale)) } ?? (failed || url == nil ? .failure : .empty))
            .task(id: url) {
                guard let url, ImagePipeline.shared.cached(url, maxPixels: maxPixels) == nil else { return }
                failed = false
                let image = await ImagePipeline.shared.image(url, maxPixels: maxPixels)
                if Task.isCancelled { return }
                if let image { loaded = image } else { failed = true }
            }
    }
}

extension RemoteImage {
    /// Kort: de foto, of [placeholder] zolang hij laadt of als hij niet laadt.
    init<I: View, P: View>(url: URL?, maxPoints: CGFloat,
                          @ViewBuilder image: @escaping (Image) -> I,
                          @ViewBuilder placeholder: @escaping () -> P) where Content == _ConditionalContent<I, P> {
        self.init(url: url, maxPoints: maxPoints) { phase in
            if case .success(let img) = phase { image(img) } else { placeholder() }
        }
    }
}
