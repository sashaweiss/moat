import Foundation

/// Prepares a description of the VM a moat session will run in.
public struct GuestVM: Sendable {
    public var environment: HostEnvironment

    static let user = "robot"
    static let vmHomeDirectory = "/home/robot"

    /// Where an image may put files to seed into the VM's home directory.
    static let vmBootstrapDirectory = "/etc/moat/bootstrap"

    /// The VM's command: bootstraps the home directory, then runs the
    /// script's arguments, which start with the agent's executable.
    static let launchScript = """
    # Seed the image's bootstrap files, without overwriting existing ones.
    if [ -d \(vmBootstrapDirectory) ]; then
        cp -rn \(vmBootstrapDirectory)/. \(vmHomeDirectory)/
    fi

    exec "$@"
    """

    public init(environment: HostEnvironment = HostEnvironment()) {
        self.environment = environment
    }

    /// Validates `workspace` and `options`, then prepares moat's state on
    /// disk for them, returning a spec to launch the session.
    ///
    /// - Parameter agentArguments: arguments passed to the agent in the launch spec.
    /// - Parameter gitPath: path to `git` on the host.
    public func prepare(
        workspace: Workspace,
        options: SessionOptions,
        agentArguments: [String],
        gitPath: String,
    ) async throws -> VMLaunchSpec {
        let fileManager = FileManager.default

        guard Filesystem.isDirectory(workspace.url) else {
            throw MoatError.notADirectory(workspace.path)
        }

        // A missing env file is ignored, per `SessionOptions/checkWarnings()`.
        var envFile: URL?
        if let envFileOption = options.envFile {
            let url = URL(fileURLWithPath: NSString(string: envFileOption).expandingTildeInPath)
            if Filesystem.isFile(url) {
                envFile = url
            } else if fileManager.fileExists(atPath: url.path) {
                throw MoatError.notAFile(envFileOption)
            }
        }

        // Added workspaces are mounted like the workspace, but don't key the
        // session.
        var workspaces = [workspace]
        for workspaceOption in options.addWorkspaces {
            let url = URL(fileURLWithPath: NSString(string: workspaceOption).expandingTildeInPath)
            guard Filesystem.isDirectory(url) else {
                throw MoatError.notADirectory(workspaceOption)
            }
            let addedWorkspace = Workspace(folder: url)
            if !workspaces.contains(addedWorkspace) {
                workspaces.append(addedWorkspace)
            }
        }

        // Mount skills individually, keyed by name, so symlinked skills work.
        var skills: [(name: String, directory: URL)] = []
        for skill in try hostSkills(agent: options.agent) {
            skills.append((skill.lastPathComponent, Filesystem.resolveSymlinks(skill)))
        }
        for skillOption in options.addSkills {
            let url = URL(fileURLWithPath: NSString(string: skillOption).expandingTildeInPath)
            guard Filesystem.isDirectory(url) else {
                throw MoatError.notADirectory(skillOption)
            }
            let skill = Filesystem.resolveSymlinks(url)
            guard !skills.contains(where: { $0.name == skill.lastPathComponent }) else {
                throw MoatError.duplicateSkill(skill.lastPathComponent)
            }
            skills.append((skill.lastPathComponent, skill))
        }

        // Prepare a per-workspace (keyed by a hash of the directory path)
        // directory where we can save the agent's state from the VM durably on
        // the host, under ~/.config/moat/sessions. We'll mount it into the VM,
        // so the agent has context from and can resume previous sessions in
        // this workspace.
        let workspaceHash = workspace.hash
        let agentDirectory = environment.sessionAgentDirectory(
            workspaceHash: workspaceHash,
            agent: options.agent,
        )
        try fileManager.createDirectory(at: agentDirectory, withIntermediateDirectories: true)

        // We'll mount the workspace in the VM at the same absolute path as on
        // the host, and run the agent from there. We'll also mount the
        // workspace's "common git dir" (either .git/, or if we're a worktree
        // then the .git/ of the main worktree) at its absolute path as on the
        // host.
        //
        // This ensures that git operations in the workspace work as they do on
        // the host, without having to worry about the paths a worktree (or any
        // submodules, or submodules in a worktree) might expect for .git
        // contents.
        //
        // Also apply the git mount mode to any nested repos in the workspace
        // (e.g., independent clones), since they'd otherwise be writable via
        // the workspace mount.
        var gitDirectories: [URL] = []
        for workspace in workspaces {
            if
                let commonDirectory = try await Git.commonDirectory(
                    workspace: workspace.url,
                    gitPath: gitPath,
                )
            {
                gitDirectories.append(commonDirectory)
            }
            gitDirectories += try Git.directories(root: workspace.url)
        }
        var uniqueGitDirectories: [URL] = []
        for gitDirectory in gitDirectories {
            if !uniqueGitDirectories.contains(where: { $0.path == gitDirectory.path }) {
                uniqueGitDirectories.append(gitDirectory)
            }
        }

        // Record the session's metadata.
        let metadataFile = environment.metadataFile(
            workspaceHash: workspaceHash,
        )
        let existingMetadata = try? SessionMetadata.load(file: metadataFile)
        let metadata = SessionMetadata(
            workspace: workspace,
            name: existingMetadata?.name ?? workspace.name,
        )
        try metadata.write(file: metadataFile)

        let vmConfigDirectory = "\(Self.vmHomeDirectory)/\(options.agent.configPath)"
        var mounts: [Mount]
        let launchArguments: [String]
        switch options.agent {
        case .claude:
            (mounts, launchArguments) = try prepareClaude(
                workspaces: workspaces,
                options: options,
                agentDirectory: agentDirectory,
                vmConfigDirectory: vmConfigDirectory,
            )
        }

        // Skills are read-only, so any .git/ directories in them are too.
        for skill in skills {
            mounts.append(Mount(
                source: skill.directory,
                destination: "\(vmConfigDirectory)/skills/\(skill.name)",
                access: .readOnly,
            ))
        }

        // We mount the git dir read-only by default so that all changes made
        // inside the moat session are obvious from the host (no possibility
        // for commits, ignoring, etc.). However, if specifically requested
        // we'll allow git dir write access.
        //
        // Mounts nested inside other mounts must come after their parent.
        // Sorting by path puts parents before children.
        for workspace in workspaces.sorted(by: { $0.path < $1.path }) {
            mounts.append(Mount(
                source: workspace.url,
                destination: workspace.path,
                access: .readWrite,
            ))
        }
        let gitAccess: Mount.Access = switch options.gitAccessMode {
        case .read: .readOnly
        case .write: .readWrite
        }
        for gitDirectory in uniqueGitDirectories {
            mounts.append(Mount(
                source: gitDirectory,
                destination: gitDirectory.path,
                access: gitAccess,
            ))
        }

        return VMLaunchSpec(
            name: workspace.vmName,
            image: options.image,
            cpus: options.cpus,
            memory: options.memory,
            user: Self.user,
            workingDirectory: workspace.path,
            envFile: envFile,
            mounts: mounts,
            command: ["sh", "-c", Self.launchScript, "moat-launch", options.agent.executable]
                + launchArguments
                + agentArguments,
        )
    }

    /// Writes Claude's state for a session to `agentDirectory`, returning its
    /// mounts and the arguments to launch it with.
    private func prepareClaude(
        workspaces: [Workspace],
        options: SessionOptions,
        agentDirectory: URL,
        vmConfigDirectory: String,
    ) throws -> (mounts: [Mount], arguments: [String]) {
        let fileManager = FileManager.default
        let hostConfigDirectory = environment.configDirectory(agent: .claude)

        // Mounted at ~/.claude.
        let stateDirectory = agentDirectory.appendingPathComponent("config")
        try fileManager.createDirectory(at: stateDirectory, withIntermediateDirectories: true)

        let credentialsFile = environment.claudeCredentialsFile
        if !fileManager.fileExists(atPath: credentialsFile.path) {
            try fileManager.createDirectory(
                at: credentialsFile.deletingLastPathComponent(),
                withIntermediateDirectories: true,
            )
            try Data().write(to: credentialsFile)
        }

        // Write a .claude.json that silences FRE prompts, including the trust
        // dialog for every workspace (which may be added in later sessions).
        // We'll store it in the agent directory, then mount it into the VM at
        // ~/.claude.json.
        let claudeJSONFile = agentDirectory.appendingPathComponent("claude.json")
        var claudeJSON: [String: Any]
        if fileManager.fileExists(atPath: claudeJSONFile.path) {
            let data = try Data(contentsOf: claudeJSONFile)
            guard
                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                throw MoatError.invalidSettingsFile(
                    claudeJSONFile.path,
                    reason: "it isn't a JSON object",
                )
            }
            claudeJSON = object
        } else {
            claudeJSON = [
                "hasCompletedOnboarding": true,
                "hasSeenAutoModeEntryWarning": true,
            ]
        }
        var projects = claudeJSON["projects"] as? [String: Any] ?? [:]
        for workspace in workspaces {
            var project = projects[workspace.path] as? [String: Any] ?? [:]
            project["hasTrustDialogAccepted"] = true
            projects[workspace.path] = project
        }
        claudeJSON["projects"] = projects
        try Self.writeJSON(claudeJSON, to: claudeJSONFile)

        // Write a settings.json into the state directory, which is mounted at
        // ~/.claude. When copying the host's Claude configs we overwrite
        // on start; otherwise, only written if not yet existing.
        let claudeSettingsFile = stateDirectory.appendingPathComponent("settings.json")
        if
            options.copyHostAgentConfigs
            || !fileManager.fileExists(atPath: claudeSettingsFile.path)
        {
            var claudeSettings: [String: Any] = [:]
            let hostClaudeSettingsFile = hostConfigDirectory.appendingPathComponent("settings.json")
            if
                options.copyHostAgentConfigs,
                fileManager.fileExists(atPath: hostClaudeSettingsFile.path)
            {
                let data = try Data(contentsOf: hostClaudeSettingsFile)
                let object: Any
                do {
                    object = try JSONSerialization.jsonObject(with: data)
                } catch {
                    throw MoatError.invalidSettingsFile(
                        hostClaudeSettingsFile.path,
                        reason: "it isn't valid JSON",
                    )
                }
                guard let hostClaudeSettings = object as? [String: Any] else {
                    throw MoatError.invalidSettingsFile(
                        hostClaudeSettingsFile.path,
                        reason: "it isn't a JSON object",
                    )
                }
                claudeSettings = hostClaudeSettings
            }
            // Always set autoMemoryDirectory, since that's part of the moat
            // integration.
            claudeSettings["autoMemoryDirectory"] = "~/.claude/memory"
            try Self.writeJSON(claudeSettings, to: claudeSettingsFile)
        }

        // Populate the VM's CLAUDE.md with a prefix describing the moat
        // environment, followed by the contents of the host's
        // ~/.claude/CLAUDE.md when copying the host's Claude configs.
        var claudeMD = claudePrologue
        let hostClaudeMDFile = hostConfigDirectory.appendingPathComponent("CLAUDE.md")
        if options.copyHostAgentConfigs, Filesystem.isFile(hostClaudeMDFile) {
            claudeMD += "\n\n" + (try String(contentsOf: hostClaudeMDFile, encoding: .utf8))
        }
        let claudeMDFile = agentDirectory.appendingPathComponent("CLAUDE.md")
        try claudeMD.write(to: claudeMDFile, atomically: false, encoding: .utf8)

        return (
            mounts: [
                Mount(
                    source: stateDirectory,
                    destination: vmConfigDirectory,
                    access: .readWrite,
                ),
                Mount(
                    source: credentialsFile,
                    destination: "\(vmConfigDirectory)/.credentials.json",
                    access: .readWrite,
                ),
                Mount(
                    source: claudeJSONFile,
                    destination: "\(Self.vmHomeDirectory)/.claude.json",
                    access: .readWrite,
                ),
                Mount(
                    source: claudeMDFile,
                    destination: "\(vmConfigDirectory)/CLAUDE.md",
                    access: .readOnly,
                ),
            ],
            arguments: [
                "--permission-mode",
                options.permissionMode,
                "--model",
                options.model,
            ] + workspaces.dropFirst().flatMap { ["--add-dir", $0.path] },
        )
    }

    /// Returns the skills in the host's config directory for `agent`, like
    /// `~/.claude/skills`, which every session gets: its directories (or
    /// symlinks to them), sorted by name, skipping hidden ones. Paths are as
    /// listed, with symlinks unresolved.
    public func hostSkills(agent: Agent) throws -> [URL] {
        let hostSkillsDirectory = environment.configDirectory(agent: agent)
            .appendingPathComponent("skills")
        guard Filesystem.isDirectory(hostSkillsDirectory) else {
            return []
        }
        return try FileManager.default
            .contentsOfDirectory(
                at: hostSkillsDirectory,
                includingPropertiesForKeys: nil,
            )
            .filter { skill in
                Filesystem.isDirectory(skill)
                    && !skill.lastPathComponent.hasPrefix(".")
            }
            .sorted { first, second in
                first.lastPathComponent < second.lastPathComponent
            }
    }

    static func writeJSON(_ object: [String: Any], to url: URL) throws {
        let data = try JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes],
        )
        try data.write(to: url)
    }
}
