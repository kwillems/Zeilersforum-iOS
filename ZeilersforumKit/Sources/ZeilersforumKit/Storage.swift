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

    public func load() -> Credentials? {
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

    public func save(_ c: Credentials) {
        clear()
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: c.username,
            kSecValueData as String: Data(c.password.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        SecItemAdd(item as CFDictionary, nil)
    }

    public func clear() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
    }
}

/// Bewaart de cookies van het forum (ook de sessiecookie), zodat je na het herstarten van de app
/// ingelogd blijft. iOS gooit sessiecookies anders weg als de app stopt.
final class CookieKeeper: @unchecked Sendable {
    private let storage: HTTPCookieStorage
    private let file: URL

    init(storage: HTTPCookieStorage, directory: URL) {
        self.storage = storage
        self.file = directory.appendingPathComponent("cookies.plist")
        restore()
    }

    private func restore() {
        guard let data = try? Data(contentsOf: file),
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]] else { return }
        for props in list {
            var p: [HTTPCookiePropertyKey: Any] = [:]
            for (k, v) in props { p[HTTPCookiePropertyKey(k)] = v }
            if let expires = p[.expires] as? Date, expires < Date() { continue }
            if let c = HTTPCookie(properties: p) { storage.setCookie(c) }
        }
    }

    func persist() {
        let cookies = storage.cookies?.filter { $0.domain.contains("zeilersforum.nl") } ?? []
        let list: [[String: Any]] = cookies.compactMap { c in
            guard let props = c.properties else { return nil }
            return Dictionary(uniqueKeysWithValues: props.map { ($0.key.rawValue, $0.value) })
        }
        if let data = try? PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0) {
            try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            // Niet mee in de iCloud-back-up (veiligheidsreview 3.1.0, M-02): wie de app op een ander toestel
            // terugzet, logt daar opnieuw in.
            var url = file
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
    }

    func clear() {
        storage.cookies?.filter { $0.domain.contains("zeilersforum.nl") }.forEach(storage.deleteCookie)
        try? FileManager.default.removeItem(at: file)
    }
}

/// Laatst opgehaalde pagina's op schijf, om ze bij het openen meteen te kunnen tonen
/// terwijl de nieuwe versie wordt opgehaald.
final class PageCache: @unchecked Sendable {
    private let dir: URL
    private let maxFiles = 300

    init(directory: URL) {
        dir = directory.appendingPathComponent("pages", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Opgeslagen pagina's (soms privéberichten of het Clubhuis) niet mee in de iCloud-back-up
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

    func get(_ key: String) -> String? { try? String(contentsOf: file(key), encoding: .utf8) }

    func put(_ key: String, _ html: String) {
        try? html.write(to: file(key), atomically: true, encoding: .utf8)
        trim()
    }

    func clear() {
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    /// Hoeveel ruimte de bewaarde pagina's innemen (bytes).
    var size: Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    private func trim() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]),
              files.count > maxFiles else { return }
        let sorted = files.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a < b
        }
        sorted.prefix(files.count - maxFiles + 50).forEach { try? fm.removeItem(at: $0) }
    }
}
