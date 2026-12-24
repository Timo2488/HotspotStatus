import AppKit
import QuartzCore

// Vier Signalbalken im Stil von ▮▯, selbst gezeichnet, damit sich bei einer
// Änderung nur der betroffene Balken füllt oder leert. Größe und Lage werden
// aus dem Zeichen ▮ der Menüleistenschrift gemessen, damit der Look gleich bleibt.
final class SignalBarsView: NSView {
    private struct Metrics {
        var barX: CGFloat      // linker Rand des Balkens innerhalb eines Zeichens
        var barY: CGFloat      // unterer Rand des Balkens in der Ansicht
        var barWidth: CGFloat
        var barHeight: CGFloat
        var advance: CGFloat   // Zeichenbreite inklusive Abstand
        var height: CGFloat    // Zeilenhöhe wie bei einem Textfeld in der Menüleiste
        var stroke: CGFloat    // Linienstärke von ▯
    }

    private static let metrics: Metrics = {
        let font = NSFont.menuBarFont(ofSize: 0)
        // So wie ein Textfeld die Zeile setzt: Höhe und Grundlinie von dort übernehmen.
        let probe = NSTextField(labelWithString: "▮")
        probe.font = font
        let lineHeight = ceil(probe.fittingSize.height)
        let baseline = lineHeight - probe.firstBaselineOffsetFromTop
        let advance = NSAttributedString(string: "▮▮", attributes: [.font: font]).size().width
            - NSAttributedString(string: "▮", attributes: [.font: font]).size().width
        // Gemessen wird am gezeichneten Zeichen in Bildschirmauflösung: Die Kantenglättung
        // lässt ▮ etwas größer wirken als seine geometrischen Maße.
        let scale = max(1, NSScreen.main?.backingScaleFactor ?? 2)
        if advance > 0, let filled = rendered("▮", font: font, scale: scale),
           let empty = rendered("▯", font: font, scale: scale) {
            return Metrics(barX: filled.rect.minX, barY: baseline + filled.rect.minY, barWidth: filled.rect.width,
                           barHeight: filled.rect.height, advance: advance, height: lineHeight,
                           stroke: max(1 / scale, empty.stroke))
        }
        // Rückfall, falls das Zeichen nicht gezeichnet werden kann.
        let size = font.pointSize
        return Metrics(barX: size * 0.15, barY: baseline, barWidth: size * 0.29, barHeight: size * 0.6,
                       advance: size * 0.6, height: lineHeight, stroke: 1)
    }()

    // Zeichnet ein Zeichen und liefert die deckenden Pixel als Rechteck in Punkten
    // (x ab Zeichenanfang, y ab Grundlinie) und die Linienstärke links in der Mitte.
    private static func rendered(_ character: String, font: NSFont, scale: CGFloat) -> (rect: CGRect, stroke: CGFloat)? {
        let width = Int(ceil(font.pointSize * 2 * scale)), height = Int(ceil(font.pointSize * 2 * scale))
        let origin = CGPoint(x: font.pointSize * 0.5, y: font.pointSize * 0.5)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.textPosition = origin
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: character, attributes: [
            .font: font, .foregroundColor: NSColor.black]))
        CTLineDraw(line, context)
        let bytesPerRow = context.bytesPerRow
        let pixels = data.bindMemory(to: UInt8.self, capacity: bytesPerRow * height)
        // Deckend: mehr als halb dunkel. Zeilen im Speicher laufen von oben nach unten.
        func dark(_ x: Int, _ row: Int) -> Bool { pixels[row * bytesPerRow + x] < 128 }
        var minX = Int.max, maxX = -1, minRow = Int.max, maxRow = -1
        for row in 0..<height { for x in 0..<width where dark(x, row) {
            minX = min(minX, x); maxX = max(maxX, x); minRow = min(minRow, row); maxRow = max(maxRow, row)
        } }
        guard maxX >= minX, maxRow >= minRow else { return nil }
        // Linienstärke als Deckung: halb deckende Randpixel zählen anteilig.
        var stroke: CGFloat = 0
        let middle = (minRow + maxRow) / 2
        var x = max(0, minX - 1)
        while x <= maxX {
            let coverage = CGFloat(255 - Int(pixels[middle * bytesPerRow + x])) / 255
            if coverage < 0.05 && stroke > 0 { break }
            stroke += coverage
            x += 1
        }
        let bottom = CGFloat(height - 1 - maxRow) / scale   // in Punkten von unten
        let rect = CGRect(x: CGFloat(minX) / scale - origin.x, y: bottom - origin.y,
                          width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxRow - minRow + 1) / scale)
        return (rect, stroke / scale)
    }

    private var outlines: [CALayer] = []
    private var fills: [CALayer] = []
    private var lights: [CALayer] = []     // rotes Lauflicht, liegt über den Balken
    private(set) var level: Int?
    private var color: NSColor = .labelColor

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        let m = Self.metrics
        for _ in 0..<4 {
            let outline = CALayer()
            outline.borderWidth = m.stroke
            outline.masksToBounds = true
            let fill = CALayer()
            fill.bounds = CGRect(x: 0, y: 0, width: m.barWidth, height: 0)
            outline.addSublayer(fill)
            layer?.addSublayer(outline)
            outlines.append(outline)
            fills.append(fill)
        }
        // Erst danach, damit das Leuchten über allen Balken liegt.
        for _ in 0..<4 {
            let light = CALayer()
            let red = CGColor(srgbRed: 1, green: 0.08, blue: 0.05, alpha: 1)
            light.backgroundColor = red
            light.shadowColor = red
            light.shadowOffset = .zero
            light.shadowRadius = 2.5
            light.shadowOpacity = 1
            light.opacity = 0
            layer?.addSublayer(light)
            lights.append(light)
        }
        placeLayers()
    }

    // AppKit dreht das Koordinatensystem der Layer je nach Ansichtshierarchie um.
    // Deshalb wird „unten“ bei jedem Einbau neu bestimmt statt angenommen.
    private func placeLayers() {
        guard let root = layer else { return }
        let m = Self.metrics
        let rootFlipped = root.contentsAreFlipped()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, (outline, fill)) in zip(outlines, fills).enumerated() {
            let y = rootFlipped ? bounds.height - m.barY - m.barHeight : m.barY
            outline.frame = CGRect(x: CGFloat(index) * m.advance + m.barX, y: y, width: m.barWidth, height: m.barHeight)
            lights[index].frame = outline.frame
            // Am unteren Rand verankert: Der Balken füllt sich von unten und leert sich nach unten.
            let flipped = outline.contentsAreFlipped()
            fill.anchorPoint = CGPoint(x: 0.5, y: flipped ? 1 : 0)
            fill.position = CGPoint(x: m.barWidth / 2, y: flipped ? m.barHeight : 0)
        }
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        placeLayers()
    }

    override func layout() {
        super.layout()
        placeLayers()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) wird nicht verwendet") }

    override var intrinsicContentSize: NSSize {
        let m = Self.metrics
        return NSSize(width: ceil(3 * m.advance + m.barX + m.barWidth), height: m.height)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColor(resolved(color))
    }

    // Systemfarben hängen vom Erscheinungsbild der Menüleiste ab.
    private func resolved(_ color: NSColor) -> CGColor {
        var result = color.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { result = color.cgColor }
        return result
    }

    private func applyColor(_ color: CGColor) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (outline, fill) in zip(outlines, fills) {
            outline.borderColor = color
            fill.backgroundColor = color
        }
        CATransaction.commit()
    }

    // Vergisst den Stand, damit das nächste Anzeigen ohne Animation erfolgt.
    // Direkt nach einer Suche bleibt Stufe 0, damit sich die Balken gleich sichtbar füllen.
    func reset() {
        if searching { endSearch() } else { stopScan(); level = nil }
    }

    // Zeigt 0–4 Balken. Bei einer echten Änderung und animated = true füllen sich
    // neue Balken nacheinander von unten und federn kräftig nach, wegfallende leeren
    // sich von rechts nach links und zucken dabei zusammen. Unveränderte Werte lassen die Ansicht in Ruhe,
    // damit eine laufende Animation nicht abgebrochen wird.
    func set(level newLevel: Int, color newColor: NSColor, animated: Bool) {
        // Der Übergang nach der Suche läuft immer zu Ende; danach gilt der neueste Wert.
        if arriving && animated {
            pending = (newLevel, newColor)
            return
        }
        // Nach einer Suche übernimmt das rote Licht den Übergang, von seinem jetzigen Stand aus.
        let remaining = searching && animated ? lights.map { $0.presentation()?.opacity ?? 0 } : nil
        endSearch()
        let newLevel = max(0, min(4, newLevel))
        let oldLevel = level
        let colorChanged = newColor != color
        guard newLevel != oldLevel || colorChanged else { return }
        // Ein echter Wechsel ist wichtiger als das Lauflicht.
        stopScan()
        let oldColor = resolved(color)
        level = newLevel
        color = newColor
        let cgColor = resolved(newColor)
        let full = Self.metrics.barHeight

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyColor(cgColor)
        for (index, fill) in fills.enumerated() {
            fill.bounds.size.height = index < newLevel ? full : 0
        }
        CATransaction.commit()

        guard animated, let oldLevel = oldLevel else { return }
        if let remaining = remaining { return arrive(from: remaining, oldColor: oldColor, newColor: cgColor) }
        let now = CACurrentMediaTime()
        if colorChanged {
            for (outline, fill) in zip(outlines, fills) {
                outline.add(colorAnimation("borderColor", from: oldColor, to: cgColor), forKey: "color")
                fill.add(colorAnimation("backgroundColor", from: oldColor, to: cgColor), forKey: "color")
            }
        }
        if newLevel > oldLevel {
            let rising = Array(oldLevel..<newLevel)
            for (step, index) in rising.enumerated() {
                let begin = now + Double(step) * 0.18
                fills[index].add(heightAnimation(from: 0, to: full, begin: begin, duration: 0.5,
                                                 timing: CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)), forKey: "fill")
                outlines[index].add(pop([1, 1.45, 0.88, 1.08, 1], begin: begin + 0.3, duration: 0.55), forKey: "pop")
            }
        } else if newLevel < oldLevel {
            for (step, index) in (newLevel..<oldLevel).reversed().enumerated() {
                let begin = now + Double(step) * 0.18
                fills[index].add(heightAnimation(from: full, to: 0, begin: begin, duration: 0.45,
                                                 timing: CAMediaTimingFunction(name: .easeIn)), forKey: "fill")
                outlines[index].add(pop([1, 1.25, 0.7, 1], begin: begin, duration: 0.6), forKey: "pop")
            }
        }
    }

    private func pop(_ values: [Double], begin: CFTimeInterval, duration: CFTimeInterval) -> CAKeyframeAnimation {
        let pop = CAKeyframeAnimation(keyPath: "transform.scale")
        pop.values = values
        pop.duration = duration
        pop.beginTime = begin
        pop.timingFunction = CAMediaTimingFunction(name: .easeOut)
        return pop
    }

    // MARK: Lauflicht

    private var scanTimer: Timer?
    // Abstand in Sekunden, in dem das Lauflicht über die Balken läuft; nil schaltet es ab.
    var scanInterval: TimeInterval? {
        didSet {
            guard scanInterval != oldValue else { return }
            scanTimer?.invalidate()
            scanTimer = nil
            guard let interval = scanInterval else { return stopScan() }
            let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.scan() }
            timer.tolerance = 1
            RunLoop.main.add(timer, forMode: .common)
            scanTimer = timer
        }
    }

    // Ein rotes Licht läuft zweimal hin und her und zieht ein Nachleuchten hinter sich
    // her. Die Balken treten solange zurück und stehen danach unverändert da.
    func scan() {
        guard level != nil, !searching, !arriving, !isHidden, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let fade = 0.45, moving = 4 * Self.crossing, duration = moving + fade
        let steps = Int(duration * Self.sampleRate)
        for (index, light) in lights.enumerated() {
            let values = Self.glow(index, steps: steps, moving: moving)
            light.add(scanAnimation(values.dropLast() + [0], duration: duration), forKey: "scan")
        }
        let dimmed = (0...steps).map { step -> Double in
            let t = Double(step) / Double(steps) * duration
            return 1 - 0.75 * min(1, t / 0.15, (duration - t) / fade)
        }
        outlines.forEach { $0.add(scanAnimation(dimmed, duration: duration), forKey: "scan") }
    }

    private static let crossing = 0.55       // Sekunden von einem Rand zum anderen
    private static let sampleRate = 40.0     // Stützstellen pro Sekunde

    // Helligkeit des Lichts auf Balken index: hell beim Vorbeilaufen, dann Nachleuchten.
    private static func glow(_ index: Int, steps: Int, moving: Double) -> [Double] {
        var glow = 0.0
        return (0...steps).map { step -> Double in
            let t = Double(step) / sampleRate
            let phase = (t / crossing).truncatingRemainder(dividingBy: 2)
            // Am Rand läuft das Licht kurz hinaus.
            let position = -0.4 + 3.8 * (phase <= 1 ? phase : 2 - phase)
            let direct = t <= moving ? max(0, 1 - abs(position - Double(index)) / 0.9) : 0
            glow = max(min(1, direct * 1.6), glow * 0.9)
            return glow
        }
    }

    private(set) var searching = false

    // Verbindungssuche: leere, zurückgenommene Balken, über die das Licht durchgehend läuft.
    func search() {
        guard !searching else { return }
        set(level: 0, color: .labelColor, animated: false)
        stopScan()
        searching = true
        setOutlineOpacity(0.35)
        // Die zweite Runde enthält das Nachleuchten der ersten und lässt sich nahtlos wiederholen.
        let round = Int((2 * Self.crossing * Self.sampleRate).rounded())
        for (index, light) in lights.enumerated() {
            let values = Self.glow(index, steps: 2 * round, moving: .infinity)
            let animation = scanAnimation(Array(values[round...]), duration: 2 * Self.crossing)
            animation.repeatCount = .infinity
            light.add(animation, forKey: "scan")
        }
    }

    // Empfang gefunden: Das Rot läuft langsam von links bis zur Empfangsstärke, bleibt
    // stehen und wechselt dabei Balken für Balken in die zugehörige Farbe.
    private(set) var arriving = false
    private var arrivalID = 0
    private var pending: (level: Int, color: NSColor)?

    private func finishArrival() {
        arriving = false
        guard let next = pending else { return }
        pending = nil
        set(level: next.level, color: next.color, animated: true)
    }

    private func arrive(from remaining: [Float], oldColor: CGColor, newColor: CGColor) {
        let level = self.level ?? 0, now = CACurrentMediaTime()
        let start = 0.3, step = 0.35, rise = 0.4, hold = 0.25, blend = 1.1
        let red = CGColor(srgbRed: 1, green: 0.08, blue: 0.05, alpha: 1)
        // Zu Grün geht es wie bei einer Ampel über Orange und Gelb.
        let colors = color == .systemGreen ? [red, resolved(.systemOrange), resolved(.systemYellow), newColor] : [red, newColor]
        func animate(_ layer: CALayer, _ key: String, _ values: [Any], at times: [Double], for duration: Double) {
            let animation = CAKeyframeAnimation(keyPath: key)
            animation.values = values
            animation.keyTimes = times.map { NSNumber(value: $0 / duration) }
            animation.duration = duration
            animation.beginTime = now
            animation.fillMode = .backwards
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            layer.add(animation, forKey: "arrive." + key)
        }
        arriving = true
        let id = arrivalID
        let total = start + Double(min(level, 3)) * step + rise + hold + blend
        DispatchQueue.main.asyncAfter(deadline: .now() + total) { [weak self] in
            guard let self = self, self.arrivalID == id else { return }
            self.finishArrival()
        }
        for index in 0..<4 {
            let light = lights[index], outline = outlines[index]
            let reached = index < level
            // Leere Balken kommen zurück, wenn das Licht am Ziel ist.
            let begin = start + Double(min(index, level)) * step
            animate(outline, "opacity", [0.35, 0.35, 1], at: [0, begin, begin + rise], for: begin + rise)
            let settled = begin + rise + hold, end = settled + blend
            animate(outline, "borderColor", [oldColor, oldColor, newColor], at: [0, begin, end], for: end)
            guard reached else {
                animate(light, "opacity", [remaining[index], 0], at: [0, start], for: start)
                continue
            }
            // Der Rest des Suchlichts klingt ab, dann leuchtet der Balken auf und bleibt an.
            // Am Ende hat das Licht die Farbe des Balkens darunter und kann unbemerkt gehen.
            if index == 0 {
                animate(light, "opacity", [remaining[index], 1, 1], at: [0, begin + rise, end], for: end)
            } else {
                animate(light, "opacity", [remaining[index], 0, 0, 1, 1], at: [0, start, begin, begin + rise, end], for: end)
            }
            let steps = colors.indices.map { settled + blend * Double($0) / Double(colors.count - 1) }
            for key in ["backgroundColor", "shadowColor"] { animate(light, key, [red] + colors, at: [0] + steps, for: end) }
            animate(light, "shadowOpacity", [1, 1, 0], at: [0, settled, end], for: end)
            animate(fills[index], "opacity", [0, 0, 1, 1], at: [0, begin + rise - 0.01, begin + rise, end], for: end)
        }
    }

    private func endSearch() {
        guard searching else { return }
        searching = false
        stopScan()
        setOutlineOpacity(1)
    }

    private func setOutlineOpacity(_ opacity: Float) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outlines.forEach { $0.opacity = opacity }
        CATransaction.commit()
    }

    private func scanAnimation(_ values: [Double], duration: CFTimeInterval) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = values
        animation.duration = duration
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        return animation
    }

    private func stopScan() {
        arriving = false
        pending = nil
        arrivalID += 1
        for layer in lights + outlines + fills {
            for key in layer.animationKeys() ?? [] where key == "scan" || key.hasPrefix("arrive.") {
                layer.removeAnimation(forKey: key)
            }
        }
    }

    private func heightAnimation(from: CGFloat, to: CGFloat, begin: CFTimeInterval, duration: CFTimeInterval,
                                 timing: CAMediaTimingFunction) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: "bounds.size.height")
        animation.fromValue = from
        animation.toValue = to
        animation.beginTime = begin
        animation.duration = duration
        animation.timingFunction = timing
        // Bis zum verzögerten Start den Ausgangszustand zeigen.
        animation.fillMode = .backwards
        return animation
    }

    private func colorAnimation(_ keyPath: String, from: CGColor, to: CGColor) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = 0.7
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        return animation
    }
}

// Tailscale-Symbol als Ampel. Grün: Ein Lichtstreifen läuft im Kreis von Knoten zu
// Knoten, jeder Knoten leuchtet bei der Ankunft auf. Orange: Stillstand. Rot: Die
// Verbindungslinien fehlen. So ist der Zustand auch ohne Farbsehen erkennbar.
final class TailscaleIconView: NSImageView {
    enum Motion: String { case continuous, onChange, off }
    struct Look: Equatable {
        var level: TailscaleStatus.Level
        var exitNode: Bool      // gefüllte Knoten
        var color: NSColor { level == .ok ? .systemGreen : level == .warning ? .systemOrange : .systemRed }
    }

    private struct Piece {
        let center: CGPoint    // in Punkten, y von unten
        let radius: CGFloat
        let isNode: Bool
    }

    // Etwas größer als die Schrift, damit der Zustand auf einen Blick erkennbar ist.
    private static func symbol(_ look: Look) -> NSImage? {
        let name = look.exitNode ? "point.3.filled.connected.trianglepath.dotted" : "point.3.connected.trianglepath.dotted"
        let config = NSImage.SymbolConfiguration(pointSize: NSFont.menuBarFont(ofSize: 0).pointSize + 2, weight: .semibold)
            .applying(.init(paletteColors: [look.color]))
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        image?.isTemplate = false
        return image
    }

    // Zeichnet das Symbol stark vergrößert und zerlegt es in zusammenhängende Flächen,
    // sortiert im Uhrzeigersinn ab dem Knoten oben links. Die drei größten sind die Knoten.
    private static func measure(_ image: NSImage) -> [Piece]? {
        let size = image.size, scale: CGFloat = 8
        let width = Int(ceil(size.width * scale)), height = Int(ceil(size.height * scale))
        // In einen RGBA-Puffer zeichnen und die Deckkraft auswerten; in einen reinen
        // Graustufen-Kontext zeichnet AppKit das Symbol nicht.
        guard width > 0, height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 32),
              let graphics = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        image.draw(in: NSRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        NSGraphicsContext.restoreGraphicsState()
        guard let pixels = rep.bitmapData else { return nil }
        let bytesPerRow = rep.bytesPerRow
        let alphaOffset = rep.bitmapFormat.contains(.alphaFirst) ? 0 : 3
        func dark(_ x: Int, _ row: Int) -> Bool { pixels[row * bytesPerRow + x * 4 + alphaOffset] >= 128 }
        // Zusammenhängende Flächen (8er-Nachbarschaft); Zeilen im Speicher laufen von oben nach unten.
        var seen = [Bool](repeating: false, count: width * height)
        var blobs: [(count: Int, minX: Int, maxX: Int, minRow: Int, maxRow: Int)] = []
        for row in 0..<height { for x in 0..<width where dark(x, row) && !seen[row * width + x] {
            var stack = [(x, row)], count = 0, minX = x, maxX = x, minRow = row, maxRow = row
            seen[row * width + x] = true
            while let (cx, cr) = stack.popLast() {
                count += 1
                minX = min(minX, cx); maxX = max(maxX, cx); minRow = min(minRow, cr); maxRow = max(maxRow, cr)
                for dr in -1...1 { for dx in -1...1 {
                    let nx = cx + dx, nr = cr + dr
                    guard nx >= 0, nx < width, nr >= 0, nr < height, !seen[nr * width + nx], dark(nx, nr) else { continue }
                    seen[nr * width + nx] = true
                    stack.append((nx, nr))
                } }
            }
            blobs.append((count, minX, maxX, minRow, maxRow))
        } }
        guard blobs.count >= 6, let smallestNode = blobs.map(\.count).sorted(by: >).prefix(3).last else { return nil }
        var pieces: [Piece] = blobs.map { blob in
            let w = CGFloat(blob.maxX - blob.minX + 1), h = CGFloat(blob.maxRow - blob.minRow + 1)
            return Piece(center: CGPoint(x: (CGFloat(blob.minX) + w / 2) / scale,
                                         y: (CGFloat(height) - CGFloat(blob.minRow) - h / 2) / scale),
                         radius: (w + h) / 4 / scale, isNode: blob.count >= smallestNode)
        }
        let nodes = pieces.filter(\.isNode)
        guard nodes.count == 3 else { return nil }
        let middle = CGPoint(x: nodes.map(\.center.x).reduce(0, +) / 3, y: nodes.map(\.center.y).reduce(0, +) / 3)
        func angle(_ piece: Piece) -> CGFloat { atan2(piece.center.y - middle.y, piece.center.x - middle.x) }
        let topLeft: CGFloat = 3 * CGFloat.pi / 4
        let nodeAngles: [CGFloat] = nodes.map(angle)
        let start: CGFloat = nodeAngles.min { abs($0 - topLeft) < abs($1 - topLeft) } ?? 0
        func turn(_ piece: Piece) -> CGFloat {
            let full: CGFloat = 2 * CGFloat.pi
            let delta: CGFloat = (start - angle(piece)).truncatingRemainder(dividingBy: full)
            return delta < -0.0001 ? delta + full : max(0, delta)
        }
        pieces.sort { turn($0) < turn($1) }
        return pieces
    }

    private var pieces: [Piece] = []
    private(set) var look: Look?
    private var runsContinuously = false
    private var burstID = 0
    private let linkMask = CAShapeLayer()      // Rot: zeigt nur die Knoten
    private let overlay = CALayer()            // Lichtstreifen und aufleuchtende Knoten
    private let track = CALayer()
    private let trackMask = CAShapeLayer()     // hält den Streifen aus den Knoten heraus
    private let comet = CAShapeLayer()
    private let trail = CAShapeLayer()
    private var flashes: [CAShapeLayer] = []
    private let arrow = CAShapeLayer()         // blau: Exit-Node aktiv

    private static let lap: CFTimeInterval = 1.8

    init() {
        super.init(frame: .zero)
        imageScaling = .scaleNone
        wantsLayer = true
        overlay.zPosition = 1
        overlay.isHidden = true
        trackMask.fillRule = .evenOdd
        track.mask = trackMask
        for line in [trail, comet] {
            line.fillColor = nil
            line.lineCap = .round
            line.lineJoin = .round
            track.addSublayer(line)
        }
        trail.opacity = 0.45
        overlay.addSublayer(track)
        arrow.zPosition = 2
        arrow.fillColor = nil
        arrow.lineCap = .round
        arrow.lineJoin = .round
        arrow.lineWidth = 1.9
        arrow.isHidden = true
        flashes = (0..<3).map { _ in
            let flash = CAShapeLayer()
            flash.opacity = 0
            overlay.addSublayer(flash)
            return flash
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) wird nicht verwendet") }

    // Zeigt den Zustand (nil blendet das Symbol aus). Der Lichtstreifen läuft nur bei Grün:
    // dauerhaft, zwei Runden nach einem Wechsel oder gar nicht.
    func show(_ newLook: Look?, motion: Motion) {
        guard let newLook = newLook else {
            stopAnimating()
            look = nil
            image = nil
            isHidden = true
            return
        }
        isHidden = false
        let changed = newLook != look
        look = newLook
        if changed {
            stopAnimating()
            let symbol = Self.symbol(newLook)
            image = symbol
            pieces = symbol.flatMap(Self.measure) ?? []
            place()
        }
        guard newLook.level == .ok, motion != .off else { return stopAnimating() }
        if motion == .continuous {
            if !runsContinuously { stopAnimating(); animate(laps: .infinity); runsContinuously = true }
        } else {
            if runsContinuously { stopAnimating() }
            if changed { animate(laps: 2) }
        }
    }

    // Überträgt die gemessenen Teile in Layer-Koordinaten. AppKit kann das
    // Koordinatensystem der Layer umdrehen; „oben“ wird deshalb geprüft.
    private func place() {
        guard let root = layer, let image = image, let look = look else { return }
        if overlay.superlayer !== root {
            root.addSublayer(overlay)
            root.addSublayer(arrow)
        }
        let flipped = root.contentsAreFlipped()
        let dx = (bounds.width - image.size.width) / 2, dy = (bounds.height - image.size.height) / 2
        func point(_ piece: Piece) -> CGPoint {
            let y = piece.center.y + dy
            return CGPoint(x: piece.center.x + dx, y: flipped ? bounds.height - y : y)
        }
        func circle(_ center: CGPoint, _ r: CGFloat) -> CGRect { CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r) }
        let nodes = pieces.filter(\.isNode)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let onlyNodes = CGMutablePath()
        nodes.forEach { onlyNodes.addEllipse(in: circle(point($0), $0.radius + 0.3)) }
        linkMask.frame = root.bounds
        linkMask.path = onlyNodes
        root.mask = look.level == .bad && nodes.count == 3 ? linkMask : nil

        arrow.isHidden = !look.exitNode || nodes.count != 3
        guard nodes.count == 3 else { return }
        var color = look.color.cgColor, blue = NSColor.systemBlue.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            color = look.color.cgColor
            blue = NSColor.systemBlue.cgColor
        }
        for layer in [overlay, track, trackMask, trail, comet] { layer.frame = root.bounds }
        let gaps = CGMutablePath()
        gaps.addRect(root.bounds)
        nodes.forEach { gaps.addEllipse(in: circle(point($0), $0.radius)) }
        trackMask.path = gaps
        // Zwei Runden als Linie: Ein Ausschnitt kann so ohne Sprung über den Anfang laufen.
        let loop = CGMutablePath()
        loop.move(to: point(nodes[0]))
        for index in 1...6 { loop.addLine(to: point(nodes[index % 3])) }
        for line in [trail, comet] {
            line.path = loop
            line.lineWidth = nodes[0].radius * 1.1
            line.strokeColor = color
        }
        // Pfeil nach außen in der freien Ecke unten rechts, neben dem unteren Knoten.
        // In der Mitte des Dreiecks würde er Knoten und Lichtstreifen verdecken.
        if let low = nodes.min(by: { $0.center.y < $1.center.y }), let right = nodes.max(by: { $0.center.x < $1.center.x }) {
            let up: CGFloat = flipped ? -1 : 1, half: CGFloat = 2.7, head = 1.25 * half
            let middle = CGPoint(x: point(right).x + 0.4, y: point(low).y + up * 0.2)
            let tip = CGPoint(x: middle.x + half, y: middle.y + up * half)
            let shape = CGMutablePath()
            shape.move(to: CGPoint(x: middle.x - half, y: middle.y - up * half))
            shape.addLine(to: tip)
            shape.move(to: CGPoint(x: tip.x - head, y: tip.y))
            shape.addLine(to: tip)
            shape.addLine(to: CGPoint(x: tip.x, y: tip.y - up * head))
            arrow.frame = root.bounds
            arrow.path = shape
            arrow.strokeColor = blue
        }
        for (flash, node) in zip(flashes, nodes) {
            let r = node.radius
            flash.bounds = CGRect(x: 0, y: 0, width: 2 * r, height: 2 * r)
            flash.path = CGPath(ellipseIn: flash.bounds, transform: nil)
            flash.position = point(node)
            flash.fillColor = color
        }
    }

    override func layout() { super.layout(); place() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); place() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); place() }

    private func stopAnimating() {
        overlay.isHidden = true
        ([comet, trail, arrow] + flashes).forEach { $0.removeAllAnimations() }
        runsContinuously = false
        burstID += 1
    }

    // Verschiebung des Pfeils längs seiner Richtung (in Punkten) und Deckkraft, t Sekunden
    // nach Ankunft des Lichts: hinausschießen und verblassen, dann rückt ein neuer Pfeil
    // vom Knoten nach. Kurz vor der nächsten Ankunft holt er etwas Schwung.
    private static func sending(_ t: Double) -> (shift: Double, opacity: Double) {
        let out = 0.4, back = 0.5, windup = 0.2, reach = 3.6
        if t < out {
            let p = t / out
            return (reach * p * p, 1 - p * p * p)
        }
        if t < out + back {
            let p = (t - out) / back, rest = 1 - p
            return (-reach * rest * rest * rest, min(1, p * 1.8))
        }
        if t > lap - windup { return (-0.9 * sin(.pi * (t - lap + windup) / windup), 1) }
        return (0, 1)
    }

    private func animate(laps: Float) {
        let nodes = pieces.filter(\.isNode)
        guard nodes.count == 3 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        overlay.isHidden = false
        CATransaction.commit()
        func add(_ animation: CAPropertyAnimation, to layer: CALayer) {
            animation.duration = Self.lap
            animation.repeatCount = laps
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            layer.add(animation, forKey: animation.keyPath)
        }
        // Anteile an zwei Runden; der Kopf liegt bei beiden Streifen gleich.
        let head = 0.2
        for (line, length) in [(comet, 0.09), (trail, 0.2)] {
            for (key, from) in [("strokeStart", head - length), ("strokeEnd", head)] {
                let slide = CABasicAnimation(keyPath: key)
                slide.fromValue = from
                slide.toValue = from + 0.5
                add(slide, to: line)
            }
        }
        // Wann der Kopf die Knoten erreicht, folgt aus den Seitenlängen des Dreiecks.
        let sides = (0..<3).map { index -> Double in
            let a = nodes[index].center, b = nodes[(index + 1) % 3].center
            return Double(hypot(b.x - a.x, b.y - a.y))
        }
        let total = sides.reduce(0, +)
        var travelled = 0.0
        for (index, flash) in flashes.enumerated() {
            var arrival = travelled / total - 2 * head
            if arrival < 0 { arrival += 1 }
            travelled += sides[index]
            // Am unteren Knoten geht das Datenpaket über den Exit-Node nach draußen.
            if !arrow.isHidden, nodes[index].center.y == nodes.map(\.center.y).min() {
                let up: Double = layer?.contentsAreFlipped() == true ? -1 : 1
                let moves = (0...90).map { step -> (shift: Double, opacity: Double) in
                    var since = Double(step) / 90 - arrival
                    if since < 0 { since += 1 }
                    return Self.sending(since * Self.lap)
                }
                for (key, values) in [("transform.translation.x", moves.map(\.shift)),
                                      ("transform.translation.y", moves.map { $0.shift * up }),
                                      ("opacity", moves.map(\.opacity))] {
                    let send = CAKeyframeAnimation(keyPath: key)
                    send.values = values
                    add(send, to: arrow)
                }
            }
            // Helligkeit als Funktion der Zeit seit der Ankunft, über die Rundengrenze hinweg.
            let steps = 60
            let glow = (0...steps).map { step -> Double in
                var since = Double(step) / Double(steps) - arrival
                if since < -0.05 { since += 1 }
                return since < 0 ? 1 + since / 0.05 : max(0, 1 - since / 0.3)
            }
            let light = CAKeyframeAnimation(keyPath: "opacity")
            light.values = glow
            add(light, to: flash)
            let swell = CAKeyframeAnimation(keyPath: "transform.scale")
            swell.values = glow.map { 1 + 0.25 * $0 }
            add(swell, to: flash)
        }
        guard laps.isFinite else { return }
        let id = burstID
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.lap * Double(laps)) { [weak self] in
            guard let self = self, self.burstID == id else { return }
            self.stopAnimating()
        }
    }
}

// Inhalt des Menüleisten-Buttons: WLAN-Symbol, Text (Netztyp oder ᶻz),
// Signalbalken und Akkusymbol, in dieser Reihenfolge wie in 4.0.
final class StatusView: NSView {
    private let tailscaleIcon = TailscaleIconView()
    private let wifiIcon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    let bars = SignalBarsView()
    private let battery = NSImageView()
    private let stack = NSStackView()

    init() {
        super.init(frame: .zero)
        let font = NSFont.menuBarFont(ofSize: 0)
        label.font = font
        wifiIcon.image = NSImage(systemSymbolName: "wifi", accessibilityDescription: nil)
        wifiIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: font.pointSize, weight: .regular)
        wifiIcon.imageScaling = .scaleNone
        battery.imageScaling = .scaleNone
        stack.setViews([tailscaleIcon, wifiIcon, label, bars, battery], in: .leading)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        // Entspricht dem Leerzeichen zwischen Netztyp und Balken in 4.0.
        stack.spacing = ceil((" " as NSString).size(withAttributes: [.font: font]).width)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) wird nicht verwendet") }

    // Klicks gehen an den Button darunter, damit das Menü wie gewohnt öffnet.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // Zeigt den Inhalt und liefert die Breite, die der Menüleisten-Eintrag braucht.
    func show(tailscale: TailscaleIconView.Look?, tailscaleMotion: TailscaleIconView.Motion, wifi: Bool, text: String?, bars level: Int?, barsColor: NSColor, animated: Bool,
              searching: Bool = false, battery image: NSImage?) -> CGFloat {
        tailscaleIcon.show(tailscale, motion: tailscaleMotion)
        wifiIcon.isHidden = !wifi
        label.stringValue = text ?? ""
        label.isHidden = text == nil
        if searching {
            bars.isHidden = false
            bars.search()
        } else if let level = level {
            bars.isHidden = false
            bars.set(level: level, color: barsColor, animated: animated)
        } else {
            bars.isHidden = true
            bars.reset()
        }
        battery.image = image
        battery.isHidden = image == nil
        stack.layoutSubtreeIfNeeded()
        return ceil(stack.fittingSize.width) + 8
    }
}
