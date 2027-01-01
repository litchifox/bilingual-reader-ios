import Foundation

extension LibraryStore {
    // MARK: - Persistence

    var catalogURL: URL {
        documentsDir.appendingPathComponent(Self.catalogFileName)
    }

    func loadCatalog() {
        guard let data = try? Data(contentsOf: catalogURL),
              let decoded = try? JSONDecoder().decode([LibraryBook].self, from: data) else {
            books = []
            return
        }
        books = decoded
        // Lazily backfill contentFingerprint for previously imported local books
        var updated = false
        for idx in books.indices where books[idx].contentFingerprint == nil {
            if let url = localFileURL(for: books[idx], format: books[idx].primaryFormat),
               let fp = Self.computeFileFingerprint(url: url) {
                books[idx].contentFingerprint = fp
                updated = true
            }
        }
        if updated {
            persistCatalog()
        }
    }

    func persistCatalog() {
        guard let data = try? JSONEncoder().encode(books) else { return }
        try? data.write(to: catalogURL, options: [.atomic])
    }
}
