// Signature of updates (Ed25519). Installed copies only accept a ZIP signed with this key.
//   swift scripts/update-key.swift sign <file>               prints the signature (base64)
//   swift scripts/update-key.swift verify <file> <signature>  checks it with the public key in Sources/Updater.swift
//   swift scripts/update-key.swift create                    makes a key in the keychain (once), prints the public one
// The key comes from UPDATE_KEY (base64, a secret on GitHub) or from the keychain.
import CryptoKit
import Foundation
import Security

let service = "Threepoint Update-Schlüssel"

func fail(_ text: String) -> Never { FileHandle.standardError.write(Data((text + "\n").utf8)); exit(1) }

func stored() -> Curve25519.Signing.PrivateKey? {
    if let text = ProcessInfo.processInfo.environment["UPDATE_KEY"], !text.isEmpty {
        guard let d = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: d) else { fail("UPDATE_KEY is not a key") }
        return key
    }
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecReturnData as String: true]
    var result: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let d = result as? Data else { return nil }
    return try? Curve25519.Signing.PrivateKey(rawRepresentation: d)
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "sign" where args.count == 2:
    guard let key = stored() else { fail("no key") }
    guard let d = FileManager.default.contents(atPath: args[1]), let signature = try? key.signature(for: d) else { fail("can't read \(args[1])") }
    print(signature.base64EncodedString())
case "verify" where args.count == 3:
    guard let source = try? String(contentsOfFile: "Sources/Updater.swift", encoding: .utf8),
          let start = source.range(of: "static let schluessel = \"")?.upperBound,
          let raw = Data(base64Encoded: String(source[start...].prefix { $0 != "\"" })),
          let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { fail("no public key in Sources/Updater.swift") }
    guard let d = FileManager.default.contents(atPath: args[1]), let text = try? String(contentsOfFile: args[2], encoding: .utf8),
          let signature = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { fail("can't read the files") }
    guard key.isValidSignature(signature, for: d) else { fail("the signature does not match") }
case "create":
    let key = stored() ?? {
        let key = Curve25519.Signing.PrivateKey()
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: "threepoint", kSecValueData as String: key.rawRepresentation]
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { fail("can't save the key in the keychain") }
        return key
    }()
    print(key.publicKey.rawRepresentation.base64EncodedString())
default:
    fail("usage: swift scripts/update-key.swift sign <file> | verify <file> <signature> | create")
}
