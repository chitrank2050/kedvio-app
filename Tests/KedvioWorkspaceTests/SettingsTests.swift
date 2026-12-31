import Foundation
import Testing

@testable import KedvioWorkspace

@Suite("Settings") struct SettingsTests {
    /// `kedvio metrics status` from CLI 0.4.14 (the command has no `--json`).
    private let metricsSample = """
        Metrics recording: enabled
        Stored events: 4

        """

    /// `kedvio manage query --kind measurement-settings --json` from CLI 0.4.14, trimmed.
    private let measurementSample = #"""
        {"data":{"claude":{"error":null,"history":"existing","report":{"accepted":5565,"adapter":"claude_code","enabled":true,"schema":1},"sourceRoot":"/Users/me/.claude/projects"},"codex":{"error":null,"history":null,"report":{"accepted":0,"adapter":"codex_native","enabled":false,"schema":1},"sourceRoot":null},"outputRecording":true,"rtkResetAvailable":false},"executable":"/usr/local/bin/kedvio","kind":"measurement-settings","root":"/Users/me/Library/Application Support/Kedvio","schema":1}
        """#

    @Test func decodesMetricsStatus() {
        #expect(MetricsStatus.parse(metricsSample) == MetricsStatus(recording: true, storedEvents: 4))
        #expect(
            MetricsStatus.parse("Metrics recording: disabled\nStored events: 12,345\n")
                == MetricsStatus(recording: false, storedEvents: 12_345))
        #expect(MetricsStatus.parse("Metrics recording: enabled\n") == nil)
        #expect(MetricsStatus.unreadable.contains("kedvio metrics status"))
    }

    @Test func decodesMeasurementSettings() throws {
        let settings = try MeasurementSettings.decode(Data(measurementSample.utf8))
        #expect(settings.outputRecording)
        #expect(TranscriptAccounting(settings.claude) == .on)
        #expect(TranscriptAccounting(settings.codex) == .off)
        let noReport = #"{"data":{"claude":{},"codex":{"report":null},"outputRecording":false},"kind":"measurement-settings","schema":1}"#
        let older = try MeasurementSettings.decode(Data(noReport.utf8))
        #expect(TranscriptAccounting(older.claude) == .unavailable)
        #expect(!older.outputRecording)
        let future = #"{"data":{"claude":{},"codex":{},"outputRecording":false},"kind":"measurement-settings","schema":2}"#
        #expect(throws: CoreCatalogue.Failure.self) { try MeasurementSettings.decode(Data(future.utf8)) }
    }

    @Test func themeDescriptionMatchesChoices() {
        // Every choice the control offers is either named or is the default the sentence describes.
        let text = SettingsModel.themeDescription
        #expect(text.contains("macOS"))
        for choice in AppearanceChoice.allCases where choice != .system {
            #expect(text.contains(choice.title))
        }
        #expect(AppearanceChoice.allCases.map(\.title) == ["System", "Light", "Dark"])
        #expect(!text.contains("Graphite") && !text.contains("Paper"))
    }

    @Test func recordingSwitchReflectsStoredState() {
        #expect(SettingsModel.recordingSwitch(stored: false, requested: RecordingChange(enabled: true)) == false)
        #expect(SettingsModel.recordingSwitch(stored: true, requested: RecordingChange(enabled: false)) == true)
        #expect(SettingsModel.recordingSwitch(stored: true, requested: nil) == true)
    }

    @Test func sectionsOrder() {
        #expect(SettingsSection.allCases.map(\.rawValue) == ["General", "Measurement", "Saved outputs", "Updates", "About", "Uninstall"])
    }

    @Test func transcriptCopyMatchesInAppConsent() {
        // Both ways are in the app; nothing points at the CLI for it.
        #expect(TranscriptAccounting.off.detail.contains("Context window"))
        #expect(!TranscriptAccounting.off.detail.contains("CLI"))
        #expect(TranscriptAccounting.on.detail.contains("never prompts, replies or file contents"))
    }

    @MainActor @Test func updateCheckReadsLastLine() {
        #expect(
            UpdateCheck.from(output: "Checking for Kedvio CLI updates...\nKedvio CLI 0.4.14 is the latest release.\n")
                == .result("Kedvio CLI 0.4.14 is the latest release."))
        #expect(
            UpdateCheck.from(output: "Checking for Kedvio CLI updates...\nCould not check for updates: offline\n")
                == .failed("Could not check for updates: offline"))
    }

    @Test func statusKeepsDataWhileRefreshing() {
        let date = Date(timeIntervalSince1970: 1_796_600_000)
        #expect(SettingsModel.status(loading: true, checked: date, issue: nil, hasData: true) == .refreshing)
        #expect(SettingsModel.status(loading: false, checked: date, issue: "boom", hasData: true) == .failed("boom"))
        #expect(SettingsModel.status(loading: false, checked: date, issue: "boom", hasData: false) == .checked(date))
        #expect(SettingsModel.status(loading: true, checked: nil, issue: nil, hasData: false) == .none)
    }
}
