import Foundation

/// A coding agent that moat runs in a session's VM.
public enum Agent: String, Codable, CaseIterable, Sendable {
    case claude

    /// The agent's name, as shown to the user.
    public var displayName: String {
        switch self {
        case .claude: "Claude"
        }
    }

    /// The agent's config directory, relative to the home directory, on both
    /// the host and in the VM.
    public var configPath: String {
        switch self {
        case .claude: ".claude"
        }
    }

    /// The command that runs the agent in the VM.
    var executable: String {
        switch self {
        case .claude: "claude"
        }
    }
}
