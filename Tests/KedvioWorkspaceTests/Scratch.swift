import Foundation

/// One temporary folder for every file the tests write, removed when the test process exits.
let scratch: URL = {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kedvio-tests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    atexit { try? FileManager.default.removeItem(at: scratch) }
    return folder
}()
