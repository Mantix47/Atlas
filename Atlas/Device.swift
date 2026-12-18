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
        let bytes: Data
        do {
            let stream = try FileHandle(forReadingFrom:url)
            defer { try? stream.close() }
            bytes = try stream.read(upToCount:1048577) ?? Data()
        } catch { throw PairImportError.read }
        let data = try PairImport.normalized(bytes)
        var handle: OpaquePointer?
        let err = data.withUnsafeBytes { (buffer:UnsafeRawBufferPointer) in
            rp_pairing_file_from_bytes(buffer.bindMemory(to:UInt8.self).baseAddress,UInt(buffer.count),&handle)
        }
        if let err { idevice_error_free(err); throw PairImportError.invalid }
        guard let handle else { throw PairImportError.invalid }
        rp_pairing_file_free(handle)
        do {
            try prepare()
            try data.write(to:pairingURL,options:[.atomic,.completeFileProtection])
        } catch { throw PairImportError.save }
    }
}

private struct PairPicker: UIViewControllerRepresentable {
    var finish: (URL?) -> Void
    func makeCoordinator() -> Handler { Handler(finish) }
    func makeUIViewController(context:Context) -> UIDocumentPickerViewController {
        let controller = UIDocumentPickerViewController(forOpeningContentTypes:[.propertyList,.xml,.data,.item],asCopy:true)
        controller.delegate = context.coordinator
        controller.allowsMultipleSelection = false
        controller.shouldShowFileExtensions = true
        return controller
    }
    func updateUIViewController(_ controller:UIDocumentPickerViewController,context:Context) {}
    final class Handler:NSObject,UIDocumentPickerDelegate {
        let finish:(URL?)->Void
        init(_ finish:@escaping (URL?)->Void) { self.finish = finish }
        func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]) { finish(urls.first) }
        func documentPickerWasCancelled(_ controller:UIDocumentPickerViewController) { finish(nil) }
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
    @Published var sentID: UUID?
    @Published var result = ""
    @Published var lastIssue = ""
    var setupHint: String {
        if !paired { return "Pairing required. LocalDevVPN alone cannot start a device session." }
        if !route { return "Connect LocalDevVPN, return here and refresh the VPN route." }
        return "Pairing file and VPN route found. Teleport will test the developer connection."
    }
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
    @State private var importing = false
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
                Link("One-time pairing tool for your computer",destination:URL(string:"https://github.com/jkcoxson/idevice_pair/releases")!)
                Text("Use RPPairing, not a SideStore .mobiledevicepairing file. Do not share your pairing file.")
            }
            Button(session.paired ? "Replace pairing file" : "Import RPPairing") {
                notice = ""
                importing = true
            }.disabled(pairing.isBusy || session.enabled)
            .sheet(isPresented:$importing) {
                PairPicker { url in
                    defer { importing = false }
                    guard let url else { return }
                    do {
                        try session.store.install(url)
                        session.check()
                        session.lastIssue = ""
                        notice = "Imported. Connect LocalDevVPN, then tap Teleport to test this pairing."
                    } catch { notice = error.localizedDescription }
                }.ignoresSafeArea()
            }
            if pairing.isBusy { Text("Pairing is in progress. Finish it or restart Atlas before importing a file.") }
            if !notice.isEmpty { Text(notice).foregroundStyle(notice.hasPrefix("Imported") ? Color.mint : Color.orange) }
            Button(LocalDevVPN.isInstalled ? "Connect LocalDevVPN" : "Get LocalDevVPN") { LocalDevVPN.openOrInstall() }
            Label(session.route ? "VPN route detected" : "VPN route not found", systemImage:"network")
            Button("Refresh status") { session.check() }
            if session.enabled {
                Button("Stop device simulation",role:.destructive) { session.disable() }
            } else {
                Button("Enable device controls") { activate() }.disabled(!session.paired || !session.route)
            }
            Text("Keep LocalDevVPN connected. Tap Teleport, use the joystick or play a journey. Tap Stop before disconnecting. Verify results in Maps.")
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
