import SwiftUI
import Foundation

struct UpdatesView: View {
    private struct Release: Decodable {
        let tag_name: String
        let html_url: URL
    }
    @State private var message = "Consulta las versiones publicadas en nuestro repositorio."
    @State private var loading = false
    @State private var release: Release?
    private let releasesURL = URL(string: "https://github.com/elfreeze-69/WaypointApp/releases")!

    var body: some View {
        List {
            Section("Versión instalada") {
                Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Desconocida")
            }
            Section("Actualizaciones") {
                Text(message)
                Button("Buscar actualizaciones", systemImage: "arrow.clockwise") {
                    Task { await check() }
                }.disabled(loading)
                if loading { ProgressView() }
                if let release {
                    Link("Ver " + release.tag_name, destination: release.html_url)
                }
                Link("Todas las versiones", destination: releasesURL)
            }
        }
        .navigationTitle("Actualizaciones")
    }

    @MainActor private func check() async {
        loading = true
        release = nil
        defer { loading = false }
        do {
            let url = URL(string: "https://api.github.com/repos/elfreeze-69/WaypointApp/releases/latest")!
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            if http.statusCode == 404 {
                message = "Todavía no hay una versión estable publicada."
                return
            }
            guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
            let result = try JSONDecoder().decode(Release.self, from: data)
            guard result.html_url.host == "github.com" else { throw URLError(.badServerResponse) }
            release = result
            let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            let latest = result.tag_name.hasPrefix("v") ? String(result.tag_name.dropFirst()) : result.tag_name
            message = latest.compare(installed, options: .numeric) == .orderedDescending
                ? "Nueva versión disponible: " + result.tag_name
                : "Última versión publicada: " + result.tag_name
        } catch {
            message = "No se pudo consultar GitHub. Inténtalo más tarde."
        }
    }
}
