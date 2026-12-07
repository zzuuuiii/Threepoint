// Update-Signatur (Ed25519). Der private Schlüssel liegt nur im Schlüsselbund dieses Macs, nie auf GitHub.
//   swift werkzeug/signieren.swift schluessel   → legt den Schlüssel an (einmalig) und zeigt den öffentlichen
//   swift werkzeug/signieren.swift <datei>      → gibt die Signatur der Datei aus (Base64)
import CryptoKit
import Foundation
import Security

let dienst = "Threepoint Update-Schlüssel"

func gespeichert() -> Data? {
    let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: dienst,
                            kSecReturnData as String: true]
    var r: CFTypeRef?
    return SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess ? r as? Data : nil
}

func schluessel(anlegen: Bool) -> Curve25519.Signing.PrivateKey {
    if let d = gespeichert(), let k = try? Curve25519.Signing.PrivateKey(rawRepresentation: d) { return k }
    guard anlegen else { FileHandle.standardError.write("Kein Schlüssel. Erst: swift werkzeug/signieren.swift schluessel\n".data(using: .utf8)!); exit(1) }
    let k = Curve25519.Signing.PrivateKey()
    let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: dienst,
                            kSecAttrAccount as String: "threepoint", kSecValueData as String: k.rawRepresentation]
    guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { print("Speichern im Schlüsselbund fehlgeschlagen"); exit(1) }
    return k
}

let args = CommandLine.arguments.dropFirst()
if args.first == "schluessel" {
    print(schluessel(anlegen: true).publicKey.rawRepresentation.base64EncodedString())
} else if let pfad = args.first, let d = FileManager.default.contents(atPath: pfad) {
    print(try schluessel(anlegen: false).signature(for: d).base64EncodedString())
} else {
    print("Aufruf: swift werkzeug/signieren.swift schluessel | <datei>"); exit(1)
}
