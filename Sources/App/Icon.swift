import AppKit

/// Draws the app icon (seen in the Dock, Finder and Login Items): a gauge ring open at the bottom, filled from green
/// to blue, around a deep navy lightning bolt, on a light squircle. build.sh turns the .iconset into AppIcon.icns.
///
/// It follows Apple's macOS icon grid as far as a drawn .icns can: a 1024-point canvas, an 824-point squircle
/// (continuous corners, not circular arcs) centred on it, the artwork inside the grid's central area, and the drop
/// shadow drawn in. Light, dark and tinted variants need an Icon Composer asset compiled by Xcode, which a Command
/// Line Tools build can't make, so macOS shows this one in every appearance. At 32 pixels and less the ring is
/// thicker and the shading is dropped, which would only blur.
@MainActor
enum Icon {
    static func write(to iconset: URL) {
        try? FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = points * scale
                let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
                try? png(pixels).write(to: iconset.appending(path: name))
            }
        }
    }

    private static func png(_ pixels: Int) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: 1024, height: 1024)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        draw(small: pixels <= 32)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:]) ?? Data()
    }

    /// The ring's ends: deep enough to hold their own on the light background.
    private static let green = NSColor(srgbRed: 0x14 / 255, green: 0xC2 / 255, blue: 0x8C / 255, alpha: 1)
    private static let blue = NSColor(srgbRed: 0x2A / 255, green: 0x6C / 255, blue: 0xF0 / 255, alpha: 1)
    /// The bolt, and the tint of the shadows.
    private static let navy = NSColor(srgbRed: 0x0E / 255, green: 0x1B / 255, blue: 0x3D / 255, alpha: 1)

    /// The gauge starts at 230° and sweeps clockwise through the top to 310°: 280°, its 80° opening centred on the
    /// bottom, so the ring is mirror-symmetric about the vertical axis.
    private static let start = 230 * CGFloat.pi / 180
    private static let sweep = 280 * CGFloat.pi / 180

    /// In a 1024-point canvas.
    private static func draw(small: Bool) {
        let context = NSGraphicsContext.current!.cgContext
        let body = NSRect(x: 100, y: 100, width: 824, height: 824)
        let shape = squircle(body)
        let centre = CGPoint(x: 512, y: 512)

        // Background: the shadow under the shape, then a light gradient, white at the top to a cool grey below.
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.22)
        shadow.shadowBlurRadius = 18
        shadow.shadowOffset = NSSize(width: 0, height: -8)
        shadow.set()
        NSColor.white.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        NSGradient(colors: [NSColor.white,
                            NSColor(srgbRed: 0xE6 / 255, green: 0xEB / 255, blue: 0xF3 / 255, alpha: 1)])!
            .draw(in: body, angle: -90)

        // The ring: its outer edge is 62% of the body wide; its line 10% of it (13% when small).
        let outer = body.width * 0.62 / 2
        let width = body.width * (small ? 0.13 : 0.10)
        let ring = ringOutline(centre: centre, radius: outer - width / 2, width: width)

        if !small {                                                    // a soft glow of the gradient's middle
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -6), blur: 30, color: mix(0.5).withAlphaComponent(0.35).cgColor)
            context.setFillColor(mix(0.5).cgColor)
            context.addPath(ring)
            context.fillPath()
            context.restoreGState()
        }
        // The angular gradient: the ring's outline clips narrow wedges from the centre, one colour each.
        context.saveGState()
        context.addPath(ring)
        context.clip()
        let steps = small ? 56 : 180
        for step in 0..<steps {
            // A little overlap: no seams; the first and last wedges also reach under the round caps.
            let from = start - sweep * CGFloat(step) / CGFloat(steps) + (step == 0 ? 0.5 : 0.004)
            let to = start - sweep * CGFloat(step + 1) / CGFloat(steps) - (step == steps - 1 ? 0.5 : 0.004)
            context.setFillColor(mix((CGFloat(step) + 0.5) / CGFloat(steps)).cgColor)
            context.move(to: centre)
            context.addArc(center: centre, radius: outer + 4, startAngle: from, endAngle: to, clockwise: true)
            context.closePath()
            context.fillPath()
        }
        context.restoreGState()

        // The bolt: deep navy, with rounded joins, and a soft shadow when large.
        let scale: CGFloat = small ? 1.12 : 1
        // Three vertices and their 180° rotations about the centre: the bolt is point-symmetric and centred on the
        // ring, its tips 128 points above and below the centre.
        let half: [(CGFloat, CGFloat)] = [(36, 128), (-58, -10), (-6, -10)]
        let points = (half + half.map { (-$0.0, -$0.1) })
            .map { CGPoint(x: centre.x + $0.0 * scale, y: centre.y + $0.1 * scale) }
        let bolt = CGMutablePath()
        bolt.addLines(between: points)
        bolt.closeSubpath()
        let solid = bolt.copy(strokingWithWidth: 16 * scale, lineCap: .round, lineJoin: .round, miterLimit: 10)
        if !small {                                                    // the shadow first, so the bolt itself stays one flat colour
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -6), blur: 24, color: navy.withAlphaComponent(0.3).cgColor)
            context.setFillColor(navy.cgColor)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.addPath(solid)
            context.fillPath()
            context.addPath(bolt)
            context.fillPath()
            context.endTransparencyLayer()
            context.restoreGState()
        }
        context.setFillColor(navy.cgColor)
        context.addPath(solid)
        context.fillPath()
        context.addPath(bolt)
        context.fillPath()
        NSGraphicsContext.restoreGraphicsState()

        // A hairline just inside the edge, so the light shape holds its outline on a light Dock or desktop.
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        navy.withAlphaComponent(0.1).setStroke()
        shape.lineWidth = small ? 12 : 6
        shape.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// The ring's outline, built point by point rather than stroked: Core Graphics approximates an arc with Bézier
    /// pieces measured from where it starts, so a stroked ring differs left from right by a fraction of a pixel. Here
    /// every angle is sampled symmetrically about the vertical axis (0.5° along the edges, 2° around the round caps),
    /// so each point's mirror image is a point of the outline too, and the chords stray from the true circles by
    /// under 0.01 points.
    private static func ringOutline(centre: CGPoint, radius: CGFloat, width: CGFloat) -> CGPath {
        let half = width / 2
        let end = start - sweep                                           // 310°, the right-hand end
        func point(_ r: CGFloat, _ degrees: CGFloat, around c: CGPoint = centre) -> CGPoint {
            let a = degrees * .pi / 180
            return CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
        }
        let from = end * 180 / .pi, to = start * 180 / .pi                // −50° … 230°
        let edge = stride(from: from, through: to, by: 0.5).map { $0 }    // symmetric about 90° by construction
        let leftCap = point(radius, to), rightCap = point(radius, from)
        // Outer edge from the right end round the top to the left end, the left cap, the inner edge back, the
        // right cap: one closed polygon.
        let outline = edge.map { point(radius + half, $0) }
            + stride(from: 0, through: 180, by: 2).map { point(half, to + CGFloat($0), around: leftCap) }
            + edge.reversed().map { point(radius - half, $0) }
            + stride(from: 180, through: 360, by: 2).map { point(half, from + CGFloat($0), around: rightCap) }
        let path = CGMutablePath()
        path.addLines(between: outline)
        path.closeSubpath()
        return path
    }

    /// The ring's colour a fraction `t` (0 to 1) along its sweep, from green to blue.
    private static func mix(_ t: CGFloat) -> NSColor {
        green.blended(withFraction: t, of: blue) ?? green
    }

    /// Apple's icon shape: a rounded square whose corners blend into the sides with continuous curvature, unlike
    /// circular arcs. Each corner is a superellipse arc 1.528 radii long, shaped to pass where a circular corner of
    /// `radius` would at 45°: the macOS template's 824-point shape with its 185.4-point corners.
    static func squircle(_ rect: NSRect, radius: CGFloat = 185.4) -> NSBezierPath {
        let reach = min(radius * 1.528665, rect.width / 2, rect.height / 2)
        // Where a circular corner is at 45°: radius × (1 − 1/√2) in from both sides.
        let exponent = log(0.5) / log(1 - radius * (1 - 1 / 2.squareRoot()) / reach)
        // Counterclockwise from the top right, each corner a quarter turn on from the last.
        let corners = [NSPoint(x: rect.maxX - reach, y: rect.maxY - reach), NSPoint(x: rect.minX + reach, y: rect.maxY - reach),
                       NSPoint(x: rect.minX + reach, y: rect.minY + reach), NSPoint(x: rect.maxX - reach, y: rect.minY + reach)]
        let path = NSBezierPath()
        for (index, centre) in corners.enumerated() {
            let start = CGFloat(index) * .pi / 2
            for step in 0...90 {
                let t = start + CGFloat(step) / 90 * .pi / 2
                let c = cos(t), s = sin(t)
                let point = NSPoint(x: centre.x + reach * copysign(pow(abs(c), 2 / exponent), c),
                                    y: centre.y + reach * copysign(pow(abs(s), 2 / exponent), s))
                path.isEmpty ? path.move(to: point) : path.line(to: point)
            }
        }
        path.close()
        return path
    }
}
