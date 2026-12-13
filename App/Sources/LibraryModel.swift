import Combine
import Foundation

/// A game folder found in Documents/Games, titled from the catalog where it matches.
struct GameEntry: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let notes: String
    let exe: String
    let folder: URL
    let size: Int64
    let tags: [String]
}

@MainActor
final class LibraryModel: ObservableObject {
    @Published private(set) var games: [GameEntry] = []

    private let catalog = CatalogLoader.load()

    /// Visible in Files (UIFileSharingEnabled): "On My iPhone/Cocoplayer/Games/<game>".
    var gamesDirectory: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("Games", isDirectory: true)
    }

    func reload() {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: gamesDirectory, withIntermediateDirectories: true)
        let folders = (try? fileManager.contentsOfDirectory(at: gamesDirectory,
                                                            includingPropertiesForKeys: [.isDirectoryKey],
                                                            options: [.skipsHiddenFiles])) ?? []
        games = folders.compactMap { folder in
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                  isGameFolder(folder)
            else { return nil }
            return entry(for: folder)
        }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private func isGameFolder(_ folder: URL) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.contains { $0.lowercased().hasSuffix(".xp3") }
    }

    private func entry(for folder: URL) -> GameEntry {
        let name = folder.lastPathComponent
        let match = catalog.games.first { game in
            if let catalogFolder = game.folder, catalogFolder.caseInsensitiveCompare(name) == .orderedSame {
                return true
            }
            return game.id.caseInsensitiveCompare(name) == .orderedSame
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder,
                                                                  includingPropertiesForKeys: [.fileSizeKey],
                                                                  options: [.skipsHiddenFiles])) ?? []
        let size = files.reduce(Int64(0)) { total, file in
            total + Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        let exe = match?.exe ?? files.first { $0.pathExtension.lowercased() == "exe" }?.lastPathComponent ?? "game.exe"
        return GameEntry(id: folder.path,
                         title: match?.title ?? name,
                         subtitle: match?.subtitle ?? "",
                         notes: match?.notes ?? "",
                         exe: exe,
                         folder: folder,
                         size: size,
                         tags: match?.tags ?? [])
    }
}

enum ByteFormat {
    static func string(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useMB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}
