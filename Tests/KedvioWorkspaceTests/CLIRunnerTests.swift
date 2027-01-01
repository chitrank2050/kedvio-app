import Foundation
import Testing

@testable import KedvioWorkspace

/// The shared runner, driven by `/bin/sh -c` in place of the CLI, so every failure is real.
@Suite("CLI runner") struct CLIRunnerTests {
    private let shell = URL(fileURLWithPath: "/bin/sh")

    private func message(_ script: String, timeout: KedvioCLI.Timeout = .read, limit: Int = KedvioCLI.defaultLimit) async -> String? {
        do {
            _ = try await KedvioCLI.run(["-c", script], timeout: timeout, executable: shell, limit: limit)
            return nil
        } catch {
            return CLIMessage.text(for: error)
        }
    }

    @Test func timeoutStopsProcessAndSaysSo() async {
        let start = Date()
        let text = await message("sleep 30", timeout: .seconds(1))
        #expect(Date().timeIntervalSince(start) < 15)
        #expect(text?.contains("stopped after 1") == true)
    }

    @Test func stderrHeldOpenDoesNotHang() async throws {
        let start = Date()
        let output = try await KedvioCLI.text(["-c", "(sleep 30 >&2 &); echo ok"], timeout: .read, executable: shell)
        #expect(output.trimmingCharacters(in: .whitespacesAndNewlines) == "ok")
        #expect(Date().timeIntervalSince(start) < 15)
    }

    @Test func failureSurfacesLastStderrLine() async {
        #expect(await message("echo first >&2; echo \"the real reason\" >&2; exit 3") == "The real reason.")
    }

    @Test func signalIsNotReportedAsTimeout() async {
        let text = await message("kill -9 $$", timeout: .seconds(20))
        #expect(text?.contains("signal 9") == true)
        #expect(text?.contains("after 20") == false)
    }

    @Test func cancellationTerminatesProcess() async throws {
        let pidFile = scratch.appendingPathComponent("kedvio-cancel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: pidFile) }
        let task = Task {
            try await KedvioCLI.run(["-c", "echo $$ > '\(pidFile.path)'; exec sleep 30"], timeout: .read, executable: shell)
        }
        var pid: pid_t?
        for _ in 0..<250 where pid == nil {
            try await Task.sleep(nanoseconds: 40_000_000)
            if let text = try? String(contentsOf: pidFile, encoding: .utf8) {
                pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        let started = try #require(pid)
        task.cancel()
        let result = await task.result
        guard case .failure(let error) = result else {
            Issue.record("a cancelled run returned output")
            return
        }
        #expect(error is CancellationError)
        #expect(CLIMessage.text(for: error).isEmpty)
        var alive = true
        for _ in 0..<100 where alive {
            alive = kill(started, 0) == 0
            if alive { try await Task.sleep(nanoseconds: 100_000_000) }
        }
        #expect(!alive)
    }

    /// Cancelling between the check and the launch used to let the command run on to its end.
    @Test func cancellingDuringLaunchStopsTheProcess() async throws {
        for attempt in 0..<60 {
            let runner = ProcessRunner(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["30"], timeout: 60, limit: 1024)
            let run = Task.detached { try await runner.runOnItsOwnThread() }
            try await Task.sleep(for: .microseconds(attempt * 40))
            let start = ContinuousClock.now
            runner.cancel()
            let result = try await run.value
            let time = ContinuousClock.now - start
            #expect(result.cancelled)
            #expect(time < .seconds(15))
            if time >= .seconds(15) { return }
        }
    }

    @Test func outputCapEnforced() async {
        let text = await message("head -c 5000000 /dev/zero", limit: 4 * 1_048_576)
        #expect(text?.contains("4 MB") == true)
    }

    @Test func missingCLIMessage() {
        #expect(CLIMessage.text(for: CoreCatalogue.Failure.missingCLI) == "Install the Kedvio CLI to load your tool configuration.")
    }

    @Test func decodingErrorNamesField() {
        struct Needs: Decodable { let y: Int }
        do {
            _ = try JSONDecoder().decode(Needs.self, from: Data(#"{"x":1}"#.utf8))
            Issue.record("decoded without the field")
        } catch {
            let text = CLIMessage.text(for: error)
            #expect(text.contains("`y`"))
            #expect(text.hasPrefix("Kedvio couldn't read the CLI's output"))
        }
    }

    @Test func decodeWrapsDecodingErrorWithCommand() async {
        struct Needs: Decodable { let y: Int }
        do {
            _ = try await KedvioCLI.decode(Needs.self, ["-c", #"printf '{"x":1}'"#], timeout: .read, executable: shell)
            Issue.record("decoded without the field")
        } catch {
            #expect((error as? CLIError)?.kind == .decoding)
            #expect(CLIMessage.text(for: error).contains("`y`"))
        }
    }

    @Test func timeoutTokens() {
        #expect(KedvioCLI.Timeout.read.seconds == 20)
        #expect(KedvioCLI.Timeout.slowRead.seconds == 60)
        #expect(KedvioCLI.Timeout.heavy.seconds == 180)
        #expect(KedvioCLI.Timeout.write.seconds == 120)
        #expect(KedvioCLI.Timeout.seconds(3).seconds == 3)
    }

    @Test func honoursKEDVIO_CLIOverride() throws {
        setenv("KEDVIO_CLI", "/bin/sh", 1)
        defer { unsetenv("KEDVIO_CLI") }
        #expect(try CoreCatalogue.resolveExecutable().path.hasSuffix("sh"))
    }
}
