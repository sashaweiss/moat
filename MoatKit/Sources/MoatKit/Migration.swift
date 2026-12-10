import Foundation

/// A change to how moat stores its state on the host, made by a later version
/// of moat. Each is numbered by its order; clients run every one that's
/// needed, in order, before touching moat's state. See `Migrator`.
public enum Migration: Int, CaseIterable, Sendable {
    /// Moves `~/.moat` to `~/.config/moat`.
    case moatDirectory = 1
    /// Gives each session a directory, with a subdirectory per agent; moves
    /// Claude's shared credentials under `~/.config/moat/agents`; and renames
    /// the `copyHostClaudeConfigs` setting to `copyHostAgentConfigs`.
    case agentState = 2
    /// Moves the Claude-specific `permissionMode` and `model` settings under
    /// `claude`.
    case claudeSettings = 3

    /// The latest migration, which new state starts at.
    static var latest: Migration {
        allCases.last!
    }

    /// What the migration does, as shown to the user.
    public func summary(environment: HostEnvironment) -> String {
        switch self {
        case .moatDirectory:
            """
            moat's state directory has changed. Move \
            \(environment.legacyMoatDirectory.path) to \
            \(environment.moatDirectory.path)?
            """
        case .agentState:
            """
            moat now stores session state per agent. Reorganize \
            \(environment.moatDirectory.path)? Stop any running moat sessions \
            first.
            """
        case .claudeSettings:
            """
            moat now keeps Claude-specific settings under "claude". Update \
            \(environment.settingsFile.path)?
            """
        }
    }
}

// MARK: -

/// Runs the `Migration`s that moat's state needs. Its version (the last
/// migration it's had) is recorded in `~/.config/moat/state-version`.
public struct Migrator: Sendable {
    public var environment: HostEnvironment

    public init(environment: HostEnvironment) {
        self.environment = environment
    }

    /// Returns the next migration moat's state needs, or nil if it's up to
    /// date. If there's no state yet, records it as up to date. Throws if the
    /// state can't be migrated automatically.
    public func nextMigration() throws -> Migration? {
        let fileManager = FileManager.default
        let hasMoatDirectory = fileManager.fileExists(atPath: environment.moatDirectory.path)
        if fileManager.fileExists(atPath: environment.legacyMoatDirectory.path) {
            if hasMoatDirectory {
                throw MoatError.moatDirectoryConflict(
                    legacy: environment.legacyMoatDirectory.path,
                    current: environment.moatDirectory.path,
                )
            }
            return .moatDirectory
        }

        // The last migration the state has had. State from before versions
        // were recorded has had only the first, since it's in `moatDirectory`.
        let lastVersion: Int
        if Filesystem.isFile(environment.stateVersionFile) {
            let contents = try String(contentsOf: environment.stateVersionFile, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let recorded = Int(contents) else {
                throw MoatError.invalidStateVersionFile(environment.stateVersionFile.path)
            }
            lastVersion = recorded
        } else if hasMoatDirectory {
            lastVersion = Migration.moatDirectory.rawValue
        } else {
            try record(version: Migration.latest)
            return nil
        }
        return Migration(rawValue: lastVersion + 1)
    }

    /// Runs `migration`, which must be the next one needed, and records it.
    public func run(_ migration: Migration) throws {
        switch migration {
        case .moatDirectory:
            try migrateMoatDirectory()
        case .agentState:
            try migrateAgentState()
        case .claudeSettings:
            try migrateClaudeSettings()
        }
        try record(version: migration)
    }

    private func record(version migration: Migration) throws {
        try FileManager.default.createDirectory(
            at: environment.moatDirectory,
            withIntermediateDirectories: true,
        )
        try "\(migration.rawValue)\n".write(
            to: environment.stateVersionFile,
            atomically: true,
            encoding: .utf8,
        )
    }

    // MARK: - moatDirectory

    private func migrateMoatDirectory() throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: environment.moatDirectory.deletingLastPathComponent(),
            withIntermediateDirectories: true,
        )
        try fileManager.moveItem(at: environment.legacyMoatDirectory, to: environment.moatDirectory)
    }

    // MARK: - agentState

    private func migrateAgentState() throws {
        let fileManager = FileManager.default

        try editSessionDefaults { sessionDefaults in
            guard let value = sessionDefaults.removeValue(forKey: "copyHostClaudeConfigs") else {
                return false
            }
            sessionDefaults["copyHostAgentConfigs"] = value
            return true
        }

        let credentialsFile = environment.moatDirectory.appendingPathComponent("credentials.json")
        if fileManager.fileExists(atPath: credentialsFile.path) {
            try fileManager.createDirectory(
                at: environment.agentDirectory(agent: .claude),
                withIntermediateDirectories: true,
            )
            try fileManager.moveItem(at: credentialsFile, to: environment.claudeCredentialsFile)
        }

        // Sessions' files were all named for their workspace's hash: a
        // directory mounted at ~/.claude, and "<hash>.<kind>" files.
        let sessionsDirectory = environment.sessionsDirectory
        guard Filesystem.isDirectory(sessionsDirectory) else {
            return
        }
        let hashes = Set(
            try fileManager.contentsOfDirectory(atPath: sessionsDirectory.path)
                .map { name in
                    String(name.prefix { $0 != "." })
                }
                .filter { hash in
                    hash.count == 16 && hash.allSatisfy(\.isHexDigit)
                },
        )
        for hash in hashes.sorted() {
            try migrateSession(hash: hash)
        }
    }

    /// Gathers the session's legacy files into its new directory. They had no
    /// directory of their own: `sessions/<hash>/` held only the contents of
    /// ~/.claude, and the rest were `sessions/<hash>.<kind>` siblings.
    private func migrateSession(hash: String) throws {
        let fileManager = FileManager.default
        let sessionsDirectory = environment.sessionsDirectory
        func legacyFile(_ suffix: String) -> URL {
            sessionsDirectory.appendingPathComponent("\(hash)\(suffix)")
        }
        func moveIfExists(_ source: URL, to destination: URL) throws {
            if fileManager.fileExists(atPath: source.path) {
                try fileManager.moveItem(at: source, to: destination)
            }
        }

        let sessionDirectory = environment.sessionDirectory(workspaceHash: hash)
        let configDirectory = legacyFile(".config")
        try moveIfExists(sessionDirectory, to: configDirectory)

        let claudeDirectory = environment.sessionAgentDirectory(
            workspaceHash: hash,
            agent: .claude,
        )
        try fileManager.createDirectory(at: claudeDirectory, withIntermediateDirectories: true)
        try moveIfExists(configDirectory, to: claudeDirectory.appendingPathComponent("config"))
        try moveIfExists(
            legacyFile(".claude.json"),
            to: claudeDirectory.appendingPathComponent("claude.json"),
        )
        try moveIfExists(
            legacyFile(".CLAUDE.md"),
            to: claudeDirectory.appendingPathComponent("CLAUDE.md"),
        )

        // Even earlier versions recorded only the workspace path, in a
        // .pointer file.
        let metadataFile = environment.metadataFile(workspaceHash: hash)
        try moveIfExists(legacyFile(".metadata.json"), to: metadataFile)
        let pointerFile = legacyFile(".pointer")
        if Filesystem.isFile(pointerFile) {
            if !Filesystem.isFile(metadataFile) {
                let path = try String(contentsOf: pointerFile, encoding: .utf8)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let workspace = Workspace(folder: URL(fileURLWithPath: path))
                try SessionMetadata(workspace: workspace, name: workspace.name)
                    .write(file: metadataFile)
            }
            try fileManager.removeItem(at: pointerFile)
        }
    }

    // MARK: - claudeSettings

    private func migrateClaudeSettings() throws {
        try editSessionDefaults { sessionDefaults in
            var claude: [String: JSONValue] = [:]
            for key in ["model", "permissionMode"] {
                claude[key] = sessionDefaults.removeValue(forKey: key)
            }
            guard !claude.isEmpty else {
                return false
            }
            sessionDefaults["claude"] = .object(claude)
            return true
        }
    }

    // MARK: - Settings

    /// Applies `edit` to the `sessionDefaults` in `settings.json`, if it has
    /// any, and saves the result if `edit` returns true.
    private func editSessionDefaults(_ edit: (inout [String: JSONValue]) -> Bool) throws {
        let file = Filesystem.resolveSymlinks(environment.settingsFile)
        guard Filesystem.isFile(file) else {
            return
        }
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        let settings: JSONValue
        do {
            settings = try decoder.decode(JSONValue.self, from: Data(contentsOf: file))
        } catch {
            throw MoatError.invalidSettingsFile(file.path, reason: String(describing: error))
        }
        guard
            case .object(var topLevel) = settings,
            case .object(var sessionDefaults) = topLevel["sessionDefaults"],
            edit(&sessionDefaults)
        else {
            return
        }
        topLevel["sessionDefaults"] = .object(sessionDefaults)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(JSONValue.object(topLevel)).write(to: file, options: .atomic)
    }
}

// MARK: -

/// Any JSON value, for editing JSON without knowing its schema.
private enum JSONValue: Codable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}
