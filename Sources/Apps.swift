import AppKit

// Chat-Apps ohne eigene Dateien (Gemini, ChatGPT, Claude, Perplexity …) erkennt Threepoint über die Bedienungshilfen:
// Solange in ihrem Fenster ein Stopp-Knopf steht, entsteht gerade eine Antwort. Verschwindet er, ist sie fertig.
// Braucht die Freigabe unter Datenschutz & Sicherheit → Bedienungshilfen; ohne sie bleibt diese Quelle still.

final class ChatApps {
    static let praefix = "app:"

    /// Bekannte Apps: Bundle-ID → Name. Andere mit gleichem Namen zählen auch (falls sich die ID ändert).
    static let bekannt: [String: String] = [
        "com.google.GeminiMacOS": "Gemini",
        "com.openai.chat": "ChatGPT",
        "com.anthropic.claudefordesktop": "Claude",
        "ai.perplexity.mac": "Perplexity",
        "com.microsoft.copilot-mac": "Copilot",
        "ai.x.GrokApp": "Grok",
        "ai.mistral.lechat": "Le Chat",
        "com.deepseek.chat": "DeepSeek",
    ]

    private struct Lage { var arbeitet = false; var seit = Date(); var ende: Date?; var titel = "" }
    private var lage: [String: Lage] = [:]
    private var laeuft = false
    private var zuletzt = Date.distantPast
    private let schlange = DispatchQueue(label: "Threepoint.ChatApps", qos: .utility)
    var beiAenderung: () -> Void = {}

    static var freigegeben: Bool { AXIsProcessTrusted() }

    /// Installierte Apps („Gemini und ChatGPT“); nil, wenn keine da ist und die Freigabe sich nicht lohnt
    static var installierteNamen: String? {
        let n = bekannt.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.key) != nil }.map(\.value).sorted()
        switch n.count {
        case 0: return nil
        case 1, 2: return n.joined(separator: L(" und ", " and "))
        default: return n.prefix(2).joined(separator: ", ") + " & Co."
        }
    }

    /// macOS fragt selbst nach (Hinweisfenster mit Knopf zu den Einstellungen); auf Wunsch gleich die Einstellungen öffnen
    static func freigabeAnfragen(einstellungen: Bool = true) {
        let opt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(opt), einstellungen,
           let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(u)
        }
    }

    private static func laufende() -> [(bundle: String, name: String, pid: pid_t)] {
        let namen = Set(bekannt.values)
        return NSWorkspace.shared.runningApplications.compactMap { a in
            guard let b = a.bundleIdentifier, a.activationPolicy == .regular else { return nil }
            if let n = bekannt[b] { return (b, n, a.processIdentifier) }
            if let n = a.localizedName, namen.contains(n) { return (b, n, a.processIdentifier) }
            return nil
        }
    }

    /// Aktueller Stand für das Menü; stößt im Hintergrund eine neue Prüfung an (höchstens alle 1,5 s)
    func lesen() -> [Chat] {
        if Self.freigegeben, !laeuft, Date().timeIntervalSince(zuletzt) > 1.5 { pruefen() }
        let jetzt = Date()
        return lage.compactMap { b, l in
            let z: Zustand
            if l.arbeitet { z = .arbeitet }
            else if let e = l.ende, jetzt.timeIntervalSince(e) < T3Daten.nachlauf { z = .fertig }
            else { return nil }
            var c = Chat(id: Self.praefix + b, titel: l.titel, anbieter: .andere(name: Self.bekannt[b] ?? l.titel),
                         zustand: z, seit: z == .arbeitet ? l.seit : l.ende!)
            c.app = b
            c.ungelesen = z == .fertig
            return c
        }
    }

    private func pruefen() {
        laeuft = true; zuletzt = Date()
        let apps = Self.laufende()
        schlange.async { [weak self] in
            // nil: Fenster gerade nicht lesbar (anderer Schreibtisch, minimiert, Zeitüberschreitung), dann nichts ändern,
            // sonst gäbe es ein falsches „fertig“ mit Ton
            let ergebnis = apps.compactMap { a in Self.antwortet(a.pid).map { (a, $0, Self.fenstertitel(a.pid, a.name)) } }
            DispatchQueue.main.async {
                guard let self else { return }
                self.laeuft = false
                var geaendert = false
                let jetzt = Date()
                for (a, arbeitet, titel) in ergebnis {
                    var l = self.lage[a.bundle] ?? Lage()
                    if arbeitet != l.arbeitet {
                        geaendert = true
                        if arbeitet { l.seit = jetzt; l.ende = nil }
                        // Lief die App beim Fertigwerden vorne, hast du es gesehen: kein „fertig“
                        else { l.ende = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == a.bundle ? nil : jetzt }
                        l.arbeitet = arbeitet
                    }
                    if arbeitet || l.titel.isEmpty { l.titel = titel }
                    self.lage[a.bundle] = l
                }
                // Beendete Apps vergessen
                let offen = Set(apps.map(\.bundle))
                for b in self.lage.keys where !offen.contains(b) { self.lage[b] = nil; geaendert = true }
                if geaendert { self.beiAenderung() }
            }
        }
    }

    /// Fertig gesehen (App kam nach vorn)
    func gesehen(_ bundle: String) { lage[bundle]?.ende = nil }

    // MARK: Bedienungshilfen

    private static func wert(_ e: AXUIElement, _ n: String) -> AnyObject? {
        var v: AnyObject?; AXUIElementCopyAttributeValue(e, n as CFString, &v); return v
    }

    /// Kurzer Titel aus dem Fenstertitel („Gemini – Rezepte“ → „Rezepte“)
    private static func fenstertitel(_ pid: pid_t, _ name: String) -> String {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let w = wert(app, kAXMainWindowAttribute), let t = wert(w as! AXUIElement, kAXTitleAttribute) as? String else { return name }
        let teile = t.components(separatedBy: CharacterSet(charactersIn: "–—-|")).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != name }
        return teile.first ?? name
    }

    /// Steht im Fenster ein Knopf „Stopp“ / „Antwort stoppen“ / „Stop generating“ …?
    private static var eingeschaltet: Set<pid_t> = []
    private static func antwortet(_ pid: pid_t) -> Bool? {
        let app = AXUIElementCreateApplication(pid)
        // Electron-Apps (z. B. Claude) zeigen ihren Inhalt erst damit; einmal je Prozess reicht
        if !eingeschaltet.contains(pid) {
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            eingeschaltet.insert(pid)
        }
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let alle = wert(app, kAXWindowsAttribute) as? [AXUIElement], !alle.isEmpty else { return nil }
        let fenster = alle.prefix(3)
        var budget = 800
        // Listen, Tabellen und Text überspringen: dort stehen die alten Chats, nie der Stopp-Knopf (hält die Prüfung kurz)
        let ueberspringen: Set<String> = ["AXRow", "AXCell", "AXTable", "AXOutline", "AXList", "AXStaticText", "AXHeading",
                                          "AXImage", "AXColumn", "AXScrollBar", "AXLink", "AXMenuBar"]
        let attribute = [kAXRoleAttribute, kAXDescriptionAttribute, kAXTitleAttribute, kAXIdentifierAttribute, kAXChildrenAttribute] as CFArray
        var gelesen = false
        func suche(_ e: AXUIElement, _ tiefe: Int) -> Bool {
            budget -= 1
            guard budget > 0, tiefe < 40 else { return false }
            var roh: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(e, attribute, AXCopyMultipleAttributeOptions(rawValue: 0), &roh) == .success,
                  let v = roh as? [AnyObject], v.count == 5 else { return false }
            gelesen = true
            let rolle = v[0] as? String ?? "", id = (v[3] as? String ?? "").lowercased()
            if ueberspringen.contains(rolle) || id.contains("sidebar") || id.contains("conversation") { return false }
            if rolle == "AXButton", istStopp(v[1] as? String ?? "") || istStopp(v[2] as? String ?? "") { return true }
            return (v[4] as? [AXUIElement] ?? []).contains { suche($0, tiefe + 1) }
        }
        if fenster.contains(where: { suche($0, 0) }) { return true }
        // Budget aufgebraucht: Knopf vielleicht nur nicht erreicht. Kein „fertig“ melden, sonst springt es mit Ton hin und her
        return gelesen && budget > 0 ? false : nil
    }

    static func istStopp(_ s: String) -> Bool {
        let t = s.lowercased().trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.count <= 40 else { return false }
        return t.hasPrefix("stop") || t.hasPrefix("anhalten") || t.contains("stoppen") || t.contains("abbrechen") && t.contains("antwort")
            || t.hasPrefix("arrêter") || t.hasPrefix("detener")
    }
}
