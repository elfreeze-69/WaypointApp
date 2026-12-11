import SwiftUI
import UserNotifications
import UIKit

@MainActor
struct DiagnosticsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var network = CellularPathMonitor.shared
    @State private var notificationStatus = "Sin comprobar"
    @State private var lastChecked: Date?

    var body: some View {
        List {
            Section("Conexión") {
                LabeledContent("Red", value: network.activeConnection == .wifi ? "Wi-Fi" : network.activeConnection == .cellular ? "Datos móviles" : "No confirmada")
                LabeledContent("LocalDevVPN", value: model.isLocalDevVPNInstalled ? "Instalado" : "No instalado")
                status("Túnel de desarrollo", model.tunnelState)
                status("Emparejamiento", model.pairingState)
                status("Soporte de desarrollo", model.developerImageState)
                if !model.preparationMessage.isEmpty {
                    Text(model.preparationMessage).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Dispositivo") {
                LabeledContent("iOS", value: UIDevice.current.systemVersion)
                LabeledContent("Versión", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Desconocida")
                LabeledContent("Notificaciones", value: notificationStatus)
                LabeledContent("Sesión", value: model.simulatedCoordinate == nil ? "Inactiva" : "En curso; no verificada externamente")
            }
            Section {
                Button("Actualizar diagnóstico", systemImage: "arrow.clockwise") {
                    Task { await refresh() }
                }
                Button("Comprobar preparación", systemImage: "checkmark.shield") {
                    Task { await model.prepareDevice(); await refresh() }
                }
                .disabled(model.isPreparing || model.simulatedCoordinate != nil || model.isCellularLaunchRunning)
                if let lastChecked {
                    Text("Última comprobación: " + lastChecked.formatted(date: .omitted, time: .standard))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Diagnóstico")
        .task { await refresh() }
    }

    private func refresh() async {
        model.refreshLocalDevVPNAvailability()
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationStatus = settings.authorizationStatus == .authorized
            ? (settings.soundSetting == .enabled ? "Sonido habilitado" : "Sin sonido")
            : "Permiso no confirmado"
        lastChecked = Date()
    }

    private func status(_ title: String, _ state: SetupCheckState) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            switch state {
            case .ready: Label(title + ": preparado", systemImage: "checkmark.circle").foregroundStyle(.green)
            case .required: Label(title + ": pendiente", systemImage: "circle")
            case .checking: Label(title + ": comprobando", systemImage: "arrow.clockwise")
            case .failed(let message):
                Label(title + ": error", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
