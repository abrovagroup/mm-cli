import Foundation

/// Připojení k Macu. Hodnoty se do aplikace vkládají až při podpisu na Macu (MMConfig.plist),
/// v repozitáři ani v sestavení z GitHubu nejsou.
struct AppConfig {
    var hosts: [String]
    let defaultHosts: [String]
    let port: Int
    let token: String
    let pin: String
    let name: String

    private static let hostsKey = "hostsOverride"

    static func load(bundle: Bundle = .main) -> AppConfig? {
        guard let url = bundle.url(forResource: "MMConfig", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let token = plist["token"] as? String,
              let pin = plist["pin"] as? String,
              let port = plist["port"] as? Int,
              let hosts = plist["hosts"] as? [String]
        else { return nil }
        let override = UserDefaults.standard.stringArray(forKey: hostsKey)
        return AppConfig(hosts: override ?? hosts, defaultHosts: hosts, port: port, token: token,
                         pin: pin.lowercased(), name: plist["name"] as? String ?? "Mac")
    }

    /// Vlastní seznam adres z nastavení aplikace; prázdný seznam vrací výchozí.
    mutating func setHosts(_ list: [String]) {
        if list.isEmpty || list == defaultHosts {
            UserDefaults.standard.removeObject(forKey: AppConfig.hostsKey)
            hosts = defaultHosts
        } else {
            UserDefaults.standard.set(list, forKey: AppConfig.hostsKey)
            hosts = list
        }
    }
}
