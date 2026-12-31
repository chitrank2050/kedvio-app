// Checks the way an installed app will: are the update and its feed signed with the key that app has?
// Usage: swift scripts/check-update.swift appcast.xml Kedvio.dmg <public key>
import CryptoKit
import Foundation

let arguments = CommandLine.arguments
let feed = try String(contentsOfFile: arguments[1], encoding: .utf8)
let update = try Data(contentsOf: URL(fileURLWithPath: arguments[2]))
guard
    let key = Data(base64Encoded: arguments[3]).flatMap({ try? Curve25519.Signing.PublicKey(rawRepresentation: $0) }),
    let updateMatch = feed.firstMatch(of: #/sparkle:edSignature="([^"]+)"/#),
    let updateSignature = Data(base64Encoded: String(updateMatch.1)),
    key.isValidSignature(updateSignature, for: update),
    // Like Sparkle, takes everything before the last signature comment as signed.
    let comment = feed.range(of: "<!-- sparkle-signatures:", options: .backwards),
    let feedMatch = feed[comment.lowerBound...].firstMatch(of: #/edSignature: (\S+)[^>]*-->/#),
    let feedSignature = Data(base64Encoded: String(feedMatch.1)),
    key.isValidSignature(feedSignature, for: Data(feed[..<comment.lowerBound].utf8))
else {
    FileHandle.standardError.write(Data("The update or its feed isn't signed with the key in the app, so no one could install it.\n".utf8))
    exit(1)
}
print("The signatures of the update and its feed match the app's key.")
