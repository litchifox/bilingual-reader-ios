import Foundation

struct PendingNoteDraft: Identifiable {
    let id = UUID()
    let blockId: String
    let language: String
    let range: NSRange
    let quote: String
}
