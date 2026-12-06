import Foundation

/// The host directories moat reads configuration from and stores state in.
public struct HostEnvironment: Sendable {
    public var homeDirectory: URL

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.homeDirectory = homeDirectory
    }

    /// The host's config directory for `agent`, like `~/.claude`.
    public func configDirectory(agent: Agent) -> URL {
        homeDirectory.appendingPathComponent(agent.configPath)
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

    /// `~/.config/moat/state-version`, which holds the last `Migration` moat's state has had.
    var stateVersionFile: URL {
        moatDirectory.appendingPathComponent("state-version")
    }

    /// Where moat stores state for `agent` that's shared by every session.
    func agentDirectory(agent: Agent) -> URL {
        moatDirectory.appendingPathComponent("agents/\(agent.rawValue)")
    }

    var sessionsDirectory: URL {
        moatDirectory.appendingPathComponent("sessions")
    }

    /// Where moat stores everything for the session whose workspace has
    /// `workspaceHash`.
    func sessionDirectory(workspaceHash: String) -> URL {
        sessionsDirectory.appendingPathComponent(workspaceHash)
    }

    /// The metadata for the session whose workspace has `workspaceHash`.
    func metadataFile(workspaceHash: String) -> URL {
        sessionDirectory(workspaceHash: workspaceHash)
            .appendingPathComponent("metadata.json")
    }

    /// Where moat stores `agent`'s state for the session whose workspace has
    /// `workspaceHash`.
    func sessionAgentDirectory(workspaceHash: String, agent: Agent) -> URL {
        sessionDirectory(workspaceHash: workspaceHash)
            .appendingPathComponent(agent.rawValue)
    }

    // Because a Mac host can't easily share auth credentials with Claude in a
    // VM because of how it uses the keychain (see:
    // https://github.com/anthropics/claude-code/issues/1414), we'll store the
    // in-VM auth credentials in ~/.config/moat so we can share them across moat
    // sessions.
    var claudeCredentialsFile: URL {
        agentDirectory(agent: .claude).appendingPathComponent("credentials.json")
    }
}
