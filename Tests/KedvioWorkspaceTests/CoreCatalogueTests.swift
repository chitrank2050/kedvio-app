import Foundation
import Testing

@testable import KedvioWorkspace

@Suite struct ErrorText {
    @Test func sentenceDropsLeadIn() {
        #expect(CoreCatalogue.sentence("Error managing metrics: state is invalid") == "State is invalid.")
        #expect(CoreCatalogue.sentence("error: unexpected argument '--x' found") == "Unexpected argument '--x' found.")
        #expect(CoreCatalogue.sentence("Already a sentence.") == "Already a sentence.")
        #expect(CoreCatalogue.sentence("") == nil)
        #expect(CoreCatalogue.sentence("Error: ") == nil)
    }

    @Test func labelDropsOptions() {
        #expect(CoreCatalogue.label(["metrics", "transcripts", "--client", "claude", "status"]) == "kedvio metrics transcripts")
        #expect(CoreCatalogue.label(["--version"]) == "kedvio")
    }
}

/// Runs `/bin/sh -c` in place of the CLI, so each failure is real but needs no kedvio.
@Suite struct RunFailures {
    private let shell = URL(fileURLWithPath: "/bin/sh")

    private func failure(_ script: String, timeout: KedvioCLI.Timeout = .seconds(8), limit: Int = 1_048_576) -> CoreCatalogue.Failure? {
        do {
            _ = try CoreCatalogue.run(["-c", script], executable: shell, timeout: timeout, limit: limit)
            return nil
        } catch {
            return error as? CoreCatalogue.Failure
        }
    }

    @Test func statusWithoutErrorOutput() {
        #expect(failure("exit 3")?.reason == "Exited with status 3.")
    }

    @Test func keepsTheErrorLine() {
        #expect(failure("echo 'Error reading x: broken' >&2; exit 1")?.reason == "Broken.")
    }

    /// clap prints usage and a --help hint after the error; the error line wins.
    @Test func prefersTheErrorOverTheHint() {
        let script =
            "printf \"error: unexpected argument '--y' found\\n\\nUsage: kedvio\\n\\nFor more information, try '--help'.\\n\" >&2; exit 2"
        #expect(failure(script)?.reason == "Unexpected argument '--y' found.")
    }

    @Test func timesOut() {
        guard case .timedOut(1) = failure("sleep 30", timeout: .seconds(1)) else {
            Issue.record("expected a timeout")
            return
        }
    }

    @Test func crashIsNotATimeout() {
        guard case .failed = failure("kill -9 $$") else {
            Issue.record("a process killed at once is not a timeout")
            return
        }
    }

    @Test func tooMuchOutput() {
        #expect(failure("head -c 4000 /dev/zero", limit: 1000)?.reason.contains("more than") == true)
    }

    @Test func success() throws {
        let data = try CoreCatalogue.run(["-c", "printf ok"], executable: shell, timeout: .read)
        #expect(String(decoding: data, as: UTF8.self) == "ok")
    }
}
