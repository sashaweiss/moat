import ArgumentParser
import Foundation
import MoatKit
#if canImport(System)
import System
#else
import SystemPackage
#endif

extension Agent: @retroactive ExpressibleByArgument {}

extension GitAccessMode: @retroactive ExpressibleByArgument {}

extension Workspace: @retroactive ExpressibleByArgument {
    public init?(argument: String) {
        self.init(folder: URL(fileURLWithPath: argument))
    }
}

@main
struct MoatCommand: AsyncParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "moat",
            abstract: "Runs a coding agent in a sandboxed VM with the given <workspace> directory mounted.",
            discussion: """
            Any additional arguments are forwarded to the agent inside the container. \
            Defaults may be set in ~/.config/moat/settings.json.
            """,
            version: moatVersion,
        )
    }

    @Argument(help: "directory to mount as the workspace in the container")
    var workspace: Workspace

    @Option(help: "agent to run in the VM (default: claude)")
    var agent: Agent?

    @Option(
        name: .customLong("add-skill"),
        help: ArgumentHelp(
            "skill directory to mount into the container, in addition to the host's, like ~/.claude/skills",
            valueName: "dir",
        ),
        completion: .directory,
    )
    var addSkills: [String] = []

    @Option(
        name: [.customLong("add-workspace"), .customLong("aw")],
        help: ArgumentHelp(
            "additional directory to mount into the container and add to the agent",
            valueName: "dir",
        ),
        completion: .directory,
    )
    var addWorkspaces: [String] = []

    @Flag(
        inversion: .prefixedNo,
        help: "copy the host's agent configs, like ~/.claude/settings.json and CLAUDE.md, into the session (default: true)",
    )
    var copyHostAgentConfigs: Bool?

    @Option(help: "number of CPUs for the VM (default: 2)")
    var cpus: Int?

    @Option(
        help: ArgumentHelp(
            "file of KEY=VALUE secrets to inject as environment variables",
            valueName: "path",
        ),
        completion: .file(),
    )
    var envFile: String?

    @Option(help: "mount the git directory read-only or read-write (default: read)")
    var gitAccessMode: GitAccessMode?

    @Option(help: "image to run in the VM (default: moat:base)")
    var image: String?

    @Option(help: "memory for the VM, e.g. 8G (default: 4G)")
    var memory: String?

    @Option(help: "Claude model for the session; defaults to the latest Opus (default: opus)")
    var model: String?

    @Option(help: "Claude Code permission mode; only applies to Claude (default: auto)")
    var permissionMode: String?

    @Argument(parsing: .allUnrecognized, help: .hidden)
    var agentArguments: [String] = []

    func run() async throws {
        let environment = HostEnvironment()
        try Self.migrate(environment: environment)
        let settingsManager = try await SettingsManager.load(environment: environment)
        let options = options(defaults: await settingsManager.sessionOptions)
        let sessionManager = await SessionManager(
            environment: environment,
            settingsManager: settingsManager,
        )

        switch options.agent {
        case .claude:
            print("""
            moat: run claude in "\(workspace.name)" with permission mode \
            "\(options.permissionMode)"?
            """)
        }
        for addedWorkspace in options.addWorkspaces {
            print("Also adding workspace: \(addedWorkspace)")
        }
        if options.gitAccessMode == .write {
            print("WARNING: \(options.agent.rawValue) will have write access to git!")
        }
        for warning in options.checkWarnings() {
            print("WARNING: \(warning)")
        }
        print("[y/n] ", terminator: "")
        fflush(nil)
        guard let answer = readLine() else {
            print()
            throw ExitCode.failure
        }
        guard answer.trimmingCharacters(in: .whitespaces).lowercased() == "y" else {
            throw ExitCode.failure
        }

        let state = try await Self.runSession(
            sessionManager: sessionManager,
            workspace: workspace,
            options: options,
            agentArguments: agentArguments,
        )
        switch state {
        case .exited(let code):
            throw ExitCode(code)
        case .signaled(let signal):
            // As shells report it.
            throw ExitCode(128 + signal)
        case .failed(let description):
            print("moat: couldn't run the VM: \(description)")
            throw ExitCode.failure
        case .running, .stopping:
            preconditionFailure("The session should have exited.")
        }
    }

    /// Runs each migration `environment`'s state needs, asking first. Exits if
    /// the user declines one, or if one can't be done.
    static func migrate(environment: HostEnvironment) throws {
        let migrator = Migrator(environment: environment)
        while true {
            let migration: Migration?
            do {
                migration = try migrator.nextMigration()
            } catch {
                print("moat: \(error)")
                throw ExitCode.failure
            }
            guard let migration else {
                return
            }

            print("WARNING: \(migration.summary(environment: environment))")
            print("[y/n] ", terminator: "")
            fflush(nil)
            guard
                let answer = readLine(),
                answer.trimmingCharacters(in: .whitespaces).lowercased() == "y"
            else {
                print("moat: can't continue without migrating.")
                throw ExitCode.failure
            }
            try migrator.run(migration)
        }
    }

    /// Starts a session for `workspace` with `sessionManager`, attached to
    /// this process's terminal, and returns its state once it exits.
    @MainActor
    static func runSession(
        sessionManager: SessionManager,
        workspace: Workspace,
        options: SessionOptions,
        agentArguments: [String],
    ) async throws -> Session.State {
        let stdin = FileDescriptor.standardInput
        let stdout = FileDescriptor.standardOutput

        // System's `FileDescriptor` has no terminal APIs, so these take its
        // raw value.
        guard isatty(stdin.rawValue) == 1, isatty(stdout.rawValue) == 1 else {
            throw ValidationError("moat must be run in a terminal.")
        }

        let session = try await sessionManager.start(
            workspace: workspace,
            options: options,
            agentArguments: agentArguments,
            size: try TerminalSize(terminal: stdin),
        )

        // Ignore SIGWINCH for ourselves. Instead, handle it by telling the
        // session to resize itself.
        signal(SIGWINCH, SIG_IGN)
        let windowSizeChanges = DispatchSource.makeSignalSource(
            signal: SIGWINCH,
            queue: .main,
        )
        windowSizeChanges.setEventHandler {
            MainActor.assumeIsolated {
                if let size = try? TerminalSize(terminal: stdin) {
                    session.resize(size)
                }
            }
        }
        windowSizeChanges.resume()
        defer {
            windowSizeChanges.cancel()
        }

        // Get our stdin's attributes, then set "raw" mode on them and write
        // them back to stdin; i.e., set our stdin to "raw" mode. That lets
        // keystrokes like Ctrl-C pass through to the VM without our terminal
        // interpreting them.
        var originalAttributes = termios()
        tcgetattr(stdin.rawValue, &originalAttributes)
        var rawAttributes = originalAttributes
        cfmakeraw(&rawAttributes)
        tcsetattr(stdin.rawValue, TCSANOW, &rawAttributes)
        defer {
            tcsetattr(stdin.rawValue, TCSANOW, &originalAttributes)
        }

        // Reading blocks until there's input, so it gets its own thread.
        Thread.detachNewThread {
            relayInput(input: stdin, session: session)
        }

        for try await chunk in session.outputStream {
            try stdout.writeAll(chunk)
        }
        await session.waitForExit()
        return session.state
    }

    /// Returns `defaults` (from `settings.json`), overridden by command-line
    /// arguments.
    func options(defaults: SessionOptions) -> SessionOptions {
        var options = defaults
        if let agent {
            options.agent = agent
        }
        options.addSkills += addSkills
        options.addWorkspaces += addWorkspaces
        if let copyHostAgentConfigs {
            options.copyHostAgentConfigs = copyHostAgentConfigs
        }
        if let cpus {
            options.cpus = cpus
        }
        if let envFile {
            options.envFile = envFile
        }
        if let gitAccessMode {
            options.gitAccessMode = gitAccessMode
        }
        if let image {
            options.image = image
        }
        if let memory {
            options.memory = memory
        }
        if let model {
            options.model = model
        }
        if let permissionMode {
            options.permissionMode = permissionMode
        }
        return options
    }
}

/// Sends what's read from `input` to `session` until there's no more.
private func relayInput(
    input: FileDescriptor,
    session: Session,
    bufferSize: Int = 1024,
) {
    var buffer = [UInt8](repeating: 0, count: bufferSize)
    do {
        while true {
            // Returns as soon as any bytes are available, and at most
            // `buffer.count` of them.
            let count = try buffer.withUnsafeMutableBytes { bytes in
                try input.read(into: bytes)
            }
            guard count > 0 else {
                break
            }
            session.write(buffer[..<count])
        }
    } catch {
        // Our input is gone (e.g., its terminal closed), so there's nothing
        // more to send.
    }
}
