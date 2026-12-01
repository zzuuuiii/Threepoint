import AppKit
import ServiceManagement

// Threepoint: drei Punkte in der Menüleiste zeigen, was die KI-Chats tun (T3 Code, Claude Code im
// Terminal, Codex CLI). Reine Anzeige: Läuft nichts, steht ein grauer Punkt da. Ein Klick führt direkt zu dem Chat, der dich braucht; läuft nur etwas, zeigt er die
// drei zuletzt benutzten Chats mit kurzem Namen. Die Optionen gibt es mit gedrückter Wahltaste.

/// Ein Chat, wie das Menü ihn zeigt
struct Eintrag: Equatable {
    let id: String
    let titel: String
    let stand: Stand
    let tut: String
    let wann: Date
}

final class Steuerung: NSObject, NSMenuDelegate, NSApplicationDelegate {
    private let daten = T3Daten()
    private let updater = Updater()
    private var item: NSStatusItem!
    private var punkte: PunkteAnsicht!
    private var chats: [Chat] = []
    private var morph = Morph()
    private var takt: Timer?
    private var taktRate: Double = 0
    private var zaehler = 0
    private var beobachter: [Beobachter] = []
    private var nachschauen: Timer?
    /// Erinnerung: solange ein Chat dich braucht, alle 5 Minuten noch einmal anstupsen (ohne Ton)
    private var erinnerung: Timer?

    // Menü (nur während es offen ist): je Chat ein kleines Symbol, das sich mitbewegt
    private var menueOffen = false
    private var zeilen: [(item: NSMenuItem, morph: Morph)] = []

    /// Fertig, Fehler oder Limit, das du noch nicht gesehen hast (Schlüssel: Chat und Zeitpunkt)
    private var neu: Set<String> = []
    private var gesehen: Set<String> = []
    private var vorher: [String: Zustand] = [:]
    private var erstesLesen = true

    static let t3 = "com.t3tools.t3code"
    private static func schluessel(_ c: Chat) -> String { "\(c.id)|\(Int(c.seit.timeIntervalSince1970))" }

    func start() {
        // Autostart standardmäßig an (2026-12-01), aber nur beim ersten Start: wer es im Menü ausschaltet, bleibt dabei
        if !UserDefaults.standard.bool(forKey: "autostartEingerichtet") {
            try? SMAppService.mainApp.register()
            UserDefaults.standard.set(true, forKey: "autostartEingerichtet")
        }
        // Feste Breite: Symbol 18 × 15 plus Rand wie bei den anderen Symbolen
        item = NSStatusBar.system.statusItem(withLength: 26)
        if let b = item.button {
            b.setAccessibilityLabel("Threepoint")
            b.target = self
            b.action = #selector(klick)
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
            let v = PunkteAnsicht(frame: b.bounds)
            v.autoresizingMask = [.width, .height]
            b.addSubview(v)
            punkte = v
        }

        TerminalSitzungen.pfadPruefen()
        updater.starten()
        aktualisieren()
        zeichnen()
        // Änderungen kommen über Dateiereignisse; zur Sicherheit alle 3 s nachsehen (Codex schreibt nur Dateien)
        beobachter.append(Beobachter { [weak self] in self?.aktualisieren() })
        try? FileManager.default.createDirectory(at: TerminalSitzungen.ordner, withIntermediateDirectories: true)
        beobachter.append(Beobachter(pfad: TerminalSitzungen.ordner.path, nur: nil) { [weak self] in self?.aktualisieren() })
        let t = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.aktualisieren() }
        t.tolerance = 1; RunLoop.main.add(t, forMode: .common); nachschauen = t
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in self?.aktualisieren() }
    }

    // MARK: Daten

    func aktualisieren() {
        chats = daten.lesen() + TerminalSitzungen.lesen() + CodexSitzungen.lesen()
        let schluessel = Set(chats.map(Self.schluessel))
        let vorn = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let t3Vorn = vorn == Self.t3
        for c in chats {
            let k = Self.schluessel(c)
            let ende = [.fertig, .fehler, .limit].contains(c.zustand)
            // Neu fertig geworden, während du nicht in T3 warst (T3 hält den ausgewählten Chat auch im
            // Hintergrund für gesehen, deshalb zählt der Wechsel selbst) oder von T3 als ungelesen markiert
            let gewechselt = !erstesLesen && vorher[c.id] != nil && vorher[c.id] != c.zustand && !t3Vorn
            if ende, !gesehen.contains(k), c.ungelesen || gewechselt { neu.insert(k) }
            // In T3 vorne angesehen: erledigt
            if t3Vorn, !c.id.contains(":"), !c.ungelesen { neu.remove(k) }
            // Terminal-Sitzungen: angesehen, sobald ihr Terminal vorne ist (sonst bliebe „fertig“ 20 Minuten stehen)
            if ende, c.id.contains(":"), c.app != nil, c.app == vorn { neu.remove(k); gesehen.insert(k) }
        }
        // Nur behalten, was es noch gibt (sonst wachsen die Mengen endlos)
        neu.formIntersection(schluessel)
        gesehen.formIntersection(schluessel)
        vorher = Dictionary(chats.map { ($0.id, $0.zustand) }, uniquingKeysWith: { a, _ in a })
        let warErstes = erstesLesen
        erstesLesen = false

        let ziel = aktion.map { Self.stand($0) } ?? (chats.filter { [.arbeitet].contains($0.zustand) }.map(Self.stand).max() ?? .ruhe)
        if ziel != morph.stand {
            let braucht = Morph.stupsStaende.contains(ziel)
            // Leiser Ton, wenn ein Chat dich neu braucht (2026-12-01), nicht schon beim Start der App
            if braucht, !warErstes { NSSound(named: "Pop")?.play() }
            morph.setze(ziel)
            erinnerung?.invalidate(); erinnerung = nil
            if braucht {
                let t = Timer(timeInterval: 300, repeats: true) { [weak self] _ in self?.morph.stupsen(); self?.taktPruefen() }
                t.tolerance = 10; RunLoop.main.add(t, forMode: .common); erinnerung = t
            }
            taktPruefen()
        }
        item.button?.toolTip = tooltip
    }

    /// Der Chat, der dich gerade braucht: wartet vor Fehler vor Limit vor neu fertig, bei Gleichstand der jüngste
    private var aktion: Chat? {
        chats.filter { c in
            c.zustand == .frage || ([.fertig, .fehler, .limit].contains(c.zustand) && neu.contains(Self.schluessel(c)))
        }.max { (Self.stand($0), $0.seit) < (Self.stand($1), $1.seit) }
    }

    /// Laufband beim Denken und Schreiben, 3D-Drehung nur bei Werkzeugen
    static func stand(_ c: Chat) -> Stand {
        switch c.zustand {
        case .ruhe: .ruhe
        case .fertig: .fertig
        case .arbeitet: c.werkzeug ? .werkzeug : .denkt
        case .limit: .limit
        case .fehler: .fehler
        case .frage: .wartet
        }
    }

    // MARK: Symbol

    /// Höchste nötige Bildrate: oben und, solange das Menü offen ist, in den Zeilen
    private var noetigeRate: Double {
        var r = morph.takt() ?? 0
        if menueOffen { for z in zeilen { r = max(r, z.morph.takt() ?? 0) } }
        return r
    }

    private func taktPruefen() {
        let r = noetigeRate
        if r != taktRate {
            takt?.invalidate(); takt = nil; taktRate = r
            if r > 0 {
                let t = Timer(timeInterval: 1 / r, repeats: true) { [weak self] _ in self?.zeichnen() }
                t.tolerance = 0.2 / r; RunLoop.main.add(t, forMode: .common); takt = t
            }
        }
        zeichnen()
    }

    private func zeichnen() {
        let jetzt = Date()
        punkte.zeige(morph.punkte(jetzt))
        // Menüzeilen nur alle zwei Bilder neu malen, das reicht für die kleinen Symbole
        zaehler &+= 1
        if menueOffen, zaehler % 2 == 0 { for z in zeilen where z.morph.takt(jetzt) != nil { z.item.image = z.morph.bild(hoehe: 13, jetzt: jetzt) } }
        if noetigeRate != taktRate { DispatchQueue.main.async { [weak self] in self?.taktPruefen() } }
    }

    private var tooltip: String {
        if let a = aktion { return "\(Self.kurz(a.titel)): \(Self.text(Self.stand(a), a.tut))" }
        let n = chats.filter { $0.zustand == .arbeitet }.count
        return n == 1 ? "1 Chat arbeitet" : n > 1 ? "\(n) Chats arbeiten" : "Threepoint"
    }

    /// Threepoint noch einmal öffnen (z. B. per Doppelklick), während es läuft: die Optionen anbieten
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        DispatchQueue.main.async { [weak self] in guard let self else { return }; self.menueZeigen(self.optionen()) }
        return false
    }

    // MARK: Klick

    @objc private func klick() {
        let ev = NSApp.currentEvent
        if ev?.modifierFlags.contains(.option) == true {
            menueZeigen(optionen()); return
        }
        aktualisieren()
        // Braucht dich ein Chat, geht es direkt dorthin
        if let a = aktion {
            gesehen.insert(Self.schluessel(a)); neu.remove(Self.schluessel(a))
            oeffnen(a.id)
            aktualisieren()
            return
        }
        menueZeigen(zuletzt())
    }

    private func menueZeigen(_ m: NSMenu) {
        m.delegate = self
        m.autoenablesItems = false
        item.menu = m
        item.button?.performClick(nil)
        item.menu = nil
    }

    func menuWillOpen(_ menu: NSMenu) { menueOffen = true; taktPruefen() }
    func menuDidClose(_ menu: NSMenu) { menueOffen = false; zeilen = []; taktPruefen() }

    /// Die drei zuletzt benutzten Chats mit kurzem Namen und ihrem kleinen Symbol
    private func zuletzt() -> NSMenu {
        let m = NSMenu()
        var liste: [Eintrag] = chats.map { Eintrag(id: $0.id, titel: $0.titel, stand: Self.stand($0), tut: $0.tut, wann: $0.seit) }
        for z in daten.zuletzt(6) where !liste.contains(where: { $0.id == z.id }) {
            liste.append(Eintrag(id: z.id, titel: z.titel, stand: .ruhe, tut: "", wann: z.wann))
        }
        // Laufende zuerst, dann nach Zeit
        liste.sort { ($0.stand != .ruhe ? 1 : 0, $0.wann) > ($1.stand != .ruhe ? 1 : 0, $1.wann) }
        zeilen = []
        for e in liste.prefix(3) {
            let i = NSMenuItem(title: Self.kurz(e.titel), action: #selector(chatGewaehlt(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = e.id
            i.toolTip = [e.titel, Self.text(e.stand, e.tut)].filter { !$0.isEmpty }.joined(separator: "\n")
            var mo = Morph(); mo.setze(e.stand, Date().addingTimeInterval(-2))
            i.image = mo.bild(hoehe: 13)
            m.addItem(i)
            zeilen.append((i, mo))
        }
        if m.items.isEmpty {
            let leer = NSMenuItem(title: "Noch keine Chats", action: nil, keyEquivalent: ""); leer.isEnabled = false; m.addItem(leer)
        }
        // Nur wenn es ein Update gibt, sonst bleibt das Menü bei den Chats
        if let u = updater.neu {
            m.addItem(.separator())
            let i = NSMenuItem(title: "Update auf \(u.version) installieren", action: #selector(updateInstallieren), keyEquivalent: "")
            i.target = self; m.addItem(i)
        }
        return m
    }

    /// Optionen nur mit gedrückter Wahltaste, damit das Menü sonst aufgeräumt bleibt
    private func optionen() -> NSMenu {
        let m = NSMenu()
        let term = NSMenuItem(title: "Claude Code im Terminal erkennen", action: #selector(terminalUmschalten), keyEquivalent: "")
        term.target = self; term.state = TerminalSitzungen.eingerichtet ? .on : .off
        term.toolTip = "Trägt Threepoint als Hook in ~/.claude/settings.json ein (vorher wird eine Sicherung angelegt)"
        m.addItem(term)
        let login = NSMenuItem(title: "Bei der Anmeldung starten", action: #selector(anmeldungUmschalten), keyEquivalent: "")
        login.target = self; login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        m.addItem(login)
        m.addItem(.separator())
        let upd: NSMenuItem
        if let u = updater.neu {
            upd = NSMenuItem(title: "Update auf \(u.version) installieren", action: #selector(updateInstallieren), keyEquivalent: "")
        } else {
            upd = NSMenuItem(title: "Nach Updates suchen", action: #selector(updateSuchen), keyEquivalent: "")
        }
        upd.target = self; m.addItem(upd)
        let ver = NSMenuItem(title: "Version \(Updater.version)", action: nil, keyEquivalent: ""); ver.isEnabled = false; m.addItem(ver)
        m.addItem(.separator())
        m.addItem(NSMenuItem(title: "Threepoint beenden", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        return m
    }

    /// Kurz, aber verständlich: Füllwörter und allgemeine Wörter („Präsentation“, „erstelle mir“) fallen weg,
    /// damit das Unterscheidende bleibt; dann Wörter von vorn bis etwa 24 Zeichen
    static func kurz(_ titel: String) -> String {
        let weg: Set<String> = ["für", "mit", "und", "oder", "der", "die", "das", "den", "dem", "des", "ein", "eine", "einen",
                                "von", "vom", "im", "in", "zu", "zum", "zur", "auf", "bei", "an", "am", "aus", "als", "über",
                                "mir", "mich", "bitte", "erstelle", "erstellen", "mache", "machen", "baue", "bauen", "schreibe",
                                "hilf", "hilfe", "präsentation", "referat", "frage", "neue", "neuen", "neues",
                                "the", "a", "of", "for", "with", "and", "to", "on", "please", "create", "make"]
        let alle = titel.split(whereSeparator: { $0 == " " }).map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: ",;:.!?()\"„“")) }
            .filter { !$0.isEmpty && $0 != "-" && $0 != "–" }
        let wichtig = alle.filter { !weg.contains($0.lowercased()) }
        var woerter: [String] = []
        for w in (wichtig.isEmpty ? alle : wichtig) {
            if !woerter.isEmpty, (woerter + [w]).joined(separator: " ").count > 24 { break }
            woerter.append(w)
        }
        var s = woerter.joined(separator: " ")
        if s.count > 26 { s = String(s.prefix(24)) + "…" }
        return s.isEmpty ? "Chat" : s
    }

    static func text(_ s: Stand, _ tut: String) -> String {
        switch s {
        case .denkt, .werkzeug: tut
        case .wartet: "Wartet auf dich"
        case .fertig: "Fertig"
        case .fehler: "Fehler"
        case .limit: "Limit erreicht"
        case .ruhe: ""
        }
    }

    @objc private func chatGewaehlt(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        oeffnen(id)
    }

    private func oeffnen(_ id: String) {
        if id.hasPrefix(TerminalSitzungen.praefix) { TerminalSitzungen.oeffnen(id); return }
        if id.hasPrefix(CodexSitzungen.praefix) {
            if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
                NSWorkspace.shared.openApplication(at: u, configuration: .init())
            }
            return
        }
        if let env = daten.umgebung, let url = URL(string: "t3code://threads/\(env)/\(id)") { NSWorkspace.shared.open(url) }
        else if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.t3) {
            NSWorkspace.shared.openApplication(at: u, configuration: .init())
        }
    }

    @objc private func terminalUmschalten() {
        if !TerminalSitzungen.einrichten(!TerminalSitzungen.eingerichtet) {
            let a = NSAlert(); a.messageText = "Die Einstellungen von Claude Code ließen sich nicht ändern."
            a.informativeText = "~/.claude/settings.json ist nicht lesbar oder nicht beschreibbar. Threepoint hat nichts verändert."
            a.runModal()
        }
    }

    @objc private func updateInstallieren() { updater.installieren() }

    @objc private func updateSuchen() {
        updater.pruefen { [weak self] r in
            guard let self else { return }
            let a = NSAlert()
            if let r {
                a.messageText = "Threepoint \(r.version) ist verfügbar."
                a.addButton(withTitle: "Installieren"); a.addButton(withTitle: "Später")
                if a.runModal() == .alertFirstButtonReturn { self.updater.installieren() }
            } else {
                a.messageText = "Threepoint ist aktuell (Version \(Updater.version))."
                a.informativeText = "Ohne Internet oder ohne angemeldete GitHub-CLI (gh) lässt sich nicht prüfen, solange das Repository privat ist."
                a.runModal()
            }
        }
    }

    @objc private func anmeldungUmschalten() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            let a = NSAlert(); a.messageText = "Anmeldeobjekt ließ sich nicht ändern."; a.informativeText = error.localizedDescription; a.runModal()
        }
    }
}

// MARK: Start

if CommandLine.arguments.contains("--hook") { TerminalSitzungen.hook() }

if let i = CommandLine.arguments.firstIndex(of: "--vorschau"), i + 1 < CommandLine.arguments.count {
    Vorschau.schreiben(nach: CommandLine.arguments[i + 1])
    exit(0)
}

if let i = CommandLine.arguments.firstIndex(of: "--produkt"), i + 1 < CommandLine.arguments.count {
    Produkt.schreiben(nach: CommandLine.arguments[i + 1])
    exit(0)
}

if let i = CommandLine.arguments.firstIndex(of: "--kurz"), i + 1 < CommandLine.arguments.count {
    for t in CommandLine.arguments[(i + 1)...] { print("\(t)  →  \(Steuerung.kurz(t))") }
    exit(0)
}

// Ohne Oberfläche prüfen und installieren (zum Testen): --update [installieren]
if let i = CommandLine.arguments.firstIndex(of: "--update") {
    let s = DispatchSemaphore(value: 0)
    let u = Updater()
    u.pruefen { r in
        print("Installiert \(Updater.version), neuestes Update: \(r?.version ?? "keins")")
        if let r, CommandLine.arguments.dropFirst(i + 1).first == "installieren" {
            do { try Updater.austauschen(r, ziel: Bundle.main.bundleURL); print("Ersetzt: \(Bundle.main.bundleURL.path)") }
            catch { print("Fehler: \(error.localizedDescription)") }
        }
        s.signal()
    }
    while s.wait(timeout: .now()) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let steuerung = Steuerung()
app.delegate = steuerung
steuerung.start()
app.run()
