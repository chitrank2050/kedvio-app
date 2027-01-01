import Foundation

/// A failed `kedvio` run, carrying the CLI's own explanation as one sentence.
struct CLIError: LocalizedError, Equatable {
    enum Kind: Equatable, Sendable {
        /// The CLI exited with a non-zero status; `message` is its own reason.
        case failed(status: Int32)
        /// The deadline fired and Kedvio stopped the run.
        case timedOut(seconds: Int)
        /// The process stopped on a signal Kedvio did not send (a crash or an outside kill).
        case signal(Int32)
        /// More output than the caller accepts.
        case tooLarge
        /// The executable could not be started.
        case launch
        /// The output was not what the app expected.
        case decoding
    }

    var kind: Kind = .failed(status: 1)
    let message: String
    var errorDescription: String? { message }

    init(message: String) {
        self.message = message
    }

    init(_ kind: Kind, message: String) {
        self.kind = kind
        self.message = message
    }

    var timedOut: Bool { if case .timedOut = kind { true } else { false } }
}

/// Runs `kedvio` off the main thread and returns its standard output. Every call names a timeout;
/// cancelling the calling task terminates the process.
enum KedvioCLI {
    /// How long a call may run before Kedvio stops it.
    enum Timeout: Sendable, Equatable {
        /// Quick queries: status, lists, versions (20 s).
        case read
        /// Reads that scan a lot of data (60 s).
        case slowRead
        /// Map, pack, benchmark, learn dry run (180 s).
        case heavy
        /// Anything that changes state: apply, connect, update (120 s).
        case write
        case seconds(TimeInterval)

        var seconds: TimeInterval {
            switch self {
            case .read: 20
            case .slowRead: 60
            case .heavy: 180
            case .write: 120
            case .seconds(let value): value
            }
        }
    }

    static let defaultLimit = 4 * 1_048_576

    static func run(
        _ arguments: [String], in directory: String? = nil, timeout: Timeout, executable: URL? = nil,
        acceptFailureOutput: Bool = false, limit: Int = defaultLimit
    ) async throws -> Data {
        try Task.checkCancellation()
        let executable = try executable ?? CoreCatalogue.resolveExecutable()
        let runner = ProcessRunner(
            executable: executable, arguments: arguments,
            directory: directory.map { URL(fileURLWithPath: $0) },
            timeout: timeout.seconds, limit: limit)
        let result: ProcessRunner.Result
        do {
            result = try await withTaskCancellationHandler {
                try await runner.runOnItsOwnThread()
            } onCancel: {
                runner.cancel()
            }
        } catch is ProcessRunner.LaunchFailure {
            throw CLIError(.launch, message: "Kedvio couldn't start the CLI at \(executable.path).")
        }
        if result.cancelled || Task.isCancelled { throw CancellationError() }
        let command = CoreCatalogue.label(arguments)
        if result.overflow {
            throw CLIError(
                .tooLarge, message: "`\(command)` returned more than \(ProcessRunner.size(limit)) of output; save it to a file instead.")
        }
        if result.timedOut {
            throw CLIError(
                .timedOut(seconds: Int(timeout.seconds)),
                message: "`\(command)` stopped after \(Int(timeout.seconds)) s.")
        }
        if let signal = result.signal {
            throw CLIError(.signal(signal), message: "`\(command)` stopped (signal \(signal)).")
        }
        guard result.status == 0 || (acceptFailureOutput && !result.output.isEmpty) else {
            throw CLIError(
                .failed(status: result.status),
                message: CoreCatalogue.sentence(result.errorSummary) ?? "`\(command)` exited with status \(result.status).")
        }
        return result.output
    }

    static func text(
        _ arguments: [String], in directory: String? = nil, timeout: Timeout,
        executable: URL? = nil
    ) async throws -> String {
        String(
            decoding: try await run(
                arguments, in: directory, timeout: timeout, executable: executable,
                acceptFailureOutput: true), as: UTF8.self)
    }

    static func decode<T: Decodable>(
        _ type: T.Type, _ arguments: [String], in directory: String? = nil,
        timeout: Timeout, executable: URL? = nil
    ) async throws -> T {
        let data = try await run(arguments, in: directory, timeout: timeout, executable: executable)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(T.self, from: data)
        } catch let error as DecodingError {
            throw CLIError(.decoding, message: CLIMessage.decoding(error, command: CoreCatalogue.label(arguments)))
        }
    }

    /// The shell form of a command, for command chips and the pasteboard. A shell reads bytes, so
    /// both steps do too: as characters, a combining mark in a file name hides the quote before it.
    static func display(_ arguments: [String]) -> String {
        arguments.map { needsQuotes($0) ? "'" + $0.replacingOccurrences(of: "'", with: "'\\''", options: .literal) + "'" : $0 }.joined(
            separator: " ")
    }

    private static let plainBytes = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_./,:=@%+~".utf8)

    /// Whether a shell would read anything but plain text in it. `<folder>` stands for a value
    /// still to be filled in, so it stays bare.
    static func needsQuotes(_ argument: String) -> Bool {
        if ["<folder>", "<file>"].contains(argument) { return false }
        return argument.isEmpty || !argument.utf8.allSatisfy(plainBytes.contains)
    }
}

/// The one way to turn a failure into words for the person: the CLI's own reason when it gave one.
enum CLIMessage {
    static func text(for error: Error) -> String {
        switch error {
        case let failure as CoreCatalogue.Failure:
            return failure.reason
        case let cli as CLIError:
            return CoreCatalogue.sentence(cli.message) ?? cli.message
        case let decodingError as DecodingError:
            return decoding(decodingError, command: nil)
        case is CancellationError:
            return ""
        default:
            return error.localizedDescription
        }
    }

    /// "Kedvio couldn't read the CLI's `kedvio map` output (field `x`). Update Kedvio or the CLI."
    static func decoding(_ error: DecodingError, command: String?) -> String {
        let source = command.map { "the CLI's `\($0)` output" } ?? "the CLI's output"
        let path: [CodingKey]
        switch error {
        case .keyNotFound(let key, let context): path = context.codingPath + [key]
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context): path = context.codingPath
        @unknown default: path = []
        }
        let field = path.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
        let detail = field.isEmpty ? "" : " (field `\(field)`)"
        return "Kedvio couldn't read \(source)\(detail). Update Kedvio or the CLI."
    }
}

/// The one place the app starts a process: output and error drained on their own threads, a
/// deadline that is reported only when it fired, termination on cancel (SIGTERM, then SIGKILL
/// after 2 s), and a bounded wait for pipes a spawned daemon keeps open.
final class ProcessRunner: @unchecked Sendable {
    struct Result: Sendable {
        var output = Data()
        var status: Int32 = 0
        /// Set when the process stopped on a signal Kedvio did not send.
        var signal: Int32?
        var timedOut = false
        var cancelled = false
        var overflow = false
        var errorSummary = ""
    }

    enum LaunchFailure: Error { case couldNotStart }

    private let executable: URL
    private let arguments: [String]
    private let directory: URL?
    private let timeout: TimeInterval
    private let limit: Int
    private let lock = NSLock()
    private var process: Process?
    private var stopping = false
    private var timedOut = false
    private var cancelled = false
    /// The run is over, so a reader whose pipe is still held open stops waiting.
    private var abandoned = false

    init(executable: URL, arguments: [String], directory: URL? = nil, timeout: TimeInterval, limit: Int) {
        self.executable = executable
        self.arguments = arguments
        self.directory = directory
        self.timeout = timeout
        self.limit = limit
    }

    static func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .binary)
    }

    private enum StopReason { case cancel, timeout, overflow }

    /// Stops the run because the caller cancelled it.
    func cancel() { stop(.cancel) }

    /// SIGTERM, then SIGKILL after 2 s. Records why only when it actually stopped a running process,
    /// so a deadline that fires just after a normal exit is never reported as a timeout.
    private func stop(_ reason: StopReason) {
        lock.lock()
        if reason == .cancel { cancelled = true }
        guard let process, process.isRunning, !stopping else {
            lock.unlock()
            return
        }
        stopping = true
        if reason == .timeout { timedOut = true }
        let pid = process.processIdentifier
        lock.unlock()
        kill(pid, SIGTERM)
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 2)
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }

    /// Waits without blocking a shared thread, which could hold up everything else.
    func runOnItsOwnThread() async throws -> Result {
        try await withCheckedThrowingContinuation { done in
            Thread.detachNewThread { done.resume(with: Swift.Result { try self.run() }) }
        }
    }

    /// Blocks until the process exits (and its pipes drain, at most 2 s after that).
    func run() throws -> Result {
        let process = Process()
        let output = Pipe()
        let errors = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        if let directory { process.currentDirectoryURL = directory }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }

        lock.lock()
        if cancelled {
            lock.unlock()
            return Result(cancelled: true)
        }
        self.process = process
        lock.unlock()

        do { try process.run() } catch { throw LaunchFailure.couldNotStart }
        // A cancel that came while the process was starting found nothing to stop.
        if lock.withLock({ cancelled }) { stop(.cancel) }

        let buffer = Buffer(limit: limit)
        let errorBuffer = Buffer(limit: 16_384, truncate: true)
        let drained = DispatchGroup()
        // Readers block on their pipes, so each gets its own thread: on the shared pool they can
        // sit unscheduled behind other blocked work and miss the drain window below.
        drained.enter()
        Thread.detachNewThread { [self] in
            drain(output) { chunk in
                if buffer.append(chunk) { return true }
                stop(.overflow)
                return false
            }
            drained.leave()
        }
        drained.enter()
        Thread.detachNewThread { [self] in
            drain(errors) { errorBuffer.append($0) }
            drained.leave()
        }

        // This thread keeps the time itself: on the shared pool, a busy Mac can fire a deadline late.
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            stop(.timeout)
            exited.wait()
        }
        // A process the CLI started (a tool's own daemon) can keep a pipe open; don't wait on it for long.
        _ = drained.wait(timeout: .now() + 2)

        lock.lock()
        defer { lock.unlock() }
        abandoned = true
        var result = Result()
        result.output = buffer.data
        result.overflow = buffer.overflowed
        result.cancelled = cancelled
        result.errorSummary = errorBuffer.summary
        result.timedOut = timedOut && !cancelled && !result.overflow
        result.status = process.terminationStatus
        if process.terminationReason == .uncaughtSignal, !stopping {
            result.signal = process.terminationStatus
        }
        return result
    }

    /// Reads `pipe` until it ends, `keep` has had enough, or the run is over. A plain read would wait
    /// for as long as a daemon holds the other end.
    private func drain(_ pipe: Pipe, keep: (Data) -> Bool) {
        let descriptor = pipe.fileHandleForReading.fileDescriptor
        var bytes = [UInt8](repeating: 0, count: 65_536)
        while !lock.withLock({ abandoned }) {
            var wait = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&wait, 1, 250)
            if ready == 0 || (ready < 0 && errno == EINTR) { continue }
            guard ready > 0 else { return }
            let count = read(descriptor, &bytes, bytes.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0, keep(Data(bytes[..<count])) else { return }
        }
    }

    /// Bytes collected on a reader thread.
    private final class Buffer: @unchecked Sendable {
        private var storage = Data()
        private var over = false
        private let limit: Int
        private let truncate: Bool
        private let lock = NSLock()

        init(limit: Int, truncate: Bool = false) {
            self.limit = limit
            self.truncate = truncate
        }

        /// False once the limit is passed (and the caller should stop the process).
        func append(_ chunk: Data) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if storage.count + chunk.count > limit {
                if truncate {
                    storage.append(chunk.prefix(limit - storage.count))
                    return true
                }
                over = true
                return false
            }
            storage.append(chunk)
            return true
        }

        var data: Data {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        var overflowed: Bool {
            lock.lock()
            defer { lock.unlock() }
            return over
        }

        /// The line that says what went wrong: the first `error…` line (clap ends with usage and a
        /// hint to try --help), else the last line.
        var summary: String {
            let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return lines.first { $0.lowercased().hasPrefix("error") } ?? lines.last ?? ""
        }
    }
}

/// Shared load state for a page backed by one CLI call.
enum LoadState<Value> {
    case idle, loading
    case loaded(Value)
    case failed(String)

    var value: Value? { if case .loaded(let v) = self { v } else { nil } }
    var isLoading: Bool { if case .loading = self { true } else { false } }
    var failure: String? { if case .failed(let message) = self { message } else { nil } }
}

/// The workspace folder used by Map, Pack and Learn, remembered between launches.
enum ContextWorkspace {
    static let key = "contextWorkspace"
    static var initial: String {
        UserDefaults.standard.string(forKey: key) ?? ""
    }
    static func remember(_ path: String) { UserDefaults.standard.set(path, forKey: key) }
}
