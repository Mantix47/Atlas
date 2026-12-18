import CoreLocation
import SwiftUI
import UniformTypeIdentifiers
import idevice

struct PairingStore {
    var pairingURL: URL {
        URL.applicationSupportDirectory.appending(path:"Device/Atlas.rppairing")
    }
    func prepare() throws {
        var dir = pairingURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try dir.setResourceValues(flags)
    }
    func install(_ url:URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max) < 1048576 else { throw CocoaError(.fileReadTooLarge) }
        let data = try Data(contentsOf:url)
        guard (try PropertyListSerialization.propertyList(from:data,format:nil)) is [String:Any] else { throw CocoaError(.fileReadCorruptFile) }
        try prepare()
        let test = pairingURL.deletingLastPathComponent().appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:test) }
        try data.write(to:test,options:[.atomic,.completeFileProtection])
        var handle: OpaquePointer?
        if let error = test.path.withCString({ rp_pairing_file_read($0,&handle) }) {
            idevice_error_free(error)
            throw CocoaError(.fileReadCorruptFile)
        }
        guard let handle else { throw CocoaError(.fileReadCorruptFile) }
        rp_pairing_file_free(handle)
        try data.write(to:pairingURL,options:[.atomic,.completeFileProtection])
    }
}

@MainActor final class DeviceSession: ObservableObject {
    let store = PairingStore()
    let pairing = PairOnDeviceService()
    @Published var enabled = false
    @Published var paired = false
    @Published var route = false
    @Published var status = "Preview"
    @Published var problem: String?
    private var busy = false
    private var pending: Spot?
    private var clearRequested = false
    private var active = false
    func check() {
        paired = FileManager.default.fileExists(atPath:store.pairingURL.path)
        route = LocalDevVPN.isConnected
    }
    func enable() {
        check()
        guard paired && route else { problem = "Connect LocalDevVPN and pair this device first."; return }
        enabled = true
        status = "Ready • pick a spot"
    }
    func disable() {
        enabled = false
        pending = nil
        clearRequested = true
        drain()
    }
    func move(_ point:Spot?) {
        guard enabled else { return }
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
            guard paired && route else { disable(); problem = "Check the pairing and LocalDevVPN."; return }
            status = "Connecting…"
        }
        busy = true
        let path = store.pairingURL.path
        Task {
            let result = await Task.detached(priority:.userInitiated) {
                LocationEngine.set(latitude:p.latitude,longitude:p.longitude,pairingPath:path,deviceIP:"10.7.0.1")
            }.value
            busy = false
            switch result {
            case .success: active = true; status = "Device simulation"
            case .failure(let error):
                active = false; enabled = false; pending = nil; status = "Preview"
                problem = error.localizedDescription + " Check the location on your device."
            }
            drain()
        }
    }
}

struct DevicePanel: View {
    @ObservedObject var session: DeviceSession
    @ObservedObject var pairing: PairOnDeviceService
    @Environment(\.scenePhase) private var phase
    @State private var importing = false
    @State private var notice = ""
    @State private var removing = false
    @State private var confirm = false
    var activate: () -> Void
    var body: some View {
        Section("Device GPS • iOS \(UIDevice.current.systemVersion)") {
            Text("Enable Developer Mode in Privacy & Security. Use only your own device on a trusted network.")
            if session.paired {
                Label("Pairing saved",systemImage:"checkmark.circle.fill")
                Button("Remove pairing",role:.destructive) { removing = true }.disabled(session.enabled)
                    .confirmationDialog("Remove the local pairing file?",isPresented:$removing) {
                        Button("Remove",role:.destructive) {
                            do { try FileManager.default.removeItem(at:session.store.pairingURL); session.check(); pairing.resetToIdle() }
                            catch { notice = "Could not remove the pairing file." }
                        }
                    }
            } else {
                if #available(iOS 27.0, *) {
                    Button("Pair on this iPhone") { confirm = true }.disabled(pairing.isBusy)
                    .confirmationDialog("Start local pairing on a trusted network?",isPresented:$confirm) {
                        Button("Start pairing") {
                            do { try session.store.prepare(); pairing.start(pairingStore:session.store) }
                            catch { notice = "Cannot prepare pairing storage." }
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
                    Text("Create an RPPairing file once on a computer with idevice_pair. Import it here. Keep it private.")
                }
                Button("Import RPPairing") { importing = true }.disabled(pairing.isBusy)
                    .fileImporter(isPresented:$importing,allowedContentTypes:[.item]) { result in
                        do { try session.store.install(result.get()); session.check(); notice = "" }
                        catch { notice = "Choose a valid RPPairing file for this phone." }
                    }
            }
            if !notice.isEmpty { Text(notice).foregroundStyle(.orange) }
            Button(LocalDevVPN.isInstalled ? "Connect LocalDevVPN" : "Get LocalDevVPN") { LocalDevVPN.openOrInstall() }
            Label(session.route ? "VPN route detected" : "VPN route not found", systemImage:"network")
            Button("Refresh status") { session.check() }
            if session.enabled {
                Button("Stop device simulation",role:.destructive) { session.disable() }
            } else {
                Button("Use device GPS simulation") { activate() }.disabled(!session.paired || !session.route)
            }
            Text("Keep LocalDevVPN connected. Tap Teleport, use the joystick or play a journey. Tap Stop before disconnecting. Verify results in Maps.")
        }
        .onAppear { session.check() }
        .onChange(of:phase) { _,p in if p == .active { session.check() } }
        .onChange(of:pairing.phase) { _,p in if p == .succeeded { session.check(); notice = "" } }
    }
}
