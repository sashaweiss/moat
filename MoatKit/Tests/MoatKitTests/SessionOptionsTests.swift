import Foundation
import Testing
@testable import MoatKit

struct SessionOptionsTests {
    func decode(_ json: String) throws -> SessionOptions {
        try JSONDecoder().decode(SessionOptions.self, from: Data(json.utf8))
    }

    @Test
    func warnsAboutMissingEnvFile() {
        var options = SessionOptions()
        #expect(options.checkWarnings().isEmpty)
        options.envFile = "/"
        #expect(options.checkWarnings().isEmpty)
        options.envFile = "/nonexistent.env"
        #expect(options.checkWarnings() == ["env file not found, ignoring: /nonexistent.env"])
    }

    @Test
    func missingKeysAreDefaults() throws {
        let options = try decode(#"{"claude": {"model": "sonnet"}}"#)
        var expected = SessionOptions()
        expected.claude.model = "sonnet"
        #expect(options == expected)
    }

    @Test
    func decodesAllKeys() throws {
        let options = try decode("""
        {
            "addSkills": ["~/a", "/b"],
            "agent": "claude",
            "cpus": 4,
            "envFile": "~/tokens.env",
            "image": "moat:swift",
            "claude": {"model": "sonnet", "permissionMode": "plan"},
            "copyHostAgentConfigs": false,
            "memory": "8G",
            "someFutureKey": 42
        }
        """)
        #expect(options.addSkills == ["~/a", "/b"])
        #expect(options.cpus == 4)
        #expect(options.envFile == "~/tokens.env")
        #expect(options.image == "moat:swift")
        #expect(options.memory == "8G")
        #expect(options.claude.model == "sonnet")
        #expect(options.agent == .claude)
        #expect(options.copyHostAgentConfigs == false)
        #expect(options.claude.permissionMode == "plan")
    }

    @Test(arguments: [
        "{",
        "[]",
        #"{"claude": {"model": 3}}"#,
        #"{"claude": "opus"}"#,
        #"{"agent": "codex"}"#,
        #"{"copyHostAgentConfigs": 1}"#,
        #"{"copyHostAgentConfigs": "yes"}"#,
        #"{"addSkills": "~/a"}"#,
        #"{"addSkills": ["~/a", 2]}"#,
        #"{"cpus": "4"}"#,
        #"{"memory": 8}"#,
        #"{"image": 1}"#,
    ])
    func invalid(json: String) throws {
        #expect(throws: DecodingError.self) {
            try decode(json)
        }
    }
}
