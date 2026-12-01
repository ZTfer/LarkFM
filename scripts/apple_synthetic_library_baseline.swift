#!/usr/bin/env swift
import Foundation

let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent()
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
process.currentDirectoryURL = repository
process.arguments = [
    "swift", "test",
    "--package-path", "apps/apple/Packages/LarkFMInfrastructure",
    "--filter", "syntheticLibrarySmallBaselineRuns",
]
do {
    try process.run()
    process.waitUntilExit()
    exit(process.terminationStatus)
} catch {
    FileHandle.standardError.write(Data("Could not run baseline: \(error.localizedDescription)\n".utf8))
    exit(1)
}
