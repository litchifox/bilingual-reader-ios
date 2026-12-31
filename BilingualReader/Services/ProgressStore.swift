import Foundation
import Observation

struct LastOpenedSession: Codable, Equatable, Sendable {
    let bookId: String
    let format: BookFormat
    let openedAt: Date
}

@MainActor
@Observable
final class ProgressStore {
    private let fileURL: URL
    private let lastSessionURL: URL
    private(set) var items: [String: ReadingProgress] = [:]
    private(set) var lastOpenedSession: LastOpenedSession?

    init(directory: URL? = nil) {
        let baseDir = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.fileURL = baseDir.appendingPathComponent("reading-progress.json")
        self.lastSessionURL = baseDir.appendingPathComponent("last-opened-session.json")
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

    func recordOpened(bookId: String, format: BookFormat) {
        lastOpenedSession = LastOpenedSession(bookId: bookId, format: format, openedAt: Date())
        persistLastSession()
    }

    func save(_ progress: ReadingProgress) {
        items[key(bookId: progress.bookId, format: progress.format)] = progress
        lastOpenedSession = LastOpenedSession(
            bookId: progress.bookId,
            format: progress.format,
            openedAt: progress.lastReadAt
        )
        persist()
        persistLastSession()
    }

    func removeAll(for bookId: String) {
        let keysToRemove = items.keys.filter { $0.hasPrefix("\(bookId)::") }
        for k in keysToRemove {
            items.removeValue(forKey: k)
        }
        if lastOpenedSession?.bookId == bookId {
            lastOpenedSession = nil
            try? FileManager.default.removeItem(at: lastSessionURL)
        }
        persist()
    }

    private func load() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: ReadingProgress].self, from: data) {
            items = decoded
        } else {
            items = [:]
        }

        if let sData = try? Data(contentsOf: lastSessionURL),
           let decodedSession = try? JSONDecoder().decode(LastOpenedSession.self, from: sData) {
            lastOpenedSession = decodedSession
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }

    private func persistLastSession() {
        guard let session = lastOpenedSession,
              let data = try? JSONEncoder().encode(session) else { return }
        try? data.write(to: lastSessionURL, options: [.atomic])
    }
}
