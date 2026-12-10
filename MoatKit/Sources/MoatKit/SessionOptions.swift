import Foundation

/// Options for a moat session, as given by the user (e.g., as the
/// `sessionDefaults` in `~/.config/moat/settings.json`). Paths are unvalidated.
public struct SessionOptions: Equatable, Codable, Sendable {
    /// The agent to run in the VM.
    public var agent: Agent = .claude
    /// Settings for when `agent` is Claude.
    public var claude = ClaudeSettings()
    /// Number of CPUs for the VM.
    public var cpus: Int = 2
    /// Memory for the VM.
    public var memory: String = "4G"
    /// Image to run in the VM.
    public var image: String = "moat:base"
    /// File of KEY=VALUE secrets to inject as environment variables.
    public var envFile: String?
    /// Skill directories to mount into the VM, in addition to those in the
    /// agent's host config directory, like `~/.claude/skills`.
    public var addSkills: [String] = []
    /// Directories to mount into the VM and add to the agent, in addition to
    /// the session's workspace.
    public var addWorkspaces: [String] = []
    /// Whether to copy the host's configs for the agent into sessions on
    /// start.
    public var copyHostAgentConfigs: Bool = true

    public init() {}

    /// Decodes options, using the defaults for any that are missing.
    public init(from decoder: any Decoder) throws {
        self.init()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        agent = try container
            .decodeIfPresent(Agent.self, forKey: .agent)
            ?? agent
        claude = try container
            .decodeIfPresent(ClaudeSettings.self, forKey: .claude)
            ?? claude
        cpus = try container
            .decodeIfPresent(Int.self, forKey: .cpus)
            ?? cpus
        memory = try container
            .decodeIfPresent(String.self, forKey: .memory)
            ?? memory
        image = try container
            .decodeIfPresent(String.self, forKey: .image)
            ?? image
        envFile = try container
            .decodeIfPresent(String.self, forKey: .envFile)
        addSkills = try container
            .decodeIfPresent([String].self, forKey: .addSkills)
            ?? addSkills
        addWorkspaces = try container
            .decodeIfPresent([String].self, forKey: .addWorkspaces)
            ?? addWorkspaces
        copyHostAgentConfigs = try container
            .decodeIfPresent(Bool.self, forKey: .copyHostAgentConfigs)
            ?? copyHostAgentConfigs
    }

    // MARK: -

    /// Checks the host for problems with these options that don't prevent a session from
    /// starting.
    public func checkWarnings() -> [String] {
        var warnings: [String] = []
        if
            let envFile,
            !FileManager.default.fileExists(atPath: NSString(string: envFile).expandingTildeInPath)
        {
            warnings.append("env file not found, ignoring: \(envFile)")
        }
        return warnings
    }
}

// MARK: -

/// Claude-specific options, under `claude` in `SessionOptions`. Missing keys
/// get defaults.
public struct ClaudeSettings: Equatable, Codable, Sendable {
    /// Claude Code permission mode.
    public var permissionMode: String = "auto"
    /// Claude model for the session.
    public var model: String = "opus"

    public init() {}

    public init(from decoder: any Decoder) throws {
        self.init()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        permissionMode = try container
            .decodeIfPresent(String.self, forKey: .permissionMode)
            ?? permissionMode
        model = try container
            .decodeIfPresent(String.self, forKey: .model)
            ?? model
    }
}
