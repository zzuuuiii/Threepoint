// Zeichnet das App-Symbol (1024 × 1024): drei Punkte mitten im Hüpfen auf dunklem Grund.
// Aufruf: swift werkzeug/logo.swift AUSGABE.png
import AppKit

let n: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(n), pixelsHigh: Int(n), bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
let rgb = CGColorSpaceCreateDeviceRGB()
func farbe(_ w: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(red: w, green: w, blue: w, alpha: a) }

// Fläche nach Apples Raster: 824 pt groß, abgerundet, mit weichem Schatten
let koerper = CGRect(x: 100, y: 100, width: 824, height: 824)
let form = CGPath(roundedRect: koerper, cornerWidth: 186, cornerHeight: 186, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: farbe(0, 0.35))
ctx.addPath(form); ctx.setFillColor(farbe(0.1)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(form); ctx.clip()
let grund = CGGradient(colorsSpace: rgb, colors: [CGColor(red: 0.19, green: 0.19, blue: 0.22, alpha: 1),
                                                 CGColor(red: 0.06, green: 0.06, blue: 0.08, alpha: 1)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(grund, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
// Feiner Glanz oben
let glanz = CGGradient(colorsSpace: rgb, colors: [farbe(1, 0.10), farbe(1, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glanz, startCenter: CGPoint(x: 512, y: 980), startRadius: 0, endCenter: CGPoint(x: 512, y: 980), endRadius: 620, options: [])
ctx.restoreGState()
// Innenkante
ctx.addPath(CGPath(roundedRect: koerper.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 185, cornerHeight: 185, transform: nil))
ctx.setStrokeColor(farbe(1, 0.10)); ctx.setLineWidth(3); ctx.strokePath()

// Drei Punkte wie mitten im Hüpfen: links unten, Mitte oben und leicht gestreckt, rechts halb
let punkte: [(x: CGFloat, y: CGFloat, r: CGFloat, streck: CGFloat)] = [
    (316, 462, 74, 1.0), (512, 582, 80, 1.12), (708, 508, 76, 1.04)]
for p in punkte {
    let rx = p.r / sqrt(p.streck), ry = p.r * sqrt(p.streck)
    // Schatten auf dem Grund
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: farbe(0, 0.55))
    ctx.setFillColor(farbe(0.96)); ctx.fillEllipse(in: CGRect(x: p.x - rx, y: p.y - ry, width: 2 * rx, height: 2 * ry))
    ctx.restoreGState()
    // Leichte Wölbung: oben heller, unten etwas grauer
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: p.x - rx, y: p.y - ry, width: 2 * rx, height: 2 * ry)); ctx.clip()
    let kugel = CGGradient(colorsSpace: rgb, colors: [farbe(1), farbe(0.78)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(kugel, startCenter: CGPoint(x: p.x - rx * 0.3, y: p.y + ry * 0.4), startRadius: 0,
                           endCenter: CGPoint(x: p.x, y: p.y), endRadius: max(rx, ry) * 1.15, options: [.drawsAfterEndLocation])
    ctx.restoreGState()
}
NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
