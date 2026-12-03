import AppKit
import IOKit.pwr_mgt
import ServiceManagement

// Threepoint: drei Punkte in der Menüleiste zeigen, was die KI-Chats tun (T3 Code, Claude Code im Terminal,
// weitere Agenten über ihre Sitzungsdateien, Chat-Apps wie Gemini oder ChatGPT über die Bedienungshilfen).
// Läuft nichts, steht ein grauer Punkt da. Klick: zum Chat, der dich braucht, oder zum einzigen, der läuft;
// sonst die Auswahl. Rechtsklick: immer die Auswahl mit den Einstellungen. Wahltaste-Klick: Optionen.

/// Ein Chat, wie das Menü ihn zeigt
struct Eintrag {
    let id: String
    let titel: String
    let stand: Stand
    let tut: String
    let wann: Date
    let anbieter: String
}

/// Töne für die drei Meldungen, einstellbar im Menü (2026-12-01)
enum Ton: String, CaseIterable {
    case wartet, fertig, fehler
    var titel: String { switch self { case .wartet: "Wartet auf dich"; case .fertig: "Fertig"; case .fehler: "Fehler oder Limit" } }
    /// Vorschlag: Pop fällt auf, Glass klingt nach erledigt, Basso nach Problem
    var standard: String { switch self { case .wartet: "Pop"; case .fertig: "Glass"; case .fehler: "Basso" } }
    var schluessel: String { "ton.\(rawValue)" }
    /// Leer = aus
    var name: String {
        get { UserDefaults.standard.string(forKey: schluessel) ?? standard }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: schluessel) }
    }
    func spielen() { if !name.isEmpty { NSSound(named: name)?.play() } }
    static let auswahl: [String] = ((try? FileManager.default.contentsOfDirectory(atPath: "/System/Library/Sounds")) ?? [])
        .map { ($0 as NSString).deletingPathExtension }.sorted()
}

final class Steuerung: NSObject, NSMenuDelegate, NSApplicationDelegate {
    private let daten = T3Daten()
    private let updater = Updater()
    private let chatApps = ChatApps()
    private var item: NSStatusItem!
    private var punkte: PunkteAnsicht!
    private var chats: [Chat] = []
    private var morph = Morph()
    /// Bildtakt im Gleichschritt mit dem Bildschirm (bis 120 Hz bei ProMotion), nur solange sich etwas bewegt
    private var link: CADisplayLink?
    private var taktRate: Double = 0
    private var zeilenZuletzt = Date.distantPast
    private var beobachter: [Beobachter] = []
    private var nachschauen: Timer?
    /// Erinnerung: solange ein Chat dich braucht, alle 5 Minuten noch einmal anstupsen (ohne Ton)
    private var erinnerung: Timer?
    /// Hält den Mac wach, solange ein Chat arbeitet (Bildschirm darf ausgehen)
    private var wach: IOPMAssertionID?

    // Menü (nur während es offen ist): je Chat ein kleines Symbol, das sich mitbewegt
    private var menueOffen = false
    private var zeilen: [(item: NSMenuItem, morph: Morph)] = []

    /// Fertig, Fehler oder Limit, das du noch nicht gesehen hast (Schlüssel: Chat und Zeitpunkt)
    private var neu: Set<String> = []
    private var gesehen: Set<String> = []
    private var vorher: [String: Zustand] = [:]
    private var erstesLesen = true

    private static let breite: CGFloat = 26
    static let t3 = "com.t3tools.t3code"
    private static func schluessel(_ c: Chat) -> String { "\(c.id)|\(Int(c.seit.timeIntervalSince1970))" }

    private var wachHalten: Bool {
        get { UserDefaults.standard.bool(forKey: "wachHalten") }
        set { UserDefaults.standard.set(newValue, forKey: "wachHalten") }
    }

    func start() {
        // Autostart standardmäßig an (2026-12-01), aber nur beim ersten Start: wer es im Menü ausschaltet, bleibt dabei
        if !UserDefaults.standard.bool(forKey: "autostartEingerichtet") {
            try? SMAppService.mainApp.register()
            UserDefaults.standard.set(true, forKey: "autostartEingerichtet")
        }
        // Feste Breite: Symbol 18 × 15 plus Rand wie bei den anderen Symbolen
        item = NSStatusBar.system.statusItem(withLength: Self.breite)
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
        // Chat-Apps (Gemini, ChatGPT …) brauchen die Freigabe für Bedienungshilfen: macOS selbst fragen lassen statt
        // eines Menüpunkts (2026-12-03). Einmal je Version, weil die Freigabe nach einem Update neu nötig sein kann.
        let gefragt = "freigabeGefragt.\(Updater.version)"
        if !ChatApps.freigegeben, ChatApps.installierteNamen != nil, !UserDefaults.standard.bool(forKey: gefragt) {
            UserDefaults.standard.set(true, forKey: gefragt)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { ChatApps.freigabeAnfragen(einstellungen: false) }
        }
        updater.starten()
        chatApps.beiAenderung = { [weak self] in self?.aktualisieren() }
        aktualisieren()
        zeichnen()
        // Änderungen kommen über Dateiereignisse; zur Sicherheit alle 3 s nachsehen (andere Agenten und Chat-Apps)
        beobachter.append(Beobachter { [weak self] in self?.bald() })
        try? FileManager.default.createDirectory(at: TerminalSitzungen.ordner, withIntermediateDirectories: true)
        beobachter.append(Beobachter(pfad: TerminalSitzungen.ordner.path, nur: nil) { [weak self] in self?.bald() })
        // Claude Code außerhalb von T3: nur neu lesen, wenn sich ein fremdes Protokoll ändert (T3s eigene ändern sich ständig)
        let projekte = ClaudeCode.konfigOrdner.map(\.path)
        if !projekte.isEmpty {
            beobachter.append(Beobachter(pfade: projekte, nur: ".jsonl") { [weak self] p in if ClaudeCode.geaendert(p) { self?.bald() } })
        }
        let t = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.aktualisieren() }
        t.tolerance = 1; RunLoop.main.add(t, forMode: .common); nachschauen = t
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in self?.aktualisieren() }
    }

    /// Viele Dateiereignisse kurz hintereinander (T3 schreibt beim Antworten laufend): höchstens alle 0,4 s lesen
    private var geplant = false
    private var zuletztGelesen = Date.distantPast
    private func bald() {
        guard !geplant else { return }
        let warten = max(0, 0.4 - Date().timeIntervalSince(zuletztGelesen))
        if warten == 0 { aktualisieren(); return }
        geplant = true
        DispatchQueue.main.asyncAfter(deadline: .now() + warten) { [weak self] in self?.geplant = false; self?.aktualisieren() }
    }

    // MARK: Daten

    /// Dieselbe Sitzung aus T3 und aus den Dateien des Agenten (T3 startet z. B. Codex, das selbst mitschreibt): nur einmal zählen
    private static func doppelt(_ c: Chat, _ t3: [Chat]) -> Bool {
        guard DateiSitzungen.quelle(c.id) != nil else { return false }
        return t3.contains { $0.anbieter == c.anbieter
            && (($0.zustand == .arbeitet && c.zustand == .arbeitet) || abs($0.seit.timeIntervalSince(c.seit)) < 90) }
    }

    func aktualisieren() {
        zuletztGelesen = Date()
        let t3 = daten.lesen()
        // Claude Code: das Protokoll ist maßgeblich, die Hook-Datei nur für Sitzungen ohne lesbares Protokoll
        let claude = ClaudeCode.lesen()
        let hooks = TerminalSitzungen.lesen().filter { !ClaudeCode.bekannt.contains($0.id) }
        chats = t3 + (claude + hooks + DateiSitzungen.lesen() + chatApps.lesen()).filter { !Self.doppelt($0, t3) }
        let schluessel = Set(chats.map(Self.schluessel))
        let vorn = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let t3Vorn = vorn == Self.t3
        let neuVorher = neu
        var neueFrage = false
        for c in chats {
            let k = Self.schluessel(c)
            let ende = [.fertig, .fehler, .limit].contains(c.zustand)
            let extern = c.id.contains(":")
            // Neu fertig geworden, während du nicht in T3 warst (T3 hält den ausgewählten Chat auch im
            // Hintergrund für gesehen, deshalb zählt der Wechsel selbst) oder von T3 als ungelesen markiert
            let gewechselt = !erstesLesen && vorher[c.id] != nil && vorher[c.id] != c.zustand && !t3Vorn
            if ende, !gesehen.contains(k), c.ungelesen || gewechselt { neu.insert(k) }
            if c.zustand == .frage, !erstesLesen, vorher[c.id] != .frage { neueFrage = true }
            // In T3 vorne angesehen: erledigt
            if t3Vorn, !extern, !c.ungelesen { neu.remove(k) }
            // Andere Quellen: angesehen, sobald ihre App (oder bei Kommandozeilen-Agenten ein Terminal) vorne ist
            if ende, extern, (c.app != nil && c.app == vorn) || DateiSitzungen.istVorn(c.id, vorn) {
                neu.remove(k); gesehen.insert(k)
                if c.id.hasPrefix(ChatApps.praefix), let b = c.app { chatApps.gesehen(b) }
            }
        }
        // Nur behalten, was es noch gibt (sonst wachsen die Mengen endlos)
        neu.formIntersection(schluessel)
        gesehen.formIntersection(schluessel)
        vorher = Dictionary(chats.map { ($0.id, $0.zustand) }, uniquingKeysWith: { a, _ in a })

        // Ein Ton je Meldung, nicht schon beim Start der App: wartet vor Fehler vor fertig
        if !erstesLesen {
            let dazu = chats.filter { neu.subtracting(neuVorher).contains(Self.schluessel($0)) }.map(\.zustand)
            if neueFrage { Ton.wartet.spielen() }
            else if dazu.contains(.fehler) || dazu.contains(.limit) { Ton.fehler.spielen() }
            else if dazu.contains(.fertig) { Ton.fertig.spielen() }
        }
        erstesLesen = false

        let ziel = aktion.map { Self.stand($0) } ?? (chats.filter { $0.zustand == .arbeitet }.map(Self.stand).max() ?? .ruhe)
        if ziel != morph.stand {
            let braucht = Morph.stupsStaende.contains(ziel)
            morph.setze(ziel)
            erinnerung?.invalidate(); erinnerung = nil
            if braucht {
                let t = Timer(timeInterval: 300, repeats: true) { [weak self] _ in self?.morph.stupsen(); self?.taktPruefen() }
                t.tolerance = 10; RunLoop.main.add(t, forMode: .common); erinnerung = t
            }
            taktPruefen()
        }
        wachPruefen()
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

    /// Mac wach halten, solange ein Chat arbeitet und es eingeschaltet ist
    private func wachPruefen() {
        let soll = wachHalten && chats.contains { $0.zustand == .arbeitet }
        if soll, wach == nil {
            var id = IOPMAssertionID(0)
            if IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           "Threepoint: ein KI-Chat arbeitet" as CFString, &id) == kIOReturnSuccess { wach = id }
        } else if !soll, let id = wach {
            IOPMAssertionRelease(id); wach = nil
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
            taktRate = r
            if r > 0 {
                if link == nil {
                    let l = punkte.displayLink(target: self, selector: #selector(bildTakt(_:)))
                    l.add(to: .main, forMode: .common); link = l
                }
                link?.preferredFrameRateRange = CAFrameRateRange(minimum: Float(min(r, 30)), maximum: Float(r), preferred: Float(r))
            } else { link?.invalidate(); link = nil }
        }
        zeichnen()
    }

    @objc private func bildTakt(_ l: CADisplayLink) { zeichnen() }

    private func zeichnen() {
        let jetzt = Date()
        punkte.zeige(morph.punkte(jetzt), fluessig: morph.fluessig(jetzt))
        // Menüzeilen sind Bilder, die neu gemalt werden müssen: 30 Bilder pro Sekunde reichen für die kleinen Symbole
        if menueOffen, jetzt.timeIntervalSince(zeilenZuletzt) > 1 / 32 {
            zeilenZuletzt = jetzt
            for z in zeilen where z.morph.takt(jetzt) != nil { z.item.image = z.morph.bild(hoehe: 13, jetzt: jetzt) }
        }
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

    /// Links: zum Chat, der dich braucht, oder zum einzigen laufenden; sonst Auswahl. Rechts: immer die Auswahl.
    @objc private func klick() {
        let ev = NSApp.currentEvent
        if ev?.modifierFlags.contains(.option) == true { menueZeigen(optionen()); return }
        aktualisieren()
        if ev?.type != .rightMouseUp {
            if let a = aktion {
                gesehen.insert(Self.schluessel(a)); neu.remove(Self.schluessel(a))
                oeffnen(a.id)
                aktualisieren()
                return
            }
            let laufend = chats.filter { $0.zustand == .arbeitet }
            if laufend.count == 1 { oeffnen(laufend[0].id); return }
        }
        menueZeigen(auswahl())
    }

    private func menueZeigen(_ m: NSMenu) {
        m.delegate = self
        m.autoenablesItems = false
        item.menu = m
        item.button?.performClick(nil)
        item.menu = nil
    }

    // Untermenüs (Töne) melden sich auch hier; nur das Hauptmenü zählt
    func menuWillOpen(_ menu: NSMenu) { guard menu.supermenu == nil else { return }; menueOffen = true; taktPruefen() }
    func menuDidClose(_ menu: NSMenu) {
        guard menu.supermenu == nil else { return }
        menueOffen = false; zeilen = []; probe?.stop(); probe = nil; taktPruefen()
    }

    /// Laufende und neue Chats zuerst, dann die zuletzt benutzten; darunter die Einstellungen
    private func auswahl() -> NSMenu {
        let m = NSMenu()
        var liste: [Eintrag] = chats.map { Eintrag(id: $0.id, titel: $0.titel, stand: Self.stand($0), tut: $0.tut, wann: $0.seit, anbieter: $0.anbieter.name) }
        for z in daten.zuletzt(6) where !liste.contains(where: { $0.id == z.id }) {
            liste.append(Eintrag(id: z.id, titel: z.titel, stand: .ruhe, tut: "", wann: z.wann, anbieter: z.anbieter.name))
        }
        // Wichtigste zuerst (wartet, Fehler …, arbeitet), dann nach Zeit; laufen mehr als drei, alle zeigen (höchstens sechs)
        liste.sort { ($0.stand, $0.wann) > ($1.stand, $1.wann) }
        let laufend = liste.filter { $0.stand != .ruhe }.count
        zeilen = []
        for e in liste.prefix(min(6, max(3, laufend))) {
            let i = NSMenuItem(title: Self.kurz(e.titel), action: #selector(chatGewaehlt(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = e.id
            i.toolTip = [e.titel, [e.anbieter, Self.text(e.stand, e.tut)].filter { !$0.isEmpty }.joined(separator: " · ")]
                .filter { !$0.isEmpty }.joined(separator: "\n")
            var mo = Morph(); mo.setze(e.stand, Date().addingTimeInterval(-2))
            i.image = mo.bild(hoehe: 13)
            m.addItem(i)
            zeilen.append((i, mo))
        }
        if m.items.isEmpty {
            let leer = NSMenuItem(title: "Noch keine Chats", action: nil, keyEquivalent: ""); leer.isEnabled = false; m.addItem(leer)
        }

        m.addItem(.separator())
        m.addItem(schalter("Mac wach halten, solange ein Chat arbeitet", an: wachHalten, #selector(wachUmschalten)))
        m.addItem(toene())

        // Nur was gerade nötig ist: fehlende Einrichtung und Updates
        var noetig: [NSMenuItem] = []
        if TerminalSitzungen.claudeInstalliert, !TerminalSitzungen.eingerichtet {
            let i = NSMenuItem(title: "Claude Code im Terminal erkennen", action: #selector(terminalUmschalten), keyEquivalent: "")
            i.target = self; noetig.append(i)
        }
        if !noetig.isEmpty { m.addItem(.separator()); noetig.forEach(m.addItem) }
        // Update immer erreichbar (2026-12-03): steht eins bereit, gleich installieren, sonst suchen
        m.addItem(.separator())
        let upd = updater.neu.map { NSMenuItem(title: "Update auf \($0.version) installieren", action: #selector(updateInstallieren), keyEquivalent: "") }
            ?? NSMenuItem(title: "Nach Updates suchen …", action: #selector(updateSuchen), keyEquivalent: "")
        upd.target = self; m.addItem(upd)
        return m
    }

    private func schalter(_ titel: String, an: Bool, _ aktion: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: titel, action: aktion, keyEquivalent: "")
        i.target = self; i.state = an ? .on : .off
        return i
    }

    /// Töne ▸ Wartet auf dich / Fertig / Fehler ▸ Aus, Basso, Blow …
    private func toene() -> NSMenuItem {
        let haupt = NSMenuItem(title: "Töne", action: nil, keyEquivalent: "")
        let m = NSMenu()
        for ton in Ton.allCases {
            let unter = NSMenu()
            unter.delegate = self   // Probehören beim Darüberfahren
            for name in [""] + Ton.auswahl {
                let i = NSMenuItem(title: name.isEmpty ? "Aus" : name, action: #selector(tonGewaehlt(_:)), keyEquivalent: "")
                i.target = self; i.representedObject = [ton.rawValue, name]; i.state = ton.name == name ? .on : .off
                unter.addItem(i)
                if name.isEmpty { unter.addItem(.separator()) }
            }
            let e = NSMenuItem(title: ton.titel, action: nil, keyEquivalent: "")
            e.submenu = unter
            m.addItem(e)
        }
        haupt.submenu = m
        return haupt
    }

    /// Beim Darüberfahren in der Tonauswahl den Ton probehören; der vorige verstummt
    private var probe: NSSound?
    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        guard let w = item?.representedObject as? [String], w.count == 2 else { return }
        probe?.stop(); probe = nil
        guard !w[1].isEmpty, let ton = NSSound(named: w[1]) else { return }
        ton.play(); probe = ton
    }

    @objc private func tonGewaehlt(_ sender: NSMenuItem) {
        guard let w = sender.representedObject as? [String], let ton = Ton(rawValue: w[0]) else { return }
        ton.name = w[1]   // gehört wurde er schon beim Darüberfahren
    }

    @objc private func wachUmschalten() { wachHalten.toggle(); wachPruefen() }
    @objc private func appsFreigeben() { ChatApps.freigabeAnfragen() }

    /// Optionen nur mit gedrückter Wahltaste, damit das Menü sonst aufgeräumt bleibt
    private func optionen() -> NSMenu {
        let m = NSMenu()
        let term = schalter("Claude Code im Terminal erkennen", an: TerminalSitzungen.eingerichtet, #selector(terminalUmschalten))
        term.toolTip = "Trägt Threepoint als Hook in ~/.claude/settings.json ein (vorher wird eine Sicherung angelegt)"
        m.addItem(term)
        if ChatApps.installierteNamen != nil {
            let i = schalter("Chat-Apps erkennen (\(ChatApps.installierteNamen!))", an: ChatApps.freigegeben, #selector(appsFreigeben))
            i.toolTip = "Braucht die Freigabe für Bedienungshilfen"
            m.addItem(i)
        }
        m.addItem(schalter("Bei der Anmeldung starten", an: SMAppService.mainApp.status == .enabled, #selector(anmeldungUmschalten)))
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
        let ws = NSWorkspace.shared
        // Bekannte App der Sitzung (Terminal aus dem Hook, VS Code, Claude-App …)
        if id.contains(":"), let b = chats.first(where: { $0.id == id })?.app,
           let a = NSRunningApplication.runningApplications(withBundleIdentifier: b).first { a.activate(); return }
        if id.hasPrefix(TerminalSitzungen.praefix) { TerminalSitzungen.oeffnen(id); return }
        if DateiSitzungen.quelle(id) != nil { DateiSitzungen.oeffnen(id); return }
        if id.hasPrefix(ChatApps.praefix) {
            let b = String(id.dropFirst(ChatApps.praefix.count))
            if let a = NSRunningApplication.runningApplications(withBundleIdentifier: b).first { a.activate() }
            else if let u = ws.urlForApplication(withBundleIdentifier: b) { ws.openApplication(at: u, configuration: .init()) }
            return
        }
        if let env = daten.umgebung, let url = URL(string: "t3code://threads/\(env)/\(id)") { ws.open(url) }
        else if let u = ws.urlForApplication(withBundleIdentifier: Self.t3) { ws.openApplication(at: u, configuration: .init()) }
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
        updater.pruefen { [weak self] r, erreicht in
            guard let self else { return }
            let a = NSAlert()
            if let r {
                a.messageText = "Threepoint \(r.version) ist verfügbar."
                a.addButton(withTitle: "Installieren"); a.addButton(withTitle: "Später")
                if a.runModal() == .alertFirstButtonReturn { self.updater.installieren() }
            } else {
                if erreicht {
                    a.messageText = "Threepoint ist auf dem neuesten Stand."
                    a.informativeText = "Version \(Updater.version)"
                } else {
                    a.messageText = "Updates ließen sich nicht prüfen."
                    a.informativeText = "Keine Verbindung zu GitHub. Später noch einmal versuchen."
                }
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

// Was Threepoint gerade sieht, aus allen Quellen (zum Prüfen): --zustand
if CommandLine.arguments.contains("--zustand") {
    let apps = ChatApps()
    _ = apps.lesen()
    RunLoop.main.run(until: Date().addingTimeInterval(4))
    print("Bedienungshilfen freigegeben: \(ChatApps.freigegeben)")
    for c in T3Daten().lesen() + ClaudeCode.lesen() + TerminalSitzungen.lesen().filter({ !ClaudeCode.bekannt.contains($0.id) })
        + DateiSitzungen.lesen() + apps.lesen() where c.zustand != .ruhe {
        print("\(c.anbieter.name) · \(c.zustand) · \(c.titel) · \(c.id)")
    }
    exit(0)
}

// Ohne Oberfläche prüfen und installieren (zum Testen): --update [installieren]
if let i = CommandLine.arguments.firstIndex(of: "--update") {
    let s = DispatchSemaphore(value: 0)
    let u = Updater()
    u.pruefen { r, _ in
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
