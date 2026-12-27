import AppKit

// Quellen außer T3 Code: Claude Code im Terminal (Hooks) und weitere Agenten über ihre Sitzungsdateien.

// MARK: Claude Code im Terminal (über Hooks in ~/.claude/settings.json)

enum TerminalSitzungen {
    static let ordner = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Threepoint/Sitzungen")
    static let praefix = "term:"
    /// Die laufende App selbst, egal wo sie liegt (Programme-Ordner oder anderswo)
    static let programm = Bundle.main.executablePath ?? "/Applications/Threepoint.app/Contents/MacOS/threepoint"
    static let ereignisse = ["UserPromptSubmit", "PreToolUse", "PostToolUse", "Notification", "Stop", "SessionEnd"]

    /// Aufruf als Hook: Ereignis von stdin lesen und den Stand der Sitzung schreiben. Keine Ausgabe,
    /// sonst landet sie im Chat. In T3 gestartete Sitzungen zeigt Threepoint schon aus T3s Datenbank.
    static func hook() -> Never {
        let env = ProcessInfo.processInfo.environment
        guard env["T3CODE_THREAD_ID"] == nil,
              let ein = try? FileHandle.standardInput.readToEnd(),
              let j = try? JSONSerialization.jsonObject(with: ein) as? [String: Any],
              let id = j["session_id"] as? String, let ereignis = j["hook_event_name"] as? String,
              id.range(of: #"^[A-Za-z0-9-]+$"#, options: .regularExpression) != nil else { exit(0) }
        let datei = ordner.appendingPathComponent("\(id).json")
        if ereignis == "SessionEnd" { try? FileManager.default.removeItem(at: datei); exit(0) }
        var s = (try? Data(contentsOf: datei)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let jetzt = Date().timeIntervalSince1970
        let alt = s["zustand"] as? String
        switch ereignis {
        case "UserPromptSubmit": s["zustand"] = "arbeitet"; s["seit"] = jetzt; s["taetigkeit"] = "reasoning"
        case "PreToolUse":
            // Ein Werkzeug startet: 3D-Drehung
            if alt != "arbeitet" { s["zustand"] = "arbeitet"; if alt != "frage" { s["seit"] = jetzt } }
            s["taetigkeit"] = taetigkeit(j["tool_name"] as? String ?? "")
        case "PostToolUse":
            // Werkzeug fertig, Claude denkt weiter: zurück zum Laufband
            if alt != "arbeitet" { s["zustand"] = "arbeitet"; if alt != "frage" { s["seit"] = jetzt } }
            s["taetigkeit"] = "reasoning"
        case "Notification":
            let typ = j["notification_type"] as? String ?? ""
            let text = (j["message"] as? String ?? "").lowercased()
            guard typ == "permission_prompt" || typ == "agent_needs_input" || (typ.isEmpty && text.contains("permission")) else { exit(0) }
            s["zustand"] = "frage"; s["frageSeit"] = jetzt
        case "Stop": s["zustand"] = "fertig"; s["ende"] = jetzt
        default: exit(0)
        }
        s["cwd"] = j["cwd"] as? String ?? s["cwd"] ?? ""
        if let app = env["__CFBundleIdentifier"] { s["app"] = app }
        if let pid = claudeProzess() { s["pid"] = Int(pid) }
        s["stand"] = jetzt
        try? FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: s) { try? d.write(to: datei, options: .atomic) }
        exit(0)
    }

    /// Claude Code selbst: der erste Elternprozess, der keine Shell ist (Hooks laufen über sh -c)
    private static func claudeProzess() -> pid_t? {
        var pid = getppid()
        for _ in 0..<4 {
            guard pid > 1, let (name, eltern) = prozess(pid) else { return nil }
            if !["sh", "bash", "zsh", "dash", "fish"].contains(name) { return pid }
            pid = eltern
        }
        return nil
    }

    private static func prozess(_ pid: pid_t) -> (String, pid_t)? {
        var info = kinfo_proc(), groesse = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &groesse, nil, 0) == 0, groesse > 0 else { return nil }
        let name = withUnsafeBytes(of: info.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return (name, info.kp_eproc.e_ppid)
    }

    /// Lebt der Prozess noch? Ohne gemerkten Prozess (ältere Einträge) gilt er als lebendig
    private static func lebt(_ s: [String: Any]) -> Bool {
        guard let pid = s["pid"] as? Int, pid > 1 else { return true }
        return kill(pid_t(pid), 0) == 0 || errno != ESRCH
    }

    /// Werkzeug von Claude Code → dieselben Tätigkeiten wie in T3 (für „Bearbeitet Dateien“ usw.)
    static func taetigkeit(_ werkzeug: String) -> String {
        switch werkzeug {
        case "Bash", "BashOutput", "KillShell": "command_execution"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": "file_change"
        case "Read", "Grep", "Glob", "LS": "lesen"
        case "WebSearch", "WebFetch": "web_search"
        case "Task", "Agent": "subagent"
        default: werkzeug.hasPrefix("mcp__") ? "mcp_tool_call" : "dynamic_tool"
        }
    }

    static func lesen() -> [Chat] {
        guard let dateien = try? FileManager.default.contentsOfDirectory(at: ordner, includingPropertiesForKeys: nil) else { return [] }
        let jetzt = Date()
        return dateien.compactMap { u -> Chat? in
            guard u.pathExtension == "json", let d = try? Data(contentsOf: u),
                  let s = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
            let stand = Date(timeIntervalSince1970: s["stand"] as? Double ?? 0)
            // Abgestürzte oder geschlossene Sitzungen melden kein Ende: nach einem Tag aufräumen
            if jetzt.timeIntervalSince(stand) > 86400 { try? FileManager.default.removeItem(at: u); return nil }
            let ordnerName = ((s["cwd"] as? String) ?? "").split(separator: "/").last.map(String.init) ?? "Terminal"
            let z: Zustand, seit: Date
            switch s["zustand"] as? String {
            case "arbeitet":
                // Fenster geschlossen oder abgestürzt: weg. Mit Esc abgebrochen meldet Claude Code kein Stop,
                // daher nach 30 Minuten ohne jedes Lebenszeichen vergessen
                guard lebt(s), jetzt.timeIntervalSince(stand) < 30 * 60 else { return nil }
                z = .arbeitet; seit = Date(timeIntervalSince1970: s["seit"] as? Double ?? 0)
            case "frage":
                guard lebt(s), jetzt.timeIntervalSince(stand) < 3 * 3600 else { return nil }
                z = .frage; seit = Date(timeIntervalSince1970: s["frageSeit"] as? Double ?? 0)
            case "fertig":
                seit = Date(timeIntervalSince1970: s["ende"] as? Double ?? 0)
                guard jetzt.timeIntervalSince(seit) < T3Daten.nachlauf else { return nil }
                z = .fertig
            default: return nil
            }
            var c = Chat(id: praefix + u.deletingPathExtension().lastPathComponent, titel: ordnerName,
                         anbieter: .claude, zustand: z, seit: seit)
            c.ungelesen = z != .arbeitet
            c.app = s["app"] as? String
            if z == .arbeitet {
                c.taetigkeit = s["taetigkeit"] as? String
                c.werkzeug = c.taetigkeit != nil && c.taetigkeit != "reasoning"
            }
            return c
        }
    }

    /// Hook-Datei einer Sitzung, roh
    static func roh(_ sitzung: String) -> [String: Any]? {
        guard sitzung.range(of: #"^[A-Za-z0-9-]+$"#, options: .regularExpression) != nil,
              let d = try? Data(contentsOf: ordner.appendingPathComponent("\(sitzung).json")) else { return nil }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }

    /// Terminal-App der Sitzung nach vorn holen
    static func oeffnen(_ id: String) {
        let datei = ordner.appendingPathComponent("\(id.dropFirst(praefix.count)).json")
        let s = (try? Data(contentsOf: datei)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let bundle = s?["app"] as? String ?? "com.apple.Terminal"
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first {
            app.activate()
        } else if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            NSWorkspace.shared.openApplication(at: u, configuration: .init())
        }
    }

    // Hooks eintragen und entfernen; vorher eine Sicherung der Datei

    /// settings.json jedes Claude-Konfigordners: ~/.claude, alle ~/.claude-* mit Inhalt und CLAUDE_CONFIG_DIR
    static var einstellungen: [URL] {
        let fm = FileManager.default, home = fm.homeDirectoryForCurrentUser
        var namen = ((try? fm.contentsOfDirectory(atPath: home.path)) ?? []).filter { $0.hasPrefix(".claude-") }
            .map { home.appendingPathComponent($0) }
            .filter { fm.fileExists(atPath: $0.appendingPathComponent("settings.json").path) || fm.fileExists(atPath: $0.appendingPathComponent("projects").path) }
        if let eigen = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], eigen.hasPrefix("/") { namen.append(URL(fileURLWithPath: eigen)) }
        // ~/.claude auch dann, wenn es fehlt, solange kein anderer Konfigordner da ist
        let standard = home.appendingPathComponent(".claude")
        if namen.isEmpty || fm.fileExists(atPath: standard.path) { namen.insert(standard, at: 0) }
        var gesehen: Set<String> = []
        return namen.filter { gesehen.insert($0.standardizedFileURL.path).inserted }.map { $0.appendingPathComponent("settings.json") }
    }
    private static func istUnser(_ h: Any) -> Bool {
        ((h as? [String: Any])?["hooks"] as? [[String: Any]])?.contains { ($0["command"] as? String)?.contains("threepoint\" --hook") == true } == true
    }

    /// Fehlt die App (gelöscht oder verschoben), bleibt der Hook still, statt in Claude Code Fehler zu melden
    static var befehl: String { "\"\(programm)\" --hook 2>/dev/null || true" }

    /// Eingetragen, aber für einen anderen Ort der App (z. B. nach dem Verschieben): neu eintragen.
    /// Ist es in einem Konfigordner eingeschaltet, auch in später dazugekommenen (z. B. CLAUDE_CONFIG_DIR) eintragen,
    /// sonst bleibt der Schalter aus und Rückfragen aus dem neuen Ordner fehlen
    static func pfadPruefen() {
        let alle = einstellungen
        if alle.contains(where: { eingerichtet($0) }) {
            for datei in alle where !eingerichtet(datei) { _ = einrichten(true, datei) }
        }
        for datei in alle {
            guard eingerichtet(datei), let d = try? Data(contentsOf: datei),
                  let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let hooks = j["hooks"] as? [String: Any] else { continue }
            let aktuell = ereignisse.allSatisfy { e in
                (hooks[e] as? [Any])?.contains { ((($0 as? [String: Any])?["hooks"] as? [[String: Any]]) ?? []).contains { $0["command"] as? String == befehl } } == true
            }
            if !aktuell { _ = einrichten(true, datei) }
        }
    }

    /// Claude Code installiert (dann lohnt sich der Hinweis im Menü)
    static var claudeInstalliert: Bool {
        let h = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(h)/.local/bin/claude", "\(h)/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .contains { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// In allen vorhandenen Konfigordnern eingetragen
    static var eingerichtet: Bool { einstellungen.allSatisfy { eingerichtet($0) } }

    private static func eingerichtet(_ datei: URL) -> Bool {
        guard let d = try? Data(contentsOf: datei),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let hooks = j["hooks"] as? [String: Any] else { return false }
        return ereignisse.allSatisfy { (hooks[$0] as? [Any])?.contains(where: istUnser) == true }
    }

    @discardableResult
    static func einrichten(_ an: Bool) -> Bool {
        var ok = true
        for datei in einstellungen where !eingerichtet(datei) || !an { if !einrichten(an, datei) { ok = false } }
        return ok
    }

    private static func einrichten(_ an: Bool, _ datei: URL) -> Bool {
        let fm = FileManager.default
        var j: [String: Any] = [:]
        if let d = try? Data(contentsOf: datei) {
            guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return false }  // unlesbar: nicht anfassen
            j = o
            let sicherung = ordner.deletingLastPathComponent().appendingPathComponent("Sicherung")
            try? fm.createDirectory(at: sicherung, withIntermediateDirectories: true)
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH-mm-ss"
            let konfig = datei.deletingLastPathComponent().lastPathComponent.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            try? d.write(to: sicherung.appendingPathComponent("\(konfig) settings \(f.string(from: Date())).json"))
        }
        var hooks = j["hooks"] as? [String: Any] ?? [:]
        for e in ereignisse {
            var liste = (hooks[e] as? [Any] ?? []).filter { !istUnser($0) }
            if an { liste.append(["hooks": [["type": "command", "command": befehl, "timeout": 5]]]) }
            hooks[e] = liste.isEmpty ? nil : liste
        }
        j["hooks"] = hooks.isEmpty ? nil : hooks
        guard let d = try? JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]) else { return false }
        try? fm.createDirectory(at: datei.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Ist settings.json ein Verweis (z. B. aus Dotfiles), das Ziel schreiben statt den Verweis zu ersetzen
        return (try? d.write(to: datei.resolvingSymlinksInPath(), options: .atomic)) != nil
    }
}

// MARK: Kommandozeilen-Agenten (über ihre Sitzungsdateien)

/// Viele Agenten schreiben während der Arbeit laufend in eine Sitzungsdatei. Wird gerade geschrieben, arbeitet
/// der Chat; danach gilt er eine Weile als fertig. Nichts muss eingerichtet werden. Ob ein Agent auf eine Freigabe
/// wartet, steht nicht verlässlich in den Dateien, daher nur diese zwei Zustände.
enum DateiSitzungen {
    struct Quelle {
        let anbieter: Anbieter
        let praefix: String
        /// Ordner unter ~ und darunter die Pfadteile bis zur Sitzung, „*“ als Platzhalter
        let wurzel: String
        let muster: [String]
        /// So lange nach der letzten Änderung gilt die Sitzung noch als arbeitend (Agenten schreiben nicht bei jedem Gedanken)
        var ruhe: TimeInterval = 25
        /// App, die beim Klick nach vorn kommt (sonst das Terminal)
        var app: String? = nil
    }

    static let quellen: [Quelle] = [
        // Codex CLI und Codex-App, ein Ordner je Tag (nur heute und gestern ansehen, siehe dateien())
        Quelle(anbieter: .codex, praefix: "codex:", wurzel: ".codex/sessions", muster: ["*.jsonl"], ruhe: 12, app: "com.openai.codex"),
        Quelle(anbieter: .gemini, praefix: "gemini:", wurzel: ".gemini/tmp", muster: ["*", "chats", "*.json"]),
        Quelle(anbieter: .andere(name: "Antigravity"), praefix: "agy:", wurzel: ".gemini/antigravity/conversations", muster: ["*"]),
        Quelle(anbieter: .andere(name: "Qwen Code"), praefix: "qwen:", wurzel: ".qwen/tmp", muster: ["*", "chats", "*.json"]),
        Quelle(anbieter: .opencode, praefix: "opencode:", wurzel: ".local/share/opencode/storage/message", muster: ["*"]),
        Quelle(anbieter: .copilot, praefix: "copilot:", wurzel: ".copilot/session-state", muster: ["*"]),
        Quelle(anbieter: .cursor, praefix: "cursor:", wurzel: ".cursor/chats", muster: ["*", "*"]),
        Quelle(anbieter: .andere(name: "Droid"), praefix: "droid:", wurzel: ".factory/sessions", muster: ["*"]),
        Quelle(anbieter: .goose, praefix: "goose:", wurzel: ".local/share/goose/sessions", muster: ["*"]),
    ]

    static func quelle(_ id: String) -> Quelle? { quellen.first { id.hasPrefix($0.praefix) } }

    /// Pfade passend zum Muster (kurze Ordnerlisten, keine tiefe Suche)
    private static func dateien(_ q: Quelle, _ jetzt: Date) -> [URL] {
        let fm = FileManager.default
        var basis = [fm.homeDirectoryForCurrentUser.appendingPathComponent(q.wurzel)]
        if q.anbieter == .codex {
            let k = Calendar.current
            basis = [jetzt, jetzt.addingTimeInterval(-86400)].map { d in
                let c = k.dateComponents([.year, .month, .day], from: d)
                return basis[0].appendingPathComponent(String(format: "%04d/%02d/%02d", c.year!, c.month!, c.day!))
            }
        }
        var stufe = basis
        for teil in q.muster {
            if !teil.contains("*") { stufe = stufe.map { $0.appendingPathComponent(teil) }; continue }
            stufe = stufe.flatMap { ordner -> [URL] in
                ((try? fm.contentsOfDirectory(at: ordner, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
                    .filter { fnmatch(teil, $0.lastPathComponent, 0) == 0 }
            }
        }
        return stufe
    }

    /// Titel einmal je Sitzung aus dem Anfang der Datei (Arbeitsordner), sonst der Name des Agenten
    private static var titel: [String: String] = [:]
    private static func titel(_ u: URL, _ q: Quelle) -> String {
        if let t = titel[u.path] { return t }
        var t = q.anbieter.name
        var datei = u
        var istOrdner: ObjCBool = false
        if FileManager.default.fileExists(atPath: u.path, isDirectory: &istOrdner), istOrdner.boolValue {
            datei = (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil))?.first { $0.pathExtension.hasPrefix("json") } ?? u
        }
        if let h = try? FileHandle(forReadingFrom: datei), let kopf = try? h.read(upToCount: 16_384) {
            try? h.close()
            let text = String(decoding: kopf, as: UTF8.self)
            if let r = text.range(of: #""(cwd|projectPath|project_path|directory|workdir|workspace|workspaceRoot)"\s*:\s*"[^"]+""#, options: .regularExpression),
               let pfad = text[r].split(separator: "\"").last, let name = pfad.split(separator: "/").last {
                t = String(name)
            }
        }
        if titel.count > 500 { titel.removeAll() }
        titel[u.path] = t
        return t
    }

    static func lesen() -> [Chat] {
        let jetzt = Date()
        var ergebnis: [String: Chat] = [:]
        for q in quellen {
            for u in dateien(q, jetzt) {
                guard var m = (try? u.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey])).flatMap({ $0.contentModificationDate }) else { continue }
                // Sitzungsordner: die Änderungszeit des Ordners ändert sich nur beim Anlegen von Dateien, nicht beim
                // Schreiben hinein, deshalb die jüngste Datei darin nehmen
                if (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    let innen = (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
                    m = innen.compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max() ?? m
                }
                let alter = jetzt.timeIntervalSince(m)
                guard alter < T3Daten.nachlauf else { continue }
                // Datenbanken schreiben nebenher in -wal/-shm: alles zu einer Sitzung zusammenfassen
                var name = u.lastPathComponent
                for endung in ["-wal", "-shm", "-journal"] where name.hasSuffix(endung) { name = String(name.dropLast(endung.count)) }
                let haupt = u.deletingLastPathComponent().appendingPathComponent(name)
                let id = q.praefix + (haupt.deletingPathExtension().lastPathComponent == "store" || haupt.lastPathComponent == "events.jsonl"
                    ? haupt.deletingLastPathComponent().lastPathComponent : haupt.deletingPathExtension().lastPathComponent)
                let arbeitet = alter < q.ruhe
                if let alt = ergebnis[id], alt.seit >= m, alt.zustand == .arbeitet || !arbeitet { continue }
                var c = Chat(id: id, titel: titel(haupt, q), anbieter: q.anbieter, zustand: arbeitet ? .arbeitet : .fertig, seit: m)
                c.ungelesen = !arbeitet
                ergebnis[id] = c
            }
        }
        return Array(ergebnis.values)
    }

    static let terminals: Set<String> = ["com.mitchellh.ghostty", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty",
                                         "com.github.wez.wezterm", "io.alacritty", "com.apple.Terminal"]

    /// Angesehen, sobald die eigene App oder ein Terminal vorne ist
    static func istVorn(_ id: String, _ vorn: String?) -> Bool {
        guard let vorn, let q = quelle(id) else { return false }
        return vorn == q.app || terminals.contains(vorn)
    }

    /// Die App der Sitzung nach vorn holen: eigene App (z. B. Codex), sonst das zuletzt benutzte Terminal
    static func oeffnen(_ id: String) {
        let ws = NSWorkspace.shared
        if let b = quelle(id)?.app {
            if let a = NSRunningApplication.runningApplications(withBundleIdentifier: b).first { a.activate(); return }
        }
        if let a = terminals.sorted().lazy.compactMap({ NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }).first { a.activate(); return }
        if let u = ws.urlForApplication(withBundleIdentifier: "com.apple.Terminal") { ws.openApplication(at: u, configuration: .init()) }
    }
}
