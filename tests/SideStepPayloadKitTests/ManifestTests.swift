import XCTest
import CryptoKit
@testable import PayloadManifest

final class ManifestTests: XCTestCase {
    let author = Curve25519.Signing.PrivateKey()

    func signed() throws -> PayloadManifest {
        var m = PayloadManifest(version: "v3", build: 12, url: "https://example.com/v3/payload.dylib",
                                sha256: Hex.sha256(Data("dylib".utf8)), minShell: 1)
        try m.sign(with: author)
        return m
    }

    func testSignedByAuthor() throws {
        XCTAssertTrue(try signed().isSigned(by: author.publicKey))
    }

    func testOtherKeyRejected() throws {
        XCTAssertFalse(try signed().isSigned(by: Curve25519.Signing.PrivateKey().publicKey))
    }

    func testEveryFieldIsCovered() throws {
        let good = try signed()
        var tampered: [PayloadManifest] = []
        var m = good; m.version = "v4"; tampered.append(m)
        m = good; m.build = 13; tampered.append(m)
        m = good; m.url = "https://evil.example/payload.dylib"; tampered.append(m)
        m = good; m.sha256 = Hex.sha256(Data("evil".utf8)); tampered.append(m)
        m = good; m.minShell = 0; tampered.append(m)
        for t in tampered { XCTAssertFalse(t.isSigned(by: author.publicKey), "\(t)") }
    }

    func testGarbageSignatureRejected() throws {
        var m = try signed(); m.signature = "not base64!"
        XCTAssertFalse(m.isSigned(by: author.publicKey))
    }

    func testJSONRoundTrip() throws {
        let m = try signed()
        let back = try JSONDecoder().decode(PayloadManifest.self, from: JSONEncoder().encode(m))
        XCTAssertEqual(back, m)
        XCTAssertTrue(back.isSigned(by: author.publicKey))
    }

    func testConfigFromInfoPlist() {
        let pub = author.publicKey.rawRepresentation.base64EncodedString()
        let cfg = PayloadConfig(infoDictionary: ["SideStepPayload": ["manifest": "https://example.com/payload.json", "publicKey": pub]])
        XCTAssertEqual(cfg?.manifestURL.absoluteString, "https://example.com/payload.json")
        XCTAssertEqual(cfg?.publicKey.rawRepresentation, author.publicKey.rawRepresentation)
        XCTAssertNil(PayloadConfig(infoDictionary: ["SideStepPayload": ["manifest": "https://x", "publicKey": "short"]]))
        XCTAssertNil(PayloadConfig(infoDictionary: [:]))
        XCTAssertNil(cfg?.bundled)
        XCTAssertEqual(cfg?.bundledBuild, 0)
    }

    func testBundledPayloadFromInfoPlist() {
        let pub = author.publicKey.rawRepresentation.base64EncodedString()
        // Xcode substitutes build settings as strings.
        let cfg = PayloadConfig(infoDictionary: ["SideStepPayload": [
            "manifest": "https://example.com/payload.json", "publicKey": pub,
            "bundled": "AppPayload", "bundledBuild": "42", "bundledVersion": "v1.2"]])
        XCTAssertEqual(cfg?.bundled, "AppPayload")
        XCTAssertEqual(cfg?.bundledBuild, 42)
        XCTAssertEqual(cfg?.bundledVersion, "v1.2")
        let empty = PayloadConfig(infoDictionary: ["SideStepPayload": [
            "manifest": "https://example.com/payload.json", "publicKey": pub, "bundled": "", "bundledBuild": 7]])
        XCTAssertNil(empty?.bundled)
        XCTAssertEqual(empty?.bundledBuild, 7)
    }
}
