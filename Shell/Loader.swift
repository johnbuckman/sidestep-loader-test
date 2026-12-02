import Foundation
import UIKit
import SideStepPayloadKit

/// The reference app's use of SideStepPayloadKit: load the current payload at launch, then
/// check for a newer one. Everything is logged to Documents/loader-test-log.txt line by line,
/// so the log survives a crash and can be read from a Mac with `devicectl device copy from`.
@MainActor
final class Loader: ObservableObject {
    @Published var lines: [String] = []
    @Published var busy = false
    @Published var payload: LoadedPayload?
    @Published var status = ""

    private(set) var updater: PayloadUpdater?
    private let fm = FileManager.default
    private let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    private var logFile: URL { docs.appendingPathComponent("loader-test-log.txt") }

    init() {
        log("── Shell \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "?"), shell API \(PayloadUpdater.shellAPI), iOS \(UIDevice.current.systemVersion)")
        // Development aid: SideStep's cert-<apple id>.json dropped into Documents is imported
        // once. Not needed when SideStep installed the app: it writes the key into the bundle.
        let drop = docs.appendingPathComponent("import-key.json")
        if let d = try? Data(contentsOf: drop) {
            log(SigningKey.importSideStepJSON(d) ? "Imported import-key.json into the Keychain" : "❌ import-key.json isn't a SideStep certificate file")
            try? fm.removeItem(at: drop)
        }
        log("Documents: " + docs.path)
        log("Signing key: " + (SigningKey.current()?.source ?? "none"))
        log("Profile: " + ProvisioningProfile.summary())

        // Testing aid: -manifest <url> replaces the Info.plist manifest URL.
        let override = UserDefaults.standard.string(forKey: "manifest").flatMap(URL.init(string:))
        updater = PayloadUpdater(manifestOverride: override, log: { [weak self] s in
            Task { @MainActor in self?.log(s) }
        })
        guard let updater else { log("❌ No SideStepPayload entry in Info.plist"); return }
        payload = updater.loadCurrent()
        status = payload.map { "Running payload \($0.version)" } ?? "No payload yet"
        Task { await checkForUpdate() }
    }

    func checkForUpdate() async {
        guard let updater, !busy else { return }
        busy = true; defer { busy = false }
        do {
            if let m = try await updater.update() {
                if payload == nil {
                    payload = updater.loadCurrent()
                    status = payload.map { "Running payload \($0.version)" } ?? "Payload \(m.version) didn't load"
                } else {
                    status = "Payload \(m.version) is ready: restart the app to use it"
                }
            }
        } catch {
            log("❌ " + error.localizedDescription)
        }
    }

    func reset() {
        updater?.reset()
        log("Forgot all payloads; restart the app")
        status = "Payloads cleared: restart the app"
    }

    // MARK: logging (written to disk at once, so it survives a crash)

    func log(_ s: String) {
        lines.append(s)
        let line = "[\(Self.time.string(from: Date()))] \(s)\n"
        if let h = try? FileHandle(forWritingTo: logFile) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.synchronize(); try? h.close()
        } else {
            try? Data(line.utf8).write(to: logFile)
        }
    }
    func clearLog() { lines = []; try? fm.removeItem(at: logFile) }
    private static let time: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f }()
}
