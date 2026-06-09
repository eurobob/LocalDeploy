import Foundation

let arguments = CommandLine.arguments.dropFirst().joined(separator: " ")
print("CompilerHelperProbe launched")
print("arguments=\(arguments)")
print("cwd=\(FileManager.default.currentDirectoryPath)")
