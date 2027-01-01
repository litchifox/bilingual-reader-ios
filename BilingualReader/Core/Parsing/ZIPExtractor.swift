import Compression
import Foundation

enum ZIPExtractorError: LocalizedError {
    case invalidArchive
    case unsupportedCompressionMethod(UInt16)
    case decompressionFailed(String)
    case unsafePath(String)

    var errorDescription: String? {
        switch self {
        case .invalidArchive:
            return "无效的 ZIP / EPUB 压缩包"
        case .unsupportedCompressionMethod(let method):
            return "不支持的压缩方式：\(method)"
        case .decompressionFailed(let path):
            return "解压文件失败：\(path)"
        case .unsafePath(let path):
            return "检测到不安全的归档路径：\(path)"
        }
    }
}

struct ZIPEntryMeta {
    let path: String
    let compressionMethod: UInt16
    let compressedSize: Int
    let uncompressedSize: Int
    let localHeaderOffset: Int
}

enum ZIPExtractor {
    private static let eocdSignature: UInt32 = 0x0605_4B50
    private static let centralDirSignature: UInt32 = 0x0201_4B50
    private static let localHeaderSignature: UInt32 = 0x0403_4B50

    static func extract(archiveURL: URL, to destinationURL: URL) throws {
        let data = try Data(contentsOf: archiveURL)
        try extract(data: data, to: destinationURL)
    }

    static func extract(data: Data, to destinationURL: URL) throws {
        let entries = try parseCentralDirectory(in: data)
        let fm = FileManager.default
        try fm.createDirectory(at: destinationURL, withIntermediateDirectories: true)
        let canonicalRoot = destinationURL.standardizedFileURL.path

        for entry in entries {
            guard !entry.path.isEmpty else { continue }
            if entry.path.hasPrefix("/") || entry.path.contains("..") {
                throw ZIPExtractorError.unsafePath(entry.path)
            }

            let outURL = destinationURL.appendingPathComponent(entry.path).standardizedFileURL
            guard outURL.path.hasPrefix(canonicalRoot) else {
                throw ZIPExtractorError.unsafePath(entry.path)
            }

            if entry.path.hasSuffix("/") {
                try fm.createDirectory(at: outURL, withIntermediateDirectories: true)
                continue
            }

            let payload = try readEntryData(entry, from: data)
            try fm.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try payload.write(to: outURL, options: [.atomic])
        }
    }

    static func parseCentralDirectory(in data: Data) throws -> [ZIPEntryMeta] {
        guard data.count >= 22 else { throw ZIPExtractorError.invalidArchive }

        // Locate End of Central Directory (EOCD) scanning backwards up to 64KB + 22 bytes
        let maxCommentSearch = min(data.count, 65_557)
        let searchStart = data.count - maxCommentSearch
        var eocdOffset: Int?

        var pos = data.count - 22
        while pos >= searchStart {
            if readUInt32LE(data, offset: pos) == eocdSignature {
                eocdOffset = pos
                break
            }
            pos -= 1
        }

        guard let eocd = eocdOffset else {
            throw ZIPExtractorError.invalidArchive
        }

        let entryCount = Int(readUInt16LE(data, offset: eocd + 10))
        let centralDirOffset = Int(readUInt32LE(data, offset: eocd + 16))
        guard centralDirOffset >= 0 && centralDirOffset <= data.count else {
            throw ZIPExtractorError.invalidArchive
        }

        var entries: [ZIPEntryMeta] = []
        entries.reserveCapacity(entryCount)
        var cursor = centralDirOffset

        for _ in 0..<entryCount {
            guard cursor + 46 <= data.count,
                  readUInt32LE(data, offset: cursor) == centralDirSignature else {
                throw ZIPExtractorError.invalidArchive
            }

            let method = readUInt16LE(data, offset: cursor + 10)
            let compSize = Int(readUInt32LE(data, offset: cursor + 20))
            let uncompSize = Int(readUInt32LE(data, offset: cursor + 24))
            let nameLen = Int(readUInt16LE(data, offset: cursor + 28))
            let extraLen = Int(readUInt16LE(data, offset: cursor + 30))
            let commentLen = Int(readUInt16LE(data, offset: cursor + 32))
            let localOffset = Int(readUInt32LE(data, offset: cursor + 42))

            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLen
            guard nameEnd <= data.count else { throw ZIPExtractorError.invalidArchive }
            let nameData = data.subdata(in: nameStart..<nameEnd)
            let path = String(data: nameData, encoding: .utf8) ?? String(data: nameData, encoding: .isoLatin1) ?? ""

            entries.append(
                ZIPEntryMeta(
                    path: path,
                    compressionMethod: method,
                    compressedSize: compSize,
                    uncompressedSize: uncompSize,
                    localHeaderOffset: localOffset
                )
            )
            cursor = nameEnd + extraLen + commentLen
        }

        return entries
    }

    private static func readEntryData(_ entry: ZIPEntryMeta, from data: Data) throws -> Data {
        let local = entry.localHeaderOffset
        guard local + 30 <= data.count,
              readUInt32LE(data, offset: local) == localHeaderSignature else {
            throw ZIPExtractorError.invalidArchive
        }

        let localNameLen = Int(readUInt16LE(data, offset: local + 26))
        let localExtraLen = Int(readUInt16LE(data, offset: local + 28))
        let payloadStart = local + 30 + localNameLen + localExtraLen
        let payloadEnd = payloadStart + entry.compressedSize
        guard payloadStart >= 0 && payloadEnd <= data.count else {
            throw ZIPExtractorError.invalidArchive
        }

        let compressedSlice = data.subdata(in: payloadStart..<payloadEnd)
        switch entry.compressionMethod {
        case 0:
            return compressedSlice
        case 8:
            if entry.uncompressedSize == 0 {
                return Data()
            }
            return try inflateRawDeflate(compressedSlice, expectedSize: entry.uncompressedSize, path: entry.path)
        default:
            throw ZIPExtractorError.unsupportedCompressionMethod(entry.compressionMethod)
        }
    }

    private static func inflateRawDeflate(_ compressed: Data, expectedSize: Int, path: String) throws -> Data {
        let bufferCapacity = max(expectedSize, compressed.count * 4, 4096)
        var output = Data(count: bufferCapacity)

        let decodedSize = output.withUnsafeMutableBytes { dstPtr in
            compressed.withUnsafeBytes { srcPtr in
                guard let dst = dstPtr.bindMemory(to: UInt8.self).baseAddress,
                      let src = srcPtr.bindMemory(to: UInt8.self).baseAddress else {
                    return 0
                }
                return compression_decode_buffer(
                    dst,
                    bufferCapacity,
                    src,
                    compressed.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }

        if decodedSize > 0 {
            output.count = decodedSize
            return output
        }

        // Fallback streaming decompression for cases where expectedSize underestimated output
        return try inflateStreaming(compressed, path: path)
    }

    private static func inflateStreaming(_ compressed: Data, path: String) throws -> Data {
        var stream = compression_stream(dst_ptr: UnsafeMutablePointer<UInt8>.allocate(capacity: 1),
                                        dst_size: 0,
                                        src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!,
                                        src_size: 0,
                                        state: nil)
        let dummyPtr = stream.dst_ptr
        defer { dummyPtr.deallocate() }

        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw ZIPExtractorError.decompressionFailed(path)
        }
        defer { compression_stream_destroy(&stream) }

        let chunkSize = 65_536
        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { dstBuffer.deallocate() }

        var result = Data()
        try compressed.withUnsafeBytes { rawSrc in
            guard let srcBase = rawSrc.bindMemory(to: UInt8.self).baseAddress else {
                throw ZIPExtractorError.decompressionFailed(path)
            }
            stream.src_ptr = srcBase
            stream.src_size = compressed.count

            while true {
                stream.dst_ptr = dstBuffer
                stream.dst_size = chunkSize
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunkSize - stream.dst_size
                if produced > 0 {
                    result.append(dstBuffer, count: produced)
                }
                if status == COMPRESSION_STATUS_END {
                    break
                } else if status == COMPRESSION_STATUS_ERROR {
                    throw ZIPExtractorError.decompressionFailed(path)
                }
            }
        }
        return result
    }

    private static func readUInt16LE(_ data: Data, offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}
