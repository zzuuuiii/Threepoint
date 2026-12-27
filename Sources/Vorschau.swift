import AppKit

// Vorschau als Bild (zum Prüfen ohne Bildschirmaufnahme): oben alle Figuren in Leistengröße hell und
// dunkel, darunter vergrößerte Filmstreifen von Hüpfen, Drehen, Wechsel und einem Übergang zur Figur.

enum Vorschau {
    static func schreiben(nach pfad: String) {
        let t0 = Date(timeIntervalSinceReferenceDate: 0)
        func m(_ s: Stand, ab: Stand? = nil, vor: Double = 0) -> Morph {
            var m = Morph()
            if let ab { m.setze(ab, t0.addingTimeInterval(-10)) }
            m.setze(s, t0.addingTimeInterval(-vor)); return m
        }
        let staende: [Stand] = [.ruhe, .denkt, .werkzeug, .fertig, .wartet, .fehler, .limit]
        // Reihen: (Morph, Zeitpunkte)
        let reihen: [(Morph, [Double])] = [
            (m(.denkt, ab: .ruhe, vor: 3), stride(from: 0.0, to: 2.0, by: 0.1).map { $0 }),
            (m(.werkzeug, ab: .ruhe, vor: 3), stride(from: 0.0, to: 2.6, by: 0.13).map { $0 }),
            (m(.werkzeug, ab: .denkt), stride(from: 0.0, to: 1.0, by: 0.05).map { $0 }),
            (m(.fertig, ab: .denkt), stride(from: 0.0, to: 1.4, by: 0.07).map { $0 }),
            (m(.fehler, ab: .werkzeug), stride(from: 0.0, to: 1.4, by: 0.07).map { $0 }),
            (m(.limit, ab: .denkt), stride(from: 0.0, to: 1.4, by: 0.07).map { $0 }),
        ]
        let s: CGFloat = 2.2, zw = Morph.breite * s + 8, zh = Morph.hoehe * s + 8
        let W = Int(20 * zw + 24), H = Int(2 * 34 + CGFloat(reihen.count) * zh + 40)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W * 2, pixelsHigh: H * 2, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let g = NSGraphicsContext(bitmapImageRep: rep) else { return }
        rep.size = NSSize(width: W, height: H)
        NSGraphicsContext.current = g
        let ctx = g.cgContext
        ctx.translateBy(x: 0, y: CGFloat(H * 2)); ctx.scaleBy(x: 2, y: -2)    // doppelte Auflösung, y nach unten wie im Symbol
        ctx.setFillColor(NSColor(white: 0.07, alpha: 1).cgColor); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        func male(_ morph: Morph, _ t: Double, x: CGFloat, y: CGFloat, faktor: CGFloat, farbe: NSColor) {
            // Vorlagenbild einfärben: erst Maske zeichnen, dann Farbe darüber
            ctx.saveGState(); ctx.translateBy(x: x, y: y)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            morph.zeichne(in: ctx, hoehe: Morph.hoehe * faktor, jetzt: t0.addingTimeInterval(t))
            ctx.setBlendMode(.sourceIn); ctx.setFillColor(farbe.cgColor)
            ctx.fill(CGRect(x: -2, y: -2, width: Morph.breite * faktor + 4, height: Morph.hoehe * faktor + 4))
            ctx.endTransparencyLayer(); ctx.restoreGState()
        }
        for (k, hell) in [false, true].enumerated() {
            let y = 12 + CGFloat(k) * 34
            ctx.setFillColor(NSColor(white: hell ? 0.9 : 0.17, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 12, y: y, width: CGFloat(staende.count) * 40 + 8, height: 26))
            for (i, st) in staende.enumerated() {
                let a: Double = st == .denkt ? 0.3 : st == .werkzeug ? 0.4 : 2.0
                male(m(st, ab: .ruhe, vor: 3), a, x: 18 + CGFloat(i) * 40, y: y + 4, faktor: 1, farbe: hell ? .black : .white)
            }
        }
        for (r, (morph, zeiten)) in reihen.enumerated() {
            for (i, t) in zeiten.enumerated() {
                male(morph, t, x: 12 + CGFloat(i) * zw, y: 2 * 34 + 24 + CGFloat(r) * zh, faktor: s, farbe: .white)
            }
        }
        NSGraphicsContext.current = nil
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: pfad))
    }
}
