import SwiftUI
import UIKit

@MainActor
struct AppIconPickerView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var selected: String? = UIApplication.shared.alternateIconName
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                iconRow(name: nil, title: "Original", subtitle: "Icono clásico de Waypoint", stem: "AppIcon")
                iconRow(name: "WaypointGlass", title: "Liquid Glass", subtitle: "Cristal azul y violeta", stem: "WaypointGlass")
            } header: {
                Text("Elige tu icono")
            } footer: {
                Text("El cambio se aplica a la pantalla de inicio. Puedes volver al original en cualquier momento.")
            }
            if !UIApplication.shared.supportsAlternateIcons {
                Section {
                    Label("Esta instalación no admite iconos alternativos.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Icono de Waypoint")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { selected = UIApplication.shared.alternateIconName }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { selected = UIApplication.shared.alternateIconName }
        }
        .alert("No se pudo cambiar el icono", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) {
            Button("Aceptar", role: .cancel) { error = nil }
        } message: {
            Text(error ?? "")
        }
    }

    private func iconRow(name: String?, title: String, subtitle: String, stem: String) -> some View {
        Button {
            select(name)
        } label: {
            HStack(spacing: 14) {
                preview(stem: stem)
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 15))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if selected == name {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title2).foregroundStyle(.blue)
                        .accessibilityLabel("Seleccionado")
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy || selected == name || !UIApplication.shared.supportsAlternateIcons)
        .accessibilityAddTraits(selected == name ? .isSelected : [])
    }

    @ViewBuilder
    private func preview(stem: String) -> some View {
        if let path = Bundle.main.path(forResource: stem + "60x60@3x", ofType: "png"),
           let image = UIImage(contentsOfFile: path) {
            Image(uiImage: image).resizable().scaledToFit()
        } else {
            Image(systemName: "app.fill").font(.largeTitle).foregroundStyle(.secondary)
        }
    }

    private func select(_ name: String?) {
        guard !busy, UIApplication.shared.supportsAlternateIcons else { return }
        busy = true
        UIApplication.shared.setAlternateIconName(name) { failure in
            Task { @MainActor in
                busy = false
                selected = UIApplication.shared.alternateIconName
                if let failure { error = failure.localizedDescription }
            }
        }
    }
}
