import AppKit
import IOKit.pwr_mgt
import ServiceManagement

// Threepoint: drei Punkte in der Menüleiste zeigen, was die KI-Chats tun (T3 Code, Claude Code im Terminal,
// weitere Agenten über ihre Sitzungsdateien, Chat-Apps wie Gemini oder ChatGPT über die Bedienungshilfen).
// Läuft nichts, steht ein grauer Punkt da. Klick: immer dasselbe Menü, der Chat, der dich braucht, steht oben;
// darunter die Einstellungen.

/// Von Lattice installiert (eigener Ordner in Application Support)
enum Lattice {
    static let verwaltet = Bundle.main.bundlePath.contains("/Lattice/Apps.noindex/")
}

struct Eintrag {
    let id: String
    let titel: String
    let stand: Stand
    let tut: String
    let wann: Date
    let anbieter: String
}

/// Eigene, leise Töne für die drei Meldungen, nur an oder aus
enum Ton: String {
    case wartet, fertig, fehler
    static var an: Bool {
        get { UserDefaults.standard.object(forKey: "toene") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "toene") }
    }
    private static var geladen: [Ton: NSSound] = [:]
    func spielen() {
        guard Self.an else { return }
        if Self.geladen[self] == nil, let u = Bundle.main.url(forResource: rawValue, withExtension: "caf") {
            Self.geladen[self] = NSSound(contentsOf: u, byReference: true)
        }
        Self.geladen[self]?.stop(); Self.geladen[self]?.play()
    }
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

    private static let breite: CGFloat = 21
    static let t3 = "com.t3tools.t3code"
    private static func schluessel(_ c: Chat) -> String { "\(c.id)|\(Int(c.seit.timeIntervalSince1970))" }

    private var wachHalten: Bool {
        get { UserDefaults.standard.bool(forKey: "wachHalten") }
        set { UserDefaults.standard.set(newValue, forKey: "wachHalten") }
    }

    func start() {
        // Autostart standardmäßig an, aber nur beim ersten Start: wer es im Menü ausschaltet, bleibt dabei
        // In Lattice startet Lattice die App bei der Anmeldung und spielt die Updates ein
        if Lattice.verwaltet {
            try? SMAppService.mainApp.unregister()
        } else if !UserDefaults.standard.bool(forKey: "autostartEingerichtet") {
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
        // eines Menüpunkts. Einmal je Version, weil die Freigabe nach einem Update neu nötig sein kann.
        let gefragt = "freigabeGefragt.\(Updater.version)"
        if !ChatApps.freigegeben, ChatApps.installierteNamen != nil, !UserDefaults.standard.bool(forKey: gefragt) {
            UserDefaults.standard.set(true, forKey: gefragt)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { ChatApps.freigabeAnfragen(einstellungen: false) }
        }
        if !Lattice.verwaltet { updater.starten() }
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
        // Zwei Monitore: macOS zeigt das Symbol nur in der aktiven Menüleiste live, die andere bekommt eine eingefrorene
        // Kopie. Wechselt die aktive Leiste (Klick auf den anderen Monitor oder eine App dort wird aktiv), zeigt das
        // Symbol kurz ein blasses Standbild des Zustands, damit die Kopie ausgegraut wirkt wie die anderen Symbole,
        // und läuft weiter, sobald es umgezogen ist
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.anzeigeWechsel(NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if let pid = app?.processIdentifier { self?.anzeigeWechsel(Self.bildschirm(von: pid)) }
        }
    }

    private var stillSeit = Date.distantPast
    private var umgezogenSeit: Date?
    private var fensterBeimKlick = CGRect.zero
    /// Läuft nur, solange das Symbol still steht (sonst würde die App im Leerlauf zehnmal pro Sekunde aufwachen)
    private var umzugTimer: Timer?

    /// Bildschirm des vordersten Fensters einer App (Fensterlage ist ohne Freigabe lesbar)
    private static func bildschirm(von pid: pid_t) -> NSScreen? {
        guard let liste = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let f = liste.first(where: { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }),
              let d = f[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: d),
              let haupt = NSScreen.screens.first else { return nil }
        // Fensterlage hat den Ursprung oben links, NSScreen unten links
        let mitte = CGPoint(x: r.midX, y: haupt.frame.maxY - r.midY)
        return NSScreen.screens.first { NSPointInRect(mitte, $0.frame) }
    }

    private func anzeigeWechsel(_ dort: NSScreen?) {
        guard NSScreen.screens.count > 1, !morph.still, let dort, let eigen = item.button?.window?.frame,
              !dort.frame.intersects(eigen) else { return }
        fensterBeimKlick = eigen
        stillSeit = Date(); umgezogenSeit = nil
        morph.stillstehen(true, sofort: true)
        if umzugTimer == nil {
            let m = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.umzugPruefen() }
            m.tolerance = 0.05; RunLoop.main.add(m, forMode: .common); umzugTimer = m
        }
        taktPruefen()
        CATransaction.flush()
    }

    /// Weiter animieren, kurz nachdem das Symbol auf den neuen Monitor umgezogen ist (macOS fotografiert die alte
    /// Leiste erst etwas danach; zu früh weiter, und die Kopie zeigt doch wieder den hellen Punkt),
    /// oder nach 3 s, falls die aktive Leiste nicht gewechselt hat
    private func umzugPruefen() {
        guard morph.still else { umzugTimer?.invalidate(); umzugTimer = nil; return }
        let f = item.button?.window?.frame
        let jetzt = Date()
        if umgezogenSeit == nil, let f, f.height > 0, !f.intersects(fensterBeimKlick) { umgezogenSeit = jetzt }
        if let u = umgezogenSeit, jetzt.timeIntervalSince(u) < 0.6 { return }
        if umgezogenSeit != nil || jetzt.timeIntervalSince(stillSeit) > 3 {
            morph.stillstehen(false)
            umzugTimer?.invalidate(); umzugTimer = nil
            taktPruefen()
        }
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
        // Claude-App: ihre Code-Sitzungen stehen schon im Protokoll, dann nicht zusätzlich über den Stopp-Knopf zählen
        let ausProtokoll = Set(claude.filter { $0.zustand == .arbeitet }.compactMap(\.app))
        let apps = chatApps.lesen().filter { !($0.zustand == .arbeitet && $0.app.map(ausProtokoll.contains) == true) }
        chats = t3 + (claude + hooks + DateiSitzungen.lesen() + apps).filter { !Self.doppelt($0, t3) }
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

        // Fertig sieht aus wie Leerlauf (ein Punkt): solange noch ein Chat arbeitet, zeigt das Symbol die Arbeit.
        // Wartet, Fehler und Limit brauchen dich und gehen vor
        let arbeit = chats.filter { $0.zustand == .arbeitet }.map(Self.stand).max()
        let ziel = aktion.map { Self.stand($0) }.flatMap { $0 == .fertig && arbeit != nil ? nil : $0 } ?? arbeit ?? .ruhe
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
                                           L("Threepoint: ein KI-Chat arbeitet", "Threepoint: an AI chat is working") as CFString, &id) == kIOReturnSuccess { wach = id }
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
        // Auf dem inaktiven Monitor graut macOS die anderen Symbole aus, unseres nicht (auch nicht als Vorlagenbild).
        // Deshalb selbst blass, solange die Kopie für den verlassenen Monitor entsteht.
        // Sofort umschalten, nicht überblenden: die Kopie darf keinen Zwischenstand erwischen
        let blass: Float = morph.still ? 0.4 : 1
        if punkte.layer?.opacity != blass {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            punkte.layer?.opacity = blass
            CATransaction.commit()
        }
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
        return n == 1 ? L("1 Chat arbeitet", "1 chat working") : n > 1 ? L("\(n) Chats arbeiten", "\(n) chats working") : "Threepoint"
    }

    /// Threepoint noch einmal öffnen (z. B. per Doppelklick), während es läuft: das Menü zeigen
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        DispatchQueue.main.async { [weak self] in guard let self else { return }; self.menueZeigen(self.auswahl()) }
        return false
    }

    // MARK: Klick

    /// Linksklick, während genau ein Chat etwas anzeigt: diesen Chat direkt öffnen.
    /// Sonst, und bei Rechtsklick oder Wahltaste, das Menü.
    @objc private func klick() {
        aktualisieren()
        let e = NSApp.currentEvent
        let einfach = e?.type == .leftMouseUp && !(e?.modifierFlags.contains(.option) ?? false) && !(e?.modifierFlags.contains(.control) ?? false)
        // Was die Leiste gerade zeigt: arbeitet, fragt, oder ist neu fertig/fehlerhaft und noch nicht angesehen
        let aktiv = chats.filter { c in
            c.zustand == .arbeitet || c.zustand == .frage || ([.fertig, .fehler, .limit].contains(c.zustand) && neu.contains(Self.schluessel(c)))
        }
        if einfach, aktiv.count == 1, let c = aktiv.first {
            gesehen.insert(Self.schluessel(c)); neu.remove(Self.schluessel(c))
            oeffnen(c.id)
            aktualisieren()
            return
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

    // Das Untermenü Einstellungen meldet sich auch hier; nur das Hauptmenü zählt
    func menuWillOpen(_ menu: NSMenu) { guard menu.supermenu == nil else { return }; menueOffen = true; taktPruefen() }
    func menuDidClose(_ menu: NSMenu) {
        guard menu.supermenu == nil else { return }
        menueOffen = false; zeilen = []; taktPruefen()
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
        // Der Chat, der dich braucht (auch neu fertig), immer ganz oben
        if let a = aktion, let i = liste.firstIndex(where: { $0.id == a.id }) { liste.insert(liste.remove(at: i), at: 0) }
        let laufend = liste.filter { $0.stand != .ruhe }.count
        zeilen = []
        for e in liste.prefix(min(6, max(3, laufend))) {
            let i = NSMenuItem(title: Self.kurz(e.titel), action: #selector(chatGewaehlt(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = e.id
            i.toolTip = [e.titel, [e.anbieter, Self.text(e.stand, e.tut)].filter { !$0.isEmpty }.joined(separator: " · ")]
                .filter { !$0.isEmpty }.joined(separator: "\n")
            m.addItem(i)
            // Symbol nur, wenn der Chat etwas tut oder dich braucht; ruhende Chats ohne
            guard e.stand != .ruhe else { continue }
            var mo = Morph(); mo.setze(e.stand, Date().addingTimeInterval(-2))
            i.image = mo.bild(hoehe: 13)
            // Ab macOS 27 blendet AppKit Bilder in Menüs sonst aus (1 = sichtbar). Über den Namen gesetzt, damit es auch mit älterem Xcode baut
            if #available(macOS 27.0, *) { i.setValue(1, forKey: "preferredImageVisibility") }
            zeilen.append((i, mo))
        }
        if m.items.isEmpty {
            let leer = NSMenuItem(title: L("Noch keine Chats", "No chats yet"), action: nil, keyEquivalent: ""); leer.isEnabled = false; m.addItem(leer)
        }

        m.addItem(.separator())
        m.addItem(einstellungen())
        // Update immer erreichbar: steht eins bereit, gleich installieren, sonst suchen
        let upd = updater.neu.map { NSMenuItem(title: L("Update auf \($0.version) installieren", "Install update to \($0.version)"), action: #selector(updateInstallieren), keyEquivalent: "") }
            ?? NSMenuItem(title: L("Nach Updates suchen …", "Check for Updates…"), action: #selector(updateSuchen), keyEquivalent: "")
        upd.target = self
        if !Lattice.verwaltet { m.addItem(upd) }
        m.addItem(.separator())
        m.addItem(NSMenuItem(title: L("Threepoint beenden", "Quit Threepoint"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        return m
    }

    private func einstellungen() -> NSMenuItem {
        let m = NSMenu()
        m.addItem(schalter(L("Töne", "Sounds"), an: Ton.an, #selector(toeneUmschalten)))
        m.addItem(schalter(L("Mac wach halten, solange ein Chat arbeitet", "Keep Mac awake while a chat is working"), an: wachHalten, #selector(wachUmschalten)))
        if !Lattice.verwaltet {
            m.addItem(schalter(L("Bei der Anmeldung starten", "Open at Login"), an: SMAppService.mainApp.status == .enabled, #selector(anmeldungUmschalten)))
        }
        m.addItem(.separator())
        if TerminalSitzungen.claudeInstalliert || TerminalSitzungen.eingerichtet {
            let term = schalter(L("Claude Code: auch Rückfragen erkennen", "Claude Code: also detect questions"), an: TerminalSitzungen.eingerichtet, #selector(terminalUmschalten))
            term.toolTip = L("Trägt Threepoint als Hook in ~/.claude/settings.json ein (vorher wird eine Sicherung angelegt)", "Adds Threepoint as a hook to ~/.claude/settings.json (a backup is made first)")
            m.addItem(term)
        }
        if let namen = ChatApps.installierteNamen {
            let i = schalter(L("Chat-Apps erkennen (\(namen))", "Detect chat apps (\(namen))"), an: ChatApps.freigegeben, #selector(appsFreigeben))
            i.toolTip = L("Braucht die Freigabe für Bedienungshilfen", "Requires Accessibility permission")
            m.addItem(i)
        }
        m.addItem(.separator())
        let ver = NSMenuItem(title: "Threepoint \(Updater.version)", action: nil, keyEquivalent: ""); ver.isEnabled = false; m.addItem(ver)
        let e = NSMenuItem(title: L("Einstellungen", "Settings"), action: nil, keyEquivalent: "")
        e.submenu = m
        return e
    }

    private func schalter(_ titel: String, an: Bool, _ aktion: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: titel, action: aktion, keyEquivalent: "")
        i.target = self; i.state = an ? .on : .off
        return i
    }

    @objc private func toeneUmschalten() { Ton.an.toggle(); if Ton.an { Ton.fertig.spielen() } }
    @objc private func wachUmschalten() { wachHalten.toggle(); wachPruefen() }
    @objc private func appsFreigeben() { ChatApps.freigabeAnfragen() }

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
        case .wartet: L("Wartet auf dich", "Needs you")
        case .fertig: L("Fertig", "Done")
        case .fehler: L("Fehler", "Error")
        case .limit: L("Limit erreicht", "Limit reached")
        case .ruhe: ""
        }
    }

    @objc private func chatGewaehlt(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        // Angesehen: Fertig, Fehler oder Limit dieses Chats nicht mehr melden
        for c in chats where c.id == id { gesehen.insert(Self.schluessel(c)); neu.remove(Self.schluessel(c)) }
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
            let a = NSAlert(); a.messageText = L("Die Einstellungen von Claude Code ließen sich nicht ändern.", "Claude Code settings could not be changed.")
            a.informativeText = L("~/.claude/settings.json ist nicht lesbar oder nicht beschreibbar. Threepoint hat nichts verändert.", "~/.claude/settings.json is not readable or writable. Threepoint changed nothing.")
            a.runModal()
        }
    }

    @objc private func updateInstallieren() { updater.installieren() }

    @objc private func updateSuchen() {
        updater.pruefen { [weak self] r, erreicht in
            guard let self else { return }
            let a = NSAlert()
            if let r {
                a.messageText = L("Threepoint \(r.version) ist verfügbar.", "Threepoint \(r.version) is available.")
                a.addButton(withTitle: L("Installieren", "Install")); a.addButton(withTitle: L("Später", "Later"))
                if a.runModal() == .alertFirstButtonReturn { self.updater.installieren() }
            } else {
                if erreicht {
                    a.messageText = L("Threepoint ist auf dem neuesten Stand.", "Threepoint is up to date.")
                    a.informativeText = "Version \(Updater.version)"
                } else {
                    a.messageText = L("Updates ließen sich nicht prüfen.", "Could not check for updates.")
                    a.informativeText = L("Keine Verbindung zu GitHub. Später noch einmal versuchen.", "No connection to GitHub. Try again later.")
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
            let a = NSAlert(); a.messageText = L("Anmeldeobjekt ließ sich nicht ändern.", "Login item could not be changed."); a.informativeText = error.localizedDescription; a.runModal()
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
// Für Lattice: ob die Freigabe für Bedienungshilfen erteilt ist
if CommandLine.arguments.contains("--check") {
    print(ChatApps.freigegeben ? "Permission: yes" : "Permission: no")
    exit(0)
}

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
