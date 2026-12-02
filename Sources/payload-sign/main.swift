// payload-sign: the author's side of SideStep payload updates.
//
//   payload-sign keygen
//       New Ed25519 key pair. Keep the private key secret (a CI secret); put the public key
//       in the app's Info.plist (SideStepPayload ▸ publicKey).
//   PAYLOAD_SIGNING_KEY=<private> payload-sign manifest <payload.dylib> <version> <build> <url> [minShell]
//       Prints a signed payload.json for that dylib.
//   payload-sign verify <payload.json> <publicKey> [payload.dylib]
//       Checks a manifest's signature (and the dylib's hash).
import Foundation
import CryptoKit
import PayloadManifest

func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }
let a = CommandLine.arguments

switch a.count > 1 ? a[1] : "" {
case "keygen":
    let k = Curve25519.Signing.PrivateKey()
    print("private (secret, e.g. GitHub secret PAYLOAD_SIGNING_KEY): \(k.rawRepresentation.base64EncodedString())")
    print("public  (Info.plist SideStepPayload ▸ publicKey):       \(k.publicKey.rawRepresentation.base64EncodedString())")

case "manifest":
    guard a.count >= 6, let build = Int(a[4]) else { fail("usage: payload-sign manifest <payload.dylib> <version> <build> <url> [minShell]") }
    guard let ks = ProcessInfo.processInfo.environment["PAYLOAD_SIGNING_KEY"], let kd = Data(base64Encoded: ks),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: kd) else { fail("set PAYLOAD_SIGNING_KEY to the base64 private key") }
    guard let dylib = FileManager.default.contents(atPath: a[2]) else { fail("can't read \(a[2])") }
    var m = PayloadManifest(version: a[3], build: build, url: a[5], sha256: Hex.sha256(dylib),
                            minShell: a.count > 6 ? Int(a[6]) ?? 1 : 1)
    try m.sign(with: key)
    let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    print(String(decoding: try enc.encode(m), as: UTF8.self))

case "verify":
    guard a.count >= 4, let md = FileManager.default.contents(atPath: a[2]),
          let m = try? JSONDecoder().decode(PayloadManifest.self, from: md),
          let pd = Data(base64Encoded: a[3]), let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: pd)
    else { fail("usage: payload-sign verify <payload.json> <publicKey> [payload.dylib]") }
    guard m.isSigned(by: pub) else { fail("❌ signature does not match this public key") }
    if a.count > 4 {
        guard let d = FileManager.default.contents(atPath: a[4]) else { fail("can't read \(a[4])") }
        guard Hex.sha256(d) == m.sha256.lowercased() else { fail("❌ \(a[4]) doesn't match the manifest's sha256") }
    }
    print("✅ \(m.version) (build \(m.build)) is signed by this key\(a.count > 4 ? " and the dylib matches" : "")")

default:
    fail("usage: payload-sign keygen | manifest … | verify …")
}
