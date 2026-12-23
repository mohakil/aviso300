import SwiftUI

private let blue = Color(red: 0.04, green: 0.31, blue: 0.64)
private let red = Color(red: 0.84, green: 0.07, blue: 0.12)

struct MainView: View {
    @StateObject private var driver = Driver()
    @AppStorage("distance") private var distance = 300
    @AppStorage("early") private var early = false
    @AppStorage("mobile") private var mobile = true
    @AppStorage("voice") private var voiceOn = true
    @State private var place = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if driver.running { driving } else { home }
                if let p = driver.problem {
                    Text(p).font(.body.bold()).foregroundColor(.black)
                        .padding().frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.yellow).cornerRadius(12)
                }
            }
            .padding(18)
        }
        .onChange(of: voiceOn) { driver.voice.enabled = $0 }
        .onAppear { driver.voice.enabled = voiceOn }
    }

    private var home: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Aviso 300").font(.system(size: 38, weight: .black))
            Text("Google Maps te guía y yo te aviso de los radares \(distance) metros antes.")
                .foregroundColor(.secondary)
            TextField("¿A dónde vas?", text: $place)
                .font(.title3).padding(14)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(blue, lineWidth: 2))
                .submitLabel(.go)
                .onSubmit { go(maps: true) }
            big("Empezar con Google Maps", blue) { go(maps: true) }
            Button("Empezar solo con los avisos") { go(maps: false) }
                .font(.headline).frame(maxWidth: .infinity, minHeight: 48)
            Button("Probar en casa") {
                driver.start(distance: distance, early: early, mobile: mobile, simulate: true)
            }
            .font(.headline).frame(maxWidth: .infinity, minHeight: 48).disabled(!driver.ready)
            Divider()
            Text("Avisar a").font(.headline)
            Picker("Avisar a", selection: $distance) {
                Text("300 m").tag(300); Text("500 m").tag(500); Text("800 m").tag(800)
            }
            .pickerStyle(.segmented)
            Toggle("Voz", isOn: $voiceOn)
            Toggle("Aviso previo a 1 km si vas a más de 90", isOn: $early)
            Toggle("Zonas de radar móvil", isOn: $mobile)
            Divider()
            Text(driver.info).font(.subheadline).foregroundColor(.secondary)
            Button("Actualizar radares") { driver.load(force: true) }
            Text("Avisa de radares publicados y de zonas donde suele haber radar móvil. No ve un radar móvil recién puesto. Puede faltar alguno: respeta siempre los límites.")
                .font(.footnote).foregroundColor(.secondary)
            Text("Datos: Radares Anunciados (ODbL 1.0), con DGT, Servei Català de Trànsit, Gobierno Vasco, Gobierno de Navarra, ayuntamientos y © colaboradores de OpenStreetMap.")
                .font(.footnote).foregroundColor(.secondary)
        }
    }

    private var driving: some View {
        let s = driver.status
        let hot = s.hot ?? false
        let limit = s.max ?? 0
        return VStack(spacing: 16) {
            if let w = s.warn, !w.isEmpty { Text(w).font(.headline).foregroundColor(.orange) }
            HStack(spacing: 16) {
                if limit > 0 {
                    Text("\(limit)").font(.system(size: 28, weight: .black)).foregroundColor(.black)
                        .frame(width: 80, height: 80).background(Circle().fill(.white))
                        .overlay(Circle().strokeBorder(red, lineWidth: 10))
                        .overlay(Circle().stroke(.white, lineWidth: 3))
                }
                VStack(alignment: .leading, spacing: 2) {
                    let what = s.what ?? ""
                    Text(what.isEmpty ? "Avisos activados" : (s.dist ?? ""))
                        .font(.system(size: what.isEmpty ? 28 : 46, weight: .black)).monospacedDigit()
                    Text(what.isEmpty ? "Ningún radar cerca" : what).font(.headline)
                    if let n = s.name, !n.isEmpty { Text(n).font(.subheadline).lineLimit(2) }
                }
                Spacer(minLength: 0)
            }
            .foregroundColor(.white).padding(20)
            .background(hot ? red : blue).cornerRadius(16)
            Text((s.kmh ?? -1) < 0 ? "–" : "\(s.kmh ?? 0)").font(.system(size: 110, weight: .black)).monospacedDigit()
            Text("km/h").font(.title3)
            big("Abrir Google Maps", blue) { openMaps() }
            big("Terminar", Color(white: 0.35)) { driver.stop() }
            Text("Puedes pasar a Google Maps o apagar la pantalla. No cierres esta app deslizándola hacia arriba.")
                .font(.subheadline).foregroundColor(.secondary)
        }
    }

    private func big(_ title: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.title3.bold()).foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 60).background(color).cornerRadius(14)
        }
    }

    private func go(maps: Bool) {
        driver.start(distance: distance, early: early, mobile: mobile)
        // Si es la primera vez, primero hay que aceptar el permiso del GPS.
        if maps, driver.running, driver.hasPermission { openMaps() }
    }

    private func openMaps() {
        let text = place.trimmingCharacters(in: .whitespaces)
        var c = URLComponents(string: text.isEmpty ? "https://www.google.com/maps/" : "https://www.google.com/maps/dir/")!
        if !text.isEmpty {
            c.queryItems = [URLQueryItem(name: "api", value: "1"),
                            URLQueryItem(name: "destination", value: text),
                            URLQueryItem(name: "travelmode", value: "driving")]
        }
        if let url = c.url { DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { openURL(url) } }
    }
}
