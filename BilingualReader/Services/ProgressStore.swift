import Foundation
import Observation

@MainActor
@Observable
final class ProgressStore {
    private let fileURL: URL
    private(set) var items: [String: ReadingProgress] = [:]

    init(directory: URL? = nil) {
        let baseDir = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.fileURL = baseDir.appendingPathComponent("reading-progress.json")
        load()
    }

    func key(bookId: String, format: BookFormat) -> String {
        "\(bookId)::\(format.rawValue)"
    }

    func progress(for bookId: String, format: BookFormat) -> ReadingProgress? {
        items[key(bookId: bookId, format: format)]
    }

    func latestProgress(for bookId: String) -> ReadingProgress? {
        items.values
            .filter { $0.bookId == bookId }
            .max { $0.lastReadAt < $1.lastReadAt }
    }

    func save(_ progress: ReadingProgress) {
        items[key(bookId: progress.bookId, format: progress.format)] = progress
        persist()
    }

    func removeAll(for bookId: String) {
        let keysToRemove = items.keys.filter { $0.hasPrefix("\(bookId)::") }
        for k in keysToRemove {
            items.removeValue(forKey: k)
        }
        persist()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: ReadingProgress].self, from: data) else {
            items = [:]
            return
        }
        items = decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}
