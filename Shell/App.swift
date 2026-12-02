import SwiftUI
import SideStepPayloadKit

@main
struct LoaderTestApp: App {
    @StateObject private var loader = Loader()
    var body: some Scene {
        WindowGroup { ContentView().environmentObject(loader) }
    }
}

struct ContentView: View {
    @EnvironmentObject var loader: Loader
    @State private var showPayload = false

    var body: some View {
        NavigationView {
            List {
                Section {
                    Text("This app's screen comes from native code downloaded from GitHub, checked against its author's signature, and signed on this phone with your own key.")
                        .font(.footnote).foregroundColor(.secondary)
                }
                Section(header: Text("Payload")) {
                    Text(loader.status)
                    if loader.payload != nil {
                        Button("Show the payload's screen") { showPayload = true }.font(.headline)
                    }
                    Button("Check for an update") { Task { await loader.checkForUpdate() } }.disabled(loader.busy)
                    Button("Forget payloads", role: .destructive) { loader.reset() }
                }
                Section(header: HStack {
                    Text("Log")
                    Spacer()
                    Button("Copy") { UIPasteboard.general.string = loader.lines.joined(separator: "\n") }
                    Button("Clear") { loader.clearLog() }
                }) {
                    ForEach(Array(loader.lines.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("Loader Test")
        }
        .navigationViewStyle(.stack)
        .sheet(isPresented: $showPayload) { PayloadScreen(payload: loader.payload) }
    }
}

/// Hosts the UIViewController that the downloaded code builds.
struct PayloadScreen: UIViewControllerRepresentable {
    let payload: LoadedPayload?
    func makeUIViewController(context: Context) -> UIViewController {
        if let vc = payload?.rootViewController() { return vc }
        let vc = UIViewController()
        let l = UILabel(); l.text = "The payload has no screen"; l.textAlignment = .center
        vc.view = l
        return vc
    }
    func updateUIViewController(_ vc: UIViewController, context: Context) {}
}
