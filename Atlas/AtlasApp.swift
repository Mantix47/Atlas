import SwiftUI
import MapKit
import CoreLocation
import UniformTypeIdentifiers

@main struct AtlasApp: App {
    var body: some Scene {
        WindowGroup { AtlasMap().preferredColorScheme(.dark)
            .environment(\.locale, Locale(identifier: "en_US"))
            .environment(\.layoutDirection, .leftToRight) }
    }
}
typealias Coordinate = CLLocationCoordinate2D
struct Spot: Codable, Identifiable, Equatable {
    var id = UUID()
    var latitude: Double
    var longitude: Double
    var time: Double?
    init(_ c: Coordinate, time: Double? = nil) {
        latitude = c.latitude; longitude = c.longitude; self.time = time
    }
    var coordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }
    var label: String { String(format: "%.5f, %.5f", locale: Locale(identifier:"en_US_POSIX"), latitude, longitude) }
    func distance(_ other: Spot) -> Double {
        CLLocation(latitude: latitude, longitude: longitude).distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude))
    }
    func toward(_ end: Spot, _ fraction: Double) -> Spot {
        var delta = end.longitude - longitude
        if abs(delta) > 180 { delta += delta > 0 ? -360 : 360 }
        let lon = (longitude + delta * fraction + 540).truncatingRemainder(dividingBy: 360) - 180
        return Spot(Coordinate(latitude: latitude + (end.latitude - latitude) * fraction, longitude: lon))
    }
}
struct Journey: Codable, Identifiable {
    var id = UUID()
    var name: String
    var points: [Spot]
}
struct Library: Codable {
    var route: [Spot] = []
    var saved: [Journey] = []
}
final class TrackReader: NSObject, XMLParserDelegate {
    var points = [Spot]()
    var timestamp = ""
    var reading = false
    var isGPX = false
    let formatter = ISO8601DateFormatter()
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String:String]) {
        if name == "gpx" { isGPX = true }
        if name == "time" { reading = true; timestamp = "" }
        if ["trkpt","rtept","wpt"].contains(name) {
            guard points.count < 25000, let x = Double(a["lat"] ?? ""), let y = Double(a["lon"] ?? ""),
                  CLLocationCoordinate2DIsValid(Coordinate(latitude:x, longitude:y)) else { parser.abortParsing(); return }
            points.append(Spot(Coordinate(latitude:x, longitude:y)))
        }
    }
    func parser(_ parser: XMLParser, foundCharacters s: String) { if reading { timestamp += s } }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "time" {
            reading = false
            if !points.isEmpty { points[points.count-1].time = formatter.date(from: timestamp.trimmingCharacters(in:.whitespacesAndNewlines))?.timeIntervalSince1970 }
        }
    }
    func read(_ url: URL) throws -> [Spot] {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max) < 8000000 else { throw CocoaError(.fileReadTooLarge) }
        let data = try Data(contentsOf:url)
        guard let xml = String(data:data, encoding:.utf8), !xml.contains("<!DOCTYPE") else { throw CocoaError(.fileReadCorruptFile) }
        let parser = XMLParser(data:data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        guard parser.parse(), isGPX, !points.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return points
    }
}
struct GPXFile: FileDocument {
    static let gpx = UTType(filenameExtension:"gpx") ?? .xml
    static var readableContentTypes: [UTType] { [gpx] }
    var data: Data
    init(_ points:[Spot]) {
        let fmt = ISO8601DateFormatter()
        let body = points.map { p in
            let t = p.time.map { "<time>\(fmt.string(from:Date(timeIntervalSince1970:$0)))</time>" } ?? ""
            return "<trkpt lat=\"\(p.latitude)\" lon=\"\(p.longitude)\">\(t)</trkpt>"
        }.joined(separator:"\n")
        data = Data("<gpx version=\"1.1\" creator=\"Atlas\" xmlns=\"http://www.topografix.com/GPX/1/1\"><trk><name>Atlas</name><trkseg>\(body)</trkseg></trk></gpx>".utf8)
    }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents:data) }
}
final class GPS: NSObject, ObservableObject, CLLocationManagerDelegate {
    let manager = CLLocationManager()
    @Published var recording = false
    @Published var error: String?
    var receive: ((Spot)->Void)?
    var softwareFlag: Bool?
    var accuracy: Double = -1
    override init() {
        super.init()
        manager.delegate = self
        manager.distanceFilter = 5
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }
    func start(_ continuous: Bool) {
        manager.allowsBackgroundLocationUpdates = continuous && UserDefaults.standard.bool(forKey:"backgroundRecording")
        manager.showsBackgroundLocationIndicator = manager.allowsBackgroundLocationUpdates
        recording = continuous
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            if continuous { manager.startUpdatingLocation() } else { manager.requestLocation() }
        default: stop(); error = "Allow location access in Settings to use GPS."
        }
    }
    func stop() { manager.stopUpdatingLocation(); manager.allowsBackgroundLocationUpdates = false; recording = false; receive = nil }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if receive != nil && manager.authorizationStatus != .notDetermined { start(recording) }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations values:[CLLocation]) {
        guard let last = values.last, last.horizontalAccuracy >= 0 else { return }
        accuracy = last.horizontalAccuracy
        softwareFlag = last.sourceInformation?.isSimulatedBySoftware
        receive?(Spot(last.coordinate,time:last.timestamp.timeIntervalSince1970))
        if !recording { receive = nil }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        stop(); receive = nil; self.error = "Could not get a GPS fix. Please try again."
    }
}
enum Panel: String, Identifiable {
    case search = "Search", saved = "Places & journeys", settings = "Settings"
    var id: String { rawValue }
}
struct AtlasMap: View {
    @StateObject private var device = DeviceSession()
    @StateObject private var link = AtlasLink()
    @Environment(\.scenePhase) private var phase
    @AppStorage("backgroundRecording") private var backgroundRecording = false
    @AppStorage("liveStatus") private var liveStatus = true
    var liveMode: String? { gps.recording ? "Recording" : playing ? "Playing" : joystick ? "Joystick" : cursor == nil ? nil : "Target" }
    func refreshLive() { link.live(liveStatus ? liveMode : nil, route.count) }
    @StateObject private var gps = GPS()
    @State private var library = Library()
    @State private var camera: MapCameraPosition = .automatic
    @State private var target: Spot?
    @State private var cursor: Spot?
    @State private var verifyID: UUID?
    @State private var resumeTeleport = false
    @State private var checkTask: Task<Void,Never>?
    @State private var panel: Panel?
    @State private var query = ""
    @State private var results = [MKMapItem]()
    @State private var status = ""
    @State private var message: String?
    @State private var importing = false
    @State private var exporting = false
    @State private var document = GPXFile([])
    @State private var naming = false
    @State private var title = ""
    @State private var selection = [Spot]()
    @State private var joystick = false
    @State private var offset = CGSize.zero
    @State private var playing = false
    @State private var index = 0
    @State private var progress = 0.0
    @State private var loaded = false
    @State private var clear = false
    @AppStorage("speed") var speed = 5.0
    @AppStorage("repeat") var looping = false
    @AppStorage("pace") var pace = true
    @AppStorage("hybrid") var hybrid = false
    let violet = Color(red:0.54, green:0.47, blue:1)
    let timer = Timer.publish(every:0.1, on:.main, in:.common).autoconnect()
    var route: [Spot] { library.route }
    var file: URL { URL.documentsDirectory.appending(path:"Atlas.json") }

    var body: some View {
        ZStack(alignment:.bottom) {
            ZStack {
                map
                VStack {
                    header
                    Spacer()
                    controls.padding(.bottom,202)
                }.padding(.horizontal,12)
            }
            footer.padding(.horizontal,8)
        }
        .background(Color(white:0.08)).tint(violet)
        .onAppear(perform:load)
        .onChange(of:cursor) { _,point in link.update(point); device.move(point) }
        .onChange(of:device.sentID) { _,id in
            guard let id, id == verifyID, id == cursor?.id else { return }
            device.result = "Checking iPhone location…"
            checkTask?.cancel()
            checkTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds:1_500_000_000)
                guard !Task.isCancelled, verifyID == id, device.enabled, cursor?.id == id else { return }
                checkDeviceLocation(automatic:true)
                try? await Task.sleep(nanoseconds:12_000_000_000)
                if !Task.isCancelled && device.result == "Checking iPhone location…" && verifyID == id {
                    device.result = "Unverified • no fresh GPS reading"
                }
            }
        }
        .onReceive(device.$problem) { reason in
            if let reason { message = reason; device.problem = nil; stop() }
        }
        .onChange(of:liveMode) { _,_ in refreshLive() }
        .onChange(of:liveStatus) { _,_ in refreshLive() }
        .onChange(of:route.count) { _,_ in refreshLive() }
        .onChange(of:phase) { _,value in
            if value == .background {
                link.close(); offset = .zero
                if gps.recording { if !backgroundRecording { gps.stop() }; persist() }
                playing = false
            }
        }
        .onReceive(timer) { _ in tick() }
        .onReceive(gps.$error) { if let error = $0 { message = error; gps.error = nil; if verifyID != nil { device.result = "GPS check unavailable" } } }
        .sheet(item:$panel, onDismiss:{ resumeTeleport = false }) { page in sheet(page) }
        .fileImporter(isPresented:$importing, allowedContentTypes:[.item]) { result in
            do { replace(try TrackReader().read(result.get())) }
            catch { message = "Choose a valid UTF-8 GPX file under 8 MB with up to 25,000 points." }
        }
        .fileExporter(isPresented:$exporting, document:document, contentType:GPXFile.gpx, defaultFilename:"Atlas.gpx") { result in
            if case .failure = result { message = "Export failed." }
        }
        .alert("Save to library", isPresented:$naming) {
            TextField("Name",text:$title)
            Button("Save") {
                library.saved.insert(Journey(name:title.isEmpty ? "Untitled" : title,points:selection),at:0)
                persist()
            }
            Button("Cancel",role:.cancel) {}
        }
        .alert("Atlas",isPresented:Binding(get:{ message != nil },set:{ if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: { Text(message ?? "") }
        .confirmationDialog("Clear the current route?",isPresented:$clear,titleVisibility:.visible) {
            Button("Clear route",role:.destructive) { replace([]) }
        }
    }

    var map: some View {
        MapReader { proxy in
            Map(position:$camera) {
                if route.count > 1 { MapPolyline(coordinates:route.map(\.coordinate)).stroke(violet,lineWidth:5) }
                if let first = route.first { Marker("Start",coordinate:first.coordinate).tint(.mint) }
                if route.count > 1, let end = route.last { Marker("End",coordinate:end.coordinate).tint(violet) }
                if let target {
                    Annotation("Target",coordinate:target.coordinate,anchor:.bottom) {
                        Image(systemName:"mappin.circle.fill").font(.largeTitle).foregroundStyle(.white,violet)
                    }
                }
                if let cursor {
                    Annotation("Atlas",coordinate:cursor.coordinate) {
                        Circle().fill(.cyan).stroke(.white,lineWidth:3).frame(width:20,height:20).shadow(radius:6)
                    }
                }
            }
            .mapStyle(hybrid ? MapStyle.hybrid : MapStyle.standard)
            .mapControls { }
            .onTapGesture { p in
                if let c = proxy.convert(p,from:.local) { target = Spot(c) }
            }
        }.ignoresSafeArea(edges:.top)
    }
    var header: some View {
        HStack {
            VStack(alignment:.leading,spacing:4) {
                Text(gps.recording ? "● RECORDING" : device.enabled ? "● DEVICE SESSION" : playing ? "● PLAYING" : cursor == nil ? "● NOT SPOOFING" : "● PREVIEW")
                    .font(.caption2.monospaced().bold()).tracking(1.4).foregroundStyle(gps.recording ? Color.red : violet)
                Text(cursor?.label ?? target?.label ?? "Pick a spot").font(.headline.monospacedDigit()).minimumScaleFactor(0.6)
            }
            Spacer()
            Button(device.enabled ? "DVT" : "GPS") { if device.enabled { panel = .settings } else { locate(false) } }.disabled(gps.recording).buttonStyle(.bordered).buttonBorderShape(.capsule)
            Button { panel = .settings } label: { Image(systemName:"gearshape.fill") }
        }.padding().background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:26))
    }
    func tool(_ symbol:String,_ label:String,_ action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Image(systemName:symbol).font(.title3).frame(width:42,height:42)
                .background(.regularMaterial,in:Circle())
        }.foregroundStyle(.white).accessibilityLabel(label)
    }
    var controls: some View {
        HStack(alignment:.bottom) {
            if joystick {
                ZStack {
                    Circle().fill(.regularMaterial)
                    Image(systemName:"arrow.up.and.down.and.arrow.left.and.right").font(.system(size:80)).opacity(0.35)
                    Circle().fill(violet).frame(width:44,height:44).offset(offset)
                }.frame(width:134,height:134).contentShape(Circle())
                .gesture(DragGesture(minimumDistance:0).onChanged { v in
                    let x = v.location.x-67, y = v.location.y-67
                    let k = max(1,hypot(x,y)/45)
                    offset = CGSize(width:x/k,height:y/k)
                }.onEnded { _ in offset = .zero })
            }
            Spacer()
            VStack(spacing:10) {
                tool("magnifyingglass","Search") { panel = .search }
                tool("bookmark.fill","Places & journeys") { panel = .saved }
                tool("gamecontroller.fill","Toggle joystick") {
                    if cursor == nil { cursor = target ?? route.first }
                    guard cursor != nil else { message = "Pick a spot first."; return }
                    playing = false; joystick.toggle(); offset = .zero
                }
                tool("location.fill","Center map") { if let spot = cursor ?? target ?? route.last { focus(spot) } }
            }
        }.padding(.bottom,10)
    }
    var footer: some View {
        VStack(spacing:12) {
            Capsule().fill(.secondary.opacity(0.4)).frame(width:38,height:4)
            HStack {
                VStack(alignment:.leading,spacing:3) {
                    Text(target?.label ?? "Select a target").font(.headline.monospacedDigit()).textSelection(.enabled)
                    if device.result.isEmpty {
                        Text("\(link.status == "USB connected" ? "USB link" : device.status) • \(route.count) route points").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(device.result).font(.caption.bold()).foregroundStyle(device.result == FixVerdict.verified.rawValue ? Color.mint : Color.orange)
                    }
                }
                Spacer()
                Button { if let target { name([target]) } } label: { Image(systemName:"star") }.disabled(target == nil)
                Menu {
                    Button("Preview on map only") {
                        if let target { stop(); cursor = Spot(target.coordinate); focus(target) }
                    }.disabled(target == nil || device.enabled || link.status == "USB connected")
                    Button("Check iPhone location") { checkDeviceLocation() }.disabled(cursor == nil || gps.recording)
                    Button("Save journey") { name(route) }.disabled(route.isEmpty)
                    Button("Import GPX") { importing = true }.disabled(gps.recording)
                    Button("Export GPX") { document = GPXFile(route); exporting = true }.disabled(route.isEmpty)
                    Button("Undo last point") { replace(Array(route.dropLast())) }.disabled(route.isEmpty || gps.recording)
                    Button("Clear route",role:.destructive) { clear = true }.disabled(gps.recording)
                } label: { Image(systemName:"ellipsis.circle").font(.title2) }
            }
            HStack {
                Button { teleport() } label: {
                    Label("Teleport",systemImage:"location.fill").frame(maxWidth:.infinity)
                }.buttonStyle(.borderedProminent).disabled(target == nil || gps.recording)
                Button("Add point") { if let target { stop(); library.route.append(target); persist() } }
                    .buttonStyle(.bordered).disabled(target == nil || gps.recording)
            }.controlSize(.large)
            HStack {
                Button { play() } label: { Label(playing ? "Pause" : "Play",systemImage:playing ? "pause.fill" : "play.fill") }
                    .disabled(route.count < 2 || gps.recording)
                Spacer()
                Button { stop(); device.disable() } label: { Image(systemName:"stop.fill") }.accessibilityLabel("Stop simulation")
                Spacer()
                Button { if gps.recording { if !backgroundRecording { gps.stop() }; persist() } else { locate(true) } } label: {
                    Label(gps.recording ? "Finish" : "Record",systemImage:"record.circle").foregroundStyle(.red)
                }
                Spacer()
                Button { panel = .settings } label: { Text("\(speed,specifier:"%.0f") km/h") }
            }.font(.subheadline.bold())
        }.padding().background(.regularMaterial,in:RoundedRectangle(cornerRadius:34))
    }
    @ViewBuilder func sheet(_ page:Panel) -> some View {
        NavigationStack {
            Group {
                switch page {
                case .search:
                    List {
                        TextField("Address or latitude, longitude",text:$query).submitLabel(.search).onSubmit { search() }
                        Button("Search") { search() }
                        if !status.isEmpty { Text(status) }
                        ForEach(results.indices,id:\.self) { i in
                            let item = results[i]
                            Button(item.placemark.title ?? item.name ?? "Place") {
                                select(Spot(item.placemark.coordinate))
                            }
                        }
                    }
                case .saved:
                    List {
                        ForEach(library.saved) { entry in
                            Button {
                                guard let p = entry.points.first else { return }
                                if entry.points.count > 1 { replace(entry.points) }
                                select(p)
                            } label: {
                                Label(entry.name,systemImage:entry.points.count > 1 ? "point.topleft.down.to.point.bottomright.curvepath" : "star.fill")
                                Spacer()
                                Text("\(entry.points.count)").foregroundStyle(.secondary)
                            }.disabled(gps.recording && entry.points.count > 1)
                        }.onDelete { library.saved.remove(atOffsets:$0); persist() }
                    }.overlay {
                        if library.saved.isEmpty { ContentUnavailableView("No saved places",systemImage:"star",description:Text("Use the star to save a target or the menu to save a journey.")) }
                    }
                case .settings:
                    Form {
                        DevicePanel(session:device,pairing:device.pairing) {
                            let sendNow = resumeTeleport
                            link.close(); stop(); device.enable(); panel = nil
                            if sendNow && device.enabled { teleport() }
                        }
                        if resumeTeleport {
                            Section {
                                Text("Enabling device controls will send the selected target. Dismiss to cancel.")
                            }
                        }
                        Section("Simulation") {
                            Text("Speed: \(speed,specifier:"%.0f") km/h")
                            Slider(value:$speed,in:1...150,step:1)
                            Toggle("Repeat journey",isOn:$looping)
                            Toggle("Use recorded pace when available",isOn:$pace)
                            Toggle("Satellite map",isOn:$hybrid)
                        }
                        Section("Current route") {
                            let meters = zip(route,route.dropFirst()).reduce(0.0) { $0 + $1.0.distance($1.1) }
                            Text("\(meters/1000,specifier:"%.2f") km • \(route.count) points")
                            Text("Importing or loading a journey replaces the current route. Save it first to keep a copy.")
                        }
                        Section("USB developer session") {
                            Text(link.status)
                            if !link.code.isEmpty { Text(link.code).font(.largeTitle.monospacedDigit()).textSelection(.enabled) }
                            if link.code.isEmpty && link.status != "USB connected" {
                                Button("Enable USB link") { link.open() }.disabled(device.enabled)
                            } else {
                                Button("Disconnect", role:.destructive) { link.close() }
                            }
                            Text("Connect a trusted PC by USB and enter this code in Atlas Link. The PC can apply simulated locations through iOS Developer Mode. Keep Atlas open. Stop the simulation before disconnecting.")
                        }
                        Section("Atlas") {
                            Toggle("Live Activities",isOn:$liveStatus)
                            Text("Preview only moves the map marker. Choose Device GPS or USB to start a developer session.")
                            Toggle("Keep recording when locked",isOn:$backgroundRecording).disabled(gps.recording)
                            Text("If enabled, GPS recording continues in the background until you tap Finish. Journeys stay on your device.")
                        }
                    }
                }
            }.navigationTitle(page.rawValue).toolbar { Button("Done") { panel = nil } }
        }.presentationDetents([.medium,.large])
    }

    func teleport() {
        guard let target, !gps.recording else { return }
        device.check()
        let mode = Destination.choose(usb:link.status == "USB connected",paired:device.paired,vpn:device.route)
        switch mode {
        case .needsPairing, .needsVPN:
            stop()
            device.disable()
            resumeTeleport = true
            panel = .settings
            return
        case .local:
            link.close()
            if !device.enabled { device.enable() }
            guard device.enabled else { return }
        case .usb: break
        }
        stop()
        let fresh = Spot(target.coordinate)
        if mode == .local { verifyID = fresh.id }
        cursor = fresh
        focus(fresh)
    }

    func checkDeviceLocation(automatic:Bool = false) {
        guard let expected = cursor, !gps.recording else { return }
        let requested = Date().timeIntervalSince1970
        gps.receive = { actual in
            guard cursor?.id == expected.id else { return }
            let distance = expected.distance(actual)
            let age = Date().timeIntervalSince1970 - (actual.time ?? 0)
            let verdict: FixVerdict = (actual.time ?? 0) < requested - 1 ? .outdated :
                .evaluate(age:age,accuracy:gps.accuracy,distance:distance,simulated:gps.softwareFlag)
            device.result = verdict.rawValue
            if !automatic || verdict != .verified {
                let flag = gps.softwareFlag.map { $0 ? "Yes" : "No" } ?? "Unknown"
                message = "\(verdict.rawValue)\nDistance to target: \(Int(distance.rounded())) m\nAccuracy: ±\(Int(gps.accuracy.rounded())) m\nMarked simulated by iOS: \(flag)\nUse the menu to check again."
            }
        }
        gps.start(false)
    }

    func search() {
        let parts = query.split(separator:",").compactMap { Double($0.trimmingCharacters(in:.whitespaces)) }
        if parts.count == 2 {
            let c = Coordinate(latitude:parts[0],longitude:parts[1])
            if CLLocationCoordinate2DIsValid(c) { select(Spot(c)); return }
        }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        status = "Searching…"; results = []
        Task {
            results = (try? await MKLocalSearch(request:request).start().mapItems) ?? []
            status = results.isEmpty ? "No results. Check your connection or try a different name." : ""
        }
    }
    func name(_ points:[Spot]) {
        title = points.count == 1 ? (points.first?.label ?? "Place") : "Journey \(library.saved.count+1)"
        selection = points; naming = true
    }
    func select(_ spot:Spot) { panel = nil; target = spot; focus(spot) }
    func focus(_ spot:Spot) {
        camera = .region(MKCoordinateRegion(center:spot.coordinate,latitudinalMeters:1250,longitudinalMeters:1250))
    }
    func locate(_ continuous:Bool) {
        if continuous { stop() }
        gps.receive = { p in
            target = p; focus(p)
            if continuous { library.route.append(p); persist() }
        }
        gps.start(continuous)
    }
    func load() {
        guard !loaded else { return }
        do {
            if FileManager.default.fileExists(atPath:file.path) {
                library = try JSONDecoder().decode(Library.self,from:Data(contentsOf:file))
            } else if let old = UserDefaults.standard.data(forKey:"atlas.points.v1") {
                library.route = try JSONDecoder().decode([Spot].self,from:old)
            }
            loaded = true
            if let last = route.last { select(last) }
        } catch { message = "Saved data is unreadable. Saving has been disabled." }
    }
    func persist() {
        guard loaded else { return }
        do { try JSONEncoder().encode(library).write(to:file,options:.atomic) }
        catch { message = "Could not save your changes." }
    }
    func replace(_ points:[Spot]) {
        stop(); library.route = points; persist()
        if let first = points.first { select(first) }
    }
    func stop() {
        verifyID = nil; checkTask?.cancel(); device.result = ""
        playing = false; joystick = false; offset = .zero; cursor = nil; index = 0; progress = 0
    }
    func play() {
        guard let first = route.first, route.count > 1 else { return }
        if playing { playing = false; return }
        if joystick || cursor == nil || (index == 0 && progress == 0) {
            stop(); cursor = first; focus(first)
        }
        playing = true
    }
    func tick() {
        if joystick, let p = cursor, offset != .zero {
            let step = speed / 36 / 111320 / 45
            let lat = min(89.99,max(-89.99,p.latitude-Double(offset.height)*step))
            let dx = Double(offset.width)*step / cos(lat * .pi/180)
            let lon = (p.longitude+dx+540).truncatingRemainder(dividingBy:360)-180
            let next = Spot(Coordinate(latitude:lat,longitude:lon))
            cursor = next; focus(next)
        }
        guard playing, index+1 < route.count else { return }
        let a = route[index], b = route[index+1]
        var duration = a.distance(b)*3.6/speed
        if pace, let start = a.time, let end = b.time, end > start { duration = end-start }
        progress += 0.1/max(0.1,duration)
        let next = a.toward(b,min(progress,1))
        cursor = next; focus(next)
        if progress >= 1 {
            index += 1; progress = 0
            if index+1 >= route.count { index = 0; playing = looping }
        }
    }
}




