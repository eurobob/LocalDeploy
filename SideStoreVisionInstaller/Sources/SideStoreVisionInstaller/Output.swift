//
//  Output.swift
//  SideStoreVisionInstaller
//

import Foundation

enum Output {
    static let isTTY: Bool = isatty(fileno(stdout)) != 0

    static func step(_ text: String) {
        write("\u{001B}[36m●\u{001B}[0m \(text)")
    }

    static func success(_ text: String) {
        write("\u{001B}[32m✔\u{001B}[0m \(text)")
    }

    static func warn(_ text: String) {
        write("\u{001B}[33m!\u{001B}[0m \(text)")
    }

    static func error(_ text: String) {
        write("\u{001B}[31m✘\u{001B}[0m \(text)", to: .stderr)
    }

    static func info(_ text: String) {
        write("  \(text)")
    }

    static func plain(_ text: String) {
        write(text)
    }

    private enum Stream { case stdout; case stderr }

    private static func write(_ text: String, to stream: Stream = .stdout) {
        let line = isTTY ? text : strip(text)
        switch stream {
        case .stdout: print(line)
        case .stderr: FileHandle.standardError.write(Data((line + "\n").utf8))
        }
    }

    private static func strip(_ text: String) -> String {
        // Drop ANSI color escapes when piping to a non-tty (logs, CI, etc.).
        var out = ""
        var iterator = text.unicodeScalars.makeIterator()
        while let scalar = iterator.next() {
            if scalar.value == 0x1B { // ESC
                while let next = iterator.next(), next != "m" { _ = next }
                continue
            }
            out.unicodeScalars.append(scalar)
        }
        return out
    }
}
