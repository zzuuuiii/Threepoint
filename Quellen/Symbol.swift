import AppKit

// Das Symbol besteht immer nur aus den drei Punkten (2026-11-30: keine fremden Zeichen).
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
}

struct Morph {
    static let breite: CGFloat = 22, hoehe: CGFloat = 18
    static let radius: CGFloat = 2.35
    static let mitte = CGPoint(x: 11, y: 9)
    private static let linie: [CGFloat] = [4, 11, 18]
    /// Nichts läuft: ein grauer Punkt bleibt stehen. Fertig ist derselbe Punkt in Weiß,
    /// so wird aus „fertig“ nach dem Ansehen einfach wieder Ruhe, und beim Start teilt er sich in drei.
    static let punktRadius: CGFloat = 4.5   // so kräftig wie die übrigen Symbole (2026-11-30: war zu klein)
    private static var ruheFigur: [Punkt] { mitVerborgenen(Array(repeating: Punkt(p: mitte, r: punktRadius, a: 0.45), count: 3)) }
    /// Höchstens fünf Punkte (Platz für Figuren mit mehr Punkten); sonst warten zwei unsichtbar in der Mitte
    static let anzahl = 5
    private static func mitVerborgenen(_ q: [Punkt]) -> [Punkt] {
        q + Array(repeating: Punkt(p: mitte, r: 0, a: 0), count: anzahl - q.count)
    }

    private(set) var stand: Stand = .ruhe
    private var seit = Date.distantPast
    /// Die vorige Bewegung läuft während des Übergangs weiter und wird nur langsam ausgeblendet, damit die
    /// Punkte nie stehen bleiben und neu anfahren (2026-11-30: sauber von einer in die andere)
    private var vorher: Vorher?
    static let uebergang: Double = 1.1
    /// Braucht ein Chat dich (wartet, Fehler, Limit), ploppt die Figur dreimal kurz hintereinander auf, damit man es
    /// auch aus dem Augenwinkel merkt (2026-12-01). Danach bleibt sie ruhig, bis wieder angestupst wird.
    static let stupsStaende: Set<Stand> = [.wartet, .fehler, .limit]
    private var stupsAb: Date?
    private static let stupsMal = 3, stupsPlopp = 0.5, stupsTakt = 0.68
    private static var stupsDauer: Double { Double(stupsMal - 1) * stupsTakt + stupsPlopp }

    /// Noch einmal anstupsen (z. B. als Erinnerung, solange niemand reagiert)
    mutating func stupsen(_ jetzt: Date = Date()) { if Self.stupsStaende.contains(stand) { stupsAb = jetzt } }

    mutating func setze(_ s: Stand, _ jetzt: Date = Date()) {
        guard s != stand else { return }
        var alt = self
        alt.kappen(jetzt)
        alt.stupsAb = nil
        vorher = Vorher(alt)
        stand = s; seit = jetzt
        // Erst hüpfen, wenn die Figur fast steht
        stupsAb = Self.stupsStaende.contains(s) ? jetzt.addingTimeInterval(Self.uebergang - 0.1) : nil
    }

    /// Ältere Übergänge, die schon fertig sind, vergessen (sonst wächst die Kette bei schnellem Wechsel)
    private mutating func kappen(_ jetzt: Date) {
        if jetzt.timeIntervalSince(seit) >= Self.uebergang { vorher = nil } else { vorher?.morph.kappen(jetzt) }
    }

    /// Bilder pro Sekunde, die gerade nötig sind; nil = steht still, kein Takt
    func takt(_ jetzt: Date = Date()) -> Double? {
        let t = jetzt.timeIntervalSince(seit)
        if vorher != nil, t < Self.uebergang { return 60 }
        if let ab = stupsAb, jetzt.timeIntervalSince(ab) < Self.stupsDauer + 0.1 { return 60 }
        switch stand {
        case .denkt, .werkzeug: return 60
        case .wartet, .fehler: return t < 1.4 ? 60 : 30      // leises Atmen braucht weniger Bilder
        default: return t < 1.4 ? 60 : nil
        }
    }

    // MARK: Bewegungen

    private static func weich(_ t: CGFloat) -> CGFloat { t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2 }
    private static func klemm(_ t: Double) -> CGFloat { CGFloat(min(1, max(0, t))) }
    private static func l(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
    private static func l(_ a: Punkt, _ b: Punkt, lage: CGFloat, form: CGFloat) -> Punkt {
        Punkt(p: CGPoint(x: l(a.p.x, b.p.x, lage), y: l(a.p.y, b.p.y, lage)),
              r: max(0, l(a.r, b.r, form)), a: l(a.a, b.a, form), streck: max(0.3, l(a.streck, b.streck, form)))
    }

    /// Denken als Laufband (2026-12-01, vorher Hüpfen): die Punkte gleiten gleichmäßig nach rechts, am
    /// Rand werden sie kleiner und blenden aus, links kommt der nächste herein
    private static func laufband(_ t: Double) -> [Punkt] {
        mitVerborgenen((0..<3).map { i in
            let x = (t / 1.8 * 7 + Double(i) * 7).truncatingRemainder(dividingBy: 21) + 0.5
            let rand = CGFloat(max(0, min(1, min(x - 0.5, 21.5 - x) / 4)))
            return Punkt(p: CGPoint(x: CGFloat(x), y: mitte.y), r: radius * rand, a: rand)
        })
    }

    /// 3D: gleichmäßige Drehung um die senkrechte Achse, leicht von oben gesehen (eine Runde 3,8 s)
    private static func karussell(_ t: Double) -> [Punkt] {
        mitVerborgenen((0..<3).map { i in
            // Beginnt genau dort, wo die Punkte in der Reihe stehen, damit der Wechsel aus der Reihe ohne Sprung ist
            let phi = Double([4, 0, 2][i]) * .pi / 3 + t / 3.8 * 2 * .pi
            let z = CGFloat(cos(phi)), k = (z + 1) / 2
            return Punkt(p: CGPoint(x: mitte.x + 8.08 * CGFloat(sin(phi)), y: mitte.y + 2 * z),
                         r: radius * (0.7 + 0.42 * k), a: 0.55 + 0.45 * k)
        })
    }

    /// Figur für einen Stand, ohne Übergang
    private static func figur(_ s: Stand, _ t: Double) -> [Punkt] {
        func figur(_ q: [(CGFloat, CGFloat, CGFloat, CGFloat)]) -> [Punkt] {
            mitVerborgenen(q.map { Punkt(p: CGPoint(x: $0.0, y: $0.1), r: $0.2, a: $0.2 > 0 ? 1 : 0, streck: $0.3) })
        }
        switch s {
        case .ruhe: return ruheFigur
        case .denkt: return laufband(t)
        case .werkzeug: return karussell(t)
        // Fertig: die drei laufen zu einem weißen Punkt zusammen
        case .fertig: return mitVerborgenen(Array(repeating: Punkt(p: mitte, r: punktRadius), count: 3))
        // Zeichen seit 2026-12-01 (aus Vorschlägen gewählt)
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

    func punkte(_ jetzt: Date = Date()) -> [Punkt] {
        let t = jetzt.timeIntervalSince(seit)
        var ziel = Self.figur(stand, t)
        // Wartet und Fehler atmen: leicht größer und kleiner und dabei von Grau zu Weiß, aber nie unsichtbar,
        // damit es auffällt
        if stand == .wartet || stand == .fehler, t > 1.2 {
            let w = CGFloat(sin((t - 1.2) * 2 * .pi / 3.2))
            let s = 1 + 0.04 * w, hell = 0.72 + 0.28 * w        // Deckkraft zwischen 0,44 und 1
            ziel = ziel.map { q in
                var q = q
                q.p = CGPoint(x: Self.mitte.x + (q.p.x - Self.mitte.x) * s, y: Self.mitte.y + (q.p.y - Self.mitte.y) * s)
                q.r *= s; q.a *= hell
                return q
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
        // einen Punkt in der Mitte (2026-11-30: bewusst, nicht zu schnell, ohne Umweg)
        guard let alt = vorher, t < Self.uebergang else { return ziel }
        let von = alt.morph.punkte(jetzt)
        let lage = Self.weich(Self.klemm(t / Self.uebergang)), form = Self.weich(Self.klemm(t / (Self.uebergang * 0.85)))
        return (0..<Self.anzahl).map { Self.l(von[$0], ziel[$0], lage: lage, form: form) }
    }

    // MARK: Zeichnen

    func zeichne(in ctx: CGContext, hoehe: CGFloat, jetzt: Date = Date()) {
        let s = hoehe / Self.hoehe
        ctx.saveGState(); defer { ctx.restoreGState() }
        ctx.scaleBy(x: s, y: s)
        ctx.setFillColor(NSColor.black.cgColor)
        for q in punkte(jetzt) where q.a > 0.01 && q.r > 0.05 {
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

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        for e in ebenen {
            e.actions = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull(), "transform": NSNull(), "backgroundColor": NSNull()]
            layer?.addSublayer(e)
        }
        farbeSetzen()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }     // Klicks gehen an den Knopf
    override func viewDidChangeEffectiveAppearance() { farbeSetzen() }

    private func farbeSetzen() {
        // Farbe wie die Schrift der Menüleiste (hell oder dunkel), beim geöffneten Menü wie ein markiertes Symbol
        var c = NSColor.labelColor.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { c = NSColor.labelColor.cgColor }
        for e in ebenen { e.backgroundColor = c }
    }

    func zeige(_ punkte: [Punkt]) {
        // So hoch wie Schrift und Symbole der Leiste (15 pt), mittig im Knopf (2026-11-30: 19 pt zu groß)
        let s = min(bounds.height, 15) / Morph.hoehe
        let dx = (bounds.width - Morph.breite * s) / 2, dy = (bounds.height - Morph.hoehe * s) / 2
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (e, q) in zip(ebenen, punkte) {
            let d = max(0, 2 * q.r * s)
            e.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            e.cornerRadius = d / 2
            e.position = CGPoint(x: dx + q.p.x * s, y: dy + q.p.y * s)
            e.transform = CATransform3DMakeScale(1 / sqrt(q.streck), sqrt(q.streck), 1)
            e.opacity = Float(q.a)
        }
        CATransaction.commit()
    }
}

/// Hülle, damit ein Morph seinen Vorgänger enthalten kann
final class Vorher {
    var morph: Morph
    init(_ m: Morph) { morph = m }
}
