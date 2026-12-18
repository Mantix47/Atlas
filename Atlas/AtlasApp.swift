import SwiftUI
import MapKit
import CoreLocation

@main
struct AtlasApp: App {
    var body: some Scene {
        WindowGroup { AtlasMap() }
    }
}

struct Spot: Identifiable, Codable {
    let id: UUID
    let latitude: Double
    let longitude: Double

    init(_ coordinate: CLLocationCoordinate2D) {
        id = UUID()
        latitude = coordinate.latitude
        longitude = coordinate.longitude
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
    var label: String {
        String(format: "%.5f, %.5f", locale: Locale(identifier: "en_US_POSIX"), latitude, longitude)
    }
}

struct AtlasMap: View {
    @AppStorage("atlas.points.v1") private var stored = Data()
    @State private var points: [Spot] = []
    @State private var pin: Spot?
    @State private var camera: MapCameraPosition = .automatic
    @State private var showList = false
    @State private var loaded = false
    @State private var errorMessage: String?

    private var length: Double {
        zip(points, points.dropFirst()).reduce(0.0) { total, pair in
            let a = CLLocation(latitude: pair.0.latitude, longitude: pair.0.longitude)
            let b = CLLocation(latitude: pair.1.latitude, longitude: pair.1.longitude)
            return total + a.distance(from: b)
        }
    }

    var body: some View {
        MapReader { reader in
            Map(position: $camera) {
                if points.count > 1 {
                    MapPolyline(coordinates: points.map(\.coordinate))
                        .stroke(.indigo, lineWidth: 5)
                }
                ForEach(points) { place in
                    Marker(place.label, coordinate: place.coordinate).tint(.indigo)
                }
                if let pin {
                    Marker("اختيارك", coordinate: pin.coordinate).tint(.orange)
                }
            }
            .onTapGesture { location in
                if let coordinate = reader.convert(location, from: .local) {
                    pin = Spot(coordinate)
                }
            }
            .mapControls { MapCompass(); MapScaleView() }
            .safeAreaInset(edge: .top) {
                HStack {
                    Label("أطلس", systemImage: "map.fill").font(.title2.bold())
                    Spacer()
                    Button { showList = true } label: {
                        Label("نقاط المسار (\(points.count))", systemImage: "list.number")
                    }
                }
                .padding().background(.regularMaterial, in: Capsule()).padding(.horizontal)
            }
            .safeAreaInset(edge: .bottom) { panel }
        }
        .tint(.indigo)
        .environment(\.layoutDirection, .rightToLeft)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            guard !stored.isEmpty else { return }
            do {
                points = try JSONDecoder().decode([Spot].self, from: stored)
                if let last = points.last { focus(last) }
            } catch {
                loaded = false
                errorMessage = "تعذرت قراءة المسار. أوقفنا الحفظ لحماية البيانات."
            }
        }
        .sheet(isPresented: $showList) { library }
        .alert("المسار", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("حسنًا") { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private var panel: some View {
        VStack(spacing: 12) {
            Text(pin?.label ?? "اضغط على الخريطة لاختيار نقطة")
                .font(.headline.monospacedDigit()).textSelection(.enabled)
            Text("طول المسار بخطوط مستقيمة  ·  \(length / 1000, specifier: "%.2f") كم")
                .foregroundStyle(.secondary)
            HStack {
                Button("إضافة للمسار") {
                    if let pin { save(points + [pin]); self.pin = nil }
                }
                .buttonStyle(.borderedProminent).disabled(pin == nil || !loaded)
                Button("تراجع") { save(Array(points.dropLast())) }
                    .buttonStyle(.bordered).disabled(points.isEmpty || !loaded)
                if pin != nil {
                    Button("إلغاء") { pin = nil }
                }
            }.controlSize(.large)
        }
        .frame(maxWidth: .infinity).padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26))
        .padding(.horizontal)
    }

    private var library: some View {
        NavigationStack {
            List {
                ForEach(points) { place in
                    Button(place.label) {
                        pin = nil
                        focus(place)
                        showList = false
                    }
                }
                .onDelete { offsets in
                    var updated = points
                    updated.remove(atOffsets: offsets)
                    save(updated)
                }
            }
            .overlay {
                if points.isEmpty {
                    ContentUnavailableView("لا توجد نقاط محفوظة", systemImage: "mappin.and.ellipse",
                        description: Text("اختر نقطة على الخريطة ثم أضفها للمسار."))
                }
            }
            .navigationTitle("نقاط المسار")
            .toolbar { Button("تم") { showList = false } }
        }.environment(\.layoutDirection, .rightToLeft)
    }

    private func focus(_ place: Spot) {
        camera = .region(MKCoordinateRegion(center: place.coordinate,
            latitudinalMeters: 2500, longitudinalMeters: 2500))
    }

    private func save(_ updated: [Spot]) {
        do {
            stored = try JSONEncoder().encode(updated)
            points = updated
        } catch { errorMessage = "تعذر حفظ المسار." }
    }
}
