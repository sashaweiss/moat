import Foundation

/// The host directories moat reads configuration from and stores state in.
public struct HostEnvironment: Sendable {
    public var homeDirectory: URL

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.homeDirectory = homeDirectory
    }

    /// The host's `~/.claude`.
    public var claudeDirectory: URL {
        homeDirectory.appendingPathComponent(".claude")
    }

    /// `~/.config/moat`, where moat stores its settings and session state.
    public var moatDirectory: URL {
        homeDirectory.appendingPathComponent(".config/moat")
    }

    /// `~/.moat`, where earlier versions of moat stored their settings and session state.
    public var legacyMoatDirectory: URL {
        homeDirectory.appendingPathComponent(".moat")
    }

    /// `~/.config/moat/settings.json`, which holds defaults for `SessionOptions`.
    public var settingsFile: URL {
        moatDirectory.appendingPathComponent("settings.json")
    }

    var sessionsDirectory: URL {
        moatDirectory.appendingPathComponent("sessions")
    }

    /// The metadata for the session whose workspace has `workspaceHash`.
    func metadataFile(workspaceHash: String) -> URL {
        sessionsDirectory.appendingPathComponent(
            "\(workspaceHash).metadata.json",
        )
    }

    // Because a Mac host can't easily share auth credentials with Claude in a
    // VM because of how it uses the keychain (see:
    // https://github.com/anthropics/claude-code/issues/1414), we'll store the
    // in-VM auth credentials in ~/.config/moat so we can share them across moat
    // sessions.
    var credentialsFile: URL {
        moatDirectory.appendingPathComponent("credentials.json")
    }

    /// `~/.config/moat/mcp.json`, MCP servers (in `--mcp-config` format) for every session.
    public var mcpConfigFile: URL {
        moatDirectory.appendingPathComponent("mcp.json")
    }

    // MARK: - ~/.moat -> ~/.config/moat migration

    /// Whether `legacyMoatDirectory` needs migrating to `moatDirectory`.
    public enum MoatDirMigrationStatus: Sendable {
        /// There's no `legacyMoatDirectory`.
        case notNeeded
        /// There's a `legacyMoatDirectory`, and no `moatDirectory`.
        case needed
        /// Both `legacyMoatDirectory` and `moatDirectory` exist.
        case conflict
    }

    public var moatDirMigrationStatus: MoatDirMigrationStatus {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: legacyMoatDirectory.path) else {
            return .notNeeded
        }
        guard fileManager.fileExists(atPath: moatDirectory.path) else {
            return .needed
        }
        return .conflict
    }

    /// Moves `legacyMoatDirectory` to `moatDirectory`. Fails if `moatDirectory` exists.
    public func migrateMoatDir() throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: moatDirectory.deletingLastPathComponent(),
            withIntermediateDirectories: true,
        )
        try fileManager.moveItem(at: legacyMoatDirectory, to: moatDirectory)
    }
}
