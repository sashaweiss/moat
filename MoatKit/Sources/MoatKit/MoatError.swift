import Foundation
import Subprocess

public enum MoatError: Error, Equatable, CustomStringConvertible, LocalizedError {
    case notADirectory(String)
    case notAFile(String)
    case duplicateSkill(String)
    case invalidSettingsFile(String, reason: String)
    case invalidMetadataFile(String)
    case invalidStateVersionFile(String)
    case moatDirectoryConflict(legacy: String, current: String)
    case sessionAlreadyRunning(Workspace)
    case sessionRunningElsewhere(Workspace)
    case sessionRunning(Workspace)
    case commandFailed([String], status: TerminationStatus)

    public var description: String {
        switch self {
        case .notADirectory(let path):
            "not a directory: \(path)"
        case .notAFile(let path):
            "not a file: \(path)"
        case .duplicateSkill(let name):
            "duplicate skill: \(name)"
        case .invalidSettingsFile(let path, let reason):
            "invalid settings file \(path): \(reason)"
        case .invalidMetadataFile(let path):
            "invalid session metadata file: \(path)"
        case .invalidStateVersionFile(let path):
            "invalid state version file: \(path)"
        case .moatDirectoryConflict(let legacy, let current):
            "both \(legacy) and \(current) exist; merge them into \(current), then retry"
        case .sessionRunning(let workspace):
            "the session for \(workspace) is running"
        case .sessionRunningElsewhere(let workspace):
            "a session for \(workspace) is already running elsewhere"
        case .sessionAlreadyRunning(let workspace):
            "a session is already running for \(workspace)"
        case .commandFailed(let argv, let status):
            "`\(argv.joined(separator: " "))` failed: \(status)"
        }
    }

    public var errorDescription: String? { description }
}
