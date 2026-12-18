import NetworkExtension
import SwiftUI

@MainActor final class BuiltIn: ObservableObject {
    @Published var manager: NETunnelProviderManager?
    @Published var busy = false
    @Published var issue = ""
    @Published var status: NEVPNStatus = .invalid
    var bundle: String {
        guard let root = Bundle.main.builtInPlugInsURL else { return "" }
        return Bundle(url:root.appendingPathComponent("AtlasTunnel.appex"))?.bundleIdentifier ?? ""
    }
    func update() { status = manager?.connection.status ?? .invalid }
    func load() async throws {
        guard !bundle.isEmpty else { throw CocoaError(.fileNoSuchFile) }
        let profiles = try await NETunnelProviderManager.loadAllFromPreferences()
        manager = profiles.first { ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == bundle }
        update()
    }
    func connect() async {
        guard !busy else { return }
        busy = true; issue = ""
        defer { busy = false; update() }
        do {
            try await load()
            let profile = manager ?? NETunnelProviderManager()
            if profile.connection.status == .connected { return }
            let options = NETunnelProviderProtocol()
            options.providerBundleIdentifier = bundle
            options.serverAddress = "10.7.0.1"
            options.disconnectOnSleep = false
            profile.localizedDescription = "Atlas Local"
            profile.protocolConfiguration = options
            profile.isEnabled = true
            try await profile.saveToPreferences()
            try await profile.loadFromPreferences()
            manager = profile
            try profile.connection.startVPNTunnel()
        } catch {
            issue = "Could not start Atlas Local. \(error.localizedDescription) Check VPN permission and Network Extensions signing for Atlas and AtlasTunnel."
        }
    }
}

struct LocalTunnelControls: View {
    @ObservedObject var tunnel: BuiltIn
    @ObservedObject var session: DeviceSession
    @State private var confirm = false
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Label("Atlas Local",systemImage:"point.3.connected.trianglepath.dotted").font(.headline)
            if tunnel.bundle.isEmpty {
                Text("This installation does not include AtlasTunnel. Sign with Network Extensions support.").foregroundStyle(.secondary)
            } else if tunnel.status == .connected {
                Button("Disconnect Atlas Local") { tunnel.manager?.connection.stopVPNTunnel() }.disabled(session.enabled || session.status == "Stopping…")
                if session.enabled { Text("Stop simulation before disconnecting.").font(.caption) }
            } else if tunnel.busy || tunnel.status == .connecting || tunnel.status == .reasserting {
                ProgressView("Connecting…")
            } else {
                Button("Connect built-in tunnel") { confirm = true }
                    .disabled(session.enabled || tunnel.status == .disconnecting)
                    .confirmationDialog("Allow Atlas to add a local VPN? This may disconnect another VPN.",isPresented:$confirm,titleVisibility:.visible) {
                        Button("Continue") { Task { await tunnel.connect() } }
                    }
            }
            if !tunnel.issue.isEmpty { Text(tunnel.issue).foregroundStyle(.orange).font(.caption) }
            Text("Only the local developer address is routed. Requires a signed Network Extension.").font(.caption).foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .task { try? await tunnel.load(); session.check() }
        .onReceive(NotificationCenter.default.publisher(for:.NEVPNStatusDidChange)) { _ in
            tunnel.update()
            session.check()
            if tunnel.status == .disconnected && !tunnel.busy && !session.route {
                tunnel.issue = "Atlas Local is disconnected. Check Settings → VPN and your signing profile."
            }
        }
    }
}
