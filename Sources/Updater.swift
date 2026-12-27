import AppKit
import CryptoKit

/// Kleiner Updater: sieht beim Start und einmal am Tag auf GitHub nach einem neueren Release, lädt es auf
/// Wunsch, ersetzt die alte App (ohne Papierkorb) und startet die neue an derselben Stelle (die Hooks bleiben gültig).
final class Updater {
    static let repo = "zzuuuiii/Threepoint"
    /// Öffentlicher Teil des Update-Schlüssels (scripts/sign.swift). Nur damit signierte Downloads werden installiert.
    static let schluessel = "xeshd3syiVaVZ6vmi+ikHh3ntqGhyoboi9WD+dxCE0k="
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    struct Release { let version: String; let zip: URL; let signatur: URL }

    /// Gefundenes neueres Release (nil = aktuell oder nicht prüfbar)
    private(set) var neu: Release?
    private var timer: Timer?
    private var laeuft = false

    func starten() {
        ersteSuche(nach: 15)
        let t = Timer(timeInterval: 24 * 3600, repeats: true) { [weak self] _ in self?.pruefen() }
        t.tolerance = 3600; RunLoop.main.add(t, forMode: .common); timer = t
    }

    /// Direkt nach der Anmeldung fehlt oft noch das Netz: dann stündlich wieder versuchen, nicht erst am nächsten Tag
    private func ersteSuche(nach sekunden: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + sekunden) { [weak self] in
            self?.pruefen { _, erreicht in if !erreicht { self?.ersteSuche(nach: 3600) } }
        }
    }

    /// erreicht: false, wenn GitHub nicht antwortete (offline o. Ä.)
    func pruefen(fertig: ((Release?, _ erreicht: Bool) -> Void)? = nil) {
        DispatchQueue.global(qos: .utility).async {
            let neuestes = Self.neuestes()
            let r = neuestes.flatMap { Self.neuer($0.version, als: Self.version) ? $0 : nil }
            DispatchQueue.main.async {
                // Konnte GitHub nicht erreicht werden, bleibt ein schon gefundenes Update erhalten
                if neuestes != nil { self.neu = r }
                fertig?(self.neu ?? r, neuestes != nil)
            }
        }
    }

    /// Lädt, prüft und tauscht die App aus, dann Neustart. Fehler meldet ein Hinweisfenster.
    func installieren() {
        guard let r = neu, !laeuft else { return }
        laeuft = true
        DispatchQueue.global(qos: .userInitiated).async {
            let ergebnis = Result { try Self.austauschen(r, ziel: Bundle.main.bundleURL) }
            DispatchQueue.main.async {
                self.laeuft = false
                switch ergebnis {
                case .success: Self.neuStarten()
                case .failure(let e):
                    let a = NSAlert(); a.messageText = L("Update ließ sich nicht installieren.", "The update could not be installed.")
                    a.informativeText = e.localizedDescription; a.runModal()
                }
            }
        }
    }

    // MARK: Suchen

    static func neuer(_ a: String, als b: String) -> Bool {
        func teile(_ s: String) -> [Int] { s.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
        let x = teile(a), y = teile(b)
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    private static func neuestes() -> Release? {
        guard let u = URL(string: "https://api.github.com/repos/\(repo)/releases/latest"), let d = laden(u),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let tag = j["tag_name"] as? String, j["draft"] as? Bool != true, j["prerelease"] as? Bool != true,
              let assets = j["assets"] as? [[String: Any]] else { return nil }
        func url(_ name: String) -> URL? {
            (assets.first { $0["name"] as? String == name }?["browser_download_url"] as? String).flatMap(URL.init(string:))
        }
        // Ein Release ohne Signatur gilt noch nicht als Update (es wird erst nach dem Signieren angeboten)
        guard let zip = url("Threepoint.zip"), let sig = url("Threepoint.zip.sig") else { return nil }
        return Release(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag, zip: zip, signatur: sig)
    }

    private static func laden(_ u: URL) -> Data? {
        var req = URLRequest(url: u, timeoutInterval: 20)
        req.setValue("Threepoint", forHTTPHeaderField: "User-Agent")
        var ergebnis: Data?
        let s = DispatchSemaphore(value: 0)
        Net.session.dataTask(with: req) { d, resp, _ in
            if (resp as? HTTPURLResponse)?.statusCode == 200 { ergebnis = d }
            s.signal()
        }.resume()
        s.wait()
        return ergebnis
    }

    // MARK: Austauschen

    private struct Fehler: LocalizedError {
        let errorDescription: String?
        init(_ s: String) { errorDescription = s }
    }

    @discardableResult
    private static func ausfuehren(_ programm: String, _ argumente: [String]) throws -> Data {
        let p = Process(), aus = Pipe()
        p.executableURL = URL(fileURLWithPath: programm)
        p.arguments = argumente
        p.standardOutput = aus; p.standardError = FileHandle.nullDevice
        try p.run()
        let d = aus.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Fehler(L("\((programm as NSString).lastPathComponent) ist fehlgeschlagen.", "\((programm as NSString).lastPathComponent) failed.")) }
        return d
    }

    static func austauschen(_ r: Release, ziel: URL) throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("Threepoint-Update-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }   // eigener Temp-Ordner mit dem Download, kein Nutzerinhalt

        let zip = tmp.appendingPathComponent("Threepoint.zip")
        guard let d = laden(r.zip), let s = laden(r.signatur) else { throw Fehler(L("Download fehlgeschlagen.", "Download failed.")) }
        // Nur installieren, was mit dem Update-Schlüssel signiert ist (schützt auch, falls das GitHub-Konto übernommen wird)
        guard let roh = Data(base64Encoded: schluessel), let k = try? Curve25519.Signing.PublicKey(rawRepresentation: roh),
              let sig = Data(base64Encoded: String(decoding: s, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)),
              k.isValidSignature(sig, for: d) else {
            throw Fehler(L("Die Signatur des Updates stimmt nicht. Es wurde nichts installiert.", "The update signature is invalid. Nothing was installed."))
        }
        try d.write(to: zip)

        let entpackt = tmp.appendingPathComponent("neu")
        try ausfuehren("/usr/bin/ditto", ["-x", "-k", zip.path, entpackt.path])
        let app = entpackt.appendingPathComponent("Threepoint.app")
        // Nur eine echte, unversehrte Threepoint-App in der erwarteten Version einsetzen
        guard let b = Bundle(url: app), b.bundleIdentifier == Bundle.main.bundleIdentifier,
              b.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == r.version else {
            throw Fehler(L("Der Download enthält keine passende Threepoint-App.", "The download does not contain a matching Threepoint app."))
        }
        try ausfuehren("/usr/bin/codesign", ["--verify", "--deep", app.path])
        _ = try? ausfuehren("/usr/bin/xattr", ["-dr", "com.apple.quarantine", app.path])

        // Alte App beiseitelegen, neue an dieselbe Stelle, danach alte entfernen (nicht in den Papierkorb)
        let ablage = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: ziel, create: true)
        let alt = ablage.appendingPathComponent(ziel.lastPathComponent)
        try fm.moveItem(at: ziel, to: alt)
        do { try fm.moveItem(at: app, to: ziel) } catch {
            // Alte App zurückholen, damit nicht gar keine mehr da ist
            if (try? fm.moveItem(at: alt, to: ziel)) != nil {
                try? fm.removeItem(at: ablage)
                throw Fehler(L("Die neue App ließ sich nicht einsetzen. Die alte ist unverändert geblieben.", "The new app could not be put in place. The old one was left unchanged."))
            }
            throw Fehler(L("Die neue App ließ sich nicht einsetzen.", "The new app could not be put in place."))
        }
        try? fm.removeItem(at: ablage)
    }

    /// Neue App starten, sobald diese beendet ist
    private static func neuStarten() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \(getpid()) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", Bundle.main.bundleURL.path]
        try? p.run()
        NSApp.terminate(nil)
    }
}
