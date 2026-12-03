import AppKit

// Produktbilder für das Repository, direkt aus der echten Zeichnung des Symbols (kein Nachbau):
//   threepoint --produkt ORDNER   schreibt hero.png, states.png und menu.png

enum Produkt {
    private static let t0 = Date(timeIntervalSinceReferenceDate: 0)

    private static func morph(_ s: Stand, ab: Stand = .ruhe) -> Morph {
        var m = Morph(); m.setze(ab, t0.addingTimeInterval(-20)); m.setze(s, t0.addingTimeInterval(-10)); return m
    }

    /// Leinwand mit y nach unten und doppelter Auflösung; `malen` bekommt CG- und AppKit-Kontext
    private static func bild(_ w: CGFloat, _ h: CGFloat, nach url: URL, _ malen: (CGContext) -> Void) {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w * 2), pixelsHigh: Int(h * 2), bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: w, height: h)
        let basis = NSGraphicsContext(bitmapImageRep: rep)!
        let ctx = basis.cgContext
        ctx.translateBy(x: 0, y: h); ctx.scaleBy(x: 1, y: -1)        // die Rep ist schon doppelt aufgelöst
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        malen(ctx)
        NSGraphicsContext.current = nil
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    private static func verlauf(_ ctx: CGContext, _ r: CGRect, _ farben: [NSColor], start: CGPoint, ende: CGPoint) {
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: farben.map(\.cgColor) as CFArray, locations: nil)!
        ctx.saveGState(); ctx.clip(to: r); ctx.drawLinearGradient(g, start: start, end: ende, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]); ctx.restoreGState()
    }

    /// Symbol in einer Farbe (das Vorlagenbild ist schwarz; per Maske eingefärbt)
    private static func symbol(_ ctx: CGContext, _ m: Morph, at p: CGPoint, hoehe: CGFloat, farbe: NSColor, t: Double = 0) {
        let w = Morph.breite * hoehe / Morph.hoehe
        ctx.saveGState(); ctx.translateBy(x: p.x, y: p.y)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        m.zeichne(in: ctx, hoehe: hoehe, jetzt: t0.addingTimeInterval(t))
        ctx.setBlendMode(.sourceIn); ctx.setFillColor(farbe.cgColor); ctx.fill(CGRect(x: -4, y: -4, width: w + 8, height: hoehe + 8))
        ctx.endTransparencyLayer(); ctx.restoreGState()
    }

    private static func text(_ s: String, _ p: CGPoint, groesse: CGFloat, gewicht: NSFont.Weight = .regular, farbe: NSColor, mitte: Bool = false) {
        let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: groesse, weight: gewicht), .foregroundColor: farbe]
        let t = NSAttributedString(string: s, attributes: a)
        let w = t.size().width
        t.draw(at: CGPoint(x: mitte ? p.x - w / 2 : p.x, y: p.y))
    }

    /// SF Symbol als Vorlage in Farbe
    private static func sf(_ name: String, _ r: CGRect, farbe: NSColor) {
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: r.height, weight: .regular)) else { return }
        let bunt = NSImage(size: img.size, flipped: false) { b in
            img.draw(in: b); farbe.set(); b.fill(using: .sourceAtop); return true
        }
        let s = img.size, f = min(r.width / s.width, r.height / s.height)
        bunt.draw(in: CGRect(x: r.midX - s.width * f / 2, y: r.midY - s.height * f / 2, width: s.width * f, height: s.height * f))
    }

    /// Menüleiste wie auf dem Mac: Threepoint, dann Kontrollzentrum, WLAN, Batterie, Uhrzeit
    private static func leiste(_ ctx: CGContext, breite: CGFloat, m: Morph, t: Double, offen: Bool = false) -> CGFloat {
        ctx.setFillColor(NSColor(red: 0.07, green: 0.08, blue: 0.13, alpha: 0.72).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: breite, height: 28))
        var x = breite - 14
        let uhr = "Mon 30 Nov  9:41"
        let uw = NSAttributedString(string: uhr, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).size().width
        x -= uw; text(uhr, CGPoint(x: x, y: 6), groesse: 13, gewicht: .medium, farbe: .white)
        for n in ["battery.75percent", "wifi", "switch.2"] {
            x -= 30; sf(n, CGRect(x: x, y: 7, width: 20, height: 14), farbe: .white)
        }
        x -= 36
        if offen {
            ctx.setFillColor(NSColor.white.withAlphaComponent(0.2).cgColor)
            ctx.addPath(CGPath(roundedRect: CGRect(x: x - 3, y: 3, width: 32, height: 22), cornerWidth: 6, cornerHeight: 6, transform: nil)); ctx.fillPath()
        }
        symbol(ctx, m, at: CGPoint(x: x + 13 - Morph.breite * 15 / 36, y: 6.5), hoehe: 15, farbe: .white, t: t)
        return x + 13
    }

    static func schreiben(nach ordner: String) {
        _ = NSApplication.shared
        let dir = URL(fileURLWithPath: ordner, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let hintergrund = [NSColor(red: 0.23, green: 0.30, blue: 0.56, alpha: 1), NSColor(red: 0.08, green: 0.09, blue: 0.19, alpha: 1)]

        // 1. Hero: Menüleiste mit gleitenden Punkten, darunter groß das Symbol und der Name
        bild(1440, 800, nach: dir.appendingPathComponent("hero.png")) { ctx in
            verlauf(ctx, CGRect(x: 0, y: 0, width: 1440, height: 800), hintergrund, start: CGPoint(x: 1200, y: 0), ende: CGPoint(x: 200, y: 800))
            let denkt = morph(.denkt)
            _ = leiste(ctx, breite: 1440, m: denkt, t: 1.7)
            symbol(ctx, denkt, at: CGPoint(x: 720 - Morph.breite * 4.5, y: 250), hoehe: 162, farbe: .white, t: 1.7)
            text("Threepoint", CGPoint(x: 720, y: 470), groesse: 54, gewicht: .semibold, farbe: .white, mitte: true)
            text("Three dots in your menu bar that show what your AI chats are doing.", CGPoint(x: 720, y: 548), groesse: 22,
                 farbe: NSColor.white.withAlphaComponent(0.7), mitte: true)
        }

        // 2. Alle Zustände
        let staende: [(Stand, String, String, Double)] = [
            (.ruhe, "Idle", "nothing running", 0), (.denkt, "Thinking", "a soft light sweeps through", 1.7), (.werkzeug, "Using a tool", "dots rotate", 0.5),
            (.fertig, "Done", "dots merge into one", 0), (.wartet, "Needs you", "dot with a badge", 1.6), (.fehler, "Error", "dots in disarray", 1.6),
            (.limit, "Limit reached", "dots running low", 0)]
        bild(1440, 560, nach: dir.appendingPathComponent("states.png")) { ctx in
            ctx.setFillColor(NSColor(white: 0.07, alpha: 1).cgColor); ctx.fill(CGRect(x: 0, y: 0, width: 1440, height: 560))
            let spalte: CGFloat = 1440 / 7
            for (i, z) in staende.enumerated() {
                let cx = spalte * (CGFloat(i) + 0.5)
                ctx.setFillColor(NSColor(white: 0.13, alpha: 1).cgColor)
                ctx.addPath(CGPath(roundedRect: CGRect(x: cx - 88, y: 90, width: 176, height: 300), cornerWidth: 26, cornerHeight: 26, transform: nil)); ctx.fillPath()
                symbol(ctx, morph(z.0), at: CGPoint(x: cx - Morph.breite * 72 / 36, y: 150), hoehe: 72, farbe: .white, t: z.3)
                // Menüleistengröße darunter
                ctx.setFillColor(NSColor(white: 0.2, alpha: 1).cgColor)
                ctx.addPath(CGPath(roundedRect: CGRect(x: cx - 40, y: 270, width: 80, height: 28), cornerWidth: 7, cornerHeight: 7, transform: nil)); ctx.fillPath()
                symbol(ctx, morph(z.0), at: CGPoint(x: cx - Morph.breite * 15 / 36, y: 276.5), hoehe: 15, farbe: .white, t: z.3)
                text(z.1, CGPoint(x: cx, y: 322), groesse: 17, gewicht: .semibold, farbe: .white, mitte: true)
                text(z.2, CGPoint(x: cx, y: 348), groesse: 13, farbe: NSColor.white.withAlphaComponent(0.55), mitte: true)
            }
            text("Every state is made from the same three dots, and they glide from one shape into the next.", CGPoint(x: 720, y: 450),
                 groesse: 18, farbe: NSColor.white.withAlphaComponent(0.6), mitte: true)
        }

        // 3. Menü: die drei zuletzt benutzten Chats mit kurzem Namen
        bild(1000, 460, nach: dir.appendingPathComponent("menu.png")) { ctx in
            verlauf(ctx, CGRect(x: 0, y: 0, width: 1000, height: 460), hintergrund, start: CGPoint(x: 900, y: 0), ende: CGPoint(x: 100, y: 460))
            let w = morph(.werkzeug)
            let mx = leiste(ctx, breite: 1000, m: w, t: 0.5, offen: true)
            let menue = CGRect(x: mx - 26, y: 34, width: 260, height: 3 * 30 + 12)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 30, color: NSColor.black.withAlphaComponent(0.45).cgColor)
            ctx.setFillColor(NSColor(red: 0.16, green: 0.16, blue: 0.19, alpha: 0.96).cgColor)
            ctx.addPath(CGPath(roundedRect: menue, cornerWidth: 12, cornerHeight: 12, transform: nil)); ctx.fillPath()
            ctx.restoreGState()
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.12).cgColor); ctx.setLineWidth(1)
            ctx.addPath(CGPath(roundedRect: menue.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 12, cornerHeight: 12, transform: nil)); ctx.strokePath()
            let zeilen: [(Stand, String, Double)] = [(.werkzeug, "Website Relaunch", 0.5), (.denkt, "Rezepte App Login", 1.7), (.ruhe, "Urlaubsplanung Italien", 0)]
            for (i, z) in zeilen.enumerated() {
                let y = menue.minY + 6 + CGFloat(i) * 30
                if i == 0 {
                    ctx.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor)
                    ctx.addPath(CGPath(roundedRect: CGRect(x: menue.minX + 5, y: y, width: menue.width - 10, height: 28), cornerWidth: 6, cornerHeight: 6, transform: nil)); ctx.fillPath()
                }
                symbol(ctx, morph(z.0), at: CGPoint(x: menue.minX + 16, y: y + 7.5), hoehe: 13, farbe: .white, t: z.2)
                text(z.1, CGPoint(x: menue.minX + 46, y: y + 5), groesse: 14, farbe: .white)
            }
            text("Click the dots: if a chat needs you, you land right in it.", CGPoint(x: 500, y: 330), groesse: 20, farbe: .white, mitte: true)
            text("Otherwise you see your three most recent chats, with short names.", CGPoint(x: 500, y: 362), groesse: 17,
                 farbe: NSColor.white.withAlphaComponent(0.65), mitte: true)
        }
    }
}
