import CryptoKit
import Foundation

let args = CommandLine.arguments
let archive = try Data(contentsOf: URL(fileURLWithPath: args[1]), options: .mappedIfSafe)
let key = try Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded: args[2])!)
guard key.isValidSignature(Data(base64Encoded: args[3])!, for: archive) else {
  fputs("Signing key does not match the app's SUPublicEDKey\n", stderr)
  exit(1)
}
