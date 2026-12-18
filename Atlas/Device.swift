import CoreLocation
import SwiftUI
import UniformTypeIdentifiers
import idevice

import Security

struct PairingStore {
    private var query:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"Atlas.DevicePairing",
         kSecAttrAccount as String:"device"]
    }
    func read() -> Data? {
        var q = query
        q[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &value) == errSecSuccess else { return nil }
        return value as? Data
    }
    func save(_ data:Data) -> Bool {
        let attributes:[String:Any] = [kSecValueData as String:data,
            kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            return SecItemAdd(query.merging(attributes){ _,v in v } as CFDictionary,nil) == errSecSuccess
        }
        return status == errSecSuccess
    }
    func remove() throws {
        let code = SecItemDelete(query as CFDictionary)
        guard code == errSecSuccess || code == errSecItemNotFound else { throw CocoaError(.fileWriteUnknown) }
    }
}

@MainActor final class DeviceSession: ObservableObject {
    let store = PairingStore()
    let tunnel = BuiltIn()
    let pairing = PairOnDeviceService()
    @Published var enabled = false
    @Published var paired = false
    @Published var route = false
    @Published var status = "Preview"
    @Published var problem: String?
    @Published var sentID: UUID?
    @Published var result = ""
    @Published var lastIssue = ""
    var setupHint: String {
        if !paired { return "Pairing required. Atlas Local alone cannot start a device session." }
        if !route { return "Connect Atlas Local, return here and refresh the VPN route." }
        return "Pairing and VPN route found. Teleport will test the developer connection."
    }
    private var busy = false
    private var pending: Spot?
    private var clearRequested = false
    private var active = false
    func check() {
        paired = store.read() != nil
        tunnel.update()
        route = tunnel.status == .connected && TunnelRoute.isConnected
    }
    func enable() {
        check()
        guard paired && route else { problem = "Connect Atlas Local and pair this device first."; return }
        enabled = true
        status = "Ready • pick a spot"
    }
    func disable() {
        enabled = false
        result = ""; sentID = nil
        pending = nil
        clearRequested = true
        drain()
    }
    func move(_ point:Spot?) {
        guard enabled else { return }
        sentID = nil; result = ""
        pending = point
        if point == nil { clearRequested = true }
        drain()
    }
    private func drain() {
        guard !busy else { return }
        if clearRequested {
            clearRequested = false
            if active {
                busy = true
                status = "Stopping…"
                Task {
                    let result = await Task.detached { LocationEngine.clear() }.value
                    busy = false; active = false
                    if case .failure = result { problem = "Clear was not confirmed. Check your location and restart the phone if necessary." }
                    status = enabled ? "Ready" : "Preview"
                    drain()
                }
                return
            }
            status = enabled ? "Ready" : "Preview"
        }
        guard enabled, let p = pending else { return }
        pending = nil
        guard CLLocationCoordinate2DIsValid(p.coordinate) else { disable(); return }
        if !active {
            check()
            guard paired && route else { disable(); problem = "Check the pairing and Atlas Local."; return }
            status = "Connecting…"
        }
        busy = true
        Task {
            let result = await Task.detached(priority:.userInitiated) {
                LocationEngine.set(latitude:p.latitude,longitude:p.longitude,deviceIP:"10.7.0.1")
            }.value
            busy = false
            switch result {
            case .success:
                active = true
                if enabled && !clearRequested && pending == nil {
                    status = "Command sent"
                    lastIssue = ""
                    sentID = p.id
                }
            case .failure(let error):
                active = false; enabled = false; pending = nil; status = "Preview"
                lastIssue = error.localizedDescription; problem = lastIssue
            }
            drain()
        }
    }
}

struct DevicePanel: View {
    @ObservedObject var session: DeviceSession
    @ObservedObject var pairing: PairOnDeviceService
    @Environment(\.scenePhase) private var phase
    @State private var notice = ""
    @State private var removing = false
    @State private var confirm = false
    var activate: () -> Void
    var body: some View {
        Section("Device GPS • iOS \(UIDevice.current.systemVersion)") {
            Text(session.setupHint).foregroundStyle(session.paired && session.route ? Color.mint : Color.orange)
            if !session.lastIssue.isEmpty { Text(session.lastIssue).foregroundStyle(.orange) }
            Text("Enable Developer Mode in Privacy & Security. Use only your own device on a trusted network.")
            if session.paired {
                Label("Paired • stored in Keychain",systemImage:"checkmark.circle.fill")
                Button("Remove pairing",role:.destructive) { removing = true }.disabled(session.enabled)
                    .confirmationDialog("Remove pairing from Keychain?",isPresented:$removing) {
                        Button("Remove",role:.destructive) {
                            do { try session.store.remove(); session.check(); pairing.resetToIdle() }
                            catch { notice = "Could not remove pairing." }
                        }
                    }
            } else {
                if #available(iOS 27.0, *) {
                    Text("Pair on a trusted network. A new pairing can replace an existing developer pairing.").font(.caption)
                    Button("Pair on this iPhone") { confirm = true }.disabled(pairing.isBusy)
                    .confirmationDialog("Start local pairing on a trusted network?",isPresented:$confirm) {
                        Button("Start pairing") {
                            pairing.start()
                        }
                    }
                    switch pairing.phase {
                    case .advertising, .deviceConnected:
                        Text("Open Settings → Privacy & Security → Developer Mode → Pair with Atlas. Return here to view the code.")
                    case .awaitingPIN(let code):
                        Text("Enter this code only in iOS Settings: \(code)").privacySensitive()
                    case .failed(let reason): Text(reason)
                    default: EmptyView()
                    }
                } else {
                    Text("On-device pairing needs iOS 27 or later.")
                }
            }
            if !notice.isEmpty { Text(notice).foregroundStyle(.orange) }
            LocalTunnelControls(tunnel:session.tunnel,session:session)
            Label(session.route ? "VPN route detected" : "VPN route not found", systemImage:"network")
            Button("Refresh status") { session.check() }
            if session.enabled {
                Button("Stop device simulation",role:.destructive) { session.disable() }
            } else {
                Button("Enable device controls") { activate() }.disabled(!session.paired || !session.route)
            }
            Text("Keep Atlas Local connected. Tap Teleport, use the joystick or play a journey. Tap Stop before disconnecting. Verify results in Maps.")
        }
        .onAppear { session.check() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { return }
                session.check()
            }
        }
        .onChange(of:phase) { _,p in if p == .active { session.check() } }
        .onChange(of:pairing.phase) { _,p in if p == .succeeded { session.check(); notice = "" } }
    }
}
