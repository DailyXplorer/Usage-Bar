import Foundation
import XCTest
@testable import UsageBar

final class AntigravityUsageServiceTests: XCTestCase {
    private static let sampleJSON = """
    {
      "status": "SUCCESS",
      "command": {
        "name": "usage",
        "data": {
          "groups": [
            {
              "name": "Gemini Models",
              "buckets": [
                {
                  "id": "gemini-5h",
                  "window": "5h",
                  "remaining_fraction": 0.9,
                  "reset_time": "2026-12-06T13:44:28Z"
                }
              ]
            }
          ]
        }
      }
    }
    """

    func testFetchUsageUsesUsageSubcommandWhenSupported() async throws {
        let calls = RecordedCommandsBox()
        let service = AntigravityUsageService(
            executableResolver: { URL(fileURLWithPath: "/opt/homebrew/bin/agy") },
            commandRunner: { _, arguments, _, _ in
                calls.append(arguments)
                return CLIProcessOutput(
                    stdout: Data(Self.sampleJSON.utf8),
                    stderr: Data(),
                    terminationStatus: 0
                )
            }
        )

        let output = try await service.fetchUsage()

        XCTAssertEqual(output.status, "SUCCESS")
        XCTAssertEqual(calls.values, [AntigravityUsageService.usageSubcommandArguments])
    }

    func testFetchUsageFallsBackToPrintModeAndRemembersFallback() async throws {
        let calls = RecordedCommandsBox()
        let service = AntigravityUsageService(
            executableResolver: { URL(fileURLWithPath: "/opt/homebrew/bin/agy") },
            commandRunner: { _, arguments, _, _ in
                calls.append(arguments)
                if arguments == AntigravityUsageService.usageSubcommandArguments {
                    return CLIProcessOutput(
                        stdout: Data(),
                        stderr: Data(#"unexpected argument "usage""#.utf8),
                        terminationStatus: 2
                    )
                }
                return CLIProcessOutput(
                    stdout: Data(Self.sampleJSON.utf8),
                    stderr: Data(),
                    terminationStatus: 0
                )
            }
        )

        _ = try await service.fetchUsage()
        _ = try await service.fetchUsage()

        XCTAssertEqual(calls.values, [
            AntigravityUsageService.usageSubcommandArguments,
            AntigravityUsageService.printFallbackArguments,
            AntigravityUsageService.printFallbackArguments,
        ])
    }

    func testFetchUsageMapsMissingCLI() async {
        let service = AntigravityUsageService(executableResolver: { nil })

        do {
            _ = try await service.fetchUsage()
            XCTFail("Expected cliNotFound")
        } catch let error as AntigravityUsageError {
            XCTAssertEqual(error, .cliNotFound)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testFetchUsageMapsSignedOutStderr() async {
        let service = AntigravityUsageService(
            executableResolver: { URL(fileURLWithPath: "/opt/homebrew/bin/agy") },
            commandRunner: { _, _, _, _ in
                CLIProcessOutput(
                    stdout: Data(),
                    stderr: Data("Please sign in with Google first.".utf8),
                    terminationStatus: 1
                )
            }
        )

        do {
            _ = try await service.fetchUsage()
            XCTFail("Expected notSignedIn")
        } catch let error as AntigravityUsageError {
            XCTAssertEqual(error, .notSignedIn)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testFetchUsageMapsRateLimitError() async {
        let service = AntigravityUsageService(
            executableResolver: { URL(fileURLWithPath: "/opt/homebrew/bin/agy") },
            commandRunner: { _, _, _, _ in
                CLIProcessOutput(
                    stdout: Data(),
                    stderr: Data("HTTP 429 rate limit exceeded".utf8),
                    terminationStatus: 1
                )
            }
        )

        do {
            _ = try await service.fetchUsage()
            XCTFail("Expected throttled")
        } catch let error as AntigravityUsageError {
            XCTAssertEqual(error, .throttled(retryAfter: nil))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}

private final class RecordedCommandsBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [[String]] = []

    var values: [[String]] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func append(_ arguments: [String]) {
        lock.lock()
        storage.append(arguments)
        lock.unlock()
    }
}
