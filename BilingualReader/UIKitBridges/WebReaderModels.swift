import Foundation

struct HTMLTOCEntry: Identifiable, Hashable {
    let id: String
    let title: String
    let isPart: Bool
}

enum WebReaderPayload: Equatable {
    case precompiledHTML(fileURL: URL)
    case epubChapter(chapterURL: URL, rootURL: URL, fragment: String?)
}

struct WebTextSelection: Equatable {
    let text: String
    let startOffset: Int
    let length: Int
}
