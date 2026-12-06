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

    func testFetchUsageUsesUsageSubcommandAndResolvesTierViaACP() async throws {
        let calls = RecordedCommandsBox()
        let sessionCount = CounterBox()
        let service = AntigravityUsageService(
            executableResolver: { URL(fileURLWithPath: "/opt/homebrew/bin/agy") },
            commandRunner: { _, arguments, _, _ in
                calls.append(arguments)
                return CLIProcessOutput(
                    stdout: Data(Self.sampleJSON.utf8),
                    stderr: Data(),
                    terminationStatus: 0
                )
            },
            sessionRunner: { _, arguments, _, _, drive in
                XCTAssertEqual(arguments, AntigravityUsageService.acpArguments)
                sessionCount.increment()
                return try await drive(Self.mockACPSession(repliesByCall: [
                    1: [#"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1}}"#],
                    2: [#"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"s1","_meta":{"antigravity":{"tier":{"name":"Google AI Ultra","id":"g1-ultra-lite-tier"}}}}}"#],
                ]))
            }
        )

        let first = try await service.fetchUsage()
        let second = try await service.fetchUsage()

        XCTAssertEqual(first.output.status, "SUCCESS")
        XCTAssertEqual(first.plan, "Google AI Ultra")
        XCTAssertEqual(second.plan, "Google AI Ultra")
        XCTAssertEqual(sessionCount.value, 1)
        XCTAssertEqual(calls.values, [
            AntigravityUsageService.usageSubcommandArguments,
            AntigravityUsageService.usageSubcommandArguments,
        ])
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
            },
            sessionRunner: { _, _, _, _, _ in nil }
        )

        _ = try await service.fetchUsage()
        _ = try await service.fetchUsage()

        XCTAssertEqual(calls.values, [
            AntigravityUsageService.usageSubcommandArguments,
            AntigravityUsageService.printFallbackArguments,
            AntigravityUsageService.printFallbackArguments,
        ])
    }

    func testFetchUsageStillSucceedsWhenACPTierLookupFails() async throws {
        let service = AntigravityUsageService(
            executableResolver: { URL(fileURLWithPath: "/opt/homebrew/bin/agy") },
            commandRunner: { _, _, _, _ in
                CLIProcessOutput(
                    stdout: Data(Self.sampleJSON.utf8),
                    stderr: Data(),
                    terminationStatus: 0
                )
            },
            sessionRunner: { _, _, _, _, _ in
                throw CLIProcessError.timedOut
            }
        )

        let snapshot = try await service.fetchUsage()

        XCTAssertEqual(snapshot.output.status, "SUCCESS")
        XCTAssertNil(snapshot.plan)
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

    private static func mockACPSession(repliesByCall: [Int: [String]]) -> CLIJSONSession {
        var continuationBox: AsyncStream<String>.Continuation?
        let stream = AsyncStream<String> { continuation in
            continuationBox = continuation
        }
        let calls = CounterBox()
        let maxCall = repliesByCall.keys.max() ?? 0
        return CLIJSONSession(
            lines: stream,
            sendLine: { _ in
                let count = calls.incrementAndGet()
                if let lines = repliesByCall[count] {
                    for line in lines {
                        continuationBox?.yield(line)
                    }
                }
                if count >= maxCall {
                    continuationBox?.finish()
                }
            },
            closeInput: {},
            readStderr: { "" }
        )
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

private final class CounterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func increment() {
        _ = incrementAndGet()
    }

    func incrementAndGet() -> Int {
        lock.lock()
        count += 1
        let current = count
        lock.unlock()
        return current
    }
}
