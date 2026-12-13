import Foundation
import SwiftUI
import Network
import Observation
import ZeilersforumKit

/// Sleutels en keuzes van de instellingen (bewaard met @AppStorage / UserDefaults).
enum Settings {
    static let postOrderKey = "postOrder"
    static let imageModeKey = "imageMode"
    static let recentPeriodKey = "recentPeriod"
    static let searchPeriodKey = "searchPeriod"
    static let resumeOldestKey = "resumeOldest"
    static let resumeNewestKey = "resumeNewest"
    /// Knop bij elke thread in de lijsten om hem te verbergen; verborgen threads weglaten.
    static let hideTopicsKey = "hideTopics"
    /// Opmaakbalk bovenaan (boven het berichtveld) in plaats van onderaan (boven het toetsenbord).
    static let editorToolbarTopKey = "editorToolbarTop"
    /// Schrijfvak bij het onderwerp, zoals je het de vorige keer achterliet: volledig scherm, en de gesleepte breedte
    /// op de iPad. Geen instelling: de app onthoudt het.
    static let composerFullKey = "composerFull"
    static let composerFractionKey = "composerFraction"
    /// Weergave: "system" (iOS volgen), "light" of "dark".
    static let themeModeKey = "themeMode"
    /// Classic, Clean of Lime.
    static let appStyleKey = "appStyle"
}

/// Periode van "Recente discussies"; de waarde is wat de site in de keuzelijst gebruikt (sel=…).
enum RecentPeriod: Int, CaseIterable, Identifiable {
    case sinceLastVisit = 0, hours4 = 4, hours8 = 8, hours12 = 12, hours24 = 24, hours48 = 48
    case week = 168, month = 720, year = 8760, all = -1
    var id: Int { rawValue }
    var label: String {
        switch self {
        case .sinceLastVisit: "Sinds laatste bezoek"
        case .hours4: "4 uur"
        case .hours8: "8 uur"
        case .hours12: "12 uur"
        case .hours24: "24 uur"
        case .hours48: "48 uur"
        case .week: "Week"
        case .month: "Maand"
        case .year: "Jaar"
        case .all: "Alle"
        }
    }
}

/// Wanneer foto's in berichten automatisch worden geladen.
enum ImageMode: String, CaseIterable, Identifiable {
    case always, wifiOnly, onTap
    var id: String { rawValue }
    var label: String {
        switch self {
        case .always: "Altijd"
        case .wifiOnly: "Alleen via wifi"
        case .onTap: "Pas na een tik"
        }
    }
}

extension PostOrder {
    var label: String { self == .oldestFirst ? "Oud → nieuw" : "Nieuw → oud" }
}

/// Houdt bij of er via wifi (of een ander niet-duur netwerk) verbinding is.
@MainActor @Observable
final class NetworkWatcher {
    private(set) var onWifi = true
    private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let wifi = path.status == .satisfied && !path.isExpensive
            Task { @MainActor in self?.onWifi = wifi }
        }
        monitor.start(queue: DispatchQueue(label: "netwerk"))
    }
}

/// Waar je in een onderwerp was gebleven (bericht-id per onderwerp), om daar weer te openen.
enum ReadingPositions {
    private static let key = "readingPositions"
    private static let maxEntries = 500

    static func get(_ topicUrl: String) -> (post: String, page: Int)? {
        guard let d = UserDefaults.standard.dictionary(forKey: key)?[ForumParser.topicId(topicUrl)] as? [String: Any],
              let post = d["post"] as? String, let page = d["page"] as? Int else { return nil }
        return (post, page)
    }

    static func set(_ topicUrl: String, post: String, page: Int) {
        var all = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        all[ForumParser.topicId(topicUrl)] = ["post": post, "page": page, "t": Date().timeIntervalSince1970]
        if all.count > maxEntries {
            let oldest = all.sorted { (($0.value as? [String: Any])?["t"] as? Double ?? 0) < (($1.value as? [String: Any])?["t"] as? Double ?? 0) }
            oldest.prefix(all.count - maxEntries).forEach { all[$0.key] = nil }
        }
        UserDefaults.standard.set(all, forKey: key)
    }
}

/// Threads die je hebt verborgen, alleen op dit toestel (zoals HiddenTopics.kt in de Android-app).
/// Per onderwerp-id de titel (voor het overzicht bij Instellingen) en wanneer je het verborg.
@MainActor @Observable
final class HiddenTopics {
    struct Item: Identifiable, Hashable {
        let id: String
        let title: String
        let time: Date
    }

    private static let key = "hiddenTopics"
    /// Nieuwste eerst.
    private(set) var items: [Item] = []
    private(set) var ids: Set<String> = []

    init() { load() }

    func hide(_ id: String, title: String) {
        guard !id.isEmpty else { return }
        var all = UserDefaults.standard.dictionary(forKey: Self.key) ?? [:]
        all[id] = ["title": title, "time": Date().timeIntervalSince1970]
        UserDefaults.standard.set(all, forKey: Self.key)
        load()
    }

    func show(_ id: String) {
        var all = UserDefaults.standard.dictionary(forKey: Self.key) ?? [:]
        all[id] = nil
        UserDefaults.standard.set(all, forKey: Self.key)
        load()
    }

    func showAll() {
        UserDefaults.standard.removeObject(forKey: Self.key)
        load()
    }

    private func load() {
        let all = UserDefaults.standard.dictionary(forKey: Self.key) ?? [:]
        items = all.compactMap { id, value in
            guard let d = value as? [String: Any], let t = d["time"] as? Double else { return nil }
            return Item(id: id, title: d["title"] as? String ?? "", time: Date(timeIntervalSince1970: t))
        }.sorted { $0.time > $1.time }
        ids = Set(items.map(\.id))
    }
}

/// Leden die je negeert, alleen op dit toestel (de site merkt er niets van; zoals IgnoredUsers.kt in de
/// Android-app). Hun berichten en citaten worden ingeklapt, hun onderwerpen en privéberichten weggelaten.
/// Namen tellen zonder verschil tussen hoofd- en kleine letters.
@MainActor @Observable
final class IgnoredUsers {
    struct Item: Identifiable, Hashable {
        let name: String
        let time: Date
        var id: String { IgnoredNames.key(name) }
    }

    private static let key = "ignoredUsers"
    /// Nieuwste eerst.
    private(set) var items: [Item] = []
    /// Namen in kleine letters, om snel op te zoeken.
    private(set) var keys: Set<String> = []

    init() { load() }

    func contains(_ name: String) -> Bool { !keys.isEmpty && keys.contains(IgnoredNames.key(name)) }

    func ignore(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        var all = UserDefaults.standard.dictionary(forKey: Self.key) ?? [:]
        all[IgnoredNames.key(n)] = ["name": n, "time": Date().timeIntervalSince1970]
        UserDefaults.standard.set(all, forKey: Self.key)
        load()
    }

    func unignore(_ name: String) {
        var all = UserDefaults.standard.dictionary(forKey: Self.key) ?? [:]
        all[IgnoredNames.key(name)] = nil
        UserDefaults.standard.set(all, forKey: Self.key)
        load()
    }

    private func load() {
        let all = UserDefaults.standard.dictionary(forKey: Self.key) ?? [:]
        items = all.compactMap { _, value in
            guard let d = value as? [String: Any], let n = d["name"] as? String, let t = d["time"] as? Double else { return nil }
            return Item(name: n, time: Date(timeIntervalSince1970: t))
        }.sorted { $0.time > $1.time }
        keys = Set(items.map(\.id))
    }
}

/// Licht of donker, of zoals iOS is ingesteld.
enum ThemeMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "Systeem volgen"
        case .light: "Licht"
        case .dark: "Donker"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
