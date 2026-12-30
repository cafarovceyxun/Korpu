import Foundation

struct Settings: Codable, Equatable {
    var directText = ""
    var failover = true
    var connectOnLaunch = false
    var notify = true
}

/// Tətbiqlə VPN genişlənməsinin ortaq yaddaşı. Serverlər Keychain-dədir (ProfileStore), burada sirr yoxdur.
enum Store {
    static let group = "group.com.cafarovceyxun.korpu"
    static let defaults = UserDefaults(suiteName: group) ?? .standard

    static var settings: Settings {
        get { defaults.data(forKey: "settings").flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings() }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "settings") }
    }
    static var selected: UUID? {
        get { defaults.string(forKey: "selected").flatMap(UUID.init(uuidString:)) }
        set { defaults.set(newValue?.uuidString, forKey: "selected") }
    }
    /// Genişlənmə dayananda yaddaşı da gedir, ona görə son vəziyyəti (səbəb və jurnal) burada qoyur.
    static var last: Data? {
        get { defaults.data(forKey: "last") }
        set { defaults.set(newValue, forKey: "last") }
    }

    /// Mühərrikin son işləyən yolları (adi, ECH, parçalama) saxladığı ortaq qovluq.
    static var folder: String { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.path ?? NSTemporaryDirectory() }

    /// Mühərrikin Start sorğusu.
    static func request() throws -> String {
        struct Request: Encodable { let profiles: [Profile]; let selected: String; let failover: Bool; let direct: String }
        let s = settings
        let r = Request(profiles: try ProfileStore.load(), selected: selected?.uuidString ?? "", failover: s.failover, direct: s.directText)
        return String(decoding: try JSONEncoder().encode(r), as: UTF8.self)
    }
}
