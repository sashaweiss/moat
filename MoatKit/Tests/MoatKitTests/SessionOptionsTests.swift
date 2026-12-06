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
        let options = try decode(#"{"model": "sonnet"}"#)
        var expected = SessionOptions()
        expected.model = "sonnet"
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
            "gitAccessMode": "write",
            "image": "moat:swift",
            "memory": "8G",
            "model": "sonnet",
            "copyHostAgentConfigs": false,
            "permissionMode": "plan",
            "someFutureKey": 42
        }
        """)
        #expect(options.addSkills == ["~/a", "/b"])
        #expect(options.cpus == 4)
        #expect(options.envFile == "~/tokens.env")
        #expect(options.gitAccessMode == .write)
        #expect(options.image == "moat:swift")
        #expect(options.memory == "8G")
        #expect(options.model == "sonnet")
        #expect(options.agent == .claude)
        #expect(options.copyHostAgentConfigs == false)
        #expect(options.permissionMode == "plan")
    }

    @Test(arguments: [
        "{",
        "[]",
        #"{"model": 3}"#,
        #"{"agent": "codex"}"#,
        #"{"copyHostAgentConfigs": 1}"#,
        #"{"copyHostAgentConfigs": "yes"}"#,
        #"{"addSkills": "~/a"}"#,
        #"{"addSkills": ["~/a", 2]}"#,
        #"{"gitAccessMode": "admin"}"#,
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
