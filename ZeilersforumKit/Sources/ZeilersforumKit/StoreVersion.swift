import Foundation

/// Updatemelding: de nieuwste versie in de App Store, volgens Apples openbare opzoekdienst
/// (`itunes.apple.com/lookup`). De app downloadt of installeert zelf niets; de App Store doet dat.
public enum StoreVersion {
    /// Apple ID van de app in de App Store.
    public static let appId = "6844092293"
    public static let lookupUrl = URL(string: "https://itunes.apple.com/lookup?id=\(appId)&country=nl")!
    public static let storeUrl = URL(string: "https://apps.apple.com/nl/app/zeilersforum/id\(appId)")!

    /// Uit het antwoord van de opzoekdienst: de versie in de App Store en de iOS-versie die die nodig heeft.
    public static func parse(_ data: Data) -> (version: String, minimumOs: String?)? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = obj["results"] as? [[String: Any]],
              let first = results.first(where: { ($0["trackId"] as? Int).map(String.init) == appId }) ?? results.first,
              let version = first["version"] as? String, !version.isEmpty
        else { return nil }
        return (version, first["minimumOsVersion"] as? String)
    }

    /// Is [store] nieuwer dan [current]? Vergelijkt per getal (3.1.10 is nieuwer dan 3.1.9).
    public static func isNewer(_ store: String, than current: String) -> Bool {
        compare(store, current) > 0
    }

    /// Kan dit toestel de versie uit de App Store installeren? (Zonder opgave: ja.)
    public static func runs(minimumOs: String?, on os: String) -> Bool {
        guard let minimumOs else { return true }
        return compare(os, minimumOs) >= 0
    }

    private static func compare(_ a: String, _ b: String) -> Int {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }
        let y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p < q ? -1 : 1 }
        }
        return 0
    }
}
