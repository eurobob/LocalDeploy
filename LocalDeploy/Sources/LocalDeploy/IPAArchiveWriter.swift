import Foundation

struct IPAArchiveWriter {
    func writeIPA(appBundleURL: URL, to ipaURL: URL) throws {
        let fileManager = FileManager.default
        let payloadPrefix = "Payload/\(appBundleURL.lastPathComponent)"
        let entries = try collectEntries(
            appBundleURL: appBundleURL,
            payloadPrefix: payloadPrefix
        )

        try? fileManager.removeItem(at: ipaURL)
        fileManager.createFile(atPath: ipaURL.path, contents: nil)

        let handle = try FileHandle(forWritingTo: ipaURL)
        defer {
            try? handle.close()
        }

        var centralDirectory = Data()
        for entry in entries {
            let localHeaderOffset = try handle.offset()
            try writeLocalHeader(for: entry, to: handle)
            try handle.write(contentsOf: entry.data)
            appendCentralDirectoryHeader(
                for: entry,
                localHeaderOffset: localHeaderOffset,
                to: &centralDirectory
            )
        }

        let centralDirectoryOffset = try handle.offset()
        try handle.write(contentsOf: centralDirectory)
        try writeEndOfCentralDirectory(
            entryCount: entries.count,
            centralDirectorySize: UInt32(centralDirectory.count),
            centralDirectoryOffset: UInt32(centralDirectoryOffset),
            to: handle
        )
    }

    private func collectEntries(appBundleURL: URL, payloadPrefix: String) throws -> [IPAArchiveEntry] {
        var entries: [IPAArchiveEntry] = [
            IPAArchiveEntry(path: "Payload/", data: Data(), isDirectory: true),
            IPAArchiveEntry(path: payloadPrefix + "/", data: Data(), isDirectory: true)
        ]

        guard let enumerator = FileManager.default.enumerator(
            at: appBundleURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return entries
        }

        for case let url as URL in enumerator {
            let resourceValues = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
            let relativePath = relativePath(from: appBundleURL, to: url)
            let zipPath = payloadPrefix + "/" + relativePath + (resourceValues.isDirectory == true ? "/" : "")

            if resourceValues.isDirectory == true {
                entries.append(IPAArchiveEntry(path: zipPath, data: Data(), isDirectory: true))
            } else if resourceValues.isRegularFile == true {
                entries.append(IPAArchiveEntry(path: zipPath, data: try Data(contentsOf: url), isDirectory: false))
            }
        }

        return entries
    }

    private func writeLocalHeader(for entry: IPAArchiveEntry, to handle: FileHandle) throws {
        var data = Data()
        appendUInt32(0x04034b50, to: &data)
        appendUInt16(20, to: &data)
        appendUInt16(0, to: &data)
        appendUInt16(0, to: &data)
        appendUInt16(0, to: &data)
        appendUInt16(0, to: &data)
        appendUInt32(entry.crc32, to: &data)
        appendUInt32(UInt32(entry.data.count), to: &data)
        appendUInt32(UInt32(entry.data.count), to: &data)
        appendUInt16(UInt16(entry.pathData.count), to: &data)
        appendUInt16(0, to: &data)
        data.append(entry.pathData)
        try handle.write(contentsOf: data)
    }

    private func appendCentralDirectoryHeader(
        for entry: IPAArchiveEntry,
        localHeaderOffset: UInt64,
        to data: inout Data
    ) {
        appendUInt32(0x02014b50, to: &data)
        appendUInt16(20, to: &data)
        appendUInt16(20, to: &data)
        appendUInt16(0, to: &data)
        appendUInt16(0, to: &data)
        appendUInt16(0, to: &data)
        appendUInt16(0, to: &data)
        appendUInt32(entry.crc32, to: &data)
        appendUInt32(UInt32(entry.data.count), to: &data)
        appendUInt32(UInt32(entry.data.count), to: &data)
        appendUInt16(UInt16(entry.pathData.count), to: &data)
        appendUInt16(0, to: &data)
        appendUInt16(0, to: &data)
        appendUInt16(0, to: &data)
        appendUInt16(0, to: &data)
        appendUInt32(entry.isDirectory ? 0x10 : 0, to: &data)
        appendUInt32(UInt32(localHeaderOffset), to: &data)
        data.append(entry.pathData)
    }

    private func writeEndOfCentralDirectory(
        entryCount: Int,
        centralDirectorySize: UInt32,
        centralDirectoryOffset: UInt32,
        to handle: FileHandle
    ) throws {
        var data = Data()
        appendUInt32(0x06054b50, to: &data)
        appendUInt16(0, to: &data)
        appendUInt16(0, to: &data)
        appendUInt16(UInt16(entryCount), to: &data)
        appendUInt16(UInt16(entryCount), to: &data)
        appendUInt32(centralDirectorySize, to: &data)
        appendUInt32(centralDirectoryOffset, to: &data)
        appendUInt16(0, to: &data)
        try handle.write(contentsOf: data)
    }

    private func relativePath(from rootURL: URL, to url: URL) -> String {
        let rootPath = rootURL.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        if path.hasPrefix(rootPath + "/") {
            return String(path.dropFirst(rootPath.count + 1))
        }
        return url.lastPathComponent
    }

    private func appendUInt16(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(value & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
    }

    private func appendUInt32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
        data.append(UInt8((value >> 16) & 0xff))
        data.append(UInt8((value >> 24) & 0xff))
    }
}

private struct IPAArchiveEntry {
    var path: String
    var data: Data
    var isDirectory: Bool

    var pathData: Data {
        Data(path.utf8)
    }

    var crc32: UInt32 {
        isDirectory ? 0 : CRC32.checksum(data)
    }
}

private enum CRC32 {
    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xffffffff
        for byte in data {
            var value = (crc ^ UInt32(byte)) & 0xff
            for _ in 0..<8 {
                if value & 1 == 1 {
                    value = (value >> 1) ^ 0xedb88320
                } else {
                    value >>= 1
                }
            }
            crc = (crc >> 8) ^ value
        }
        return crc ^ 0xffffffff
    }
}
