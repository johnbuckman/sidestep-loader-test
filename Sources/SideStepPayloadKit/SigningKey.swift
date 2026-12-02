import Foundation
import Security

/// The user's signing certificate + private key, which SideStep writes into the app bundle
/// as SideStepSigning.plist when the app opts in (Info.plist `SideStepPayload`).
///
/// For development, a key can also be stored in this app's Keychain with `importSideStepJSON`
/// (SideStep's ~/Library/Application Support/SideStep/cert-<apple id>.json). The bundle wins.
public struct SigningKey: Sendable {
    public var privateKey: Data
    public var certificate: Data?
    public var teamID: String?
    public var source: String

    public static func current(bundle: Bundle = .main) -> SigningKey? {
        if let url = bundle.url(forResource: "SideStepSigning", withExtension: "plist"),
           let d = NSDictionary(contentsOf: url) as? [String: Any],
           let key = d["privateKey"] as? Data {
            return SigningKey(privateKey: key, certificate: d["certificate"] as? Data,
                              teamID: d["teamID"] as? String, source: "written by SideStep")
        }
        if let key = KeychainStore.get("key") {
            return SigningKey(privateKey: key, certificate: KeychainStore.get("cert"),
                              teamID: nil, source: "imported into this app's Keychain")
        }
        return nil
    }

    /// Development aid: store SideStep's cert-<apple id>.json in this app's Keychain.
    @discardableResult
    public static func importSideStepJSON(_ data: Data) -> Bool {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let key = (obj["key"] as? String).flatMap({ Data(base64Encoded: $0) }) else { return false }
        KeychainStore.set(key, "key")
        KeychainStore.set((obj["data"] as? String).flatMap { Data(base64Encoded: $0) }, "cert")
        return true
    }
    public static func forgetImported() { KeychainStore.set(nil, "key"); KeychainStore.set(nil, "cert") }
}

enum KeychainStore {
    private static let service = "com.sidestep.payloadkit"
    static func set(_ data: Data?, _ account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
        guard let data else { return }
        var add = q
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
    static func get(_ account: String) -> Data? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service, kSecAttrAccount as String: account,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
}

/// The app's own provisioning profile. SideStep embeds it; zsign takes the team ID and the
/// certificate matching the key from it.
public enum ProvisioningProfile {
    public static func path(bundle: Bundle = .main) -> String? {
        if let p = bundle.path(forResource: "embedded", ofType: "mobileprovision") { return p }
        // Simulator/testing aid: Documents/embedded.mobileprovision.
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let p = docs.appendingPathComponent("embedded.mobileprovision").path
        return FileManager.default.fileExists(atPath: p) ? p : nil
    }
    public static func summary(bundle: Bundle = .main) -> String {
        guard let path = path(bundle: bundle), let data = FileManager.default.contents(atPath: path),
              let s = data.range(of: Data("<?xml".utf8)),
              let e = data.range(of: Data("</plist>".utf8), in: s.lowerBound..<data.endIndex),
              let p = try? PropertyListSerialization.propertyList(from: data[s.lowerBound..<e.upperBound], format: nil) as? [String: Any]
        else { return "no provisioning profile (not installed by SideStep?)" }
        let team = (p["TeamIdentifier"] as? [String])?.first ?? "?"
        let exp = (p["ExpirationDate"] as? Date).map { DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .none) } ?? "?"
        return "team \(team), profile expires \(exp)"
    }
}
