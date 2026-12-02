import Foundation
import SSTSigner

public enum PayloadError: LocalizedError {
    case noConfig, noKey, noProfile
    case http(Int), badManifest(String), badSignature, hashMismatch(expected: String, got: String)
    case signing(Int, String), refused(String)

    public var errorDescription: String? {
        switch self {
        case .noConfig: return "This app has no SideStepPayload entry in its Info.plist"
        case .noKey: return "No signing key: install this app with SideStep (or import a key for testing)"
        case .noProfile: return "No provisioning profile in this app"
        case .http(let c): return "Download failed (HTTP \(c))"
        case .badManifest(let s): return "Bad payload.json: \(s)"
        case .badSignature: return "payload.json is not signed by this app's author: refused"
        case .hashMismatch(let e, let g): return "payload.dylib doesn't match payload.json (expected \(e.prefix(12))…, got \(g.prefix(12))…): refused"
        case .signing(let rc, let log): return "Signing on this phone failed (\(rc)): \(log)"
        case .refused(let why): return "iOS refused to load the payload: \(why)"
        }
    }
}

/// A payload that is loaded into this process.
public final class LoadedPayload {
    public let version: String
    public let build: Int
    let handle: UnsafeMutableRawPointer

    init(version: String, build: Int, handle: UnsafeMutableRawPointer) {
        self.version = version; self.build = build; self.handle = handle
    }

    /// Looks up a C symbol the payload exports.
    public func symbol(_ name: String) -> UnsafeMutableRawPointer? { dlsym(handle, name) }

    /// `const char *sidestep_payload_version(void)`, the payload's own description of itself.
    public var describe: String? {
        guard let s = symbol("sidestep_payload_version") else { return nil }
        typealias F = @convention(c) () -> UnsafePointer<CChar>?
        return unsafeBitCast(s, to: F.self)().map { String(cString: $0) }
    }
}

/// Keeps an app's native payload up to date. See docs/PAYLOAD-UPDATES.md (SideStep repo).
///
/// At launch call `loadCurrent()`; later call `update()`. A new payload is staged and signed by
/// `update()` and becomes current; it's loaded on the next `loadCurrent()` (code that's already
/// loaded can't be swapped out safely), or at once if nothing was loaded yet.
public final class PayloadUpdater {
    /// The shell API this library offers. A payload whose manifest says `minShell` > this
    /// needs a newer app, installed through SideStep.
    public static let shellAPI = 1

    public let config: PayloadConfig
    public private(set) var loaded: LoadedPayload?
    public var log: (String) -> Void

    private let fm = FileManager.default
    private let dir: URL
    private var stateURL: URL { dir.appendingPathComponent("state.json") }
    private let bundle: Bundle

    struct Installed: Codable, Equatable { var version: String; var build: Int; var unsignedFile: String; var signedFile: String? }
    struct State: Codable { var current: Installed?; var previous: Installed?; var bad: [Int] = []; var loading: Int? }

    /// `manifestOverride` replaces the Info.plist manifest URL (testing); the public key
    /// always comes from Info.plist.
    public init?(bundle: Bundle = .main, manifestOverride: URL? = nil, log: @escaping (String) -> Void = { _ in }) {
        guard var cfg = PayloadConfig(infoDictionary: bundle.infoDictionary) else { return nil }
        if let o = manifestOverride { cfg.manifestURL = o }
        self.config = cfg; self.log = log; self.bundle = bundle
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("SideStepPayload", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    /// The payload that will load at launch, if any.
    public var currentVersion: String? { readState().current?.version }
    public var currentBuild: Int? { readState().current?.build }

    // MARK: launch

    /// Applies the crash guard, then loads the newest good payload: the downloaded one, or the
    /// one bundled in the app if that's newer (e.g. SideStep just installed a newer build of
    /// the app). Returns nil if there's none, or it couldn't be loaded.
    @discardableResult
    public func loadCurrent() -> LoadedPayload? {
        if let loaded { return loaded }
        var st = readState()
        if let crashed = st.loading {
            log("⚠️ Build \(crashed) crashed the app while loading last time: not loading it again")
            if !st.bad.contains(crashed) { st.bad.append(crashed) }
            if st.current?.build == crashed { st.current = st.previous; st.previous = nil }
            st.loading = nil
            writeState(st)
        }

        if var cur = st.current, cur.build > config.bundledBuild {
            // Load the copy signed earlier. If that fails (e.g. SideStep renewed the certificate
            // and the profile no longer lists the old one), sign the verified original again.
            if let s = cur.signedFile, fm.fileExists(atPath: dir.appendingPathComponent(s).path),
               let p = open(path: dir.appendingPathComponent(s).path, version: cur.version, build: cur.build, state: &st) {
                return p
            }
            do {
                let s = try sign(dir.appendingPathComponent(cur.unsignedFile))
                cur.signedFile = s.lastPathComponent
                st.current = cur
                writeState(st)
                if let p = open(path: s.path, version: cur.version, build: cur.build, state: &st) { return p }
            } catch {
                log("❌ \(error.localizedDescription)")
            }
            log("Falling back to the payload bundled in the app")
        }
        return loadBundled(state: &st)
    }

    /// Frameworks/<bundled>.framework/<bundled>, signed by SideStep with the app.
    private func loadBundled(state st: inout State) -> LoadedPayload? {
        guard let name = config.bundled, let fw = bundle.privateFrameworksPath else { return nil }
        let path = (fw as NSString).appendingPathComponent("\(name).framework/\(name)")
        guard fm.fileExists(atPath: path) else { log("❌ No bundled payload at Frameworks/\(name).framework"); return nil }
        let v = config.bundledVersion.isEmpty ? "bundled" : config.bundledVersion
        // No crash marker: there's nothing older to fall back to.
        return open(path: path, version: v, build: config.bundledBuild, state: &st, guardCrash: false)
    }

    private func open(path: String, version: String, build: Int, state st: inout State, guardCrash: Bool = true) -> LoadedPayload? {
        if guardCrash { st.loading = build; writeState(st) }      // crash marker
        defer { if guardCrash { st.loading = nil; writeState(st) } }
        guard let h = dlopen(path, RTLD_NOW) else {
            log("❌ " + PayloadError.refused(dlerror().map { String(cString: $0) } ?? "unknown").localizedDescription)
            return nil
        }
        let lp = LoadedPayload(version: version, build: build, handle: h)
        // Optional `void sidestep_payload_did_launch(void)`: the payload's chance to do what
        // must happen during app launch (register background tasks, notification delegates…).
        // Inside the crash guard, so a payload that dies here is skipped next time.
        if let s = lp.symbol("sidestep_payload_did_launch") {
            typealias F = @convention(c) () -> Void
            unsafeBitCast(s, to: F.self)()
        }
        log("✅ Loaded payload \(version) (build \(build)\(guardCrash ? "" : ", bundled"))" + (lp.describe.map { ": \($0)" } ?? ""))
        loaded = lp
        return lp
    }

    // MARK: updates

    /// Checks the manifest and, if there's a newer build, verifies, downloads, signs and stages
    /// it as current. Returns its manifest, or nil if there was nothing new.
    @discardableResult
    public func update() async throws -> PayloadManifest? {
        // Without SideStep's key there's no way to sign a download (App Store, TestFlight or
        // Xcode installs), so don't fetch anything: the bundled payload is what runs.
        guard SigningKey.current(bundle: bundle) != nil else {
            log("No SideStep signing key: using the payload bundled in the app")
            return nil
        }
        log("Checking \(config.manifestURL.absoluteString)")
        let mData = try await fetch(config.manifestURL)
        let m: PayloadManifest
        do { m = try JSONDecoder().decode(PayloadManifest.self, from: mData) }
        catch { throw PayloadError.badManifest(error.localizedDescription) }
        guard m.isSigned(by: config.publicKey) else { throw PayloadError.badSignature }
        log("✅ payload.json for \(m.version) (build \(m.build)) is signed by the app's author")

        var st = readState()
        if m.minShell > Self.shellAPI {
            log("Payload \(m.version) needs a newer version of this app (shell API \(m.minShell), this is \(Self.shellAPI))")
            return nil
        }
        if st.bad.contains(m.build) { log("Build \(m.build) crashed before: skipping"); return nil }
        let have = max(st.current?.build ?? 0, config.bundledBuild)
        if m.build <= have {
            log(m.build == have ? "Already up to date (build \(have))" : "Ignoring older build \(m.build)")
            return nil
        }

        guard let url = URL(string: m.url) else { throw PayloadError.badManifest("url") }
        log("Downloading \(m.version)…")
        let bytes = try await fetch(url)
        let got = Hex.sha256(bytes)
        guard got == m.sha256.lowercased() else { throw PayloadError.hashMismatch(expected: m.sha256, got: got) }
        log("✅ Downloaded \(bytes.count) bytes, SHA-256 matches")

        let unsigned = dir.appendingPathComponent("u-\(m.build).dylib")
        try bytes.write(to: unsigned)
        let signed = try sign(unsigned)

        st = readState()
        let new = Installed(version: m.version, build: m.build, unsignedFile: unsigned.lastPathComponent,
                            signedFile: signed.lastPathComponent)
        if st.current != nil { st.previous = st.current }
        st.current = new
        writeState(st)
        prune(st)
        log("✅ Payload \(m.version) is ready" + (loaded == nil ? "" : "; it loads next time the app starts"))
        return m
    }

    /// Forgets every payload (and the crash list); the app falls back to its built-in UI.
    public func reset() {
        try? fm.removeItem(at: dir)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    // MARK: signing on the phone

    /// Signs a copy of `unsigned` with the user's key and returns a fresh file holding the
    /// signed bytes. Two iOS 27 rules apply (docs/PAYLOAD-UPDATES.md): no entitlements blob
    /// in a dylib (our zsign leaves it out), and dlopen a fresh file, not the one zsign wrote
    /// through its shared mmap (that got the app killed with CODESIGNING "Invalid Page").
    func sign(_ unsigned: URL) throws -> URL {
        guard let key = SigningKey.current(bundle: bundle) else { throw PayloadError.noKey }
        guard let prov = ProvisioningProfile.path(bundle: bundle) else { throw PayloadError.noProfile }
        let tag = UUID().uuidString.prefix(8)
        let work = dir.appendingPathComponent("w-\(tag).dylib")
        let keyFile = fm.temporaryDirectory.appendingPathComponent("k-\(tag)")
        let certFile = fm.temporaryDirectory.appendingPathComponent("c-\(tag)")
        defer { try? fm.removeItem(at: work); try? fm.removeItem(at: keyFile); try? fm.removeItem(at: certFile) }
        try fm.copyItem(at: unsigned, to: work)
        try key.privateKey.write(to: keyFile, options: .completeFileProtection)
        if let c = key.certificate { try c.write(to: certFile) }

        var buf = [CChar](repeating: 0, count: 8192)
        let certPath: String? = key.certificate == nil ? nil : certFile.path
        let rc: Int32 = withOptionalCString(certPath) { cert in
            sst_sign_macho(work.path, keyFile.path, cert, "", prov, "com.sidestep.payload", &buf, buf.count)
        }
        let zlog = String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines)
        guard rc == 0 else { throw PayloadError.signing(Int(rc), zlog) }
        if let signer = zlog.split(separator: "\n").first(where: { $0.hasPrefix("signer:") }) {
            log("✅ Signed on this phone (\(signer.dropFirst(8)))")
        }
        let fresh = dir.appendingPathComponent("s-\(tag).dylib")
        try Data(contentsOf: work, options: .uncached).write(to: fresh)
        return fresh
    }

    // MARK: helpers

    private func fetch(_ url: URL) async throws -> Data {
        if url.isFileURL { return try Data(contentsOf: url) }   // testing aid
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw PayloadError.http(code) }
        return data
    }

    private func readState() -> State {
        (try? JSONDecoder().decode(State.self, from: Data(contentsOf: stateURL))) ?? State()
    }
    private func writeState(_ s: State) {
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: stateURL, options: .atomic) }
    }
    /// Keeps the files of the current and previous payloads; deletes the rest.
    private func prune(_ st: State) {
        let keep = Set([st.current, st.previous].compactMap { $0 }.flatMap { [$0.unsignedFile, $0.signedFile].compactMap { $0 } } + ["state.json"])
        for f in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where !keep.contains(f) {
            try? fm.removeItem(at: dir.appendingPathComponent(f))
        }
    }
}

private func withOptionalCString<R>(_ s: String?, _ body: (UnsafePointer<CChar>?) -> R) -> R {
    guard let s else { return body(nil) }
    return s.withCString { body($0) }
}
