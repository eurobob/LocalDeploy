import Compression
import Foundation

struct ZipArchiveReader {
    func entries(in data: Data) throws -> [ZipArchiveEntry] {
        let eocdOffset = try endOfCentralDirectoryOffset(in: data)
        guard eocdOffset + 22 <= data.count else {
            throw ZipArchiveError.invalidZip
        }

        let entryCount = Int(readUInt16(data, at: eocdOffset + 10))
        let centralDirectoryOffset = Int(readUInt32(data, at: eocdOffset + 16))
        guard centralDirectoryOffset >= 0, centralDirectoryOffset < data.count else {
            throw ZipArchiveError.invalidZip
        }

        var offset = centralDirectoryOffset
        var entries: [ZipArchiveEntry] = []
        entries.reserveCapacity(min(entryCount, 512))

        for _ in 0..<entryCount {
            guard offset + 46 <= data.count, readUInt32(data, at: offset) == 0x02014b50 else {
                throw ZipArchiveError.invalidZip
            }

            let method = Int(readUInt16(data, at: offset + 10))
            let compressedSize = Int(readUInt32(data, at: offset + 20))
            let uncompressedSize = Int(readUInt32(data, at: offset + 24))
            let filenameLength = Int(readUInt16(data, at: offset + 28))
            let extraLength = Int(readUInt16(data, at: offset + 30))
            let commentLength = Int(readUInt16(data, at: offset + 32))
            let localHeaderOffset = Int(readUInt32(data, at: offset + 42))
            let filenameStart = offset + 46
            let filenameEnd = filenameStart + filenameLength
            guard filenameEnd <= data.count else {
                throw ZipArchiveError.invalidZip
            }

            let filenameData = data[filenameStart..<filenameEnd]
            guard let filename = String(data: filenameData, encoding: .utf8), !filename.isEmpty else {
                throw ZipArchiveError.invalidFilename
            }

            entries.append(
                ZipArchiveEntry(
                    path: filename,
                    compressionMethod: method,
                    compressedSize: compressedSize,
                    uncompressedSize: uncompressedSize,
                    localHeaderOffset: localHeaderOffset
                )
            )

            offset = filenameEnd + extraLength + commentLength
        }

        return entries
    }

    func extract(data: Data, to destinationURL: URL) throws -> [ZipArchiveEntry] {
        let entries = try entries(in: data)
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destinationURL, withIntermediateDirectories: true)

        for entry in entries {
            let outputURL = try outputFileURL(for: entry.path, root: destinationURL)

            if entry.isDirectory {
                try fileManager.createDirectory(at: outputURL, withIntermediateDirectories: true)
                continue
            }

            try fileManager.createDirectory(
                at: outputURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )

            let fileData = try contents(for: entry, in: data)
            try fileData.write(to: outputURL, options: [.atomic])
        }

        return entries
    }

    private func contents(for entry: ZipArchiveEntry, in data: Data) throws -> Data {
        let payloadOffset = try localPayloadOffset(for: entry, in: data)
        let payloadEnd = payloadOffset + entry.compressedSize
        guard payloadOffset >= 0, payloadEnd <= data.count else {
            throw ZipArchiveError.invalidZip
        }

        let compressedData = data[payloadOffset..<payloadEnd]

        switch entry.compressionMethod {
        case 0:
            return Data(compressedData)
        case 8:
            return try inflate(compressedData, uncompressedSize: entry.uncompressedSize)
        default:
            throw ZipArchiveError.unsupportedCompression(entry.compressionMethod)
        }
    }

    private func inflate(_ data: Data.SubSequence, uncompressedSize: Int) throws -> Data {
        guard uncompressedSize > 0 else {
            return Data()
        }

        var output = [UInt8](repeating: 0, count: uncompressedSize)
        let written = data.withUnsafeBytes { inputBuffer in
            compression_decode_buffer(
                &output,
                output.count,
                inputBuffer.bindMemory(to: UInt8.self).baseAddress!,
                data.count,
                nil,
                COMPRESSION_ZLIB
            )
        }

        guard written == uncompressedSize else {
            throw ZipArchiveError.invalidZip
        }

        return Data(output)
    }

    private func localPayloadOffset(for entry: ZipArchiveEntry, in data: Data) throws -> Int {
        let offset = entry.localHeaderOffset
        guard offset + 30 <= data.count, readUInt32(data, at: offset) == 0x04034b50 else {
            throw ZipArchiveError.invalidZip
        }

        let filenameLength = Int(readUInt16(data, at: offset + 26))
        let extraLength = Int(readUInt16(data, at: offset + 28))
        return offset + 30 + filenameLength + extraLength
    }

    private func outputFileURL(for path: String, root: URL) throws -> URL {
        guard !path.hasPrefix("/") else {
            throw ZipArchiveError.unsafePath(path)
        }

        let components = path.split(separator: "/").map(String.init)
        guard !components.contains("..") else {
            throw ZipArchiveError.unsafePath(path)
        }

        return components.reduce(root) { partial, component in
            partial.appendingPathComponent(component)
        }
    }

    private func endOfCentralDirectoryOffset(in data: Data) throws -> Int {
        guard data.count >= 22 else {
            throw ZipArchiveError.invalidZip
        }

        let minimumOffset = max(0, data.count - 65_557)
        var offset = data.count - 22
        while offset >= minimumOffset {
            if readUInt32(data, at: offset) == 0x06054b50 {
                return offset
            }
            offset -= 1
        }

        throw ZipArchiveError.invalidZip
    }

    private func readUInt16(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}

struct ZipArchiveEntry: Equatable {
    var path: String
    var compressionMethod: Int
    var compressedSize: Int
    var uncompressedSize: Int
    var localHeaderOffset: Int

    var isDirectory: Bool {
        path.hasSuffix("/")
    }
}

enum ZipArchiveError: LocalizedError {
    case invalidZip
    case invalidFilename
    case unsupportedCompression(Int)
    case unsafePath(String)

    var errorDescription: String? {
        switch self {
        case .invalidZip:
            "The selected file is not a readable ZIP archive."
        case .invalidFilename:
            "The ZIP archive contains a filename that cannot be decoded."
        case let .unsupportedCompression(method):
            "The ZIP archive uses unsupported compression method \(method)."
        case let .unsafePath(path):
            "The ZIP archive contains an unsafe path: \(path)."
        }
    }
}
