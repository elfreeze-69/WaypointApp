import SwiftUI

struct IntelligenceView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = RouteStudioStore.shared
    @StateObject private var speech = IntelligenceSpeech()
    @AppStorage("intelligence.memory") private var memory = true
    @State private var threads: [IntelligenceThread] = []
    @State private var thread = IntelligenceThread()
    @State private var input = ""
    @State private var busy = false
    @State private var proposal: StudioRequest?
    @State private var showHistory = false
    @State private var showLibrary = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if thread.messages.isEmpty { welcome }
                    ForEach(thread.messages) { msg in
                        HStack {
                            if msg.user { Spacer(minLength: 35) }
                            Text(msg.text).padding(14).background(msg.user ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 19))
                            if !msg.user { Spacer(minLength: 15) }
                        }
                    }
                    if busy { ProgressView("Interpretando…") }
                    if let proposal { proposalCard(proposal) }
                }.padding()
            }
            if let error = speech.failure { Text(error).font(.caption).foregroundStyle(.orange).padding(.horizontal) }
            HStack(spacing: 10) {
                TextField("Pide una ruta de prueba…", text: $input, axis: .vertical)
                    .lineLimit(1...4)
                Button { if speech.active { speech.stop() } else if model.simulatedCoordinate == nil { Task { await speech.start { input = $0 } } } }
                    label: { Image(systemName: speech.active ? "stop.circle.fill" : "mic").font(.title2) }
                    .disabled(model.simulatedCoordinate != nil)
                Button { send() } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                    .disabled(busy || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding(14).modifier(RouteGlassPanel()).padding(.horizontal).padding(.bottom, 8)
        }
        .navigationTitle("Intelligence")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { Button { showHistory = true } label: { Image(systemName: "clock") } }
            ToolbarItem(placement: .topBarTrailing) { Button { persist(); thread = IntelligenceThread(); proposal = nil } label: { Image(systemName: "square.and.pencil") }.disabled(busy) }
        }
        .sheet(isPresented: $showHistory) { historySheet }
        .sheet(isPresented: $showLibrary) { StudioLibraryView() }
        .task {
            if let data = UserDefaults.standard.data(forKey: "intelligence.threads"), let saved = try? JSONDecoder().decode([IntelligenceThread].self, from: data) {
                threads = saved
            }
        }
        .onDisappear { speech.stop(); persist() }
    }
    private var welcome: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles").font(.system(size: 44)).foregroundStyle(.purple)
            Text("¿Qué quieres preparar?").font(.title2.weight(.bold))
            Text(IntelligenceEngine.available ? "Apple Intelligence · Procesamiento local" : "Modo básico · Apple Intelligence no disponible")
                .font(.caption).foregroundStyle(.secondary)
            Button("Consultar rutas guardadas", systemImage: "books.vertical") { showLibrary = true }.buttonStyle(.bordered)
            ForEach(["Programa mi ruta para llegar a las 14:15", "Consulta el estado de Waypoint"], id: \.self) { sample in
                Button(sample) { input = sample }.buttonStyle(.bordered)
            }
        }.frame(maxWidth: .infinity).padding(.vertical, 30)
    }
    private func proposalCard(_ p: StudioRequest) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(p.plan.name, systemImage: p.plan.symbol).font(.headline)
            Text(p.plan.mode + " · " + String(p.plan.stops.count) + " paradas")
            if let arrival = p.arrival { Text("Llegada solicitada: " + arrival.formatted(date: .abbreviated, time: .shortened)) }
            if let start = p.departure { Text("Salida solicitada: " + start.formatted(date: .abbreviated, time: .shortened)) }
            Text("Se calculará la duración con MapKit. Confirma los puntos antes de activar la simulación.").font(.caption).foregroundStyle(.secondary)
            Button("Revisar en el planificador") {
                store.request(p.plan, arrival: p.arrival, departure: p.departure, arm: false)
                proposal = nil
                dismiss()
            }.buttonStyle(.borderedProminent)
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).modifier(RouteGlassPanel())
    }
    private var historySheet: some View {
        NavigationStack {
            List {
                ForEach(threads) { saved in
                    Button(saved.title) { thread = saved; proposal = nil; showHistory = false }
                }.onDelete { offsets in threads.remove(atOffsets: offsets); writeThreads() }
                Button("Borrar conversaciones", role: .destructive) {
                    threads = []; thread = IntelligenceThread(); proposal = nil; writeThreads()
                }
            }.navigationTitle("Conversaciones").toolbar { Button("Cerrar") { showHistory = false } }
        }
    }
    private func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        speech.stop()
        input = ""
        if thread.messages.isEmpty { thread.title = String(text.prefix(60)) }
        thread.messages.append(IntelligenceMessage(user: true, text: text))
        busy = true
        proposal = nil
        Task {
            let result = await IntelligenceEngine.parse(text, previous: memory ? thread.routeID : nil, context: memory ? thread.messages.suffix(6).map(\.text).joined(separator: "\n") : "")
            thread.messages.append(IntelligenceMessage(user: false, text: result.message))
            proposal = result.request
            if let plan = result.request?.plan { thread.routeID = plan.id }
            busy = false
            persist()
        }
    }
    private func persist() {
        guard !thread.messages.isEmpty else { return }
        threads.removeAll { $0.id == thread.id }
        threads.insert(thread, at: 0)
        threads = Array(threads.prefix(50))
        writeThreads()
    }
    private func writeThreads() {
        if let data = try? JSONEncoder().encode(threads) { UserDefaults.standard.set(data, forKey: "intelligence.threads") }
    }
}

struct IntelligencePreferencesView: View {
    @AppStorage("intelligence.memory") private var memory = true
    @AppStorage("route.arrivalAlert") private var arrival = true
    @AppStorage("route.departureAlert") private var departure = true
    @AppStorage("route.stopAlert") private var stop = false
    @AppStorage("route.smartRecovery") private var recovery = true
    var body: some View {
        Form {
            Section("Intelligence") {
                Toggle("Recordar ruta de la conversación", isOn: $memory)
                Text(IntelligenceEngine.available ? "Modelo local disponible" : "Modo básico disponible")
                Text("La planificación se revisa antes de iniciar. Los chats se guardan en este iPhone.").font(.caption)
            }
            Section("Avisos de rutas") {
                Toggle("Smart Recovery", isOn: $recovery)
                Toggle("Salida", isOn: $departure)
                Toggle("Paradas", isOn: $stop)
                Toggle("Llegada", isOn: $arrival)
            }
        }.navigationTitle("Intelligence y avisos")
    }
}
