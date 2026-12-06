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

    typealias SessionRunner = @Sendable (
        URL,
        [String],
        [String: String],
        TimeInterval,
        @Sendable (CLIJSONSession) async throws -> String?
    ) async throws -> String?

    static let usageSubcommandArguments = ["usage", "--json"]
    static let printFallbackArguments = ["-p", "/usage", "--output-format", "json", "--print-timeout", "15s"]
    static let acpArguments = ["acp"]
    static let planCacheLifetime: TimeInterval = 24 * 60 * 60
    static let planFailureCooldown: TimeInterval = 60 * 60

    private static let initRequestID = 1
    private static let newSessionRequestID = 2
    private static let closeSessionRequestID = 3

    private let executableResolver: @Sendable () -> URL?
    private let environmentProvider: @Sendable () -> [String: String]
    private let timeout: TimeInterval
    private let now: @Sendable () -> Date
    private let commandRunner: CommandRunner
    private let sessionRunner: SessionRunner
    private var prefersPrintFallback = false
    private var cachedPlan: String?
    private var planExpiresAt: Date?

    init(
        executableResolver: @escaping @Sendable () -> URL? = {
            CLIProcessRunner.resolveExecutable(named: "agy")
        },
        environmentProvider: @escaping @Sendable () -> [String: String] = {
            CLIProcessRunner.childEnvironment()
        },
        timeout: TimeInterval = 25,
        now: @escaping @Sendable () -> Date = { Date() },
        commandRunner: @escaping CommandRunner = { executableURL, arguments, environment, timeout in
            try await CLIProcessRunner.run(
                executableURL: executableURL,
                arguments: arguments,
                environment: environment,
                timeout: timeout
            )
        },
        sessionRunner: @escaping SessionRunner = { executableURL, arguments, environment, timeout, drive in
            try await CLIProcessRunner.runJSONSession(
                executableURL: executableURL,
                arguments: arguments,
                environment: environment,
                timeout: timeout,
                drive: drive
            )
        }
    ) {
        self.executableResolver = executableResolver
        self.environmentProvider = environmentProvider
        self.timeout = timeout
        self.now = now
        self.commandRunner = commandRunner
        self.sessionRunner = sessionRunner
    }

    func fetchUsage() async throws -> AntigravityUsageSnapshot {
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

        let parsed = try Self.parse(output)
        let plan = await resolvePlan(
            inlinePlan: parsed.planTier,
            executableURL: executableURL,
            environment: environment
        )
        return AntigravityUsageSnapshot(output: parsed, plan: plan)
    }

    private func resolvePlan(
        inlinePlan: String?,
        executableURL: URL,
        environment: [String: String]
    ) async -> String? {
        let current = now()
        if let direct = AntigravityLimits.planName(tierName: inlinePlan, tierID: nil) {
            cachedPlan = direct
            planExpiresAt = current.addingTimeInterval(Self.planCacheLifetime)
            return direct
        }
        if let expires = planExpiresAt, expires > current {
            return cachedPlan
        }
        do {
            let fetched = try await sessionRunner(
                executableURL,
                Self.acpArguments,
                environment,
                min(timeout, 15)
            ) { session in
                try await Self.queryPlanTier(using: session)
            }
            if let fetched {
                cachedPlan = fetched
                planExpiresAt = current.addingTimeInterval(Self.planCacheLifetime)
            } else {
                planExpiresAt = current.addingTimeInterval(Self.planFailureCooldown)
            }
        } catch {
            planExpiresAt = current.addingTimeInterval(Self.planFailureCooldown)
        }
        return cachedPlan
    }

    static func queryPlanTier(using session: CLIJSONSession) async throws -> String? {
        try session.sendLine(Self.initializeRequestData())
        var requestedSession = false

        for await line in session.lines {
            guard let data = line.data(using: .utf8),
                  let envelope = try? JSONDecoder().decode(AntigravityACPEnvelope.self, from: data),
                  let id = envelope.id else {
                continue
            }

            if id == initRequestID, !requestedSession {
                guard envelope.error == nil else { return nil }
                requestedSession = true
                try session.sendLine(Self.newSessionRequestData())
                continue
            }

            if id == newSessionRequestID {
                guard envelope.error == nil else { return nil }
                if let sessionID = envelope.result?.sessionId {
                    try? session.sendLine(Self.closeSessionRequestData(sessionID: sessionID))
                }
                let tier = envelope.result?.meta?.antigravity?.tier
                return AntigravityLimits.planName(tierName: tier?.name, tierID: tier?.id)
            }
        }
        return nil
    }

    static func initializeRequestData() -> Data {
        let object: [String: Any] = [
            "jsonrpc": "2.0",
            "id": initRequestID,
            "method": "initialize",
            "params": [
                "protocolVersion": 1,
                "clientCapabilities": [
                    "_meta": [
                        "antigravity": [
                            "tier": true,
                        ],
                    ],
                ],
                "clientInfo": [
                    "name": "usage-bar",
                    "version": "1.3",
                ],
            ],
        ]
        return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    static func newSessionRequestData() -> Data {
        let object: [String: Any] = [
            "jsonrpc": "2.0",
            "id": newSessionRequestID,
            "method": "session/new",
            "params": [
                "cwd": FileManager.default.temporaryDirectory.path,
                "mcpServers": [Any](),
            ],
        ]
        return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    static func closeSessionRequestData(sessionID: String) -> Data {
        let object: [String: Any] = [
            "jsonrpc": "2.0",
            "id": closeSessionRequestID,
            "method": "session/close",
            "params": [
                "sessionId": sessionID,
            ],
        ]
        return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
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

private struct AntigravityACPEnvelope: Decodable {
    struct ResultBody: Decodable {
        struct Meta: Decodable {
            struct AntigravityMeta: Decodable {
                struct Tier: Decodable {
                    let id: String?
                    let name: String?
                }

                let tier: Tier?
            }

            let antigravity: AntigravityMeta?
        }

        let sessionId: String?
        let meta: Meta?

        enum CodingKeys: String, CodingKey {
            case sessionId
            case meta = "_meta"
        }
    }

    struct ErrorBody: Decodable {
        let code: Int?
        let message: String?
    }

    let id: Int?
    let result: ResultBody?
    let error: ErrorBody?
}
