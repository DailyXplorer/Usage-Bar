import Darwin
import Foundation

enum CLIProcessError: LocalizedError, Equatable {
    case executableNotFound(String)
    case launchFailed(String)
    case timedOut
    case unexpectedTermination(status: Int32, stderr: String)

    var errorDescription: String? {
        switch self {
        case .executableNotFound(let name):
            return "\(name) CLI not found."
        case .launchFailed(let message):
            return "Could not start CLI: \(message)"
        case .timedOut:
            return "CLI request timed out."
        case .unexpectedTermination(let status, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "CLI exited with status \(status)."
            }
            return trimmed
        }
    }
}

struct CLIProcessOutput: Sendable, Equatable {
    let stdout: Data
    let stderr: Data
    let terminationStatus: Int32

    var stdoutString: String {
        String(decoding: stdout, as: UTF8.self)
    }

    var stderrString: String {
        String(decoding: stderr, as: UTF8.self)
    }
}

struct CLIJSONSession: Sendable {
    let lines: AsyncStream<String>
    let sendLine: @Sendable (Data) throws -> Void
    let closeInput: @Sendable () -> Void
    let readStderr: @Sendable () -> String
}

enum CLIProcessRunner {
    static func searchDirectories(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [String] {
        var directories: [String] = []
        if let rawPath = environment["PATH"], !rawPath.isEmpty {
            directories.append(contentsOf: rawPath.split(separator: ":").map(String.init))
        }
        let standard = [
            home.appendingPathComponent(".local/bin").path,
            "/opt/homebrew/bin",
            "/usr/local/bin",
            home.appendingPathComponent(".npm-global/bin").path,
            home.appendingPathComponent(".volta/bin").path,
            home.appendingPathComponent(".bun/bin").path,
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin",
        ]
        directories.append(contentsOf: standard)

        var seen = Set<String>()
        return directories.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func resolveExecutable(
        named name: String,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> URL? {
        if name.contains("/") {
            let expanded = (name as NSString).expandingTildeInPath
            return fileManager.isExecutableFile(atPath: expanded)
                ? URL(fileURLWithPath: expanded)
                : nil
        }
        for directory in searchDirectories(environment: environment, home: home) {
            let candidate = URL(fileURLWithPath: directory, isDirectory: true)
                .appendingPathComponent(name)
            if fileManager.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    static func childEnvironment(
        base: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        stripping removedKeys: Set<String> = []
    ) -> [String: String] {
        var env = base
        for key in removedKeys {
            env.removeValue(forKey: key)
        }
        env["PATH"] = searchDirectories(environment: base, home: home).joined(separator: ":")
        if env["HOME"] == nil || env["HOME"]?.isEmpty == true {
            env["HOME"] = home.path
        }
        return env
    }

    static func run(
        executableURL: URL,
        arguments: [String],
        environment: [String: String]? = nil,
        workingDirectory: URL = FileManager.default.temporaryDirectory,
        timeout: TimeInterval = 20
    ) async throws -> CLIProcessOutput {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectory
        process.environment = environment ?? childEnvironment()

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let state = ProcessLifecycleBox(process: process)

        do {
            try process.run()
        } catch {
            throw CLIProcessError.launchFailed(error.localizedDescription)
        }

        let stdoutBox = DataCollectorBox()
        let stderrBox = DataCollectorBox()
        let ioGroup = DispatchGroup()

        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            stdoutBox.store(stdoutPipe.fileHandleForReading.readDataToEndOfFile())
            ioGroup.leave()
        }

        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            stderrBox.store(stderrPipe.fileHandleForReading.readDataToEndOfFile())
            ioGroup.leave()
        }

        let timeoutTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(max(0.1, timeout) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            state.markTimedOutAndTerminate()
        }
        defer { timeoutTask.cancel() }

        let status: Int32 = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    process.waitUntilExit()
                    ioGroup.wait()
                    continuation.resume(returning: process.terminationStatus)
                }
            }
        } onCancel: {
            state.terminateIfRunning()
        }

        if Task.isCancelled {
            throw CancellationError()
        }
        if state.didTimeOut {
            throw CLIProcessError.timedOut
        }

        return CLIProcessOutput(
            stdout: stdoutBox.read(),
            stderr: stderrBox.read(),
            terminationStatus: status
        )
    }

    static func runJSONSession<Result: Sendable>(
        executableURL: URL,
        arguments: [String],
        environment: [String: String]? = nil,
        workingDirectory: URL = FileManager.default.temporaryDirectory,
        timeout: TimeInterval = 20,
        drive: @Sendable (CLIJSONSession) async throws -> Result
    ) async throws -> Result {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectory
        process.environment = environment ?? childEnvironment()

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let state = ProcessLifecycleBox(process: process)

        do {
            try process.run()
        } catch {
            throw CLIProcessError.launchFailed(error.localizedDescription)
        }

        _ = fcntl(stdinPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        let stderrBox = DataCollectorBox()
        DispatchQueue.global(qos: .utility).async {
            stderrBox.store(stderrPipe.fileHandleForReading.readDataToEndOfFile())
        }

        let lines = AsyncStream<String> { continuation in
            DispatchQueue.global(qos: .utility).async {
                let handle = stdoutPipe.fileHandleForReading
                var buffer = Data()
                let newline = UInt8(ascii: "\n")
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    buffer.append(chunk)
                    while let index = buffer.firstIndex(of: newline) {
                        let lineData = buffer[..<index]
                        buffer.removeSubrange(...index)
                        let line = String(decoding: lineData, as: UTF8.self)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !line.isEmpty {
                            continuation.yield(line)
                        }
                    }
                }
                if !buffer.isEmpty {
                    let tail = String(decoding: buffer, as: UTF8.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !tail.isEmpty {
                        continuation.yield(tail)
                    }
                }
                continuation.finish()
            }
        }

        let inputHandle = stdinPipe.fileHandleForWriting
        let session = CLIJSONSession(
            lines: lines,
            sendLine: { payload in
                var framed = payload
                framed.append(UInt8(ascii: "\n"))
                try inputHandle.write(contentsOf: framed)
            },
            closeInput: {
                try? inputHandle.close()
            },
            readStderr: {
                String(decoding: stderrBox.read(), as: UTF8.self)
            }
        )

        let timeoutTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(max(0.1, timeout) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            state.markTimedOutAndTerminate()
        }
        defer {
            timeoutTask.cancel()
            try? inputHandle.close()
            state.terminateIfRunning()
        }

        do {
            return try await withTaskCancellationHandler {
                try await drive(session)
            } onCancel: {
                state.terminateIfRunning()
            }
        } catch {
            if Task.isCancelled {
                throw CancellationError()
            }
            if state.didTimeOut {
                throw CLIProcessError.timedOut
            }
            throw error
        }
    }
}

private final class DataCollectorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func store(_ newData: Data) {
        lock.lock()
        data = newData
        lock.unlock()
    }

    func read() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

private final class ProcessLifecycleBox: @unchecked Sendable {
    private let lock = NSLock()
    private let process: Process
    private var timedOut = false

    init(process: Process) {
        self.process = process
    }

    var didTimeOut: Bool {
        lock.lock()
        defer { lock.unlock() }
        return timedOut
    }

    func markTimedOutAndTerminate() {
        lock.lock()
        timedOut = true
        lock.unlock()
        terminateIfRunning()
    }

    func terminateIfRunning() {
        guard process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.0) { [process] in
            if process.isRunning, pid > 0 {
                _ = Darwin.kill(pid, SIGKILL)
            }
        }
    }
}
