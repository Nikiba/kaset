import Foundation

protocol YouTubeCleanupSnapshotStoring {
    func load() -> YouTubeCleanupSnapshot?
    func save(_ snapshot: YouTubeCleanupSnapshot)
}

struct YouTubeCleanupSnapshotFileStore: YouTubeCleanupSnapshotStoring {
    let url: URL

    init(url: URL = YouTubeCleanupSnapshotFileStore.defaultURL) {
        self.url = url
    }

    static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL.temporaryDirectory
        return base.appendingPathComponent("Kaset", isDirectory: true)
            .appendingPathComponent("youtube-cleanup.json")
    }

    func load() -> YouTubeCleanupSnapshot? {
        guard let data = try? Data(contentsOf: self.url) else { return nil }
        do {
            return try JSONDecoder().decode(YouTubeCleanupSnapshot.self, from: data)
        } catch {
            DiagnosticsLogger.api.error("Cleanup snapshot decode failed: \(error.localizedDescription)")
            return nil
        }
    }

    func save(_ snapshot: YouTubeCleanupSnapshot) {
        do {
            try FileManager.default.createDirectory(at: self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: self.url, options: .atomic)
        } catch {
            DiagnosticsLogger.api.error("Cleanup snapshot save failed: \(error.localizedDescription)")
        }
    }
}
