import AppKit

// Quellen außer T3 Code: Claude Code im Terminal (Hooks) und Codex CLI (Sitzungsdateien).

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
                         anbieter: .claude, zustand: z, seit: seit, limitBis: nil)
            c.ungelesen = z != .arbeitet
            c.app = s["app"] as? String
            if z == .arbeitet {
                c.taetigkeit = s["taetigkeit"] as? String
                c.werkzeug = c.taetigkeit != nil && c.taetigkeit != "reasoning"
            }
            return c
        }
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

    static let einstellungen = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
    private static func istUnser(_ h: Any) -> Bool {
        ((h as? [String: Any])?["hooks"] as? [[String: Any]])?.contains { ($0["command"] as? String)?.contains("threepoint\" --hook") == true } == true
    }

    /// Fehlt die App (gelöscht oder verschoben), bleibt der Hook still, statt in Claude Code Fehler zu melden
    static var befehl: String { "\"\(programm)\" --hook 2>/dev/null || true" }

    /// Eingetragen, aber für einen anderen Ort der App (z. B. nach dem Verschieben): neu eintragen
    static func pfadPruefen() {
        guard eingerichtet, let d = try? Data(contentsOf: einstellungen),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let hooks = j["hooks"] as? [String: Any] else { return }
        let aktuell = ereignisse.allSatisfy { e in
            (hooks[e] as? [Any])?.contains { ((($0 as? [String: Any])?["hooks"] as? [[String: Any]]) ?? []).contains { $0["command"] as? String == befehl } } == true
        }
        if !aktuell { einrichten(true) }
    }

    static var eingerichtet: Bool {
        guard let d = try? Data(contentsOf: einstellungen),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let hooks = j["hooks"] as? [String: Any] else { return false }
        return ereignisse.allSatisfy { (hooks[$0] as? [Any])?.contains(where: istUnser) == true }
    }

    @discardableResult
    static func einrichten(_ an: Bool) -> Bool {
        let fm = FileManager.default
        var j: [String: Any] = [:]
        if let d = try? Data(contentsOf: einstellungen) {
            guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return false }  // unlesbar: nicht anfassen
            j = o
            let sicherung = ordner.deletingLastPathComponent().appendingPathComponent("Sicherung")
            try? fm.createDirectory(at: sicherung, withIntermediateDirectories: true)
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH-mm-ss"
            try? d.write(to: sicherung.appendingPathComponent("claude settings \(f.string(from: Date())).json"))
        }
        var hooks = j["hooks"] as? [String: Any] ?? [:]
        for e in ereignisse {
            var liste = (hooks[e] as? [Any] ?? []).filter { !istUnser($0) }
            if an { liste.append(["hooks": [["type": "command", "command": befehl, "timeout": 5]]]) }
            hooks[e] = liste.isEmpty ? nil : liste
        }
        j["hooks"] = hooks.isEmpty ? nil : hooks
        guard let d = try? JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]) else { return false }
        try? fm.createDirectory(at: einstellungen.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Ist settings.json ein Verweis (z. B. aus Dotfiles), das Ziel schreiben statt den Verweis zu ersetzen
        return (try? d.write(to: einstellungen.resolvingSymlinksInPath(), options: .atomic)) != nil
    }
}

enum CodexSitzungen {
    static let ordner = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions")
    static let praefix = "codex:"
    static var vorhanden: Bool { FileManager.default.fileExists(atPath: ordner.path) }

    /// Eine Sitzung, in die gerade geschrieben wird, arbeitet; danach gilt sie 20 Minuten als fertig.
    /// Ob Codex auf eine Freigabe wartet, steht nicht zuverlässig in der Datei (unbestätigt), daher nur diese zwei Zustände.
    static func lesen() -> [Chat] {
        let fm = FileManager.default, jetzt = Date()
        // Nur die Tagesordner von heute und gestern (JJJJ/MM/TT)
        let k = Calendar.current
        let tage = [jetzt, jetzt.addingTimeInterval(-86400)].map { d -> URL in
            let c = k.dateComponents([.year, .month, .day], from: d)
            return ordner.appendingPathComponent(String(format: "%04d/%02d/%02d", c.year!, c.month!, c.day!))
        }
        var chats: [Chat] = []
        for tag in tage {
            guard let dateien = try? fm.contentsOfDirectory(at: tag, includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey]) else { continue }
            for u in dateien where u.pathExtension == "jsonl" {
                guard let r = try? u.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey]),
                      let m = r.contentModificationDate else { continue }
                let alter = jetzt.timeIntervalSince(m)
                guard alter < T3Daten.nachlauf else { continue }
                var titel = "Codex"
                if let h = try? FileHandle(forReadingFrom: u), let kopf = try? h.read(upToCount: 16_384) {
                    try? h.close()
                    if let erste = String(data: kopf, encoding: .utf8)?.split(separator: "\n").first,
                       let j = try? JSONSerialization.jsonObject(with: Data(erste.utf8)) as? [String: Any],
                       let cwd = ((j["payload"] as? [String: Any])?["cwd"] ?? j["cwd"]) as? String,
                       let name = cwd.split(separator: "/").last { titel = String(name) }
                }
                let arbeitet = alter < 12
                var c = Chat(id: praefix + u.deletingPathExtension().lastPathComponent, titel: titel, anbieter: .codex,
                             zustand: arbeitet ? .arbeitet : .fertig, seit: arbeitet ? (r.creationDate ?? m) : m, limitBis: nil)
                c.ungelesen = !arbeitet
                c.app = "com.apple.Terminal"
                chats.append(c)
            }
        }
        return chats
    }
}
