import Foundation

enum AntigravityUsageError: LocalizedError, Equatable {
    case cliNotFound
    case notSignedIn
    case throttled(retryAfter: Date?)
    case unavailable

    var errorDescription: String? {
        switch self {
        case .cliNotFound:
            return "Antigravity CLI not found. Install agy and sign in with Google."
        case .notSignedIn:
            return "No Antigravity session. Run agy in Terminal and sign in with Google."
        case .throttled:
            return "Antigravity paused usage updates. Waiting before retrying."
        case .unavailable:
            return "Could not read Antigravity limits. Try refreshing again."
        }
    }
}

actor AntigravityUsageService {
    typealias CommandRunner = @Sendable (
        URL,
        [String],
        [String: String],
        TimeInterval
    ) async throws -> CLIProcessOutput

    static let usageSubcommandArguments = ["usage", "--json"]
    static let printFallbackArguments = ["-p", "/usage", "--output-format", "json", "--print-timeout", "15s"]

    private let executableResolver: @Sendable () -> URL?
    private let environmentProvider: @Sendable () -> [String: String]
    private let timeout: TimeInterval
    private let commandRunner: CommandRunner
    private var prefersPrintFallback = false

    init(
        executableResolver: @escaping @Sendable () -> URL? = {
            CLIProcessRunner.resolveExecutable(named: "agy")
        },
        environmentProvider: @escaping @Sendable () -> [String: String] = {
            CLIProcessRunner.childEnvironment()
        },
        timeout: TimeInterval = 25,
        commandRunner: @escaping CommandRunner = { executableURL, arguments, environment, timeout in
            try await CLIProcessRunner.run(
                executableURL: executableURL,
                arguments: arguments,
                environment: environment,
                timeout: timeout
            )
        }
    ) {
        self.executableResolver = executableResolver
        self.environmentProvider = environmentProvider
        self.timeout = timeout
        self.commandRunner = commandRunner
    }

    func fetchUsage() async throws -> AntigravityUsageOutput {
        guard let executableURL = executableResolver() else {
            throw AntigravityUsageError.cliNotFound
        }
        let environment = environmentProvider()
        let firstArguments = prefersPrintFallback
            ? Self.printFallbackArguments
            : Self.usageSubcommandArguments

        var output = try await runCommand(
            executableURL: executableURL,
            arguments: firstArguments,
            environment: environment
        )

        if !prefersPrintFallback,
           output.terminationStatus != 0,
           Self.shouldFallbackToPrintMode(output) {
            prefersPrintFallback = true
            output = try await runCommand(
                executableURL: executableURL,
                arguments: Self.printFallbackArguments,
                environment: environment
            )
        }

        return try Self.parse(output)
    }

    private func runCommand(
        executableURL: URL,
        arguments: [String],
        environment: [String: String]
    ) async throws -> CLIProcessOutput {
        do {
            return try await commandRunner(executableURL, arguments, environment, timeout)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AntigravityUsageError.unavailable
        }
    }

    static func shouldFallbackToPrintMode(_ output: CLIProcessOutput) -> Bool {
        let combined = (output.stderrString + "\n" + output.stdoutString).lowercased()
        return combined.contains("unexpected argument")
            || combined.contains("unknown command")
            || combined.contains("unknown subcommand")
            || combined.contains("usage of antigravity")
    }

    static func parse(_ output: CLIProcessOutput) throws -> AntigravityUsageOutput {
        guard output.terminationStatus == 0 else {
            let detail = nonEmptyMessage(output.stderrString) ?? nonEmptyMessage(output.stdoutString) ?? ""
            throw mapError(detail)
        }

        let trimmed = output.stdoutString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8), !trimmed.isEmpty else {
            throw AntigravityUsageError.unavailable
        }

        guard let decoded = try? JSONDecoder().decode(AntigravityUsageOutput.self, from: data),
              decoded.status?.uppercased() == "SUCCESS",
              decoded.command?.name == "usage" else {
            throw AntigravityUsageError.unavailable
        }

        return decoded
    }

    private static func nonEmptyMessage(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func mapError(_ message: String) -> AntigravityUsageError {
        let lowered = message.lowercased()
        if lowered.contains("429") || lowered.contains("rate limit") || lowered.contains("too many requests") {
            return .throttled(retryAfter: nil)
        }
        if lowered.contains("please sign in")
            || lowered.contains("sign in")
            || lowered.contains("not logged in")
            || lowered.contains("unauthenticated")
            || lowered.contains("authenticate")
            || lowered.contains("no credentials") {
            return .notSignedIn
        }
        return .unavailable
    }
}
