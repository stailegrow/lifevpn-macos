// Verify a release signature using the existing app-pinned public trust anchor.
// Arguments: product, version, lowercase SHA-256, .sig path, public key base64.
// No private key is read or printed.
import CryptoKit
import Foundation

let args = CommandLine.arguments
guard args.count == 6,
      args[3].count == 64,
      args[3].unicodeScalars.allSatisfy({ "0123456789abcdef".unicodeScalars.contains($0) }),
      let encoded = try? String(contentsOfFile: args[4], encoding: .utf8),
      let signature = Data(base64Encoded: encoded.trimmingCharacters(in: .whitespacesAndNewlines)),
      let raw = Data(base64Encoded: args[5]),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else {
    FileHandle.standardError.write(Data("Invalid release signature verification inputs.\n".utf8))
    exit(2)
}
let message = Data("LifeVPN-update-v1\n\(args[1])\n\(args[2])\n\(args[3])\n".utf8)
guard key.isValidSignature(signature, for: message) else {
    FileHandle.standardError.write(Data("Publisher signature verification failed.\n".utf8))
    exit(1)
}
print("Publisher signature verified against the app-pinned Ed25519 public key.")
