import SwiftUI

struct DrivingSpeedControls: View {
    @Binding var minimum: Double
    @Binding var maximum: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Velocidad del coche").font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(Int(minimum))–\(Int(maximum)) km/h")
                    .font(.subheadline.monospacedDigit())
            }
            Text("Mínima").font(.caption).foregroundStyle(.secondary)
            Slider(value: Binding(get: { minimum }, set: {
                minimum = min($0, maximum)
            }), in: 5...130, step: 5)
            Text("Máxima").font(.caption).foregroundStyle(.secondary)
            Slider(value: Binding(get: { maximum }, set: {
                maximum = max($0, minimum)
            }), in: 5...130, step: 5)
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}
