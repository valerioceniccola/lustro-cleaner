// verify-update.swift <chiave pubblica> <firma> <file> — controlla la firma EdDSA di un aggiornamento, come farà Sparkle.
import CryptoKit
import Foundation

let args = CommandLine.arguments
guard args.count == 4,
      let keyData = Data(base64Encoded: args[1]), let signature = Data(base64Encoded: args[2]),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
      let file = try? Data(contentsOf: URL(fileURLWithPath: args[3])),
      key.isValidSignature(signature, for: file) else {
    print("Firma non valida.")
    exit(1)
}
print("Firma valida.")
