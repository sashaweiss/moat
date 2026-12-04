import AllezKit
import ArgumentParser
import Foundation

private let project = Project(
    name: "moat",
    versionSource: .xcconfig(path: "Version.xcconfig", key: "MARKETING_VERSION"),
    product: .swiftPMExecutable(packagePath: "MoatCLI", product: "moat"),
    testCommand: { _ in ["make", "test"] },
    testTools: ["make", "xcodebuild"],
    // The Containerfiles to build moat's images.
    extraReleaseFiles: { repository in
        try FileManager.default
            .contentsOfDirectory(
                at: repository.appending(path: "images"),
                includingPropertiesForKeys: nil,
            )
            .filter { $0.pathExtension == "Containerfile" }
            .sorted { $0.path < $1.path }
    },
)

@main
struct ReleaseCommand: AsyncParsableCommand {
    static let configuration = project.commandConfiguration

    @OptionGroup
    var options: ReleaseOptions

    func run() async throws {
        try await Release(project: project, options: options).run()
    }
}
