import Foundation
import LocalDeployCore

struct BuildPlanCommand {
    var projectPath: String?
    var targetName: String?
    var configuration = "Debug"

    init(arguments: [String]) throws {
        var index = 1

        while index < arguments.count {
            let argument = arguments[index]

            switch argument {
            case "--target":
                index += 1
                guard index < arguments.count else { throw CommandError.missingValue("--target") }
                targetName = arguments[index]
            case "--configuration":
                index += 1
                guard index < arguments.count else { throw CommandError.missingValue("--configuration") }
                configuration = arguments[index]
            case "--help", "-h":
                throw CommandError.help
            default:
                if projectPath == nil {
                    projectPath = argument
                } else {
                    throw CommandError.unexpectedArgument(argument)
                }
            }

            index += 1
        }
    }

    func run() throws {
        guard let projectPath else {
            throw CommandError.help
        }

        let projectURL = URL(fileURLWithPath: projectPath)
        let project = try XcodeProjectParser().parseProject(at: projectURL, configuration: configuration)

        let target: XcodeAppTarget
        if let targetName {
            guard let selected = project.targets.first(where: { $0.name == targetName }) else {
                throw CommandError.targetNotFound(targetName)
            }
            target = selected
        } else {
            guard let first = project.targets.first else {
                throw CommandError.noAppTargets
            }
            target = first
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(target)
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data("\n".utf8))
    }
}

enum CommandError: Error, LocalizedError {
    case help
    case missingValue(String)
    case unexpectedArgument(String)
    case noAppTargets
    case targetNotFound(String)

    var errorDescription: String? {
        switch self {
        case .help:
            """
            usage: localdeploy-build-plan <path/to/App.xcodeproj> [--target TargetName] [--configuration Debug]
            """
        case let .missingValue(option):
            "Missing value for \(option)."
        case let .unexpectedArgument(argument):
            "Unexpected argument: \(argument)."
        case .noAppTargets:
            "No app targets found in project."
        case let .targetNotFound(target):
            "Target not found: \(target)."
        }
    }
}

do {
    try BuildPlanCommand(arguments: CommandLine.arguments).run()
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    if case CommandError.help = error {
        exit(64)
    }
    exit(1)
}
