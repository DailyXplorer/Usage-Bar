import Foundation
import XCTest
@testable import UsageBar

final class CLIProcessRunnerTests: XCTestCase {
    func testSearchDirectoriesIncludeHomebrewAndLocalBin() {
        let home = URL(fileURLWithPath: "/Users/example")
        let dirs = CLIProcessRunner.searchDirectories(
            environment: ["PATH": "/usr/bin:/bin"],
            home: home
        )

        XCTAssertEqual(dirs.first, "/usr/bin")
        XCTAssertTrue(dirs.contains("/Users/example/.local/bin"))
        XCTAssertTrue(dirs.contains("/opt/homebrew/bin"))
        XCTAssertTrue(dirs.contains("/usr/local/bin"))
    }

    func testChildEnvironmentStripsRequestedKeysAndExpandsPath() {
        let home = URL(fileURLWithPath: "/Users/example")
        let env = CLIProcessRunner.childEnvironment(
            base: [
                "PATH": "/usr/bin",
                "CLAUDECODE": "1",
                "KEEP_ME": "yes",
            ],
            home: home,
            stripping: ["CLAUDECODE"]
        )

        XCTAssertNil(env["CLAUDECODE"])
        XCTAssertEqual(env["KEEP_ME"], "yes")
        XCTAssertEqual(env["HOME"], "/Users/example")
        XCTAssertTrue(env["PATH"]?.contains("/opt/homebrew/bin") == true)
    }

    func testResolveExecutableFindsSystemBinary() {
        let resolved = CLIProcessRunner.resolveExecutable(named: "echo")
        XCTAssertEqual(resolved?.lastPathComponent, "echo")
    }

    func testRunCapturesStandardOutput() async throws {
        let output = try await CLIProcessRunner.run(
            executableURL: URL(fileURLWithPath: "/bin/echo"),
            arguments: ["hello-usage-bar"],
            timeout: 5
        )

        XCTAssertEqual(output.terminationStatus, 0)
        XCTAssertEqual(output.stdoutString.trimmingCharacters(in: .whitespacesAndNewlines), "hello-usage-bar")
    }

    func testRunEnforcesTimeout() async {
        do {
            _ = try await CLIProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/bin/sleep"),
                arguments: ["5"],
                timeout: 0.2
            )
            XCTFail("Expected timeout")
        } catch let error as CLIProcessError {
            XCTAssertEqual(error, .timedOut)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}
