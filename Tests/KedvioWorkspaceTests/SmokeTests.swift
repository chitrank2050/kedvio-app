import Testing

@testable import KedvioWorkspace

@Test func modelWindowDefaults() {
    #expect(ContextTuning.modelWindow(model: "claude-opus-5-5", reported: nil) == 1_000_000)
    #expect(ContextTuning.modelWindow(model: "claude-haiku-5-5", reported: nil) == 200_000)
    #expect(ContextTuning.modelWindow(model: nil, reported: 272_000) == 272_000)
}
