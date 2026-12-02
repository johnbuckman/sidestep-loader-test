import Foundation
import CryptoKit

/// payload.json: what the author publishes next to each payload.dylib.
/// The signature is Ed25519 over `signedMessage`, made with the author's private key;
/// the app checks it with the public key in its Info.plist before trusting anything else.
public struct PayloadManifest: Codable, Equatable, Sendable {
    public var version: String      // shown to people, e.g. "v3"
    public var build: Int           // only ever goes up; older builds are never installed
    public var url: String          // where payload.dylib is
    public var sha256: String       // lowercase hex of payload.dylib
    public var minShell: Int        // lowest SideStepPayloadKit.shellAPI that can load it
    public var signature: String    // base64 Ed25519 signature

    public init(version: String, build: Int, url: String, sha256: String, minShell: Int, signature: String = "") {
        self.version = version; self.build = build; self.url = url
        self.sha256 = sha256; self.minShell = minShell; self.signature = signature
    }

    /// Exactly what gets signed. Changing any field breaks the signature.
    public var signedMessage: Data {
        Data("sidestep-payload-v1\n\(version)\n\(build)\n\(sha256.lowercased())\n\(minShell)\n\(url)".utf8)
    }

    /// True if `signature` was made by the holder of `publicKey`'s private key.
    public func isSigned(by publicKey: Curve25519.Signing.PublicKey) -> Bool {
        guard let sig = Data(base64Encoded: signature) else { return false }
        return publicKey.isValidSignature(sig, for: signedMessage)
    }

    /// Author side (CI): fill in `signature`.
    public mutating func sign(with privateKey: Curve25519.Signing.PrivateKey) throws {
        signature = try privateKey.signature(for: signedMessage).base64EncodedString()
    }
}

/// What the app declares in its Info.plist under `SideStepPayload`.
public struct PayloadConfig: Sendable {
    public var manifestURL: URL
    public var publicKey: Curve25519.Signing.PublicKey
    /// The payload shipped inside the app: Frameworks/<bundled>.framework, embedded but not
    /// linked. SideStep signs it with the rest of the app at install, so it works offline
    /// from the first launch. Whichever is newer, it or the downloaded one, is loaded.
    public var bundled: String?
    public var bundledBuild: Int
    public var bundledVersion: String

    public init(manifestURL: URL, publicKey: Curve25519.Signing.PublicKey,
                bundled: String? = nil, bundledBuild: Int = 0, bundledVersion: String = "") {
        self.manifestURL = manifestURL; self.publicKey = publicKey
        self.bundled = bundled; self.bundledBuild = bundledBuild; self.bundledVersion = bundledVersion
    }

    /// Reads `SideStepPayload` = { manifest: URL, publicKey: base64 of 32 raw bytes,
    /// and optionally bundled: framework name, bundledBuild: Int, bundledVersion: String }.
    public init?(infoDictionary: [String: Any]?) {
        guard let d = infoDictionary?["SideStepPayload"] as? [String: Any],
              let m = (d["manifest"] as? String).flatMap(URL.init(string:)),
              let k = (d["publicKey"] as? String).flatMap({ Data(base64Encoded: $0) }),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: k) else { return nil }
        // Build settings arrive as strings when substituted into Info.plist.
        let build = (d["bundledBuild"] as? Int) ?? Int((d["bundledBuild"] as? String) ?? "") ?? 0
        let name = (d["bundled"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        self.init(manifestURL: m, publicKey: key, bundled: name, bundledBuild: build,
                  bundledVersion: (d["bundledVersion"] as? String) ?? "")
    }
}

public enum Hex {
    public static func sha256(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
}
