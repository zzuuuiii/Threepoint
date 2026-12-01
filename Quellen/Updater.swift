import AppKit

/// Kleiner Updater: sieht beim Start und einmal am Tag auf GitHub nach einem neueren Release, lädt es auf
/// Wunsch, legt die alte App in den Papierkorb und startet die neue an derselben Stelle (die Hooks bleiben gültig).
/// Das Repository ist privat, deshalb erst die öffentliche Schnittstelle und sonst die GitHub-CLI (`gh`),
/// falls sie angemeldet ist.
final class Updater {
    static let repo = "zzuuuiii/Threepoint"
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    struct Release { let version: String; let tag: String; let zip: URL? }

    /// Gefundenes neueres Release (nil = aktuell oder nicht prüfbar)
    private(set) var neu: Release?
    var beiAenderung: () -> Void = {}
    private var timer: Timer?
    private var laeuft = false

    func starten() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in self?.pruefen() }
        let t = Timer(timeInterval: 24 * 3600, repeats: true) { [weak self] _ in self?.pruefen() }
        t.tolerance = 3600; RunLoop.main.add(t, forMode: .common); timer = t
    }

    func pruefen(fertig: ((Release?) -> Void)? = nil) {
        DispatchQueue.global(qos: .utility).async {
            let r = Self.neuestes().flatMap { Self.neuer($0.version, als: Self.version) ? $0 : nil }
            DispatchQueue.main.async { self.neu = r; self.beiAenderung(); fertig?(r) }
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
                    let a = NSAlert(); a.messageText = "Update ließ sich nicht installieren."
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
        // Öffentlich (falls das Repository einmal öffentlich wird)
        if let u = URL(string: "https://api.github.com/repos/\(repo)/releases/latest"),
           let d = laden(u), let r = lesen(d, oeffentlich: true) { return r }
        // Privat: über die angemeldete GitHub-CLI
        guard let gh, let d = try? ausfuehren(gh, ["api", "repos/\(repo)/releases/latest"]) else { return nil }
        return lesen(d, oeffentlich: false)
    }

    private static func lesen(_ d: Data, oeffentlich: Bool) -> Release? {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let tag = j["tag_name"] as? String, j["draft"] as? Bool != true, j["prerelease"] as? Bool != true else { return nil }
        let asset = (j["assets"] as? [[String: Any]])?.first { $0["name"] as? String == "Threepoint.zip" }
        let zip = oeffentlich ? (asset?["browser_download_url"] as? String).flatMap(URL.init(string:)) : nil
        guard asset != nil else { return nil }
        return Release(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag, tag: tag, zip: zip)
    }

    private static func laden(_ u: URL) -> Data? {
        var req = URLRequest(url: u, timeoutInterval: 20)
        req.setValue("Threepoint", forHTTPHeaderField: "User-Agent")
        var ergebnis: Data?
        let s = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { d, resp, _ in
            if (resp as? HTTPURLResponse)?.statusCode == 200 { ergebnis = d }
            s.signal()
        }.resume()
        s.wait()
        return ergebnis
    }

    /// GUI-Apps kennen den Homebrew-Pfad nicht, deshalb die üblichen Orte direkt
    private static var gh: String? {
        ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"].first { FileManager.default.isExecutableFile(atPath: $0) }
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
        guard p.terminationStatus == 0 else { throw Fehler("\((programm as NSString).lastPathComponent) ist fehlgeschlagen.") }
        return d
    }

    static func austauschen(_ r: Release, ziel: URL) throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("Threepoint-Update-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }   // eigener Temp-Ordner mit dem Download, kein Nutzerinhalt

        let zip = tmp.appendingPathComponent("Threepoint.zip")
        if let u = r.zip {
            guard let d = laden(u) else { throw Fehler("Download fehlgeschlagen.") }
            try d.write(to: zip)
        } else if let gh {
            try ausfuehren(gh, ["release", "download", r.tag, "--repo", repo, "--pattern", "Threepoint.zip", "--dir", tmp.path])
        } else {
            throw Fehler("Das Repository ist privat. Für Updates muss die GitHub-CLI (gh) installiert und angemeldet sein.")
        }

        let entpackt = tmp.appendingPathComponent("neu")
        try ausfuehren("/usr/bin/ditto", ["-x", "-k", zip.path, entpackt.path])
        let app = entpackt.appendingPathComponent("Threepoint.app")
        // Nur eine echte, unversehrte Threepoint-App in der erwarteten Version einsetzen
        guard let b = Bundle(url: app), b.bundleIdentifier == Bundle.main.bundleIdentifier,
              b.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == r.version else {
            throw Fehler("Der Download enthält keine passende Threepoint-App.")
        }
        try ausfuehren("/usr/bin/codesign", ["--verify", "--deep", app.path])
        _ = try? ausfuehren("/usr/bin/xattr", ["-dr", "com.apple.quarantine", app.path])

        // Alte App in den Papierkorb (wiederherstellbar), neue an dieselbe Stelle
        try fm.trashItem(at: ziel, resultingItemURL: nil)
        do { try fm.moveItem(at: app, to: ziel) } catch {
            throw Fehler("Die neue App ließ sich nicht einsetzen. Die alte liegt im Papierkorb.")
        }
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
