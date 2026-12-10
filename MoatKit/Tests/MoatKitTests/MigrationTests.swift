import Foundation
import Testing
@testable import MoatKit

struct MigrationTests {
    let fixture: Fixture

    init() throws {
        fixture = try Fixture()
    }

    var migrator: Migrator {
        Migrator(environment: fixture.environment)
    }

    var moat: URL {
        fixture.home.appendingPathComponent(".config/moat")
    }

    var sessions: URL {
        moat.appendingPathComponent("sessions")
    }

    /// A workspace hash, as moat keys sessions by.
    func hash(_ name: String) -> String {
        Workspace(folder: URL(fileURLWithPath: "/\(name)")).hash
    }

    // MARK: - Versions

    @Test
    func newStateIsRecordedAsUpToDate() throws {
        #expect(try migrator.nextMigration() == nil)
        let versionFile = moat.appendingPathComponent("state-version")
        #expect(try fixture.read(versionFile) == "\(Migration.latest.rawValue)\n")
        #expect(try migrator.nextMigration() == nil)
    }

    @Test
    func unversionedStateHasHadTheFirstMigration() throws {
        try fixture.makeDirectory(".config/moat", base: fixture.home)
        #expect(try migrator.nextMigration() == .agentState)
    }

    @Test
    func recordedVersionIsUsed() throws {
        try fixture.write("1\n", path: ".config/moat/state-version", base: fixture.home)
        #expect(try migrator.nextMigration() == .agentState)
        try fixture.write("2", path: ".config/moat/state-version", base: fixture.home)
        #expect(try migrator.nextMigration() == .claudeSettings)
        try fixture.write("3", path: ".config/moat/state-version", base: fixture.home)
        #expect(try migrator.nextMigration() == nil)
    }

    @Test
    func invalidRecordedVersion() throws {
        let file = try fixture.write("x", path: ".config/moat/state-version", base: fixture.home)
        #expect(throws: MoatError.invalidStateVersionFile(file.path)) {
            try migrator.nextMigration()
        }
    }

    @Test
    func runRecordsVersion() throws {
        try fixture.makeDirectory(".config/moat", base: fixture.home)
        try migrator.run(.agentState)
        try migrator.run(.claudeSettings)
        #expect(try migrator.nextMigration() == nil)
    }

    // MARK: - moatDirectory

    @Test
    func moatDirectoryConflictsWithBothDirectories() throws {
        try fixture.makeDirectory(".moat", base: fixture.home)
        try fixture.makeDirectory(".config/moat", base: fixture.home)
        let environment = fixture.environment
        #expect(throws: MoatError.moatDirectoryConflict(
            legacy: environment.legacyMoatDirectory.path,
            current: environment.moatDirectory.path,
        )) {
            try migrator.nextMigration()
        }
    }

    @Test
    func moatDirectoryMovesLegacyDirectoryThenMigratesAgentState() throws {
        try fixture.write("{}", path: ".moat/settings.json", base: fixture.home)
        try fixture.write("secret", path: ".moat/credentials.json", base: fixture.home)
        let environment = fixture.environment
        #expect(try migrator.nextMigration() == .moatDirectory)

        try migrator.run(.moatDirectory)
        #expect(try fixture.read(environment.settingsFile) == "{}")
        #expect(!FileManager.default.fileExists(atPath: environment.legacyMoatDirectory.path))
        #expect(try migrator.nextMigration() == .agentState)

        try migrator.run(.agentState)
        #expect(try fixture.read(environment.claudeCredentialsFile) == "secret")
        #expect(try migrator.nextMigration() == .claudeSettings)
    }

    // MARK: - agentState

    @Test
    func agentStateMovesSessions() throws {
        let full = hash("full")
        try fixture.write(#"{"theme": "dark"}"#, path: "\(full)/settings.json", base: sessions)
        try fixture.write("{}", path: "\(full).claude.json", base: sessions)
        try fixture.write("prologue", path: "\(full).CLAUDE.md", base: sessions)
        let metadata = SessionMetadata(
            workspace: Workspace(folder: URL(fileURLWithPath: "/full")),
            name: "renamed",
        )
        try metadata.write(file: sessions.appendingPathComponent("\(full).metadata.json"))
        try fixture.write("", path: ".DS_Store", base: sessions)

        try migrator.run(.agentState)

        let claude = sessions.appendingPathComponent("\(full)/claude")
        #expect(
            try fixture.read(claude.appendingPathComponent("config/settings.json"))
                == #"{"theme": "dark"}"#,
        )
        #expect(try fixture.read(claude.appendingPathComponent("claude.json")) == "{}")
        #expect(try fixture.read(claude.appendingPathComponent("CLAUDE.md")) == "prologue")
        let metadataFile = sessions.appendingPathComponent("\(full)/metadata.json")
        #expect(try SessionMetadata.load(file: metadataFile) == metadata)
        #expect(try FileManager.default.contentsOfDirectory(atPath: sessions.path).sorted() == [
            ".DS_Store",
            full,
        ])
    }

    @Test
    func agentStateMigratesPointers() throws {
        let pointerOnly = hash("pointer-only")
        try fixture.write("/pointer-only", path: "\(pointerOnly).pointer", base: sessions)
        let withMetadata = hash("with-metadata")
        try fixture.write("/with-metadata", path: "\(withMetadata).pointer", base: sessions)
        let metadata = SessionMetadata(
            workspace: Workspace(folder: URL(fileURLWithPath: "/with-metadata")),
            name: "renamed",
        )
        try metadata.write(file: sessions.appendingPathComponent("\(withMetadata).metadata.json"))

        try migrator.run(.agentState)

        #expect(try SessionMetadata.load(
            file: sessions.appendingPathComponent("\(pointerOnly)/metadata.json"),
        ) == SessionMetadata(
            workspace: Workspace(folder: URL(fileURLWithPath: "/pointer-only")),
            name: "pointer-only",
        ))
        #expect(try SessionMetadata.load(
            file: sessions.appendingPathComponent("\(withMetadata)/metadata.json"),
        ) == metadata)
        #expect(try FileManager.default.contentsOfDirectory(atPath: sessions.path).sorted() == [
            pointerOnly,
            withMetadata,
        ].sorted())
    }

    @Test
    func agentStateMovesCredentials() throws {
        try fixture.write("secret", path: ".config/moat/credentials.json", base: fixture.home)
        try migrator.run(.agentState)
        #expect(try fixture.read(fixture.environment.claudeCredentialsFile) == "secret")
        #expect(!FileManager.default.fileExists(
            atPath: moat.appendingPathComponent("credentials.json").path,
        ))
    }

    @Test
    @MainActor
    func agentStateRenamesSetting() throws {
        try fixture.write(
            """
            {
                // JSON5 is allowed.
                "gitPath": "/opt/bin/git",
                "sessionDefaults": {
                    "copyHostClaudeConfigs": false,
                    "cpus": 4,
                    "someFutureKey": [1.5, null, "x"],
                },
            }
            """,
            path: ".config/moat/settings.json",
            base: fixture.home,
        )
        try migrator.run(.agentState)

        let settings = try fixture.readJSON(fixture.environment.settingsFile)
        let sessionDefaults = settings["sessionDefaults"] as? NSDictionary
        #expect(sessionDefaults?["copyHostClaudeConfigs"] == nil)
        #expect(sessionDefaults?["someFutureKey"] as? NSArray == [1.5, NSNull(), "x"])
        let settingsManager = try SettingsManager.load(environment: fixture.environment)
        #expect(settingsManager.sessionOptions.copyHostAgentConfigs == false)
        #expect(settingsManager.sessionOptions.cpus == 4)
        #expect(settingsManager.hostSettings.gitPath == "/opt/bin/git")
    }

    @Test
    func agentStateLeavesSettingsWithoutTheOldKey() throws {
        let contents = """
        {
            // Untouched.
            "sessionDefaults": {"cpus": 4}
        }
        """
        let file = try fixture.write(
            contents,
            path: ".config/moat/settings.json",
            base: fixture.home,
        )
        try migrator.run(.agentState)
        #expect(try fixture.read(file) == contents)
    }

    // MARK: - claudeSettings

    @Test
    @MainActor
    func claudeSettingsMovesClaudeKeys() throws {
        try fixture.write(
            """
            {
                // JSON5 is allowed.
                "gitPath": "/opt/bin/git",
                "sessionDefaults": {
                    "cpus": 4,
                    "model": "sonnet",
                    "permissionMode": "plan",
                },
            }
            """,
            path: ".config/moat/settings.json",
            base: fixture.home,
        )
        try migrator.run(.claudeSettings)

        let settings = try fixture.readJSON(fixture.environment.settingsFile)
        let sessionDefaults = settings["sessionDefaults"] as? NSDictionary
        #expect(sessionDefaults?["model"] == nil)
        #expect(sessionDefaults?["permissionMode"] == nil)
        let settingsManager = try SettingsManager.load(environment: fixture.environment)
        #expect(settingsManager.sessionOptions.claude.model == "sonnet")
        #expect(settingsManager.sessionOptions.claude.permissionMode == "plan")
        #expect(settingsManager.sessionOptions.cpus == 4)
        #expect(settingsManager.hostSettings.gitPath == "/opt/bin/git")
    }

    @Test
    @MainActor
    func claudeSettingsMovesOnlyThePresentKeys() throws {
        try fixture.write(
            #"{"sessionDefaults": {"model": "sonnet"}}"#,
            path: ".config/moat/settings.json",
            base: fixture.home,
        )
        try migrator.run(.claudeSettings)

        let settings = try fixture.readJSON(fixture.environment.settingsFile)
        let sessionDefaults = settings["sessionDefaults"] as? NSDictionary
        #expect(sessionDefaults?["claude"] as? NSDictionary == ["model": "sonnet"])
    }

    @Test
    func claudeSettingsLeavesSettingsWithoutClaudeKeys() throws {
        let contents = """
        {
            // Untouched.
            "sessionDefaults": {"cpus": 4}
        }
        """
        let file = try fixture.write(
            contents,
            path: ".config/moat/settings.json",
            base: fixture.home,
        )
        try migrator.run(.claudeSettings)
        #expect(try fixture.read(file) == contents)
    }
}
