import SwiftUI
import UIKit
import ZeilersforumKit

/// Updatemelding: staat er een nieuwere versie in de App Store? Hooguit eens per uur gevraagd, bij openen of
/// terugkomen in de app. "Bijwerken" opent de App Store; de app zelf downloadt en installeert niets.
/// Gelijk aan StoreUpdates in de Android-app (die het de Play Store vraagt).
@MainActor @Observable
final class StoreUpdates {
    private(set) var available = false
    /// "Later" gekozen: de melding op Recent blijft weg tot de app opnieuw start.
    private(set) var dismissed = false
    @ObservationIgnored private var lastCheck: Date?

    /// Eigen verbinding zonder cookies en zonder cache: alleen voor Apples opzoekdienst.
    @ObservationIgnored private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    func checkIfDue() async {
        if let lastCheck, Date().timeIntervalSince(lastCheck) < 3600 { return }
        lastCheck = Date()
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        // Alleen om de melding te bekijken: start met het argument -zfFakeUpdate.
        if ProcessInfo.processInfo.arguments.contains("-zfFakeUpdate") { available = true; return }
        guard let (data, resp) = try? await session.data(from: StoreVersion.lookupUrl),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let store = StoreVersion.parse(data)
        else { return }
        available = StoreVersion.isNewer(store.version, than: current)
            && StoreVersion.runs(minimumOs: store.minimumOs, on: UIDevice.current.systemVersion)
    }

    func dismiss() { dismissed = true }
}

/// Melding bovenaan Recent als er een nieuwere versie in de App Store staat.
struct UpdateBanner: View {
    /// Oranje van het stipje op het tandwiel; gelijk aan Android (#F28C28).
    static let orange = Color(red: 0xF2 / 255, green: 0x8C / 255, blue: 0x28 / 255)
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "sparkles").foregroundStyle(.tint).font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nieuwe versie van de app").font(.subheadline.weight(.semibold))
                    Text("Bijwerken gaat via de App Store.").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            HStack {
                Spacer()
                Button("Later") { app.storeUpdates.dismiss() }
                Button("Bijwerken") { openURL(StoreVersion.storeUrl) }.fontWeight(.semibold)
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
        .contentShape(Rectangle())
    }
}
