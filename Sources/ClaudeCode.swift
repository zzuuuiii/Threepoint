import AppKit
import Darwin

// Claude Code überall außerhalb von T3: Terminal, VS Code, JetBrains, Claude-App (Code), Zed …
// Claude Code schreibt jede Sitzung als Protokoll nach <Konfigordner>/projects/<Ordner>/<Sitzung>.jsonl.
// Aus dem Ende des Protokolls lässt sich der Zustand ablesen (arbeitet, Werkzeug, fertig, abgebrochen, Fehler, Limit),
// ohne dass etwas eingerichtet werden muss. Die Hooks ergänzen nur „wartet auf Freigabe“, das nicht im Protokoll steht.
// Konfigordner: ~/.claude und alle ~/.claude-* (z. B. eigene Profile über CLAUDE_CONFIG_DIR).

enum ClaudeCode {
    /// Gleiches Präfix wie die Hook-Dateien, damit eine Sitzung aus beiden Quellen nur einmal zählt
    static let praefix = TerminalSitzungen.praefix

    static var konfigOrdner: [URL] {
        let fm = FileManager.default, home = fm.homeDirectoryForCurrentUser
        var namen = ((try? fm.contentsOfDirectory(atPath: home.path)) ?? []).filter { $0 == ".claude" || $0.hasPrefix(".claude-") }
        if let eigen = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] { namen.append(eigen) }
        return Array(Set(namen.map { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : home.appendingPathComponent($0) }))
            .map { $0.appendingPathComponent("projects") }
            .filter { fm.fileExists(atPath: $0.path) }
    }

    // MARK: Welche Protokolle gerade zählen

    /// Protokolle, die in den letzten 20 Minuten geschrieben wurden. Statt bei jeder Prüfung Hunderte Ordner
    /// durchzugehen: einmal beim Start und danach jede Minute ganz, dazwischen meldet der Beobachter die Änderungen.
    private static var heiss: Set<String> = []
    private static var ganzGeprueft = Date.distantPast

    /// Das erste Mal sofort, danach im Hintergrund: Hunderte Ordner auf dem Hauptthread ließen die Animation ruckeln.
    /// Vereinigt statt ersetzt, weil der Beobachter inzwischen etwas gemeldet haben kann; Altes fällt beim Lesen heraus.
    private static func durchsuchen(_ jetzt: Date) {
        let erstes = ganzGeprueft == .distantPast
        ganzGeprueft = jetzt
        if erstes { heiss = frische(jetzt); return }
        DispatchQueue.global(qos: .utility).async {
            let neu = frische(jetzt)
            DispatchQueue.main.async { heiss.formUnion(neu) }
        }
    }

    private static func frische(_ jetzt: Date) -> Set<String> {
        let fm = FileManager.default
        var neu: Set<String> = []
        for wurzel in konfigOrdner {
            for ordner in (try? fm.contentsOfDirectory(at: wurzel, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
                for u in (try? fm.contentsOfDirectory(at: ordner, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
                where u.pathExtension == "jsonl" {
                    if let m = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                       jetzt.timeIntervalSince(m) < T3Daten.nachlauf { neu.insert(u.path) }
                }
            }
        }
        return neu
    }

    /// Vom Beobachter: diese Dateien haben sich geändert. true, wenn es eine Sitzung außerhalb von T3 betrifft
    /// (dann lohnt sich ein neues Lesen; T3s eigene Protokolle ändern sich beim Arbeiten ständig).
    static func geaendert(_ pfade: [String]) -> Bool {
        var wichtig = false
        for p in pfade where p.hasSuffix(".jsonl") && !p.contains("/subagents/") {
            heiss.insert(p)
            if cache[p]?.t3 != true { wichtig = true }
        }
        return wichtig
    }

    // MARK: Lesen

    private struct Stand {
        var geaendert: Date
        var t3: Bool
        var chat: Chat?
        var cwd: String
    }
    private static var cache: [String: Stand] = [:]
    /// Sitzungen, deren Protokoll gelesen wurde: für sie gilt das Protokoll, nicht die Hook-Datei
    /// (z. B. nach Esc steht im Hook noch „arbeitet“, im Protokoll schon „abgebrochen“)
    private(set) static var bekannt: Set<String> = []

    static func lesen() -> [Chat] {
        let jetzt = Date()
        if jetzt.timeIntervalSince(ganzGeprueft) > 60 { durchsuchen(jetzt) }
        bekannt = []
        var claudes: [String: Bool]? = nil   // Arbeitsordner laufender Claude-Prozesse, erst bei Bedarf
        var ergebnis: [Chat] = []
        for p in heiss {
            let u = URL(fileURLWithPath: p)
            guard let m = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                  jetzt.timeIntervalSince(m) < T3Daten.nachlauf else { heiss.remove(p); cache[p] = nil; continue }
            var s = cache[p]
            if s?.t3 == true { continue }   // T3 zeigt diese Sitzung selbst; der Einstieg ändert sich nie
            if s?.geaendert != m { s = auswerten(u, m); cache[p] = s }
            guard let s, !s.t3 else { continue }
            bekannt.insert(praefix + u.deletingPathExtension().lastPathComponent)
            guard var c = s.chat else { continue }
            // Arbeitet, aber lange nichts geschrieben: nur glauben, wenn Claude in diesem Ordner noch läuft
            // (Fenster zu, abgestürzt). Lange Befehle schreiben minutenlang nichts, deshalb nicht nur die Zeit.
            if c.zustand == .arbeitet, jetzt.timeIntervalSince(m) > 60 {
                if claudes == nil { claudes = laufendeOrdner() }
                // Der Projektordner steht im Namen des Protokollordners; s.cwd wechselt mit jedem cd im Chat
                let projekt = u.deletingLastPathComponent().lastPathComponent
                let lebt = claudes!.isEmpty ? jetzt.timeIntervalSince(m) < 30 * 60
                    : claudes![projekt] != nil || claudes![Self.ordnerName(s.cwd)] != nil
                if !lebt { continue }
            }
            if c.zustand == .fertig || c.zustand == .fehler || c.zustand == .limit {
                guard jetzt.timeIntervalSince(c.seit) < T3Daten.nachlauf else { continue }
            }
            // Wartet auf Freigabe: steht nur in der Hook-Datei
            if c.zustand == .arbeitet, let h = TerminalSitzungen.roh(String(c.id.dropFirst(praefix.count))),
               h["zustand"] as? String == "frage", let f = h["frageSeit"] as? Double, Date(timeIntervalSince1970: f) >= m.addingTimeInterval(-2) {
                c = Chat(id: c.id, titel: c.titel, anbieter: .claude, zustand: .frage, seit: Date(timeIntervalSince1970: f))
                c.ungelesen = true
                c.app = h["app"] as? String ?? s.chat?.app
            } else if let h = TerminalSitzungen.roh(String(c.id.dropFirst(praefix.count))), let app = h["app"] as? String {
                c.app = app
            }
            ergebnis.append(c)
        }
        return ergebnis
    }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()

    /// Das Ende des Protokolls lesen und von hinten den letzten Schritt suchen
    private static func auswerten(_ u: URL, _ m: Date) -> Stand {
        let id = praefix + u.deletingPathExtension().lastPathComponent
        var s = Stand(geaendert: m, t3: false, chat: nil, cwd: "")
        guard let h = try? FileHandle(forReadingFrom: u) else { return s }
        defer { try? h.close() }
        let ende = (try? h.seekToEnd()) ?? 0
        var titel: String?, einstieg: String?, zustand: Zustand?, seit: Date?, werkzeug: String?, gestartet: Date?
        // Erst die letzten 96 KB; stehen dort nur riesige Zeilen (api-request-blob), weiter zurück
        for laenge: UInt64 in [96 * 1024, 4 * 1024 * 1024] where zustand == nil && einstieg != "t3-code" {
            titel = nil; einstieg = nil; seit = nil; werkzeug = nil; gestartet = nil; s.cwd = ""
            try? h.seek(toOffset: ende > laenge ? ende - laenge : 0)
            guard let daten = try? h.readToEnd() else { return s }
            var zeilen = daten.split(separator: UInt8(ascii: "\n"))
            if ende > laenge, !zeilen.isEmpty { zeilen.removeFirst() }   // angeschnittene erste Zeile

            for z in zeilen.reversed() {
                guard let j = try? JSONSerialization.jsonObject(with: Data(z)) as? [String: Any] else { continue }
                let typ = j["type"] as? String ?? ""
                if einstieg == nil, let e = j["entrypoint"] as? String { einstieg = e }
                if s.cwd.isEmpty, let c = j["cwd"] as? String { s.cwd = c }
                if titel == nil, typ == "custom-title" { titel = j["customTitle"] as? String }
                if titel == nil, typ == "ai-title" { titel = j["aiTitle"] as? String }
                let zeit = (j["timestamp"] as? String).flatMap { iso.date(from: $0) }
                let msg = j["message"] as? [String: Any]
                let inhalt = msg?["content"]
                let teile = inhalt as? [[String: Any]] ?? []
                let text = (inhalt as? String) ?? teile.first { $0["type"] as? String == "text" }?["text"] as? String ?? ""

                if zustand == nil {
                    switch typ {
                    case "assistant":
                        if j["isApiErrorMessage"] as? Bool == true {
                            zustand = (j["error"] as? String == "rate_limit" || text.lowercased().contains("limit")) ? .limit : .fehler
                            seit = zeit
                        } else if let tool = teile.last(where: { $0["type"] as? String == "tool_use" }) {
                            zustand = .arbeitet; werkzeug = tool["name"] as? String ?? ""
                        } else if let grund = msg?["stop_reason"] as? String, grund != "tool_use" {
                            zustand = .fertig; seit = zeit
                        } else { zustand = .arbeitet }
                    case "user":
                        if j["isMeta"] as? Bool == true { continue }
                        if text.hasPrefix("[Request interrupted") { zustand = .ruhe; break }
                        if text.hasPrefix("<command-name>") || text.hasPrefix("<local-command") { zustand = .ruhe; break }
                        zustand = .arbeitet   // neue Bitte oder Ergebnis eines Werkzeugs: Claude denkt weiter
                        if teile.contains(where: { $0["type"] as? String == "tool_result" }) == false { gestartet = zeit }
                    case "system":
                        if j["subtype"] as? String == "stop_hook_summary" { zustand = .fertig; seit = zeit }
                    default: break
                    }
                } else if zustand == .arbeitet, gestartet == nil, typ == "user", j["isMeta"] as? Bool != true,
                          !teile.contains(where: { $0["type"] as? String == "tool_result" }), !text.hasPrefix("<") {
                    gestartet = zeit   // Beginn des Laufs: die letzte echte Bitte
                }
                if zustand != nil, einstieg != nil, titel != nil, !s.cwd.isEmpty, zustand != .arbeitet || gestartet != nil { break }
            }
            if ende <= laenge { break }
        }
        // Lange Sitzungen: am Ende stehen oft nur riesige Zeilen ohne Einstieg (z. B. api-request-blob). Dann am Anfang
        // nachsehen, sonst zählt eine T3-Sitzung als zweiter, fremder Claude-Chat
        if einstieg == nil { einstieg = einstiegAmAnfang(u) }
        if einstieg == "t3-code" { s.t3 = true; return s }
        guard let zustand, zustand != .ruhe else { return s }

        let ordner = s.cwd.split(separator: "/").last.map(String.init) ?? "Claude Code"
        var c = Chat(id: id, titel: titel ?? ordner, anbieter: .claude, zustand: zustand,
                     seit: zustand == .arbeitet ? (gestartet ?? m) : (seit ?? m))
        c.ungelesen = zustand != .arbeitet
        c.app = app(einstieg)
        if zustand == .arbeitet {
            c.taetigkeit = werkzeug.map(TerminalSitzungen.taetigkeit) ?? "reasoning"
            c.werkzeug = werkzeug != nil
        }
        s.chat = c
        return s
    }

    /// Der erste Einstieg im Protokoll (steht in den ersten Zeilen)
    private static func einstiegAmAnfang(_ u: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: u) else { return nil }
        defer { try? h.close() }
        guard let d = try? h.read(upToCount: 512 * 1024) else { return nil }
        let text = String(decoding: d, as: UTF8.self)   // abgeschnittenes letztes Zeichen wird ersetzt, stört nicht
        guard let r = text.range(of: #""entrypoint":"([^"]*)""#, options: .regularExpression) else { return nil }
        return String(text[r].dropFirst(14).dropLast())
    }

    /// Wo die Sitzung läuft, damit der Klick dorthin führt (sonst das Terminal aus dem Hook oder das zuletzt benutzte)
    private static func app(_ einstieg: String?) -> String? {
        switch einstieg {
        case "claude-vscode": return ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf", "dev.kiro.desktop"]
            .first { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty } ?? "com.microsoft.VSCode"
        case "claude-desktop": return "com.anthropic.claudefordesktop"
        default: return nil
        }
    }

    // MARK: Laufende Claude-Prozesse

    /// So benennt Claude Code den Protokollordner eines Projekts: alles außer Buchstaben und Ziffern wird „-“
    static func ordnerName(_ pfad: String) -> String {
        String(pfad.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    }

    /// Arbeitsordner aller laufenden Claude-Prozesse (als Protokollordner-Name), auch per npm installiert (node).
    /// Leer, wenn keiner gefunden wurde: dann entscheidet nur die Zeit.
    private static func laufendeOrdner() -> [String: Bool] {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [:] }
        var pids = [pid_t](repeating: 0, count: Int(n) + 32)
        let k = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var ordner: [String: Bool] = [:]
        var name = [CChar](repeating: 0, count: 64), programm = [CChar](repeating: 0, count: 4096)
        for pid in pids.prefix(Int(max(0, k))) where pid > 1 {
            guard proc_name(pid, &name, UInt32(name.count)) > 0 else { continue }
            // Mit dem Installer von Anthropic heißt der Prozess wie seine Version (…/claude/versions/2.1.358)
            if !["claude", "node"].contains(String(cString: name)) {
                guard name[0] >= 48, name[0] <= 57, proc_pidpath(pid, &programm, UInt32(programm.count)) > 0,
                      String(cString: programm).contains("/claude/versions/") else { continue }
            }
            var info = proc_vnodepathinfo()
            let g = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, Int32(MemoryLayout<proc_vnodepathinfo>.size))
            guard g > 0 else { continue }
            let pfad = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            ordner[ordnerName(pfad)] = true
        }
        return ordner
    }
}
