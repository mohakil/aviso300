import Foundation
import CoreLocation
import JavaScriptCore

struct Status: Decodable, Equatable {
    var kmh: Int?
    var hot: Bool?
    var dist: String?
    var what: String?
    var name: String?
    var max: Int?
    var warn: String?
}

/// Une el GPS del iPhone, el motor de avisos (engine.js) y la voz.
final class Driver: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var status = Status()
    @Published var running = false
    @Published var ready = false
    @Published var info = "Cargando radares…"
    @Published var problem: String?

    let voice = Voice()
    private let gps = CLLocationManager()
    private let queue = DispatchQueue(label: "motor")   // el motor vive siempre aquí
    private var js: JSContext!
    private var timer: Timer?
    private var simulating = false
    private let base = URL(string: "https://geiserx.github.io/radares-anunciados-ha/")!

    override init() {
        super.init()
        gps.delegate = self
        gps.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        gps.activityType = .automotiveNavigation
        gps.pausesLocationUpdatesAutomatically = false
        queue.async { self.setUpEngine() }
        load(force: false)
    }

    private func setUpEngine() {
        js = JSContext()
        js.exceptionHandler = { ctx, error in
            print("motor:", error?.toString() ?? "")
            ctx?.exception = error
        }
        let say: @convention(block) (String, Bool) -> Void = { [weak self] text, urgent in
            DispatchQueue.main.async { self?.voice.say(text, urgent: urgent) }
        }
        let beep: @convention(block) (Int, Double) -> Void = { [weak self] count, freq in
            DispatchQueue.main.async { self?.voice.beep(count, freq) }
        }
        js.setObject(say, forKeyedSubscript: "hostSay" as NSString)
        js.setObject(beep, forKeyedSubscript: "hostBeep" as NSString)
        if let url = Bundle.main.url(forResource: "engine", withExtension: "js"),
           let code = try? String(contentsOf: url, encoding: .utf8) {
            js.evaluateScript(code)
        }
    }

    @discardableResult
    private func call(_ name: String, _ args: [Any] = []) -> JSValue? {
        js.exception = nil
        return js.objectForKeyedSubscript(name)?.call(withArguments: args)
    }

    // MARK: Datos de radares

    private func file(_ name: String) -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }

    func load(force: Bool) {
        Task { await loadData(force: force) }
    }

    private func loadData(force: Bool) async {
        let feed = file("feed.geojson"), roads = file("roads.json")
        let date = (try? FileManager.default.attributesOfItem(atPath: feed.path))?[.modificationDate] as? Date
        if let date {
            await use(feed, roads, date: date)
            if !force, Date().timeIntervalSince(date) < 6 * 3600 { return }
        }
        do {
            try await download("roads.json", to: roads)
            try await download("feed.geojson", to: feed)
            await use(feed, roads, date: Date())
        } catch {
            await MainActor.run {
                self.info = self.ready
                    ? self.info + " No se han podido actualizar ahora."
                    : "No se han podido descargar los radares. Sin ellos no hay avisos. Revisa internet y pulsa Actualizar."
            }
        }
    }

    private func download(_ name: String, to target: URL) async throws {
        let (data, response) = try await URLSession.shared.data(from: base.appendingPathComponent(name))
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count > 1000 else { throw URLError(.badServerResponse) }
        try data.write(to: target, options: .atomic)
    }

    private func use(_ feed: URL, _ roads: URL, date: Date) async {
        guard let f = try? String(contentsOf: feed, encoding: .utf8) else { return }
        let r = (try? String(contentsOf: roads, encoding: .utf8)) ?? ""
        let count: Int = await withCheckedContinuation { done in
            queue.async {
                let v = self.call("appLoad", [f, r])
                done.resume(returning: self.js.exception == nil ? Int(v?.toInt32() ?? 0) : 0)
            }
        }
        await MainActor.run {
            guard count > 0 else { return }
            self.ready = true
            let when = date.formatted(.dateTime.day().month().hour().minute().locale(Locale(identifier: "es_ES")))
            self.info = "\(count) radares en España. Datos del \(when)."
        }
    }

    // MARK: Conducir

    var hasPermission: Bool {
        gps.authorizationStatus == .authorizedWhenInUse || gps.authorizationStatus == .authorizedAlways
    }

    func start(distance: Int, early: Bool, mobile: Bool, simulate: Bool = false) {
        problem = nil
        if gps.authorizationStatus == .denied || gps.authorizationStatus == .restricted {
            problem = "Aviso 300 no puede usar tu ubicación. Actívala en Ajustes, Privacidad, Localización."
            return
        }
        if gps.authorizationStatus == .notDetermined { gps.requestWhenInUseAuthorization() }
        simulating = simulate
        // Se enciende con la app en pantalla y sigue cuando pasas a Google Maps.
        gps.allowsBackgroundLocationUpdates = true
        gps.showsBackgroundLocationIndicator = true
        gps.startUpdatingLocation()
        running = true
        status = Status()
        queue.async {
            self.call("appStart", [distance, early, mobile])
            if simulate { self.call("appSim") }
        }
        voice.beep(1, 880)
        voice.say(simulate ? "Prueba. Vas hacia un radar real." : "Avisos activados.", urgent: false)
        timer?.invalidate()
        let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        gps.stopUpdatingLocation()
        gps.allowsBackgroundLocationUpdates = false
        running = false
        simulating = false
        queue.async { self.call("appStop") }
    }

    private func tick() {
        queue.async {
            let going = self.call("appTick")?.toBool() ?? true
            let text = self.call("appStatus")?.toString() ?? "{}"
            let new = try? JSONDecoder().decode(Status.self, from: Data(text.utf8))
            DispatchQueue.main.async {
                if self.running, let new, new != self.status { self.status = new }
                if !going, self.running, self.simulating { self.stop() }
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard running, !simulating, let l = locations.last, l.horizontalAccuracy >= 0 else { return }
        let args: [Any] = [l.coordinate.latitude, l.coordinate.longitude, l.speed, l.course,
                           l.horizontalAccuracy, l.timestamp.timeIntervalSince1970 * 1000]
        queue.async { self.call("appFix", args) }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard running else { return }
        switch manager.authorizationStatus {
        case .denied, .restricted:
            stop()
            problem = "Sin permiso de ubicación no puedo avisarte. Actívalo en Ajustes, Privacidad, Localización."
        case .authorizedWhenInUse, .authorizedAlways:
            manager.startUpdatingLocation()
        default:
            break
        }
        if manager.accuracyAuthorization == .reducedAccuracy {
            problem = "Activa la ubicación exacta para Aviso 300. Sin ella los avisos no son fiables."
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
