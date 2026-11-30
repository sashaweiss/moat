import Foundation
import Testing
@testable import MoatKit

struct HostEnvironmentTests {
    let fixture: Fixture

    init() throws {
        fixture = try Fixture()
    }

    @Test
    func moatDirMigrationNotNeededWithoutLegacyDirectory() throws {
        #expect(fixture.environment.moatDirMigrationStatus == .notNeeded)
        try fixture.makeDirectory(".config/moat", base: fixture.home)
        #expect(fixture.environment.moatDirMigrationStatus == .notNeeded)
    }

    @Test
    func moatDirMigrationConflictsWithBothDirectories() throws {
        try fixture.makeDirectory(".moat", base: fixture.home)
        try fixture.makeDirectory(".config/moat", base: fixture.home)
        #expect(fixture.environment.moatDirMigrationStatus == .conflict)
        #expect(throws: (any Error).self) {
            try fixture.environment.migrateMoatDir()
        }
    }

    @Test
    func moatDirMigrationMovesLegacyDirectory() throws {
        try fixture.write("{}", path: ".moat/settings.json", base: fixture.home)
        try fixture.makeDirectory(".moat/sessions/abc", base: fixture.home)
        let environment = fixture.environment
        #expect(environment.moatDirMigrationStatus == .needed)

        try environment.migrateMoatDir()

        #expect(environment.moatDirMigrationStatus == .notNeeded)
        #expect(try fixture.read(environment.settingsFile) == "{}")
        #expect(Filesystem.isDirectory(
            environment.sessionsDirectory.appendingPathComponent("abc"),
        ))
        #expect(!FileManager.default.fileExists(atPath: environment.legacyMoatDirectory.path))
    }
}
