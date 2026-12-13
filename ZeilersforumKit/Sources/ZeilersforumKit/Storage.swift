import Foundation
import Security

/// Gebruikersnaam en wachtwoord in de sleutelhanger (Keychain), alleen op dit toestel.
public struct CredentialStore: Sendable {
    public struct Credentials: Sendable, Equatable {
        public var username: String
        public var password: String
        public init(username: String, password: String) { self.username = username; self.password = password }
    }

    private let service: String
    public init(service: String = "nl.kwillems.zeilersforum.login") { self.service = service }

    /// Blokkade na een uitlog waarbij het wissen niet bevestigd kon worden: dan geldt er geen bewaarde inlog (geen
    /// automatisch inloggen) en worden bewaarde cookies niet gebruikt, tot je zelf weer inlogt (broncodereview
    /// 13 december 2026, I4). Zelfde als Android (LogoutGuard).
    private var blockKey: String { "logoutBlocked.\(service)" }
    public var blocked: Bool { UserDefaults.standard.bool(forKey: blockKey) }
    public func block() { UserDefaults.standard.set(true, forKey: blockKey) }
    private func lift() { UserDefaults.standard.removeObject(forKey: blockKey) }

    public func load() -> Credentials? {
        if blocked { return nil }
        return loadRaw()
    }

    private func loadRaw() -> Credentials? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let dict = item as? [String: Any],
              let user = dict[kSecAttrAccount as String] as? String,
              let data = dict[kSecValueData as String] as? Data,
              let password = String(data: data, encoding: .utf8) else { return nil }
        return Credentials(username: user, password: password)
    }

    /// Bewaart de inlog; false als de sleutelhanger weigert (broncodereview iOS, 04). Een bestaand item wordt
    /// bijgewerkt in plaats van eerst gewist, zodat een mislukte stap geen half resultaat achterlaat.
    @discardableResult
    public func save(_ c: Credentials) -> Bool {
        // Zelf ingelogd: een eventuele blokkade van een mislukt uitloggen vervalt.
        lift()
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        let values: [String: Any] = [
            kSecAttrAccount as String: c.username,
            kSecValueData as String: Data(c.password.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updated = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if updated == errSecSuccess { return true }
        guard updated == errSecItemNotFound else { return false }
        return SecItemAdd(query.merging(values) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    /// Wist de inlog; true als er daarna echt niets meer staat (ook als er al niets stond).
    @discardableResult
    public func clear() -> Bool {
        let query = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary
        for _ in 0..<2 {
            let s = SecItemDelete(query)
            if s == errSecSuccess || s == errSecItemNotFound, loadRaw() == nil { return true }
        }
        // Niet gelukt: niet meer automatisch inloggen tot je zelf inlogt (I4).
        block()
        return false
    }
}

/// Bewaart de cookies van het forum (ook de sessiecookie), zodat je na het herstarten van de app
/// ingelogd blijft. iOS gooit sessiecookies anders weg als de app stopt.
final class CookieKeeper: @unchecked Sendable {
    private let storage: HTTPCookieStorage
    private let file: URL
    /// true na een uitlog waarbij het wissen niet bevestigd is: dan de bewaarde cookies niet gebruiken (I4).
    private let blocked: () -> Bool

    init(storage: HTTPCookieStorage, directory: URL, blocked: @escaping () -> Bool = { false }) {
        self.storage = storage
        self.file = directory.appendingPathComponent("cookies.plist")
        self.blocked = blocked
        restore()
    }

    private func restore() {
        if blocked() {
            // Uitloggen kon het wissen niet bevestigen: niets terugzetten, en nog eens proberen te wissen.
            _ = clear()
            return
        }
        guard let data = try? Data(contentsOf: file),
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]] else { return }
        for props in list {
            var p: [HTTPCookiePropertyKey: Any] = [:]
            for (k, v) in props { p[HTTPCookiePropertyKey(k)] = v }
            if let expires = p[.expires] as? Date, expires < Date() { continue }
            if let c = HTTPCookie(properties: p), ForumUrls.isForumCookie(c) { storage.setCookie(c) }
        }
    }

    func persist() {
        let cookies = storage.cookies?.filter(ForumUrls.isForumCookie) ?? []
        let list: [[String: Any]] = cookies.compactMap { c in
            guard let props = c.properties else { return nil }
            return Dictionary(uniqueKeysWithValues: props.map { ($0.key.rawValue, $0.value) })
        }
        if let data = try? PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0) {
            do {
                try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                // Niet mee in de iCloud-back-up (veiligheidsreview 3.1.0, M-02): wie de app op een ander toestel
                // terugzet, logt daar opnieuw in.
                var url = file
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try url.setResourceValues(values)
            } catch {
                // Lukt het uitsluiten van de back-up niet, dan liever geen bestand: na herstarten opnieuw
                // inloggen (broncodereview iOS, 04).
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    /// Wist de forumcookies, in het geheugen en op schijf; true als dat bevestigd is (I4).
    @discardableResult
    func clear() -> Bool {
        storage.cookies?.filter(ForumUrls.isForumCookie).forEach(storage.deleteCookie)
        // Lukt verwijderen niet, dan in elk geval leegmaken (broncodereview iOS, 04).
        if (try? FileManager.default.removeItem(at: file)) == nil, FileManager.default.fileExists(atPath: file.path) {
            try? Data().write(to: file, options: .atomic)
        }
        let memoryGone = storage.cookies?.contains(where: ForumUrls.isForumCookie) != true
        let fileGone = !FileManager.default.fileExists(atPath: file.path)
            || ((try? Data(contentsOf: file))?.isEmpty ?? false)
        return memoryGone && fileGone
    }
}

/// Laatst opgehaalde pagina's op schijf, om ze bij het openen meteen te kunnen tonen
/// terwijl de nieuwe versie wordt opgehaald.
final class PageCache: @unchecked Sendable {
    private let dir: URL
    private let maxFiles = 300
    /// Alle pagina's samen hooguit 50 MB, en elke pagina hooguit 30 dagen (hertoets 3); gelijk aan Android.
    private let maxBytes = 50 * 1024 * 1024
    private let maxAge: TimeInterval = 30 * 24 * 60 * 60

    init(directory: URL) {
        dir = directory.appendingPathComponent("pages", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Opgeslagen pagina's (ingelogd, met persoonlijke gegevens) niet mee in de iCloud-back-up
        // (veiligheidsreview, N-02). Geldt voor de hele map, ook voor bestanden die er later bij komen.
        var url = dir
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    private func file(_ key: String) -> URL {
        // Eenvoudige, stabiele naam (FNV-1a) zonder CryptoKit.
        var h: UInt64 = 0xcbf29ce484222325
        for b in key.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return dir.appendingPathComponent(String(h, radix: 16) + ".html")
    }

    func get(_ key: String) -> String? {
        let f = file(key)
        if let date = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
           Date().timeIntervalSince(date) > maxAge {
            try? FileManager.default.removeItem(at: f)
            return nil
        }
        return try? String(contentsOf: f, encoding: .utf8)
    }

    func put(_ key: String, _ html: String) {
        try? html.write(to: file(key), atomically: true, encoding: .utf8)
        trim()
    }

    func clear() {
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    /// Eén opgeslagen pagina weggooien (bijvoorbeeld een lijst die net is veranderd).
    func remove(_ key: String) {
        try? FileManager.default.removeItem(at: file(key))
    }

    /// Hoeveel ruimte de bewaarde pagina's innemen (bytes).
    var size: Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    /// Oude pagina's weg (hertoets 3), en daarna de oudste tot het aantal en de totale grootte binnen de grens zijn.
    private func trim() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys) else { return }
        let now = Date()
        var items: [(url: URL, date: Date, size: Int)] = []
        for f in files {
            let v = try? f.resourceValues(forKeys: Set(keys))
            let date = v?.contentModificationDate ?? .distantPast
            if now.timeIntervalSince(date) > maxAge { try? fm.removeItem(at: f); continue }
            items.append((f, date, v?.fileSize ?? 0))
        }
        items.sort { $0.date < $1.date }
        var total = items.reduce(0) { $0 + $1.size }
        while !items.isEmpty && (items.count > maxFiles || total > maxBytes) {
            let oldest = items.removeFirst()
            total -= oldest.size
            try? fm.removeItem(at: oldest.url)
        }
    }
}
