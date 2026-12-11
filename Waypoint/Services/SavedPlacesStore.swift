import Foundation
import Combine

struct SavedPlace: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var coordinate: SelectedCoordinate
    var date = Date()
    var folder: String? = nil
}

@MainActor
final class SavedPlacesStore: ObservableObject {
    @Published private(set) var favorites: [SavedPlace] = []
    @Published private(set) var history: [SavedPlace] = []
    private let defaults = UserDefaults.standard
    private let favoriteKey = "waypoint.favorites.v1"
    private let historyKey = "waypoint.history.v1"

    init() {
        favorites = load(favoriteKey)
        history = load(historyKey)
    }

    private func load(_ key: String) -> [SavedPlace] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([SavedPlace].self, from: data)) ?? []
    }

    private func save(_ places: [SavedPlace], key: String) {
        if let data = try? JSONEncoder().encode(places) {
            defaults.set(data, forKey: key)
        }
    }

    func addFavorite(name: String, coordinate: SelectedCoordinate, folder: String? = nil) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, coordinate.isValid else { return }
        favorites.insert(SavedPlace(name: title, coordinate: coordinate, folder: folder), at: 0)
        save(favorites, key: favoriteKey)
    }

    func removeFavorite(_ id: UUID) {
        favorites.removeAll { $0.id == id }
        save(favorites, key: favoriteKey)
    }

    func removeFavorites(_ offsets: IndexSet) {
        for index in offsets.sorted(by: >) where favorites.indices.contains(index) {
            favorites.remove(at: index)
        }
        save(favorites, key: favoriteKey)
    }

    func record(_ coordinate: SelectedCoordinate) {
        guard coordinate.isValid else { return }
        let name = favorites.first(where: { $0.coordinate == coordinate })?.name
            ?? String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude)
        history.removeAll { $0.coordinate == coordinate }
        history.insert(SavedPlace(name: name, coordinate: coordinate), at: 0)
        history = Array(history.prefix(100))
        save(history, key: historyKey)
    }

    func clearHistory() {
        history = []
        save(history, key: historyKey)
    }
}
