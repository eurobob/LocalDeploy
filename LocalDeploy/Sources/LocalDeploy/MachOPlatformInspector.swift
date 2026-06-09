import Foundation

struct MachOPlatformInspector {
    func inspectExecutable(at url: URL) throws -> MachOPlatformSummary {
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        let bytes = [UInt8](data)
        guard bytes.count >= 4 else {
            throw MachOInspectionError.fileTooSmall
        }

        if readUInt32BE(bytes, at: 0) == 0xcafebabe {
            return try inspectFat32(bytes)
        }

        if readUInt32BE(bytes, at: 0) == 0xcafebabf {
            return try inspectFat64(bytes)
        }

        if readUInt32LE(bytes, at: 0) == 0xfeedfacf {
            return try inspectMachO64(bytes, sliceOffset: 0, architecture: "single")
        }

        throw MachOInspectionError.unsupportedMagic
    }

    private func inspectFat32(_ bytes: [UInt8]) throws -> MachOPlatformSummary {
        guard bytes.count >= 8 else {
            throw MachOInspectionError.fileTooSmall
        }

        let sliceCount = Int(readUInt32BE(bytes, at: 4))
        let tableOffset = 8
        let entrySize = 20
        var fallback: FatSlice?

        for index in 0..<sliceCount {
            let offset = tableOffset + index * entrySize
            guard offset + entrySize <= bytes.count else {
                throw MachOInspectionError.invalidFatHeader
            }

            let slice = FatSlice(
                cpuType: readUInt32BE(bytes, at: offset),
                offset: UInt64(readUInt32BE(bytes, at: offset + 8)),
                size: UInt64(readUInt32BE(bytes, at: offset + 12))
            )
            fallback = fallback ?? slice

            if slice.cpuType == MachOCPUType.arm64.rawValue {
                return try inspectMachOSlice(bytes, slice: slice, architecture: "arm64")
            }
        }

        guard let fallback else {
            throw MachOInspectionError.noLoadableSlice
        }
        return try inspectMachOSlice(bytes, slice: fallback, architecture: fallback.architectureName)
    }

    private func inspectFat64(_ bytes: [UInt8]) throws -> MachOPlatformSummary {
        guard bytes.count >= 8 else {
            throw MachOInspectionError.fileTooSmall
        }

        let sliceCount = Int(readUInt32BE(bytes, at: 4))
        let tableOffset = 8
        let entrySize = 32
        var fallback: FatSlice?

        for index in 0..<sliceCount {
            let offset = tableOffset + index * entrySize
            guard offset + entrySize <= bytes.count else {
                throw MachOInspectionError.invalidFatHeader
            }

            let slice = FatSlice(
                cpuType: readUInt32BE(bytes, at: offset),
                offset: readUInt64BE(bytes, at: offset + 8),
                size: readUInt64BE(bytes, at: offset + 16)
            )
            fallback = fallback ?? slice

            if slice.cpuType == MachOCPUType.arm64.rawValue {
                return try inspectMachOSlice(bytes, slice: slice, architecture: "arm64")
            }
        }

        guard let fallback else {
            throw MachOInspectionError.noLoadableSlice
        }
        return try inspectMachOSlice(bytes, slice: fallback, architecture: fallback.architectureName)
    }

    private func inspectMachOSlice(
        _ bytes: [UInt8],
        slice: FatSlice,
        architecture: String
    ) throws -> MachOPlatformSummary {
        guard slice.offset <= UInt64(Int.max), slice.size <= UInt64(Int.max) else {
            throw MachOInspectionError.invalidSlice
        }

        let offset = Int(slice.offset)
        let end = offset + Int(slice.size)
        guard offset >= 0, end <= bytes.count, offset < end else {
            throw MachOInspectionError.invalidSlice
        }

        return try inspectMachO64(bytes, sliceOffset: offset, architecture: architecture)
    }

    private func inspectMachO64(
        _ bytes: [UInt8],
        sliceOffset: Int,
        architecture: String
    ) throws -> MachOPlatformSummary {
        guard sliceOffset + 32 <= bytes.count else {
            throw MachOInspectionError.fileTooSmall
        }

        guard readUInt32LE(bytes, at: sliceOffset) == 0xfeedfacf else {
            throw MachOInspectionError.unsupportedSliceMagic
        }

        let cpuType = readUInt32LE(bytes, at: sliceOffset + 4)
        let commandCount = Int(readUInt32LE(bytes, at: sliceOffset + 16))
        var commandOffset = sliceOffset + 32

        for _ in 0..<commandCount {
            guard commandOffset + 8 <= bytes.count else {
                throw MachOInspectionError.invalidLoadCommand
            }

            let command = readUInt32LE(bytes, at: commandOffset)
            let commandSize = Int(readUInt32LE(bytes, at: commandOffset + 4))
            guard commandSize >= 8, commandOffset + commandSize <= bytes.count else {
                throw MachOInspectionError.invalidLoadCommand
            }

            if command == 0x32 {
                guard commandOffset + 24 <= bytes.count else {
                    throw MachOInspectionError.invalidBuildVersion
                }

                let platform = readUInt32LE(bytes, at: commandOffset + 8)
                let minimumOS = readVersion(bytes, at: commandOffset + 12)
                let sdk = readVersion(bytes, at: commandOffset + 16)

                return MachOPlatformSummary(
                    architecture: architecture == "single"
                        ? MachOCPUType(rawValue: cpuType)?.name ?? "unknown"
                        : architecture,
                    platformRawValue: platform,
                    platformName: MachOPlatform(rawValue: platform)?.name ?? "unknown(\(platform))",
                    minimumOS: minimumOS,
                    sdk: sdk,
                    canLoadInCurrentProcess: canLoadInCurrentProcess(platform)
                )
            }

            commandOffset += commandSize
        }

        throw MachOInspectionError.missingBuildVersion
    }

    private func canLoadInCurrentProcess(_ platform: UInt32) -> Bool {
        #if targetEnvironment(simulator)
        platform == MachOPlatform.visionOSSimulator.rawValue
        #else
        platform == MachOPlatform.visionOS.rawValue
        #endif
    }

    private func readVersion(_ bytes: [UInt8], at offset: Int) -> String {
        let value = readUInt32LE(bytes, at: offset)
        let major = (value >> 16) & 0xffff
        let minor = (value >> 8) & 0xff
        let patch = value & 0xff
        return "\(major).\(minor).\(patch)"
    }

    private func readUInt32LE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private func readUInt32BE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }

    private func readUInt64BE(_ bytes: [UInt8], at offset: Int) -> UInt64 {
        (UInt64(bytes[offset]) << 56)
            | (UInt64(bytes[offset + 1]) << 48)
            | (UInt64(bytes[offset + 2]) << 40)
            | (UInt64(bytes[offset + 3]) << 32)
            | (UInt64(bytes[offset + 4]) << 24)
            | (UInt64(bytes[offset + 5]) << 16)
            | (UInt64(bytes[offset + 6]) << 8)
            | UInt64(bytes[offset + 7])
    }
}

struct MachOPlatformSummary: Equatable {
    var architecture: String
    var platformRawValue: UInt32
    var platformName: String
    var minimumOS: String
    var sdk: String
    var canLoadInCurrentProcess: Bool
}

private struct FatSlice {
    var cpuType: UInt32
    var offset: UInt64
    var size: UInt64

    var architectureName: String {
        MachOCPUType(rawValue: cpuType)?.name ?? "unknown"
    }
}

private enum MachOCPUType: UInt32 {
    case x86_64 = 0x01000007
    case arm64 = 0x0100000c

    var name: String {
        switch self {
        case .x86_64:
            "x86_64"
        case .arm64:
            "arm64"
        }
    }
}

private enum MachOPlatform: UInt32 {
    case macOS = 1
    case iOS = 2
    case tvOS = 3
    case watchOS = 4
    case bridgeOS = 5
    case macCatalyst = 6
    case iOSSimulator = 7
    case tvOSSimulator = 8
    case watchOSSimulator = 9
    case driverKit = 10
    case visionOS = 11
    case visionOSSimulator = 12

    var name: String {
        switch self {
        case .macOS:
            "MACOS"
        case .iOS:
            "IOS"
        case .tvOS:
            "TVOS"
        case .watchOS:
            "WATCHOS"
        case .bridgeOS:
            "BRIDGEOS"
        case .macCatalyst:
            "MACCATALYST"
        case .iOSSimulator:
            "IOSSIMULATOR"
        case .tvOSSimulator:
            "TVOSSIMULATOR"
        case .watchOSSimulator:
            "WATCHOSSIMULATOR"
        case .driverKit:
            "DRIVERKIT"
        case .visionOS:
            "XROS"
        case .visionOSSimulator:
            "XROS_SIMULATOR"
        }
    }
}

enum MachOInspectionError: LocalizedError {
    case fileTooSmall
    case unsupportedMagic
    case unsupportedSliceMagic
    case invalidFatHeader
    case invalidSlice
    case invalidLoadCommand
    case invalidBuildVersion
    case missingBuildVersion
    case noLoadableSlice

    var errorDescription: String? {
        switch self {
        case .fileTooSmall:
            "The runtime binary is too small to be a Mach-O file."
        case .unsupportedMagic:
            "The runtime binary is not a supported Mach-O file."
        case .unsupportedSliceMagic:
            "The runtime binary does not contain a supported Mach-O slice."
        case .invalidFatHeader:
            "The runtime binary has an invalid universal-binary header."
        case .invalidSlice:
            "The runtime binary has an invalid architecture slice."
        case .invalidLoadCommand:
            "The runtime binary has an invalid Mach-O load command."
        case .invalidBuildVersion:
            "The runtime binary has an invalid LC_BUILD_VERSION command."
        case .missingBuildVersion:
            "The runtime binary does not declare a build platform."
        case .noLoadableSlice:
            "The runtime binary does not contain a loadable architecture slice."
        }
    }
}
