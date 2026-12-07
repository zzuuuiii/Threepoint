import AppKit

// Das Symbol besteht immer nur aus den drei Punkten.
// Läuft nichts, steht ein grauer Punkt da. Beim Denken gleiten die Punkte wie auf einem Laufband,
// bei Werkzeugen drehen sie sich
// wie ein Karussell. Danach stellen sie sich zu einer Figur auf. Feld 22 × 18 pt (so hoch wie die
// Menüleisten-Symbole, etwas breiter, damit drei Punkte Platz haben), y nach unten, einfarbig.

enum Stand: Int, Comparable {
    case ruhe = 0, fertig, denkt, werkzeug, limit, fehler, wartet
    static func < (a: Stand, b: Stand) -> Bool { a.rawValue < b.rawValue }
}

struct Punkt {
    var p: CGPoint
    var r: CGFloat
    var a: CGFloat = 1
    /// Über 1 hoch und schmal, unter 1 breit und flach
    var streck: CGFloat = 1
    /// Tiefe für die Reihenfolge beim Zeichnen: vorne liegt über hinten
    var z: CGFloat = 0
}

struct Morph {
    static let breite: CGFloat = 22, hoehe: CGFloat = 18
    static let radius: CGFloat = 2.8
    static let mitte = CGPoint(x: 11, y: 9)
    private static let linie: [CGFloat] = [4, 11, 18]
    /// Nichts läuft: der große weiße Punkt, derselbe wie bei „fertig“.
    static let punktRadius: CGFloat = 7.2
    /// Ein Punkt, die beiden anderen warten unsichtbar in ihm (so verschmelzen sie beim Fertigwerden sauber)
    private static func einPunkt(_ a: CGFloat) -> [Punkt] {
        mitVerborgenen([Punkt(p: mitte, r: punktRadius, a: a), Punkt(p: mitte, r: 0, a: a), Punkt(p: mitte, r: 0, a: a)])
    }
    private static var ruheFigur: [Punkt] { einPunkt(1) }
    /// Höchstens fünf Punkte (Platz für Figuren mit mehr Punkten); sonst warten zwei unsichtbar in der Mitte
    static let anzahl = 5
    private static func mitVerborgenen(_ q: [Punkt]) -> [Punkt] {
        q + Array(repeating: Punkt(p: mitte, r: 0, a: 0), count: anzahl - q.count)
    }

    private(set) var stand: Stand = .ruhe
    /// Still: auf dem anderen Monitor zeigt macOS nur eine eingefrorene Kopie des Symbols. Damit sie nicht mitten in
    /// einer Bewegung hängen bleibt, zeigt die Figur kurz ein ruhiges, blasses Standbild des Zustands
    private(set) var still = false
    private var seit = Date.distantPast
    /// Die vorige Bewegung läuft während des Übergangs weiter und wird nur langsam ausgeblendet, damit die
    /// Punkte nie stehen bleiben und neu anfahren
    private var vorher: Vorher?
    /// Ein gemeinsamer Grundtakt für alle Bewegungen. Schimmer: ein Weg je Takt; Karussell: eine Runde in zwei Takten; Klopfen, Zucken und Atmen
    /// alle zwei Takte; Anstupsen dreimal je Takt.
    static let takt: Double = 2.5
    static let uebergang: Double = 1.4
    /// Braucht ein Chat dich (wartet, Fehler, Limit), ploppt die Figur dreimal kurz hintereinander auf, damit man es
    /// auch aus dem Augenwinkel merkt. Danach bleibt sie ruhig, bis wieder angestupst wird.
    static let stupsStaende: Set<Stand> = [.wartet, .fehler, .limit]
    private var stupsAb: Date?
    private static let stupsMal = 3, stupsPlopp = 0.7, stupsTakt = takt / 3
    private static var stupsDauer: Double { Double(stupsMal - 1) * stupsTakt + stupsPlopp }

    /// Noch einmal anstupsen (z. B. als Erinnerung, solange niemand reagiert)
    mutating func stupsen(_ jetzt: Date = Date()) { if Self.stupsStaende.contains(stand), !still { stupsAb = jetzt } }

    mutating func setze(_ s: Stand, _ jetzt: Date = Date()) {
        guard s != stand else { return }
        wechsel(jetzt)
        stand = s
        // Erst hüpfen, wenn die Figur fast steht
        stupsAb = Self.stupsStaende.contains(s) && !still ? jetzt.addingTimeInterval(Self.uebergang - 0.1) : nil
    }

    /// Bewegung anhalten oder wieder laufen lassen, weich übergeblendet
    mutating func stillstehen(_ an: Bool, sofort: Bool = false, _ jetzt: Date = Date()) {
        guard an != still else { return }
        wechsel(jetzt)
        // Sofort: ohne Überblenden, damit die Kopie auf dem verlassenen Monitor schon den Punkt zeigt
        if sofort { vorher = nil }
        still = an
        stupsAb = nil
    }

    private mutating func wechsel(_ jetzt: Date) {
        var alt = self
        alt.kappen(jetzt)
        alt.stupsAb = nil
        vorher = Vorher(alt)
        seit = jetzt
    }

    /// Ältere Übergänge, die schon fertig sind, vergessen (sonst wächst die Kette bei schnellem Wechsel)
    private mutating func kappen(_ jetzt: Date) {
        if jetzt.timeIntervalSince(seit) >= Self.uebergang { vorher = nil } else { vorher?.morph.kappen(jetzt) }
    }

    /// Bilder pro Sekunde, die gerade nötig sind; nil = steht still, kein Takt
    func takt(_ jetzt: Date = Date()) -> Double? {
        let t = jetzt.timeIntervalSince(seit)
        // Übergänge und Anstupsen so flüssig, wie der Bildschirm kann; gleichmäßige Bewegungen brauchen weniger
        if vorher != nil, t < Self.uebergang { return 120 }
        if let ab = stupsAb, jetzt.timeIntervalSince(ab) < Self.stupsDauer + 0.1 { return 120 }
        if still { return t < 1.4 ? 120 : nil }
        switch stand {
        case .denkt, .werkzeug: return 60
        case .wartet: return 60                     // Klopfen
        case .fehler: return 60                     // Zucken
        default: return t < 1.4 ? 120 : nil
        }
    }

    // MARK: Bewegungen

    private static func weich(_ t: CGFloat) -> CGFloat { t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2 }
    private static func klemm(_ t: Double) -> CGFloat { CGFloat(min(1, max(0, t))) }
    private static func l(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
    private static func l(_ a: Punkt, _ b: Punkt, lage: CGFloat, form: CGFloat) -> Punkt {
        Punkt(p: CGPoint(x: l(a.p.x, b.p.x, lage), y: l(a.p.y, b.p.y, lage)),
              r: max(0, l(a.r, b.r, form)), a: l(a.a, b.a, form), streck: max(0.3, l(a.streck, b.streck, form)), z: l(a.z, b.z, form))
    }

    /// Denken als Laufband: die Punkte gleiten gleichmäßig nach rechts, am
    /// Rand werden sie kleiner und blenden aus, links kommt der nächste herein
    private static func laufband(_ t: Double) -> [Punkt] {
        mitVerborgenen((0..<3).map { i in
            let x = (t / 1.8 * 7 + Double(i) * 7).truncatingRemainder(dividingBy: 21) + 0.5
            let rand = CGFloat(max(0, min(1, min(x - 0.5, 21.5 - x) / 4)))
            return Punkt(p: CGPoint(x: CGFloat(x), y: mitte.y), r: radius * rand, a: rand)
        })
    }

    /// Denken als Schimmer: drei ruhige Punkte, ein Lichtschein wandert von links
    /// nach rechts und wieder zurück und lässt sie nacheinander heller und etwas größer werden
    private static func schimmer(_ t: Double) -> [Punkt] {
        // Ruhig: breiter, weicher Schein, der wie ein Pendel hin und her schwingt,
        // und nur leichte Unterschiede in Helligkeit und Größe
        let w = mitte.x + 11 * CGFloat(sin(t / takt * .pi - .pi / 2))
        return mitVerborgenen(linie.map { x in
            let g = exp(-pow((x - w) / 6.5, 2))
            return Punkt(p: CGPoint(x: x, y: mitte.y), r: 2.55 + 0.35 * g, a: 0.45 + 0.55 * g)
        })
    }

    /// 3D: Drehung um die senkrechte Achse, leicht von oben gesehen, deshalb liegt die Bahn etwas geneigt
    /// Eine Runde in zwei Grundtakten.
    private static func karussell(_ t: Double) -> [Punkt] {
        let start: [Double] = [4, 0, 2]
        return mitVerborgenen((0..<3).map { (i: Int) -> Punkt in
            // Beginnt dort, wo die Punkte in der Reihe stehen, damit der Wechsel aus der Reihe ohne Sprung ist
            let phi: Double = start[i] * .pi / 3 + t / (2 * takt) * 2 * .pi
            let z = CGFloat(cos(phi))
            let k: CGFloat = (z + 1) / 2
            let x: CGFloat = mitte.x + 8.08 * CGFloat(sin(phi))
            let y: CGFloat = mitte.y + 2 * z
            return Punkt(p: CGPoint(x: x, y: y), r: radius * (0.7 + 0.42 * k), a: 0.55 + 0.45 * k)
        })
    }

    /// Figur für einen Stand, ohne Übergang
    private static func figur(_ s: Stand, _ t: Double) -> [Punkt] {
        func figur(_ q: [(CGFloat, CGFloat, CGFloat, CGFloat)]) -> [Punkt] {
            mitVerborgenen(q.map { Punkt(p: CGPoint(x: $0.0, y: $0.1), r: $0.2, a: $0.2 > 0 ? 1 : 0, streck: $0.3) })
        }
        switch s {
        case .ruhe: return ruheFigur
        case .denkt: return schimmer(t)
        case .werkzeug: return karussell(t)
        // Fertig: die drei laufen zu einem weißen Punkt zusammen
        case .fertig: return einPunkt(1)
        // Wartet auf dich: großer Punkt mit kleinem Kennzeichen oben rechts, wie eine Mitteilung
        case .wartet: return figur([(10, 10, 4.2, 1), (17, 4.2, 2.1, 1), (11, 9, 0, 1)])
        // Fehler: die drei geraten durcheinander
        case .fehler: return figur([(4.6, 7.4, 2.35, 1), (11.2, 12.4, 2.1, 1), (17.4, 5.6, 1.9, 1)])
        // Limit: leerlaufen, die Punkte werden nach rechts kleiner und blasser
        case .limit:
            return mitVerborgenen([Punkt(p: CGPoint(x: 4.5, y: 9), r: 2.7), Punkt(p: CGPoint(x: 11, y: 9), r: 2.0, a: 0.6),
                                   Punkt(p: CGPoint(x: 17.5, y: 9), r: 1.35, a: 0.3)])
        }
    }

    /// Ein ruhiges Bild je Zustand für die eingefrorene Kopie auf dem anderen Monitor: arbeitet = drei gleiche Punkte
    private static func standbild(_ s: Stand) -> [Punkt] {
        switch s {
        case .denkt, .werkzeug: mitVerborgenen(linie.map { Punkt(p: CGPoint(x: $0, y: mitte.y), r: 2.7) })
        default: figur(s, 0)
        }
    }

    func punkte(_ jetzt: Date = Date()) -> [Punkt] {
        let t = jetzt.timeIntervalSince(seit)
        if still {
            // Standbild des aktuellen Zustands ohne Bewegung; ausgegraut wird es beim Zeichnen
            return uebergang(zu: Self.standbild(stand), t, jetzt)
        }
        var ziel = Self.figur(stand, t)
        // Fehler atmet: leicht größer und kleiner und dabei von Grau zu Weiß, aber nie unsichtbar,
        // damit es auffällt
        if stand == .fehler, t > 1.2 {
            let w = CGFloat(sin((t - 1.2) * 2 * .pi / (2 * Self.takt)))
            let s = 1 + 0.04 * w, hell = 0.72 + 0.28 * w        // Deckkraft zwischen 0,44 und 1
            ziel = ziel.map { q in
                var q = q
                q.p = CGPoint(x: Self.mitte.x + (q.p.x - Self.mitte.x) * s, y: Self.mitte.y + (q.p.y - Self.mitte.y) * s)
                q.r *= s; q.a *= hell
                return q
            }
        }
        // Wartet klopft: das Kennzeichen hüpft alle zwei Takte zweimal kurz nach oben, wie ein Anklopfen
        if stand == .wartet, t > 1.1 {
            let u = (t - 1.1).truncatingRemainder(dividingBy: 2 * Self.takt)
            for (start, hoehe) in [(0.0, 1.8), (0.62, 1.1)] {
                let v = (u - start) / 0.54
                if v > 0, v < 1 { ziel[1].p.y -= CGFloat(hoehe * sin(.pi * v)) }
            }
        }
        // Fehler zuckt alle zwei Takte kurz zur Seite und schwingt aus
        if stand == .fehler, t > 1.1 {
            let u = (t - 1.1).truncatingRemainder(dividingBy: 2 * Self.takt)
            if u < 1.1 {
                let dx = 0.9 * CGFloat(sin(u * 2 * .pi * 4) * exp(-u * 3.2))
                ziel = ziel.map { q in var q = q; q.p.x += dx; return q }
            }
        }
        if let ab = stupsAb {
            let u = jetzt.timeIntervalSince(ab)
            // Dreimal kurz größer und zurück, mit kleiner Pause dazwischen
            let i = (u / Self.stupsTakt).rounded(.down), v = u - i * Self.stupsTakt
            if u >= 0, Int(i) < Self.stupsMal, v < Self.stupsPlopp {
                let k = 1 + 0.28 * CGFloat(sin(.pi * v / Self.stupsPlopp))
                ziel = ziel.map { q in var q = q
                    q.p = CGPoint(x: Self.mitte.x + (q.p.x - Self.mitte.x) * k, y: Self.mitte.y + (q.p.y - Self.mitte.y) * k)
                    q.r *= k; return q }
            }
        }
        // Jeder Punkt gleitet von seiner Stelle direkt in die nächste, weich und ohne Nachfedern, nie über
        // einen Punkt in der Mitte
        return uebergang(zu: ziel, t, jetzt)
    }

    private func uebergang(zu ziel: [Punkt], _ t: Double, _ jetzt: Date) -> [Punkt] {
        guard let alt = vorher, t < Self.uebergang else { return ziel }
        let von = alt.morph.punkte(jetzt)
        let lage = Self.weich(Self.klemm(t / Self.uebergang)), form = Self.weich(Self.klemm(t / (Self.uebergang * 0.85)))
        return (0..<Self.anzahl).map { Self.l(von[$0], ziel[$0], lage: lage, form: form) }
    }

    /// Fertig: die Punkte verschmelzen wie Flüssigkeit zu einem. Nur während des Übergangs,
    /// danach ist es ein einzelner Punkt und wird wieder einfach gezeichnet
    func fluessig(_ jetzt: Date = Date()) -> Bool {
        guard jetzt.timeIntervalSince(seit) < Self.uebergang else { return false }
        return stand == .fertig || vorher?.morph.stand == .fertig
    }

    // MARK: Zeichnen

    func zeichne(in ctx: CGContext, hoehe: CGFloat, jetzt: Date = Date()) {
        let s = hoehe / Self.hoehe
        ctx.saveGState(); defer { ctx.restoreGState() }
        ctx.scaleBy(x: s, y: s)
        ctx.setFillColor(NSColor.black.cgColor)
        for q in punkte(jetzt).sorted(by: { $0.z < $1.z }) where q.a > 0.01 && q.r > 0.05 {
            ctx.setAlpha(q.a)
            let rx = q.r / sqrt(q.streck), ry = q.r * sqrt(q.streck)
            ctx.fillEllipse(in: CGRect(x: q.p.x - rx, y: q.p.y - ry, width: 2 * rx, height: 2 * ry))
        }
    }

    /// Vorlagenbild für die Menüleiste: macOS färbt es selbst hell oder dunkel
    func bild(hoehe: CGFloat = 18, jetzt: Date = Date()) -> NSImage {
        let img = NSImage(size: NSSize(width: Self.breite * hoehe / Self.hoehe, height: hoehe), flipped: true) { r in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            self.zeichne(in: ctx, hoehe: r.height, jetzt: jetzt)
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "Threepoint"
        return img
    }
}

/// Die drei Punkte als Grafik-Ebenen im Menüleisten-Knopf: pro Bild werden nur Lage, Größe und Deckkraft
/// gesetzt, statt ein neues Bild zu malen (vorher rund 45 % CPU beim Animieren).
final class PunkteAnsicht: NSView {
    private let ebenen: [CALayer] = (0..<Morph.anzahl).map { _ in CALayer() }
    /// Für das Verschmelzen: ein kleines Bild, Pixel für Pixel aus den Punkten berechnet
    private let fluss = CALayer()
    private var farbe: (CGFloat, CGFloat, CGFloat) = (0, 0, 0)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        for e in ebenen {
            e.actions = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull(), "transform": NSNull(), "backgroundColor": NSNull()]
            layer?.addSublayer(e)
        }
        fluss.actions = ["contents": NSNull(), "frame": NSNull(), "hidden": NSNull()]
        fluss.isHidden = true
        layer?.addSublayer(fluss)
        farbeSetzen()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }     // Klicks gehen an den Knopf
    override func viewDidChangeEffectiveAppearance() { farbeSetzen() }

    private func farbeSetzen() {
        // Farbe wie die Schrift der Menüleiste (hell oder dunkel), beim geöffneten Menü wie ein markiertes Symbol
        // Immer die Vibrant-Variante: beim Wechsel der aktiven Menüleiste springt macOS mehrmals zwischen Aqua und
        // Vibrant hin und her, und die Punkte flackerten in der Helligkeit
        let dunkel = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        var c = NSColor.labelColor.cgColor
        (NSAppearance(named: dunkel ? .vibrantDark : .vibrantLight) ?? effectiveAppearance)
            .performAsCurrentDrawingAppearance { c = NSColor.labelColor.cgColor }
        guard c != ebenen.first?.backgroundColor else { return }
        for e in ebenen { e.backgroundColor = c }
        let rgb = NSColor(cgColor: c)?.usingColorSpace(.sRGB)
        farbe = (rgb?.redComponent ?? 0, rgb?.greenComponent ?? 0, rgb?.blueComponent ?? 0)
    }

    func zeige(_ punkte: [Punkt], fluessig: Bool = false) {
        // So hoch wie Schrift und Symbole der Leiste (15 pt), mittig im Knopf
        let s = min(bounds.height, 15) / Morph.hoehe
        let dx = (bounds.width - Morph.breite * s) / 2, dy = (bounds.height - Morph.hoehe * s) / 2
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        fluss.isHidden = !fluessig
        for e in ebenen { e.isHidden = fluessig }
        if fluessig { fluss.frame = bounds; fluss.contents = verschmolzen(punkte, s: s, dx: dx, dy: dy); return }
        for (e, q) in zip(ebenen, punkte) {
            let d = max(0, 2 * q.r * s)
            e.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            e.cornerRadius = d / 2
            e.position = CGPoint(x: dx + q.p.x * s, y: dy + q.p.y * s)
            e.transform = CATransform3DMakeScale(1 / sqrt(q.streck), sqrt(q.streck), 1)
            e.opacity = Float(q.a)
            e.zPosition = q.z
        }
    }

    /// Jeder Punkt wirkt nur in seiner Nähe (Reichweite 1,6 × Radius), deshalb verbinden sich Punkte erst,
    /// wenn sie sich fast berühren; ein einzelner Punkt ist genau so groß wie sonst
    private func verschmolzen(_ punkte: [Punkt], s: CGFloat, dx: CGFloat, dy: CGFloat) -> CGImage? {
        let k = window?.backingScaleFactor ?? 2
        let w = Int(bounds.width * k), h = Int(bounds.height * k)
        guard w > 0, h > 0 else { return nil }
        let d = punkte.filter { $0.r > 0.05 && $0.a > 0.01 }
            .map { (x: dx + $0.p.x * s, y: dy + $0.p.y * s, r2: pow($0.r * s, 2) * 2.56, a: $0.a) }
        let schwelle: CGFloat = pow(1 - 1 / 2.56, 2)
        var px = [UInt8](repeating: 0, count: w * h * 4)
        // Zeigt die Ebene ihren Inhalt gespiegelt (gespiegelte Ansicht), die Zeilen andersherum füllen
        let gespiegelt = fluss.contentsAreFlipped()
        for j in 0..<h {
            let y = (CGFloat(gespiegelt ? h - 1 - j : j) + 0.5) / k
            for i in 0..<w {
                let x = (CGFloat(i) + 0.5) / k
                var f: CGFloat = 0, fa: CGFloat = 0
                for q in d {
                    let dd = (x - q.x) * (x - q.x) + (y - q.y) * (y - q.y)
                    if dd < q.r2 { let v = (1 - dd / q.r2) * (1 - dd / q.r2); f += v; fa += v * q.a }
                }
                guard f > 0 else { continue }
                let deckung = min(1, max(0, (f - schwelle + 0.05) / 0.1)) * min(1, fa / f)
                let n = (j * w + i) * 4
                px[n] = UInt8(farbe.0 * deckung * 255); px[n + 1] = UInt8(farbe.1 * deckung * 255)
                px[n + 2] = UInt8(farbe.2 * deckung * 255); px[n + 3] = UInt8(deckung * 255)
            }
        }
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        return ctx.makeImage()
    }
}

/// Hülle, damit ein Morph seinen Vorgänger enthalten kann
final class Vorher {
    var morph: Morph
    init(_ m: Morph) { morph = m }
}
