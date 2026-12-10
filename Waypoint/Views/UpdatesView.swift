import SwiftUI
import Foundation

struct UpdatesView: View {
    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
        }
        let tag_name: String
        let html_url: URL
        let body: String?
        let assets: [Asset]
    }

    @Environment(\.openURL) private var openURL
    @State private var message = "Busca la última versión publicada de Waypoint."
    @State private var loading = false
    @State private var release: Release?
    @State private var updateAvailable = false
    private let releasesURL = URL(string: "https://github.com/elfreeze-69/WaypointApp/releases")!
    private let sourceURL = URL(string: "https://github.com/elfreeze-69/WaypointApp/releases/latest/download/waypoint-source.json")!
    private var installed: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Desconocida"
    }
    private var ipa: URL? {
        release?.assets.first { $0.name == "Waypoint-iOS26-unsigned.ipa" }?.browser_download_url
    }

    var body: some View {
        List {
            Section("Versión instalada") {
                LabeledContent("Waypoint", value: installed)
            }
            Section("Actualizaciones") {
                Text(message)
                Button("Buscar actualizaciones", systemImage: "arrow.clockwise") {
                    Task { await check() }
                }.disabled(loading)
                if loading { ProgressView() }
                if let release {
                    LabeledContent("Última versión", value: release.tag_name)
                    if updateAvailable, let ipa, trusted(ipa) {
                        Button {
                            openSideStore(action: "install", url: ipa)
                        } label: {
                            Label("Instalar actualización con SideStore", systemImage: "arrow.down.circle.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        Text("SideStore descargará y firmará la actualización. Activa su VPN y confirma la instalación.")
                            .font(.caption).foregroundStyle(.secondary)
                        if let notes = release.body, !notes.isEmpty {
                            Text(notes).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Link("Ver publicación", destination: release.html_url)
                }
                Link("Todas las versiones", destination: releasesURL)
            }
            Section("Fuente de SideStore") {
                Button("Añadir Waypoint a SideStore", systemImage: "plus.circle") {
                    openSideStore(action: "source", url: sourceURL)
                }
                Text("Añade la fuente una sola vez. Las próximas versiones aparecerán en SideStore al actualizar sus fuentes.")
                    .font(.caption).foregroundStyle(.secondary)
                ShareLink(item: sourceURL) {
                    Label("Compartir enlace de la fuente", systemImage: "square.and.arrow.up")
                }
            }
        }
        .navigationTitle("Actualizaciones")
    }

    private func trusted(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "github.com" &&
        url.path.hasPrefix("/elfreeze-69/WaypointApp/releases/")
    }

    private func openSideStore(action: String, url: URL) {
        guard trusted(url) else { return }
        var components = URLComponents()
        components.scheme = "sidestore"
        components.host = action
        components.queryItems = [URLQueryItem(name: "url", value: url.absoluteString)]
        guard let link = components.url else { return }
        openURL(link) { accepted in
            if !accepted {
                message = "No se pudo abrir SideStore. Comprueba que esté instalado."
            }
        }
    }

    @MainActor private func check() async {
        loading = true
        release = nil
        updateAvailable = false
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
            guard trusted(result.html_url) else { throw URLError(.badServerResponse) }
            release = result
            let latest = result.tag_name.hasPrefix("v") ? String(result.tag_name.dropFirst()) : result.tag_name
            updateAvailable = latest.compare(installed, options: .numeric) == .orderedDescending
            if updateAvailable {
                message = ipa == nil ? "Nueva versión publicada, pero el IPA aún no está disponible." : "Nueva versión disponible: " + result.tag_name
            } else {
                message = "Tienes la última versión publicada."
            }
        } catch {
            message = "No se pudo consultar GitHub. Comprueba tu conexión e inténtalo de nuevo."
        }
    }
}
