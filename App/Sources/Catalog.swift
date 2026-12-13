import Foundation

/// `catalog.json`, as it is served from the repository. Only the fields the app needs now;
/// the rest (mirrors, addons, sha256) is read later, when in-app downloading is wired up.
struct Catalog: Decodable {
    struct Game: Decodable, Identifiable {
        let id: String
        let title: String
        let subtitle: String?
        let engine: String?
        let year: Int?
        let exe: String?
        let folder: String?
        let notes: String?
        let tags: [String]?
    }

    let games: [Game]
}

enum CatalogLoader {
    static func load() -> Catalog {
        guard let url = Bundle.main.url(forResource: "catalog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let catalog = try? JSONDecoder().decode(Catalog.self, from: data)
        else { return Catalog(games: []) }
        return catalog
    }
}
